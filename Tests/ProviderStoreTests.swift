import Foundation
import MKCore
@testable import MKCoreAdapters
import Synchronization
import XCTest

@MainActor
final class ProviderStoreTests: XCTestCase {
    private let root = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
    private let keys = TestCredentials()
    private let openAI = ModelRef(providerId: "provider-openai", modelId: "gpt-4o")
    private let anthropic = ModelRef(providerId: "provider-anthropic", modelId: "claude-sonnet")
    private let url = "https://example.invalid/v1"
    private var data: URL { root.appending(path: "data") }
    private var scope: ProviderScope { .fake(dataDirectory: data, scenario: "default") }
    private var file: URL { scope.directory(in: root).appending(path: "providers.json") }
    private var handoff: URL { data.appending(path: "provider-export-v1.json") }

    private func open() async throws -> CountingChats {
        let directory = root
        try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let core = try await openCore(
            config: CoreConfig(
                dataDir: data.path, cacheDir: root.appending(path: "cache").path,
                device: DeviceProfile(maxThreads: 2, memoryBudgetMb: 256, embedBatchSize: 8),
                fake: FakeOptions(scenario: "default", speed: 4, persist: true)
            ),
            backgroundScheduler: ForegroundOnlyScheduler(), sourceResolver: BookmarkSourceResolver()
        )
        try await core.jobs().enterForeground()
        return CountingChats(core)
    }

    private func load(_ chats: CountingChats) async throws -> ProviderStore {
        try await ProviderStore(chats: chats, credentials: keys, scope: scope, root: root)
    }

    private func custom(_ store: ProviderStore) async throws -> Provider {
        try await store.saveConnection(
            id: nil, name: "Demo", baseUrl: url, apiFormat: .openAi, firstModel: "test", key: "new-fixture"
        )
    }

    private func create(_ store: ProviderStore, _ chats: CountingChats, _ provider: Provider) async throws -> ChatSummary {
        let model = try XCTUnwrap(provider.models.first)
        let libraries = try await chats.core.libraries().listLibraries()
        let library = try XCTUnwrap(libraries.first(where: { $0.memberCount > 0 }))
        return try await store.createChat(libraryID: library.id, model: ModelRef(providerId: provider.id, modelId: model.id))
    }

    func testCatalogAndOverrides() async throws {
        let chats = try await open()
        let store = try await load(chats)
        XCTAssertEqual(store.providers.map(\.name), ["OpenAI", "Anthropic", "DeepSeek"])
        XCTAssertEqual(store.providers.map(\.hasApiKey), [true, true, false])
        XCTAssertEqual(store.defaultModel, openAI)
        let manual = try store.saveModel(
            providerID: openAI.providerId, modelID: nil, name: " manual ", contextWindow: nil, maxOutput: nil
        )
        XCTAssertEqual(manual.name, "manual")
        XCTAssertEqual(manual.contextWindow, 8192)
        XCTAssertEqual(manual.maxOutput, 2048)
        let edited = try store.saveModel(
            providerID: openAI.providerId, modelID: openAI.modelId, name: "gpt-4o", contextWindow: 6240, maxOutput: 16384
        )
        XCTAssertFalse(edited.fitsRag)
        XCTAssertThrowsError(try store.removeModel(providerID: openAI.providerId, modelID: openAI.modelId))
        XCTAssertThrowsError(try store.saveModel(
            providerID: openAI.providerId, modelID: nil, name: "x", contextWindow: 0, maxOutput: nil
        ))
        XCTAssertThrowsError(try store.saveModel(
            providerID: openAI.providerId, modelID: openAI.modelId, name: "changed", contextWindow: 6241, maxOutput: 1
        ))
        let ref = ModelRef(providerId: openAI.providerId, modelId: manual.id)
        try store.setDefaultModel(ref)
        let reopened = try await load(chats)
        XCTAssertEqual(reopened.defaultModel, ref)
        XCTAssertEqual(reopened.model(openAI), edited)
        XCTAssertEqual(reopened.model(ref), manual)
        try reopened.removeModel(providerID: ref.providerId, modelID: ref.modelId)
        let cleared = try await load(chats)
        XCTAssertNil(cleared.defaultModel)
        let real = try await ProviderStore(chats: chats, credentials: keys, scope: .real, root: root)
        let ui = try await ProviderStore(chats: chats, credentials: keys, scope: .uiTest(scenario: "empty"), root: root)
        XCTAssertNil(real.defaultModel)
        XCTAssertFalse(real.providers.contains(where: \.hasApiKey))
        XCTAssertNil(ui.defaultModel)
        XCTAssertFalse(ui.providers.contains(where: \.hasApiKey))
        XCTAssertEqual(Set([scope.service, ProviderScope.real.service, ProviderScope.uiTest(scenario: "empty").service]).count, 3)
    }

    func testCatalogDestinationChangeBreaksExistingReferences() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try XCTUnwrap(store.providers.first)
        _ = try await store.saveConnection(
            id: provider.id, name: provider.name, baseUrl: try XCTUnwrap(provider.baseUrl),
            apiFormat: provider.apiFormat, firstModel: nil, key: "catalog-sample"
        )
        var previous = try ProviderConfiguration.decode(ProviderConfiguration.self, from: Data(contentsOf: file))
        previous.identities[provider.id] = .init(id: provider.id, destination: Data(repeating: 0, count: 32))
        try previous.write(to: file)
        let updated = try await load(chats)
        XCTAssertNil(updated.model(openAI))
        XCTAssertNil(updated.defaultModel)
        XCTAssertFalse(try XCTUnwrap(updated.providers.first).hasApiKey)
        XCTAssertTrue(keys.items.isEmpty)
        let reopened = try await load(chats)
        XCTAssertEqual(updated.providers.first?.id, reopened.providers.first?.id)
    }

    func testReturningCatalogEntryCannotRedirectOldChats() throws {
        let catalog = try ProviderScope.real.catalog()
        var state = ProviderConfiguration()
        _ = try state.bindCatalog(catalog)
        let original = try XCTUnwrap(state.identities[openAI.providerId])
        state.selection = StoredReference(openAI)
        let remaining = catalog.filter { $0.id != openAI.providerId }
        _ = try state.bindCatalog(remaining)
        XCTAssertNil(state.selection)
        let directory = root
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: directory) }
        let config = directory.appending(path: "providers.json")
        try state.write(to: config)
        state = try ProviderConfiguration.decode(ProviderConfiguration.self, from: Data(contentsOf: config))

        var restored = try XCTUnwrap(catalog.first { $0.id == openAI.providerId })
        restored.baseUrl = "https://changed.invalid/v1"
        let updated = [restored] + remaining
        _ = try state.bindCatalog(updated)
        let replacement = try XCTUnwrap(state.identities[openAI.providerId])
        XCTAssertNotEqual(original.id, replacement.id)
        _ = try state.bindCatalog(updated)
        XCTAssertEqual(state.identities[openAI.providerId], replacement)
    }

    func testChangeDestination() async throws {
        let chats = try await open()
        let store = try await load(chats)
        for (destination, format) in [("https://new.invalid", ApiFormat.openAi), (url, .anthropic)] {
            let original = try await custom(store)
            let chat = try await create(store, chats, original)
            try store.setDefaultModel(chat.model)
            let renamed = try await store.saveConnection(
                id: original.id, name: "Renamed", baseUrl: url, apiFormat: .openAi, firstModel: nil, key: nil
            )
            XCTAssertEqual(renamed.id, original.id)
            XCTAssertTrue(renamed.hasApiKey)
            XCTAssertEqual(store.defaultModel, chat.model)
            let target = ChatTarget(baseUrl: destination, apiFormat: format, modelName: "test")
            let probe = try await store.testConnection(providerID: renamed.id, target: target, key: nil)
            XCTAssertEqual(probe.status.code, 40101)
            XCTAssertEqual(keys.reads, 0)
            XCTAssertTrue(chats.probes.isEmpty)
            let changed = try await store.saveConnection(
                id: renamed.id, name: "Renamed", baseUrl: destination, apiFormat: format, firstModel: nil, key: nil
            )
            XCTAssertNotEqual(changed.id, original.id)
            XCTAssertFalse(changed.hasApiKey)
            XCTAssertNil(store.model(chat.model))
            XCTAssertNil(store.defaultModel)
            XCTAssertTrue(keys.items.isEmpty)
            await expect(40402) { _ = try await store.send(chat: chat, request: .question("draft")) }
        }
        XCTAssertTrue(chats.requests.isEmpty)
    }

    func testOpeningConfigurationWithDebugAddresses() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let local = try await custom(store)
        let chat = try await create(store, chats, local)
        let other = try await store.saveConnection(
            id: nil, name: "Other", baseUrl: url, apiFormat: .anthropic, firstModel: "other", key: "other-fixture"
        )
        let current = ModelRef(providerId: other.id, modelId: try XCTUnwrap(other.models.first).id)
        try store.setDefaultModel(current)

        // Simulate a configuration written by Debug, including its destination-bound credential.
        let address = "http://192.168.1.2:8080/v1"
        var state = try ProviderConfiguration.decode(ProviderConfiguration.self, from: Data(contentsOf: file))
        let link = try XCTUnwrap(state.links[local.id])
        state.custom[0].baseUrl = address
        state.links[local.id] = CredentialLink(baseUrl: address, apiFormat: link.apiFormat, source: link.source)
        state.custom.append(ProviderRecord(
            id: "no-key", name: "Local", baseUrl: "http://[fd12::1]", apiFormat: .openAi, models: []
        ))
        try state.write(to: file)

        let loaded = try await load(chats)
        let row = try XCTUnwrap(loaded.providers.first { $0.id == local.id })
        XCTAssertEqual(loaded.defaultModel, current)
        XCTAssertTrue(loaded.configured.contains(other))
        XCTAssertEqual(row.models, local.models)
        let restored = try await chats.getChat(id: chat.id)
        XCTAssertEqual(restored.summary.model, chat.model)
        #if DEBUG
        XCTAssertEqual(row.baseUrl, address)
        XCTAssertTrue(row.hasApiKey)
        XCTAssertEqual(loaded.providers.last?.baseUrl, "http://[fd12::1]")
        #else
        XCTAssertNil(row.baseUrl)
        XCTAssertFalse(row.hasApiKey)
        let unkeyed = try XCTUnwrap(loaded.providers.first { $0.id == "no-key" })
        XCTAssertNil(unkeyed.baseUrl)
        XCTAssertEqual(Array(keys.items.values), ["other-fixture"])
        let target = ChatTarget(baseUrl: address, apiFormat: .openAi, modelName: "test")
        await expect(40000) { _ = try await loaded.testConnection(providerID: row.id, target: target, key: "input") }
        await expect(40000) { _ = try await loaded.send(chat: chat, request: .question("draft")) }
        let saved = try ProviderConfiguration.decode(ProviderConfiguration.self, from: Data(contentsOf: file))
        XCTAssertNil(saved.custom[0].baseUrl)
        XCTAssertNil(saved.links[local.id])
        XCTAssertEqual(saved.links[other.id], state.links[other.id])
        let reopened = try await load(chats)
        let updated = try await reopened.saveConnection(
            id: row.id, name: row.name, baseUrl: url, apiFormat: row.apiFormat, firstModel: nil, key: nil
        )
        XCTAssertNotEqual(updated.id, row.id)
        XCTAssertFalse(updated.hasApiKey)
        await expect(40402) { _ = try await reopened.send(chat: chat, request: .retryLast) }
        XCTAssertTrue(chats.requests.isEmpty)
        XCTAssertTrue(chats.probes.isEmpty)
        XCTAssertEqual(keys.reads, 0)
        #endif
    }

    func testInvalidStoredDestinationIsNotRepaired() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        var state = try ProviderConfiguration.decode(ProviderConfiguration.self, from: Data(contentsOf: file))
        state.custom[0].baseUrl = "http://localhost"
        // The credential still belongs to HTTPS.
        try state.write(to: file)
        await expect(50003) { _ = try await load(chats) }
        state.links[provider.id] = nil
        state.custom[0].baseUrl = "http://public.example"
        try state.write(to: file)
        let source = try Data(contentsOf: file)
        await expect(50003) { _ = try await load(chats) }
        XCTAssertEqual(try Data(contentsOf: file), source)
        XCTAssertEqual(keys.items.count, 1)
    }

    func testStaleRead() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        let send = await paused { _ = try await store.send(chat: chat, request: .question("draft")) }
        let probe = await paused { _ = try await store.testConnection(providerID: provider.id, target: target, key: nil) }
        try await store.deleteProvider(id: provider.id)
        keys.resume()
        await send.value
        await probe.value
        XCTAssertTrue(chats.requests.isEmpty)
        XCTAssertTrue(chats.probes.isEmpty)
    }

    func testAddressChangeWhileProbingDiscardsTheOldKey() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        let probe = await paused { _ = try await store.testConnection(providerID: provider.id, target: target, key: nil) }
        _ = try await store.saveConnection(
            id: provider.id, name: provider.name, baseUrl: "https://changed.invalid",
            apiFormat: .openAi, firstModel: nil, key: "fresh-fixture"
        )
        keys.resume()
        await probe.value
        XCTAssertTrue(chats.probes.isEmpty)
    }

    func testSwitchDuringRead() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        let send = await paused { _ = try await store.send(chat: chat, request: .question("draft")) }
        _ = try await store.switchModel(chatID: chat.id, model: anthropic)
        keys.resume()
        await send.value
        XCTAssertTrue(chats.requests.isEmpty)
        let current = try await chats.getChat(id: chat.id)
        XCTAssertTrue(current.turns.isEmpty)
        XCTAssertEqual(current.summary.model, anthropic)
    }

    func testExpiredRead() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        let cancelled = await paused { _ = try await store.send(chat: chat, request: .question("draft")) }
        XCTAssertTrue(store.cancelPreparation(chatID: chat.id))
        keys.locked = true
        keys.resume()
        await cancelled.value
        keys.locked = false
        let expired = await paused { _ = try await store.send(chat: chat, request: .retryLast) }
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        let probe = await paused { _ = try await store.testConnection(providerID: provider.id, target: target, key: nil) }
        store.expirePreparations()
        store.resumePreparations()
        keys.resume()
        await expired.value
        await probe.value
        XCTAssertTrue(chats.requests.isEmpty)
        XCTAssertTrue(chats.probes.isEmpty)
    }

    func testDefaultChangeDoesNotRedirectPendingTurn() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        let task = Task { try await store.send(chat: chat, request: .question("draft")) }
        await keys.waitForRead()
        try store.setDefaultModel(anthropic)
        try store.saveModel(providerID: provider.id, modelID: nil, name: "other", contextWindow: nil, maxOutput: nil)
        keys.resume()
        let stream = try await task.value
        _ = try await store.switchModel(chatID: chat.id, model: anthropic)
        for try await _ in stream.events() {}
        let current = try await chats.getChat(id: chat.id)
        XCTAssertEqual(current.turns.last?.model, chat.model)
        XCTAssertEqual(current.summary.model, anthropic)
        XCTAssertEqual(chats.requests.map(\.modelRef), [chat.model])
    }

    func testUnavailableVsMissing() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        keys.locked = true
        let reopened = try await load(chats)
        let current = try await chats.getChat(id: chat.id)
        XCTAssertEqual(current.summary.model, chat.model)
        XCTAssertEqual(keys.reads, 0)
        await expect(50302) { _ = try await reopened.send(chat: chat, request: .question("draft")) }
        keys.locked = false
        keys.items.removeAll()
        await expect(40101) { _ = try await reopened.send(chat: chat, request: .question("draft")) }
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        let result = try await reopened.testConnection(providerID: provider.id, target: target, key: nil)
        XCTAssertEqual(result.status.code, 40101)
        XCTAssertTrue(chats.requests.isEmpty)
        XCTAssertTrue(chats.probes.isEmpty)
    }

    func testWriteRollback() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let initial = keys.items
        let moved = root.appending(path: "moved")
        try FileManager.default.moveItem(at: file, to: moved)
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        await expect(50001) {
            _ = try await store.saveConnection(
                id: provider.id, name: "New", baseUrl: url, apiFormat: .openAi, firstModel: nil, key: "replacement"
            )
        }
        XCTAssertEqual(keys.items, initial)
        try FileManager.default.removeItem(at: file)
        try FileManager.default.moveItem(at: moved, to: file)
        let reopened = try await load(chats)
        XCTAssertEqual(reopened.providers.last?.name, "Demo")
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        _ = try await reopened.testConnection(providerID: provider.id, target: target, key: nil)
        XCTAssertEqual(chats.probes, [target])
        XCTAssertTrue(chats.usedOriginalFixture)
        let bytes = try Data(contentsOf: file)
        XCTAssertNil(bytes.range(of: Data("new-fixture".utf8)))
    }

    func testUnlinkBeforeDelete() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        keys.locked = true
        await expect(50302) { try await store.clearKey(id: provider.id) }
        XCTAssertEqual(store.cleanupFailure?.code, 50302)
        keys.locked = false
        let reopened = try await load(chats)
        XCTAssertFalse(try XCTUnwrap(reopened.providers.last).hasApiKey)
        XCTAssertEqual(keys.items.count, 1)
        let target = ChatTarget(baseUrl: url, apiFormat: .openAi, modelName: "test")
        let result = try await reopened.testConnection(providerID: provider.id, target: target, key: nil)
        XCTAssertEqual(result.status.code, 40101)
        XCTAssertEqual(keys.reads, 0)
    }

    func testImportOnce() async throws {
        let chats = try await open()
        let before = try await chats.core.history().listHistory(page: PageRequest(cursor: nil, limit: 20))
        let source = try fixture()
        try source.write(to: handoff)
        // Budget validation runs after decoding the export and before committing the configuration.
        chats.blockWriteDuringResolution.withLock { $0 = file }
        await expect(50001) { _ = try await load(chats) }
        XCTAssertEqual(try Data(contentsOf: handoff), source)
        XCTAssertNil(chats.blockWriteDuringResolution.withLock { $0 })
        try FileManager.default.removeItem(at: file)
        let imported = try await load(chats)
        XCTAssertFalse(FileManager.default.fileExists(atPath: handoff.path))
        XCTAssertEqual(imported.defaultModel, ModelRef(providerId: "old-custom", modelId: "old-model"))
        XCTAssertEqual(imported.model(openAI)?.contextWindow, 6240)
        XCTAssertEqual(imported.providers.first?.models.last?.id, "extra")
        XCTAssertEqual(imported.providers.suffix(2).map(\.id), ["old-custom", "needs-url"])
        try imported.setDefaultModel(anthropic)
        try source.write(to: handoff)
        let reopened = try await load(chats)
        XCTAssertEqual(reopened.defaultModel, anthropic)
        XCTAssertFalse(FileManager.default.fileExists(atPath: handoff.path))
        let after = try await chats.core.history().listHistory(page: PageRequest(cursor: nil, limit: 20))
        XCTAssertEqual(before.items, after.items)
    }

    func testImportSecrets() async throws {
        let chats = try await open()
        try fixture().write(to: handoff)
        keys.items["mk.provider.old-custom"] = "old-fixture"
        let store = try await load(chats)
        XCTAssertFalse(store.providers.contains(where: \.hasApiKey))
        let missing = try XCTUnwrap(store.providers.last)
        XCTAssertNil(missing.baseUrl)
        let chat = try await create(store, chats, missing)
        await expect(40000) { _ = try await store.send(chat: chat, request: .question("draft")) }
        await expect(40000) {
            _ = try await store.testConnection(
                providerID: missing.id, target: ChatTarget(baseUrl: "", apiFormat: .openAi, modelName: "test"), key: "typed"
            )
        }
        let provider = try XCTUnwrap(store.providers.first(where: { $0.id == "old-custom" }))
        let original = try await create(store, chats, provider)
        await expect(40101) { _ = try await store.send(chat: original, request: .question("draft")) }
        XCTAssertEqual(keys.reads, 0)
        XCTAssertEqual(keys.items.count, 1)
        XCTAssertTrue(chats.probes.isEmpty)
        XCTAssertTrue(chats.requests.isEmpty)
    }

    func testCorruptRecordsArePreserved() async throws {
        let chats = try await open()
        let invalid = Data(#"{"version":2,"providers":[],"default_model":null}"#.utf8)
        try invalid.write(to: handoff)
        await expect(50003) { _ = try await load(chats) }
        XCTAssertEqual(try Data(contentsOf: handoff), invalid)
        try FileManager.default.removeItem(at: handoff)
        _ = try await load(chats)
        try invalid.write(to: file)
        await expect(50003) { _ = try await load(chats) }
        XCTAssertEqual(try Data(contentsOf: file), invalid)
    }

    func testRetryAfterRemoval() async throws {
        let chats = try await open()
        let store = try await load(chats)
        let provider = try await custom(store)
        let chat = try await create(store, chats, provider)
        let stream = try await store.send(chat: chat, request: .question("draft"))
        var stopping = false
        for try await event in stream.events() {
            if case .delta = event, !stopping {
                stopping = true
                try await chats.stop(id: chat.id)
            }
        }
        let original = try await chats.getChat(id: chat.id)
        XCTAssertEqual(original.turns.last?.status.status.code, 49900)
        try await store.deleteProvider(id: provider.id)
        await expect(40402) { _ = try await store.send(chat: chat, request: .retryLast) }
        let retained = try await chats.getChat(id: chat.id)
        XCTAssertEqual(retained.turns, original.turns)
        XCTAssertEqual(chats.requests.count, 1)
        let updated = try await store.switchModel(chatID: chat.id, model: anthropic)
        let retry = try await store.send(chat: updated, request: .retryLast)
        for try await _ in retry.events() {}
        XCTAssertEqual(chats.requests.map(\.modelRef), [chat.model, anthropic])
    }

    func testDestinationAndKeyValidation() async throws {
        let chats = try await open()
        let store = try await load(chats)
        for address in ["http://public.example", "https://user@host", "https://host?x", "https://host#x",
                        "https://host/a b", "https://host\\part", "https://"] {
            XCTAssertFalse(ProviderStore.validBaseURL(address))
        }
        #if DEBUG
        XCTAssertTrue(ProviderStore.validBaseURL("http://192.168.10.2:8080/v1"))
        XCTAssertTrue(ProviderStore.validBaseURL("http://[fd12::1]"))
        #endif
        await expect(40000) {
            _ = try await store.saveConnection(
                id: nil, name: "demo", baseUrl: url, apiFormat: .openAi, firstModel: nil, key: "one\ntwo"
            )
        }
        XCTAssertTrue(keys.items.isEmpty)
    }

    private func fixture() throws -> Data {
        let source = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "provider-export-v1", withExtension: "json"))
        return try Data(contentsOf: source)
    }

    private func expect(_ code: UInt32, _ action: () async throws -> Void) async {
        do {
            try await action()
            XCTFail("Expected failure \(code)")
        } catch CoreError.Failure(let status) {
            XCTAssertEqual(status.code, code)
        } catch {
            XCTFail("Expected a classified error")
        }
    }

    private func paused(_ action: @escaping @MainActor () async throws -> Void) async -> Task<Void, Never> {
        let task = Task {
            do {
                try await action()
                XCTFail("The pending operation must be discarded")
            } catch is CancellationError {
                return
            } catch {
                XCTFail("Unexpected pending operation failure")
            }
        }
        await keys.waitForRead()
        return task
    }
}

@MainActor
final class TestCredentials: ProviderCredentials {
    var items: [String: String] = [:]
    var locked = false
    private(set) var reads = 0
    private var started: CheckedContinuation<Void, Never>?
    private var pending: [CheckedContinuation<Void, Never>] = []

    func waitForRead() async {
        await withCheckedContinuation { started = $0 }
    }

    func resume() {
        for read in pending { read.resume() }
        pending.removeAll()
    }

    func get(key: String) async throws -> String? {
        reads += 1
        let result = items[key]
        if let started {
            self.started = nil
            started.resume()
            await withCheckedContinuation { pending.append($0) }
        }
        if locked { throw CoreError.Failure(status: Status(code: 50302, retryable: true)) }
        return result
    }

    func set(key: String, value: String) throws {
        if locked { throw CoreError.Failure(status: Status(code: 50302, retryable: true)) }
        items[key] = value
    }

    func delete(key: String) throws {
        if locked { throw CoreError.Failure(status: Status(code: 50302, retryable: true)) }
        items[key] = nil
    }
}

private final class CountingChats: ChatServiceProtocol {
    let core: Core
    let blockWriteDuringResolution = Mutex<URL?>(nil)
    private let calls = Mutex<[ChatConfig]>([])
    private let tests = Mutex<[ChatTarget]>([])
    private let original = Mutex(false)
    var requests: [ChatConfig] { calls.withLock { $0 } }
    var probes: [ChatTarget] { tests.withLock { $0 } }
    var usedOriginalFixture: Bool { original.withLock { $0 } }

    init(_ core: Core) { self.core = core }

    func ask(id: String, question: String, config: ChatConfig, apiKey: String) async throws -> AnswerStream {
        calls.withLock { $0.append(config) }
        return try await core.chats().ask(id: id, question: question, config: config, apiKey: apiKey)
    }

    func retryLast(id: String, config: ChatConfig, apiKey: String) async throws -> AnswerStream {
        calls.withLock { $0.append(config) }
        return try await core.chats().retryLast(id: id, config: config, apiKey: apiKey)
    }

    func testConnection(target: ChatTarget, apiKey: String) async throws -> ConnectionTestResult {
        tests.withLock { $0.append(target) }
        original.withLock { $0 = apiKey == "new-fixture" }
        return try await core.chats().testConnection(target: target, apiKey: apiKey)
    }

    func fitsRag(contextWindow: Int32, maxOutput: Int32) throws -> Bool {
        try blockWriteDuringResolution.withLock { destination in
            if let file = destination {
                try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
                destination = nil
            }
        }
        return try core.chats().fitsRag(contextWindow: contextWindow, maxOutput: maxOutput)
    }

    func createChat(libraryId: String, model: ModelRef) async throws -> ChatSummary {
        try await core.chats().createChat(libraryId: libraryId, model: model)
    }

    func switchModel(id: String, model: ModelRef) async throws -> ChatSummary {
        try await core.chats().switchModel(id: id, model: model)
    }

    func privacyNoticeAcknowledged() async throws -> Bool { try await core.chats().privacyNoticeAcknowledged() }
    func acknowledgePrivacyNotice() async throws { try await core.chats().acknowledgePrivacyNotice() }
    func getChat(id: String) async throws -> ChatDetail { try await core.chats().getChat(id: id) }
    func watchActiveTurn(id: String) async throws -> AnswerStream? { try await core.chats().watchActiveTurn(id: id) }
    func stop(id: String) async throws { try await core.chats().stop(id: id) }
    func renameChat(id: String, title: String) async throws -> ChatSummary {
        try await core.chats().renameChat(id: id, title: title)
    }
}
