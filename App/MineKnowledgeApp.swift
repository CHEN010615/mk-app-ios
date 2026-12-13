import MKCore
import MKCoreAdapters
import MKPages
import SwiftUI
import UIKit

@main
struct MineKnowledgeApp: App {
    @Environment(\.scenePhase) private var scenePhase
    @State private var runtime = CoreRuntime()

    var body: some Scene {
        WindowGroup {
            LaunchPage(
                state: runtime.page,
                fileSource: { PickerFileSource(url: $0) },
                folderSource: { PickerFolderSource(url: $0) }
            )
                #if DEBUG && targetEnvironment(simulator)
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let fixture = runtime.embeddingCancellation { fixture.diagnostics }
                }
                .environment(\.observeEmbeddingRetryForUITest, { id in
                    runtime.embeddingCancellation?.retryID = id
                })
                #endif
                .environment(\.beginConversationAnswer, { jobs in
                    let grant = BackgroundGrant(jobs: jobs)
                    return { grant.end() }
                })
                .onChange(of: scenePhase, initial: true) { _, phase in
                    runtime.sceneChanged(to: phase)
                }
                .task { await runtime.start() }
        }
    }
}

@MainActor
@Observable
private final class CoreRuntime {
    private(set) var page = LaunchPage.State.opening
    private var started = false
    private var core: Core?
    private var inBackground = false
    private var transition: Task<Void, Never>?
    #if DEBUG && targetEnvironment(simulator)
    var embeddingCancellation: UITestEmbeddingCancellation?
    #endif

    func start() async {
        guard !started else { return }
        started = true

        var fakeOptions = FakeOptions(scenario: "default", speed: 1, persist: true)
        var secrets = KeychainSecretStore()
        var testRun: URL?
        #if DEBUG
        if let scenario = ProcessInfo.processInfo.environment["MK_UI_TEST_SCENARIO"] {
            // Exercise the published Fake scenarios without changing the installed user's library.
            testRun = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            secrets = KeychainSecretStore(service: "com.mineknowledge.ios.fake.ui-tests")
            var speed: Float = ProcessInfo.processInfo.arguments.contains("-MKSlowAnswerUITest") ? 0.2 : 4
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["MK_UI_TEST_EMBED_CANCELLATION"] != nil { speed = 1 }
            #endif
            fakeOptions = FakeOptions(scenario: scenario, speed: speed, persist: false)
        }
        #endif
        do {
            let data = try testRun?.appending(path: "data") ?? CoreDirectories.prepareData(in: .applicationSupportDirectory)
            let cache = testRun?.appending(path: "cache") ?? CoreDirectories.cache
            let config = CoreConfig(
                dataDir: data.path,
                cacheDir: cache.path,
                device: DeviceProfile(maxThreads: 4, memoryBudgetMb: 512, embedBatchSize: 16),
                fake: fakeOptions
            )
            #if DEBUG
            if ProcessInfo.processInfo.environment["MK_UI_TEST_SCENARIO"] != nil {
                for key in try secrets.listKeys() { try secrets.delete(key: key) }
                #if targetEnvironment(simulator)
                if let runID = ProcessInfo.processInfo.environment["MK_UI_TEST_IMPORT_RUN_ID"] {
                    let directory = UITestFixtures.directory(for: runID)
                    if ProcessInfo.processInfo.arguments.contains("-MKRemoveImportFixtures") {
                        try FileManager.default.removeItem(at: directory)
                    } else {
                        try UITestFixtures.prepare(in: directory)
                    }
                }
                #endif
            }
            #endif
            let opened = try await openCore(
                config: config,
                secretStore: secrets,
                backgroundScheduler: ForegroundOnlyScheduler(),
                sourceResolver: BookmarkSourceResolver()
            )
            #if DEBUG
            if let testRun, ProcessInfo.processInfo.arguments.contains("-MKFirstChatUITest") {
                try await UITestFixtures.prepareFirstChat(core: opened, directory: testRun)
            }
            #endif
            #if DEBUG && targetEnvironment(simulator)
            if let testRun, let value = ProcessInfo.processInfo.environment["MK_UI_TEST_EMBED_CANCELLATION"] {
                guard let timing = UITestEmbeddingCancellation.Timing(rawValue: value) else {
                    preconditionFailure("Invalid A9 cancellation timing")
                }
                embeddingCancellation = try await UITestEmbeddingCancellation.prepare(
                    core: opened, timing: timing, directory: testRun
                )
            }
            #endif
            core = opened
            let jobs = opened.jobs()
            let changes = opened.watchChanges().events()
            await enqueueTransition(jobs: jobs, background: inBackground).value
            if case .opening = page { page = .ready(opened) }

            try await updateIdleTimer(jobs)
            for try await change in changes {
                if case .jobs = change {
                    try await updateIdleTimer(jobs)
                }
            }
        } catch {
            displayFailure(error)
        }
    }

    func sceneChanged(to phase: ScenePhase) {
        guard phase != .inactive else { return }
        let background = phase == .background
        guard background != inBackground else { return }
        inBackground = background
        if background { UIApplication.shared.isIdleTimerDisabled = false }
        if let core { enqueueTransition(jobs: core.jobs(), background: background) }
    }

    @discardableResult
    private func enqueueTransition(jobs: JobService, background: Bool) -> Task<Void, Never> {
        let grant = background ? BackgroundGrant(jobs: jobs) : nil
        let preceding = transition
        // UniFFI calls outlive Swift cancellation, so transitions run in arrival order.
        let next = Task {
            await preceding?.value
            defer { grant?.end() }
            do {
                if background {
                    try await jobs.enterBackground()
                } else {
                    try await jobs.enterForeground()
                }
            } catch {
                displayFailure(error)
            }
        }
        transition = next
        return next
    }

    private func updateIdleTimer(_ jobs: JobService) async throws {
        let current = try await jobs.listJobs()
        #if DEBUG && targetEnvironment(simulator)
        embeddingCancellation?.jobs = current
        #endif
        UIApplication.shared.isIdleTimerDisabled = !inBackground && current.contains { job in
            guard job.state.status.code == 10200 else { return false }
            switch job.kind {
            case .embed, .downloadModel, .switchModel: return true
            default: return false
            }
        }
    }

    private func displayFailure(_ error: Error) {
        UIApplication.shared.isIdleTimerDisabled = false
        if case CoreError.Failure(let status) = error {
            page = .failed(code: status.code)
        } else if case AdapterError.Failure(let code) = error {
            page = .failed(code: code)
        } else {
            page = .failed(code: 50000)
        }
    }
}

@MainActor
private final class BackgroundGrant {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    init(jobs: JobService) {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            jobs.suspendStreams()
            self?.end()
        }
        if identifier == .invalid { jobs.suspendStreams() }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
