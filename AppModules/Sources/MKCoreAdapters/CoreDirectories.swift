import Foundation

public struct CoreDirectories {
    public let data: URL
    public let cache: URL

    public init() {
        data = URL.applicationSupportDirectory.appending(path: "MineKnowledge", directoryHint: .isDirectory)
        cache = URL.cachesDirectory.appending(path: "MineKnowledge", directoryHint: .isDirectory)
    }
}
