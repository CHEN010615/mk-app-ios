import Foundation
import MKCore

public enum CoreDirectories {
    public static let cache = URL.cachesDirectory.appending(path: "MineKnowledge", directoryHint: .isDirectory)

    public static func prepareData(in applicationSupport: URL) throws -> URL {
        var data = applicationSupport.appending(path: "MineKnowledge", directoryHint: .isDirectory)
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
