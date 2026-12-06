import Foundation
import MKCore

public struct CoreDirectories {
    public let data: URL
    public let cache: URL

    public init() {
        data = URL.applicationSupportDirectory.appending(path: "MineKnowledge", directoryHint: .isDirectory)
        cache = URL.cachesDirectory.appending(path: "MineKnowledge", directoryHint: .isDirectory)
    }
}

// Startup in the pre-release shell has no stored keys or imported sources.
public final class BootstrapAdapters: SecretStore, BackgroundScheduler, SourceResolver {
    public init() {}

    public func get(key: String) throws -> String? { nil }
    public func listKeys() throws -> [String] { [] }
    public func set(key: String, value: String) throws { throw AdapterError.Failure(code: 50000) }
    public func delete(key: String) throws { throw AdapterError.Failure(code: 50000) }

    public func requestRun(work: BackgroundWork) throws {}
    public func cancel(work: BackgroundWork) throws {}

    public func resolveFile(token: String) throws -> FileSource { throw AdapterError.Failure(code: 40400) }
    public func resolveFolder(token: String) throws -> FolderSource { throw AdapterError.Failure(code: 40400) }
    public func release(token: String) {}
}
