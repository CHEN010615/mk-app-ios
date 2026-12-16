import Darwin
import Foundation
import MKCore
import Observation

public enum ProviderKind: Equatable {
    case builtin(String)
    case custom
}

public struct Provider: Equatable {
    public let id: String
    public let kind: ProviderKind
    public let name: String
    public let baseUrl: String?
    public let apiFormat: ApiFormat
    public let models: [ChatModel]
    public let hasApiKey: Bool
}

public struct ChatModel: Equatable {
    public let id: String
    public let name: String
    public let contextWindow: Int32
    public let maxOutput: Int32
    public let isBuiltin: Bool
    public let fitsRag: Bool
}

public enum ConversationRequest: Equatable {
    case question(String)
    case retryLast
}

@MainActor
@Observable
public final class ProviderStore {
    private let chats: any ChatServiceProtocol
    private let credentials: any ProviderCredentials
    private let catalog: [ProviderRecord]
    private let file: URL
    private var saved: ProviderConfiguration
    public private(set) var providers: [Provider]
    public private(set) var cleanupFailure: Status?

    private struct Preparation {
        let chatID: String?
        let providerID: String?
        let modelID: String?
    }

    @ObservationIgnored private var pending: [UUID: Preparation] = [:]
    @ObservationIgnored private var expired = false

    public init(chats: any ChatServiceProtocol, credentials: any ProviderCredentials, scope: ProviderScope, root: URL) async throws {
        self.chats = chats
        self.credentials = credentials
        do {
            let catalog = try scope.catalog()
            self.catalog = catalog
            let directory = try CoreDirectories.preparePrivateDirectory(scope.directory(in: root))
            let file = directory.appending(path: "providers.json")
            self.file = file
            let previous = try ProviderConfiguration.read(file)
            var state: ProviderConfiguration
            if let previous {
                state = try ProviderConfiguration.decode(ProviderConfiguration.self, from: previous)
                guard state.version == 1 else { throw providerError(50003) }
            } else {
                state = try ProviderConfiguration.initial(scope: scope, catalog: catalog)
            }
            if !scope.seeded, state.links.values.contains(where: { $0.source == .sample }) {
                throw providerError(50003)
            }
            let previousIDs = state.identities
            var detached = try state.bindCatalog(catalog)
            var changed = previousIDs != state.identities
            // Debug and Release share storage. Keep the model references but require a new destination and key.
            for index in state.custom.indices {
                let record = state.custom[index]
                guard let address = record.baseUrl, !Self.validBaseURL(address) else { continue }
                guard Self.validBaseURL(address, allowLocalHTTP: true) else { throw providerError(50003) }
                if let link = state.links.removeValue(forKey: record.id) {
                    guard link.matches(address, record.apiFormat.api) else { throw providerError(50003) }
                    detached.append(link)
                }
                state.custom[index].baseUrl = nil
                changed = true
            }
            let providers = try Self.resolve(state, catalog: catalog, chats: chats)
            if let selection = state.selection,
               !providers.contains(where: { $0.id == selection.providerId && $0.models.contains { $0.id == selection.modelId } }) {
                guard previousIDs.values.contains(where: { $0.id == selection.providerId }) else {
                    throw providerError(50003)
                }
                state.selection = nil
                changed = true
            }
            if previous == nil || changed { try state.write(to: file) }
            try state.cleanUpExport(in: scope)
            saved = state
            self.providers = providers
            for link in detached {
                do {
                    try await erase(link)
                } catch CoreError.Failure(let status) {
                    // The association is already gone. Offline history must stay accessible.
                    cleanupFailure = status
                }
            }
        } catch let error as CoreError {
            throw error
        } catch {
            throw providerError(50001)
        }
    }

    public var defaultModel: ModelRef? { saved.selection?.model }

    public var configured: [Provider] { providers.filter { $0.hasApiKey && !$0.models.isEmpty } }

    public func model(_ reference: ModelRef) -> ChatModel? {
        providers.first { $0.id == reference.providerId }?.models.first { $0.id == reference.modelId }
    }

    public static func validBaseURL(_ value: String) -> Bool {
        #if DEBUG
        validBaseURL(value, allowLocalHTTP: true)
        #else
        validBaseURL(value, allowLocalHTTP: false)
        #endif
    }

    private static func validBaseURL(_ value: String, allowLocalHTTP: Bool) -> Bool {
        guard !value.contains("\\"),
              value.rangeOfCharacter(from: .whitespacesAndNewlines.union(.controlCharacters)) == nil,
              let url = URLComponents(string: value, encodingInvalidCharacters: false),
              let host = url.host, !host.isEmpty, url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.url != nil else { return false }
        if url.scheme?.lowercased() == "https" { return true }
        guard allowLocalHTTP, url.scheme?.lowercased() == "http" else { return false }
        if host.lowercased() == "localhost" || host == "127.0.0.1" { return true }
        var ipv4 = in_addr()
        if inet_pton(AF_INET, host, &ipv4) == 1 {
            let address = UInt32(bigEndian: ipv4.s_addr)
            return address >> 24 == 10 || address >> 20 == 0xac1 || address >> 16 == 0xc0a8
        }
        var ipv6 = in6_addr()
        let address = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        return inet_pton(AF_INET6, address, &ipv6) == 1 && withUnsafeBytes(of: ipv6) { $0[0] & 0xfe == 0xfc }
    }

    private static func resolve(
        _ state: ProviderConfiguration, catalog: [ProviderRecord], chats: any ChatServiceProtocol
    ) throws -> [Provider] {
        var ids = Set<String>()
        return try (catalog + state.custom).enumerated().map { index, record in
            let builtin = index < catalog.count
            let id: String
            if builtin {
                guard let address = record.baseUrl, validBaseURL(address) else { throw providerError(50003) }
                guard let identity = state.identities[record.id] else { preconditionFailure("Unbound catalog entry") }
                id = identity.id
            } else {
                id = record.id
            }
            guard !id.isEmpty, ids.insert(id).inserted,
                  !record.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw providerError(50003) }
            let link = state.links[id]
            if let link, !link.matches(record.baseUrl, record.apiFormat.api) { throw providerError(50003) }
            let extra = state.added[id, default: []]
            var modelIDs = Set<String>()
            let models = try (record.models + extra).enumerated().map { offset, model in
                let preset = builtin && offset < record.models.count
                let context = state.contexts[id]?[model.id] ?? model.contextWindow
                guard !model.id.isEmpty, modelIDs.insert(model.id).inserted,
                      !model.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      context > 0, model.maxOutput > 0 else { throw providerError(50003) }
                return ChatModel(
                    id: model.id, name: model.name, contextWindow: context, maxOutput: model.maxOutput,
                    isBuiltin: preset, fitsRag: try chats.fitsRag(contextWindow: context, maxOutput: model.maxOutput)
                )
            }
            return Provider(
                id: id, kind: builtin ? .builtin(record.id) : .custom, name: record.name,
                baseUrl: record.baseUrl, apiFormat: record.apiFormat.api, models: models, hasApiKey: link != nil
            )
        }
    }

    private func requireProvider(_ id: String) throws -> Provider {
        guard let provider = providers.first(where: { $0.id == id }) else { throw providerError(40402) }
        return provider
    }

    private func commit(_ next: ProviderConfiguration, changing id: String?) throws {
        let rows = try Self.resolve(next, catalog: catalog, chats: chats)
        try next.write(to: file)
        if let id {
            let original = providers.first { $0.id == id }
            let updated = rows.first { $0.id == id }
            pending = pending.filter { _, request in
                guard request.providerID == id else { return true }
                guard let original, let updated, saved.links[id] == next.links[id] else { return false }
                guard let modelID = request.modelID else { return original.models == updated.models }
                return original.models.first { $0.id == modelID } == updated.models.first { $0.id == modelID }
            }
        }
        saved = next
        providers = rows
    }

    public func setDefaultModel(_ reference: ModelRef) throws {
        guard model(reference) != nil else { throw providerError(40402) }
        var next = saved
        next.selection = StoredReference(reference)
        try commit(next, changing: nil)
    }

    @discardableResult
    public func saveModel(
        providerID: String, modelID: String?, name: String, contextWindow: Int32?, maxOutput: Int32?
    ) throws -> ChatModel {
        let provider = try requireProvider(providerID)
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let window = contextWindow ?? 8192
        let output = maxOutput ?? 2048
        guard !name.isEmpty, window > 0, output > 0 else { throw providerError(40000) }
        var next = saved
        let id = modelID ?? UUID().uuidString
        let record = ModelRecord(id: id, name: name, contextWindow: window, maxOutput: output)
        if let modelID {
            guard let original = provider.models.first(where: { $0.id == modelID }) else { throw providerError(40402) }
            if original.isBuiltin {
                guard name == original.name, maxOutput == original.maxOutput else { throw providerError(40300) }
                next.contexts[providerID, default: [:]][id] = contextWindow
            } else {
                next.updateManualModels(for: providerID) { models in
                    guard let index = models.firstIndex(where: { $0.id == id }) else { preconditionFailure("Missing manual model") }
                    models[index] = record
                }
            }
        } else {
            next.updateManualModels(for: providerID) { $0.append(record) }
        }
        try commit(next, changing: providerID)
        guard let result = model(ModelRef(providerId: providerID, modelId: id)) else {
            preconditionFailure("A saved model must appear in the catalog")
        }
        return result
    }

    public func removeModel(providerID: String, modelID: String) throws {
        let reference = ModelRef(providerId: providerID, modelId: modelID)
        guard let current = model(reference) else { throw providerError(40402) }
        guard !current.isBuiltin else { throw providerError(40300) }
        var next = saved
        next.updateManualModels(for: providerID) { $0.removeAll { $0.id == modelID } }
        if defaultModel == reference { next.selection = nil }
        try commit(next, changing: providerID)
    }

    public func saveConnection(
        id: String?, name: String, baseUrl: String, apiFormat: ApiFormat, firstModel: String?, key: String?
    ) async throws -> Provider {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, Self.validBaseURL(baseUrl) else { throw providerError(40000) }
        let original = try id.map(requireProvider)
        let changed = original.map { $0.baseUrl != baseUrl || $0.apiFormat != apiFormat } == true
        if let original, original.kind != .custom, changed || original.name != name { throw providerError(40300) }
        let providerID = changed ? UUID().uuidString : (id ?? UUID().uuidString)
        let format = StoredFormat(apiFormat)
        var models: [ModelRecord] = []
        if let firstModel {
            let modelName = firstModel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard id == nil, !modelName.isEmpty else { throw providerError(40000) }
            models.append(ModelRecord(id: UUID().uuidString, name: modelName, contextWindow: 8192, maxOutput: 2048))
        }

        let old = id.flatMap { saved.links[$0] }
        var replacement: CredentialLink?
        if let key {
            let account = UUID()
            let value = try Self.validKey(key)
            try await credentials.set(key: account.uuidString, value: value)
            replacement = CredentialLink(baseUrl: baseUrl, apiFormat: format, source: .keychain(account))
        }

        do {
            var next = saved
            if let id {
                guard try requireProvider(id) == original, saved.links[id] == old else { throw providerError(40000) }
                if let index = next.custom.firstIndex(where: { $0.id == id }) {
                    next.custom[index].id = providerID
                    next.custom[index].name = name
                    next.custom[index].baseUrl = baseUrl
                    next.custom[index].apiFormat = format
                }
                if changed { next.unlink(id) }
            } else {
                next.custom.append(ProviderRecord(id: providerID, name: name, baseUrl: baseUrl, apiFormat: format, models: models))
            }
            if let replacement { next.links[providerID] = replacement }
            try commit(next, changing: id)
        } catch {
            try await erase(replacement)
            throw error
        }
        let result = try requireProvider(providerID)
        if changed || replacement != nil { try await eraseDetached(old) }
        return result
    }

    public func clearKey(id: String) async throws {
        _ = try requireProvider(id)
        var next = saved
        let old = next.links.removeValue(forKey: id)
        try commit(next, changing: id)
        try await eraseDetached(old)
    }

    public func deleteProvider(id: String) async throws {
        guard try requireProvider(id).kind == .custom else { throw providerError(40300) }
        var next = saved
        next.custom.removeAll { $0.id == id }
        let old = next.links[id]
        next.unlink(id)
        try commit(next, changing: id)
        try await eraseDetached(old)
    }

    public func dismissCleanupFailure() {
        cleanupFailure = nil
    }

    private func eraseDetached(_ link: CredentialLink?) async throws {
        do {
            try await erase(link)
        } catch CoreError.Failure(let status) {
            cleanupFailure = status
            throw CoreError.Failure(status: status)
        }
    }

    private func erase(_ link: CredentialLink?) async throws {
        if case let .keychain(account) = link?.source {
            try await credentials.delete(key: account.uuidString)
        }
    }

    private static func validKey(_ key: String) throws -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw providerError(40101) }
        guard key.rangeOfCharacter(from: .controlCharacters) == nil else { throw providerError(40000) }
        return trimmed
    }

    private func storedKey(for id: String, target: ChatTarget, token: UUID) async throws -> String {
        guard let link = saved.links[id], link.matches(target.baseUrl, target.apiFormat) else {
            throw providerError(40101)
        }
        switch link.source {
        case .sample:
            return "fake-scenario"
        case let .keychain(account):
            let result: String?
            do {
                result = try await credentials.get(key: account.uuidString)
            } catch {
                try check(token)
                throw error
            }
            try check(token)
            guard let key = result else { throw providerError(40101) }
            return try Self.validKey(key)
        }
    }

    public func createChat(libraryID: String, model selected: ModelRef?) async throws -> ChatSummary {
        guard let reference = selected ?? defaultModel, model(reference) != nil else { throw providerError(40402) }
        return try await chats.createChat(libraryId: libraryID, model: reference)
    }

    public func switchModel(chatID: String, model reference: ModelRef) async throws -> ChatSummary {
        guard model(reference) != nil else { throw providerError(40402) }
        cancelPreparation(chatID: chatID)
        return try await chats.switchModel(id: chatID, model: reference)
    }

    @discardableResult
    public func cancelPreparation(chatID: String) -> Bool {
        let count = pending.count
        pending = pending.filter { $0.value.chatID != chatID }
        return count != pending.count
    }

    public func expirePreparations() {
        expired = true
        pending.removeAll()
    }

    public func resumePreparations() {
        expired = false
    }

    private func begin(_ preparation: Preparation) throws -> UUID {
        try Task.checkCancellation()
        guard !expired else { throw CancellationError() }
        let token = UUID()
        pending[token] = preparation
        return token
    }

    private func check(_ token: UUID) throws {
        try Task.checkCancellation()
        guard pending[token] != nil else { throw CancellationError() }
    }

    public func send(
        chat: ChatSummary, request: ConversationRequest, acknowledgingPrivacy: Bool = false
    ) async throws -> AnswerStream {
        let reference = chat.model
        let token = try begin(Preparation(
            chatID: chat.id, providerID: reference.providerId, modelID: reference.modelId
        ))
        defer { pending[token] = nil }
        let acknowledged: Bool
        if acknowledgingPrivacy {
            try await chats.acknowledgePrivacyNotice()
            acknowledged = true
        } else {
            acknowledged = try await chats.privacyNoticeAcknowledged()
        }
        try check(token)
        guard acknowledged else { throw providerError(40302) }
        let provider = try requireProvider(reference.providerId)
        guard let model = model(reference) else { throw providerError(40402) }
        guard let baseUrl = provider.baseUrl else { throw providerError(40000) }
        let target = ChatTarget(baseUrl: baseUrl, apiFormat: provider.apiFormat, modelName: model.name)
        let config = ChatConfig(
            modelRef: reference, target: target, contextWindow: model.contextWindow, maxOutput: model.maxOutput
        )
        let key = try await storedKey(for: provider.id, target: target, token: token)
        try check(token)
        pending[token] = nil
        switch request {
        case let .question(question):
            return try await chats.ask(id: chat.id, question: question, config: config, apiKey: key)
        case .retryLast:
            return try await chats.retryLast(id: chat.id, config: config, apiKey: key)
        }
    }

    public func testConnection(providerID: String?, target: ChatTarget, key: String?) async throws -> ConnectionTestResult {
        let name = target.modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard Self.validBaseURL(target.baseUrl), !name.isEmpty else { throw providerError(40000) }
        let token = try begin(Preparation(chatID: nil, providerID: providerID, modelID: nil))
        defer { pending[token] = nil }
        let value: String
        do {
            if let providerID { _ = try requireProvider(providerID) }
            if let key {
                value = try Self.validKey(key)
            } else if let providerID {
                value = try await storedKey(for: providerID, target: target, token: token)
            } else {
                throw providerError(40101)
            }
        } catch CoreError.Failure(let status) where status.code == 40101 {
            try check(token)
            return ConnectionTestResult(status: status, latencyMs: nil)
        }
        try check(token)
        pending[token] = nil
        return try await chats.testConnection(
            target: ChatTarget(baseUrl: target.baseUrl, apiFormat: target.apiFormat, modelName: name), apiKey: value
        )
    }
}
