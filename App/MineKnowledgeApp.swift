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
            LaunchPage(state: runtime.page)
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

    func start() async {
        guard !started else { return }
        started = true

        let directories = CoreDirectories()
        let config = CoreConfig(
            dataDir: directories.data.path,
            cacheDir: directories.cache.path,
            device: DeviceProfile(maxThreads: 4, memoryBudgetMb: 512, embedBatchSize: 16),
            fake: FakeOptions(scenario: "default", speed: 1, persist: false)
        )
        do {
            let opened = try await openCore(
                config: config,
                secretStore: KeychainSecretStore(),
                backgroundScheduler: ForegroundOnlyScheduler(),
                sourceResolver: BookmarkSourceResolver()
            )
            core = opened
            let jobs = opened.jobs()
            let changes = opened.watchChanges().events()
            await enqueueTransition(jobs: jobs, background: inBackground).value
            if case .opening = page { page = .ready(version: coreVersion()) }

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
