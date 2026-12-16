import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
import MKRealPages
#else
import MKCoreAdapters
import MKPages
#endif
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
                #if DEBUG && targetEnvironment(simulator) && !MK_REAL_CORE
                .safeAreaInset(edge: .top, spacing: 0) {
                    if let fixture = runtime.embeddingCancellation { fixture.diagnostics }
                }
                .environment(\.observeEmbeddingRetryForUITest, { id in
                    runtime.embeddingCancellation?.retryID = id
                })
                #endif
                .environment(\.beginOnlineRequest, {
                    guard case let .ready(core, providers) = runtime.page else {
                        preconditionFailure("Online requests require an open workspace")
                    }
                    let grant = BackgroundGrant(jobs: core.jobs(), providers: providers)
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
    private var providers: ProviderStore?
    private var inBackground = false
    private var transition: Task<Void, Never>?
    #if DEBUG && targetEnvironment(simulator) && !MK_REAL_CORE
    var embeddingCancellation: UITestEmbeddingCancellation?
    #endif

    func start() async {
        guard !started else { return }
        started = true

        #if MK_REAL_CORE
        let directories = CoreDirectories.real
        let testRun: URL? = nil
        let fakeOptions: FakeOptions? = nil
        #else
        let directories = CoreDirectories.fake
        var fakeOptions = FakeOptions(scenario: "default", speed: 1, persist: true)
        var testRun: URL?
        #if DEBUG
        if let scenario = ProcessInfo.processInfo.environment["MK_UI_TEST_SCENARIO"] {
            // Exercise the published Fake scenarios without changing the installed user's library.
            testRun = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
            var speed: Float = ProcessInfo.processInfo.arguments.contains("-MKSlowAnswerUITest") ? 0.2 : 4
            #if targetEnvironment(simulator)
            if ProcessInfo.processInfo.environment["MK_UI_TEST_EMBED_CANCELLATION"] != nil { speed = 1 }
            #endif
            fakeOptions = FakeOptions(scenario: scenario, speed: speed, persist: false)
        }
        #endif
        #endif
        do {
            let data = try testRun?.appending(path: "data") ?? directories.prepareData(in: .applicationSupportDirectory)
            let cache = testRun?.appending(path: "cache") ?? directories.cache
            let config = CoreConfig(
                dataDir: data.path,
                cacheDir: cache.path,
                device: DeviceProfile(maxThreads: 4, memoryBudgetMb: 512, embedBatchSize: 16),
                fake: fakeOptions
            )
            #if DEBUG && targetEnvironment(simulator) && !MK_REAL_CORE
            if testRun != nil {
                if let runID = ProcessInfo.processInfo.environment["MK_UI_TEST_IMPORT_RUN_ID"] {
                    let directory = UITestFixtures.directory(for: runID)
                    if ProcessInfo.processInfo.arguments.contains("-MKRemoveImportFixtures") {
                        try FileManager.default.removeItem(at: directory)
                    } else {
                        try UITestFixtures.prepare(in: directory)
                    }
                }
            }
            #endif
            let opened = try await openCore(
                config: config,
                backgroundScheduler: ForegroundOnlyScheduler(),
                sourceResolver: BookmarkSourceResolver()
            )
            #if MK_REAL_CORE
            let scope = ProviderScope.real
            #else
            let scope: ProviderScope = fakeOptions.persist
                ? .fake(dataDirectory: data, scenario: fakeOptions.scenario)
                : .uiTest(scenario: fakeOptions.scenario)
            #endif
            await finishOpening(opened, scope: scope, testRun: testRun)
        } catch {
            displayFailure(error)
        }
    }

    private func finishOpening(_ opened: Core, scope: ProviderScope, testRun: URL?) async {
        let providers: ProviderStore
        do {
            providers = try await ProviderStore(
                chats: opened.chats(), credentials: KeychainSecretStore(service: scope.service),
                scope: scope, root: testRun ?? .applicationSupportDirectory
            )
        } catch CoreError.Failure(let status) {
            // A retry must keep the open Core and its data directory lock.
            page = .configurationFailed(status) { [weak self] in
                self?.page = .opening
                Task { await self?.finishOpening(opened, scope: scope, testRun: testRun) }
            }
            return
        } catch {
            displayFailure(error)
            return
        }

        do {
            #if DEBUG && !MK_REAL_CORE
            if let testRun, ProcessInfo.processInfo.arguments.contains("-MKFirstChatUITest") {
                try await UITestFixtures.prepareFirstChat(core: opened, providers: providers, directory: testRun)
            }
            #endif
            #if DEBUG && targetEnvironment(simulator) && !MK_REAL_CORE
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
            self.providers = providers
            let jobs = opened.jobs()
            let changes = opened.watchChanges().events()
            await enqueueTransition(jobs: jobs, providers: providers, background: inBackground).value
            if case .opening = page { page = .ready(opened, providers) }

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
        if let core, let providers { enqueueTransition(jobs: core.jobs(), providers: providers, background: background) }
    }

    @discardableResult
    private func enqueueTransition(jobs: JobService, providers: ProviderStore, background: Bool) -> Task<Void, Never> {
        let grant = background ? BackgroundGrant(jobs: jobs, providers: providers) : nil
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
                    providers.resumePreparations()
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
        #if DEBUG && targetEnvironment(simulator) && !MK_REAL_CORE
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

    init(jobs: JobService, providers: ProviderStore) {
        identifier = UIApplication.shared.beginBackgroundTask { [weak self] in
            providers.expirePreparations()
            jobs.suspendStreams()
            self?.end()
        }
        if identifier == .invalid {
            providers.expirePreparations()
            jobs.suspendStreams()
        }
    }

    func end() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
