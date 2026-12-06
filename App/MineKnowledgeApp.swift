import MKCore
import MKCoreAdapters
import MKPages
import SwiftUI

@main
struct MineKnowledgeApp: App {
    private enum Session {
        case idle
        case opening
        case ready(Core, version: String)
        case failed(code: UInt32)

        var page: LaunchPage.State {
            switch self {
            case .idle, .opening: .opening
            case let .ready(_, version): .ready(version: version)
            case let .failed(code): .failed(code: code)
            }
        }
    }

    @State private var session = Session.idle

    var body: some Scene {
        WindowGroup {
            LaunchPage(state: session.page)
                .task { await start() }
        }
    }

    private func start() async {
        guard case .idle = session else { return }
        session = .opening

        let directories = CoreDirectories()
        let adapters = BootstrapAdapters()
        let config = CoreConfig(
            dataDir: directories.data.path,
            cacheDir: directories.cache.path,
            device: DeviceProfile(maxThreads: 4, memoryBudgetMb: 512, embedBatchSize: 16),
            fake: FakeOptions(scenario: "default", speed: 1, persist: false)
        )
        do {
            let core = try await openCore(
                config: config,
                secretStore: adapters,
                backgroundScheduler: adapters,
                sourceResolver: adapters
            )
            session = .ready(core, version: coreVersion())
        } catch let CoreError.Failure(status) {
            session = .failed(code: status.code)
        } catch {
            session = .failed(code: 50000)
        }
    }
}
