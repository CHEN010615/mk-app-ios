import Foundation
import MKCore
import MKCoreAdapters
@testable import MKPages
import SwiftUI
import Synchronization
import XCTest

@MainActor
final class FakeBoundaryPresentationTests: XCTestCase {
    func testLibraryCanRetryWhenEveryFailedMemberWasCancelled() {
        // The published Fake does not yet emit this cancellation snapshot from api-v0 §5.2.
        let cancelled = EmbeddingState(status: Status(code: 49900, retryable: false), doneChunks: nil, totalChunks: nil)
        let members = ["A", "B"].map { LibraryMember(docId: $0, name: $0, embedding: cancelled) }
        let partial = LibraryStatus(
            status: Status(code: 20600, retryable: false), doneDocs: nil, totalDocs: nil, failedDocs: 2
        )
        let summary = LibrarySummary(id: "library", name: "资料库", memberCount: 2, status: partial, createdAt: 0, updatedAt: 0)
        XCTAssertTrue(LibraryDetail(summary: summary, members: members).canRetryFailedMembers)
    }

    func testOpenFailuresUseCoreStatusMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let locked = config(in: root.appending(path: "locked"), persist: true)
        let first = try await open(locked)
        let storageLocked = try await expect(42300) { _ = try await open(locked) }
        withExtendedLifetime(first) {}

        // This data directory name is the released Fake's documented corruption trigger.
        let corrupted = config(in: root, scenario: "errors", dataName: "fake-storage-corrupted")
        let storageCorrupted = try await expect(50003) { _ = try await open(corrupted) }
        let inaccessible = DiagnosticSecretStore(isAccessible: false)
        let secretUnavailable = try await expect(50302) {
            _ = try await open(config(in: root.appending(path: "unavailable")), secrets: inaccessible)
        }

        try capture("fake-diagnostic-open", [
            ("同一资料目录重复打开", storageLocked, "操作失败"),
            ("存储损坏夹具", storageCorrupted, "数据已损坏"),
            ("安全存储读取受阻", secretUnavailable, "请先解锁设备"),
        ])
    }

    func testRejectedGroupOperationsUseCoreStatusMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let core = try await open(config(in: root))
        let groups = core.groups()
        let ungrouped = try await defaultGroup(in: core)
        let invalidName = try await expect(40000) { _ = try await groups.createGroup(name: " ") }
        let protectedGroup = try await expect(40300) { try await groups.deleteGroup(id: ungrouped.id) }
        let removed = try await groups.createGroup(name: "诊断用分组")
        try await groups.deleteGroup(id: removed.id)
        let missingGroup = try await expect(40400) { try await groups.deleteGroup(id: removed.id) }

        try capture("fake-diagnostic-group-operations", [
            ("新建无名称的分组", invalidName, "输入不正确"),
            ("删除默认分组", protectedGroup, "不能执行这个操作"),
            ("删除已移除的分组", missingGroup, "内容不存在或已删除"),
        ])
    }

    func testConflictingAndIncompleteJobsUseCoreStatusMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let core = try await open(config(in: root))
        let jobs = core.jobs()
        let group = try await defaultGroup(in: core)
        let url = root.appending(path: "pending.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: url)

        try await jobs.enterForeground()
        try await jobs.enterBackground()
        let models = core.embeddingModels()
        let catalog = try await models.listModels()
        let alternative = try XCTUnwrap(catalog.first(where: { !$0.isCurrent }))
        let switchJob = try await models.switchModel(id: alternative.id)
        let conflict = try await expect(40901) { _ = try await models.switchModel(id: alternative.id) }
        try await jobs.cancelJob(id: switchJob)

        let importJob = try await core.documents().importFiles(files: [PickerFileSource(url: url)], groupId: group.id)
        let pending = try await expect(42500) { _ = try await jobs.jobResult(id: importJob) }
        try await jobs.cancelJob(id: importJob)
        let result = try await importItems(jobs: jobs, id: importJob)
        XCTAssertEqual(result.map(\.outcome.status.code), [49901])
        let unprocessed = try XCTUnwrap(result.first?.outcome.status)

        try capture("fake-diagnostic-job-state", [
            ("重复提交向量化模型切换", conflict, "已有同类任务在进行"),
            ("读取未完成的导入结果", pending, "任务还没完成"),
            ("取消排队中的导入文件", unprocessed, "未处理"),
        ])
    }

    func testRejectedChatOperationsUseCoreStatusMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let core = try await open(config(in: root, scenario: "default", speed: 0.1))
        try await core.jobs().enterForeground()
        let libraries = try await core.libraries().listLibraries()
        let library = try XCTUnwrap(libraries.first(where: { $0.memberCount > 0 }))
        let providers = core.providers()
        let provider = try await providers.createCustomProvider(input: CustomProviderInput(
            name: "诊断专用厂商", apiFormat: .openAi, baseUrl: "https://example.com/v1"
        ))
        try await providers.setApiKey(id: provider.id, key: String(repeating: "d", count: 16))
        let model = try await providers.addModel(id: provider.id, input: ChatModelInput(
            name: "diagnostic-model", contextWindow: nil, maxOutput: nil
        ))
        try await providers.acknowledgePrivacyNotice()
        let chats = core.chats()
        let chat = try await chats.createChat(
            libraryId: library.id, model: ModelRef(providerId: provider.id, modelId: model.id)
        )
        let active = try await chats.ask(id: chat.id, question: "请介绍资料中的主题。")
        let conflict = try await expect(40902) {
            _ = try await chats.ask(id: chat.id, question: "还有哪些资料？")
        }
        try await chats.stop(id: chat.id)
        for try await _ in active.events() {}
        try await core.libraries().deleteLibrary(id: library.id)
        let readOnly = try await expect(40303) {
            _ = try await chats.ask(id: chat.id, question: "还有哪些资料？")
        }

        try capture("fake-diagnostic-chat-preconditions", [
            ("同一对话仍在生成时再次提问", conflict, "上一个回答还在生成"),
            ("删除向量库后向原对话提问", readOnly, "向量库已删除，对话只读"),
        ])
    }

    func testSearchAndFirstChatBoundariesUseCoreStatusMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let core = try await open(config(in: root, speed: 0.1))
        let jobs = core.jobs()
        try await jobs.enterForeground()
        let group = try await defaultGroup(in: core)
        let url = root.appending(path: "diagnostic.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: url)
        let importID = try await core.documents().importFiles(files: [PickerFileSource(url: url)], groupId: group.id)
        let items = try await importItems(jobs: jobs, id: importID)
        XCTAssertEqual(items.map(\.outcome.status.code), [20000])
        let document = try XCTUnwrap(items.first?.outcome.docId)

        let libraries = core.libraries()
        let members = [MemberSelection.document(id: document)]
        let created = try await libraries.createLibrary(name: "诊断资料库", selection: members)
        let libraryID = created.library.id
        _ = try await libraries.removeMembers(id: libraryID, docIds: [document])
        let emptyLibrary = try await expect(40001) {
            _ = try await core.search().search(libraryId: libraryID, query: "资料", limit: 20)
        }
        _ = try await libraries.addMembers(id: libraryID, selection: members)

        let chats = core.chats()
        let missingDefault = try await expect(40402) {
            _ = try await chats.createChat(libraryId: libraryID, model: nil)
        }
        let providers = core.providers()
        let provider = try await providers.createCustomProvider(input: CustomProviderInput(
            name: "诊断专用厂商", apiFormat: .openAi, baseUrl: "https://example.com/v1"
        ))
        let model = try await providers.addModel(id: provider.id, input: ChatModelInput(
            name: "diagnostic-model", contextWindow: nil, maxOutput: nil
        ))
        let key = String(repeating: "d", count: 16)
        try await providers.setApiKey(id: provider.id, key: key)
        let chat = try await chats.createChat(
            libraryId: libraryID, model: ModelRef(providerId: provider.id, modelId: model.id)
        )
        let question = "请介绍这份资料。"
        let consentRequired = try await expect(40302) {
            _ = try await chats.ask(id: chat.id, question: question)
        }
        try await providers.acknowledgePrivacyNotice()
        try await providers.clearApiKey(id: provider.id)
        let missingKey = try await expect(40101) {
            _ = try await chats.ask(id: chat.id, question: question)
        }
        try await providers.setApiKey(id: provider.id, key: key)

        let stream = try await chats.ask(id: chat.id, question: question)
        var stoppedAfterDelta = false
        var final: Turn?
        for try await event in stream.events() {
            switch event {
            case let .delta(text) where !stoppedAfterDelta && !text.isEmpty:
                stoppedAfterDelta = true
                try await chats.stop(id: chat.id)
            case let .finished(turn):
                final = turn
            default:
                break
            }
        }
        let stopped = try XCTUnwrap(final)
        XCTAssertTrue(stoppedAfterDelta)
        XCTAssertFalse(stopped.answer.isEmpty)
        XCTAssertEqual(stopped.status.status.code, 49900)

        try capture("fake-diagnostic-search-and-first-chat", [
            ("检索已清空的向量库", emptyLibrary, "向量库里还没有文档"),
            ("没有默认模型时创建对话", missingDefault, "请先选择模型"),
            ("没有确认联网提示时提问", consentRequired, "请先确认联网提示"),
            ("清除厂商密钥后提问", missingKey, "请先设置 API Key"),
            ("收到首段文字后停止回答", stopped.status.status, "已取消"),
        ])
    }

    func testFileAdapterFailuresUseImportOutcomeMessages() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let core = try await open(config(in: root))
        try await core.jobs().enterForeground()
        let group = try await defaultGroup(in: core)
        let id = try await core.documents().importFiles(files: [
            UnavailableImportFile(name: "denied.pdf", code: 40301),
            UnavailableImportFile(name: "unreadable.pdf", code: 40400),
            UnavailableImportFile(name: "undownloaded.pdf", code: 50303),
        ], groupId: group.id)
        let result = try await importItems(jobs: core.jobs(), id: id)
        XCTAssertEqual(result.map(\.outcome.status.code), [40301, 50001, 50303])

        try capture("fake-diagnostic-file-boundaries", [
            ("文件读取权限已失效", try outcome(for: "denied.pdf", in: result), "没有访问这个文件的权限"),
            ("文件读取时已不存在", try outcome(for: "unreadable.pdf", in: result), "读取文件失败"),
            ("云端文件未能下载", try outcome(for: "undownloaded.pdf", in: result), "文件还没下载到本机"),
        ])
    }

    func testRemovedSourceAfterPersistentReopenUsesImportOutcomeMessage() async throws {
        let root = try makeWorkspace()
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: root)) }
        let retained = config(in: root, persist: true)
        let original = root.appending(path: "recover.pdf")
        try Data("%PDF-1.4\n".utf8).write(to: original)
        let id = try await enqueuePersistentImport(retained, original: original)
        try FileManager.default.removeItem(at: original)

        let reopened = try await open(retained)
        let jobs = reopened.jobs()
        try await jobs.enterForeground()
        let result = try await importItems(jobs: jobs, id: id)
        XCTAssertEqual(result.map(\.outcome.status.code), [41000])

        try capture("fake-diagnostic-lost-source", [
            ("重开持久化导入时原文件已移除", try outcome(for: "recover.pdf", in: result), "请重新选择文件"),
        ])
    }

    private func enqueuePersistentImport(_ config: CoreConfig, original: URL) async throws -> String {
        let core = try await open(config)
        let jobs = core.jobs()
        try await jobs.enterForeground()
        try await jobs.enterBackground()
        let group = try await defaultGroup(in: core)
        let source = PickerFileSource(url: original)
        XCTAssertNotNil(source.persistentToken())
        return try await core.documents().importFiles(files: [source], groupId: group.id)
    }

    private func defaultGroup(in core: Core) async throws -> DocGroup {
        let groups = try await core.groups().listGroups()
        return try XCTUnwrap(groups.first(where: \.isDefault))
    }

    private func importItems(jobs: JobService, id: String) async throws -> [ImportItem] {
        for try await _ in jobs.watchJob(id: id).events() {}
        guard case let .import(items) = try await jobs.jobResult(id: id) else {
            XCTFail("Expected the Core to return an import result")
            throw DiagnosticFailure.unexpectedResult
        }
        return items
    }

    private func outcome(for name: String, in items: [ImportItem]) throws -> Status {
        try XCTUnwrap(items.first(where: { $0.relativePath == name })?.outcome.status)
    }

    private func expect(_ code: UInt32, perform: () async throws -> Void) async throws -> Status {
        do {
            try await perform()
        } catch CoreError.Failure(let status) {
            XCTAssertEqual(status.code, code)
            return status
        }
        XCTFail("Expected the Core to return failure \(code)")
        throw DiagnosticFailure.unexpectedResult
    }

    private func makeWorkspace() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func config(
        in root: URL, scenario: String = "empty", speed: Float = 1,
        persist: Bool = false, dataName: String = "data"
    ) -> CoreConfig {
        CoreConfig(
            dataDir: root.appending(path: dataName, directoryHint: .isDirectory).path,
            cacheDir: root.appending(path: "cache", directoryHint: .isDirectory).path,
            device: DeviceProfile(maxThreads: 2, memoryBudgetMb: 256, embedBatchSize: 8),
            fake: FakeOptions(scenario: scenario, speed: speed, persist: persist)
        )
    }

    private func open(_ config: CoreConfig, secrets: DiagnosticSecretStore = DiagnosticSecretStore()) async throws -> Core {
        try await openCore(
            config: config, secretStore: secrets, backgroundScheduler: ForegroundOnlyScheduler(),
            sourceResolver: BookmarkSourceResolver()
        )
    }

    private func capture(_ name: String, _ rows: [(operation: String, status: Status, expectedText: String)]) throws {
        for row in rows {
            XCTAssertEqual(statusMessage(for: row.status.code), row.expectedText)
        }

        let content = VStack(alignment: .leading, spacing: 0) {
            Text("Fake Core 诊断快照")
                .font(.title2.bold())
                .padding(.bottom, 6)
            Text("公开接口返回的状态码与 App 中文文案")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.bottom, 12)
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                Divider()
                HStack(alignment: .top, spacing: 14) {
                    Text(String(row.status.code)).font(.headline.monospacedDigit())
                        .frame(width: 64, alignment: .leading)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: row.operation).font(.subheadline).foregroundStyle(.secondary)
                        Text(verbatim: statusMessage(for: row.status.code)).font(.body.weight(.semibold))
                    }
                }
                .padding(.vertical, 10)
            }
        }
        .padding(24)
        .frame(width: 520, alignment: .leading)
        .foregroundStyle(.primary)
        .background(.background)
        .environment(\.colorScheme, .light)
        .environment(\.locale, Locale(identifier: "zh-Hans"))
        let renderer = ImageRenderer(content: content)
        renderer.scale = 2
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private enum DiagnosticFailure: Error {
        case unexpectedResult
    }
}

final class DiagnosticSecretStore: SecretStore {
    private let keys = Mutex<[String: String]>([:])
    private let isAccessible: Bool

    init(isAccessible: Bool = true) { self.isAccessible = isAccessible }

    func get(key: String) throws -> String? { keys.withLock { $0[key] } }
    func set(key: String, value: String) throws { keys.withLock { $0[key] = value } }
    func delete(key: String) throws { keys.withLock { $0[key] = nil } }
    func listKeys() throws -> [String] {
        guard isAccessible else { throw AdapterError.Failure(code: 50302) }
        return keys.withLock { Array($0.keys) }
    }
}

private final class UnavailableImportFile: FileSource {
    let filename: String
    let code: UInt32

    init(name: String, code: UInt32) {
        filename = name
        self.code = code
    }

    func name() -> String { filename }
    func size() -> Int64? { nil }
    func read(maxLen: Int32) throws -> Data { throw AdapterError.Failure(code: code) }
    func persistentToken() -> String? { nil }
    func finish() {}
}
