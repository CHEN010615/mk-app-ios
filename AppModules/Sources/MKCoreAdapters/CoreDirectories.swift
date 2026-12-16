import Foundation
import MKCore

public enum CoreDirectories: String {
    case fake = "MineKnowledge"
    case real = "MineKnowledge-Real"

    public var cache: URL { URL.cachesDirectory.appending(path: rawValue, directoryHint: .isDirectory) }

    public func prepareData(in applicationSupport: URL) throws -> URL {
        try Self.preparePrivateDirectory(applicationSupport.appending(path: rawValue, directoryHint: .isDirectory))
    }

    static func preparePrivateDirectory(_ directory: URL) throws -> URL {
        var data = directory
        do {
            try FileManager.default.createDirectory(at: data, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try data.setResourceValues(values)
            return data
        } catch {
            throw AdapterError.Failure(code: 50001)
        }
    }
}
