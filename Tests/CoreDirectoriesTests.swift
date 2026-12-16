import Foundation
import MKCore
import MKCoreAdapters
import XCTest

final class CoreDirectoriesTests: XCTestCase {
    func testCreatesDataDirectoryExcludedFromBackup() throws {
        let support = try temporarySupportDirectory()
        let data = try CoreDirectories.fake.prepareData(in: support)

        XCTAssertEqual(data, support.appending(path: "MineKnowledge", directoryHint: .isDirectory))
        let values = try data.resourceValues(forKeys: [.isDirectoryKey, .isExcludedFromBackupKey])
        XCTAssertEqual(values.isDirectory, true)
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testRealStorageIsPrivateAndIndependentOfTheExistingFake() throws {
        let root = try temporarySupportDirectory()
        let fake = try CoreDirectories.fake.prepareData(in: root)
        let marker = fake.appending(path: "saved")
        try Data([42]).write(to: marker)

        let real = try CoreDirectories.real.prepareData(in: root)
        XCTAssertNotEqual(real, fake)
        XCTAssertNotEqual(CoreDirectories.real.cache, CoreDirectories.fake.cache)
        XCTAssertEqual(try real.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: real.appending(path: "saved").path))
        XCTAssertEqual(try Data(contentsOf: marker), Data([42]))
    }

    func testExistingDataDirectoryIsExcludedOnEveryLaunch() throws {
        let support = try temporarySupportDirectory()
        var existing = support.appending(path: "MineKnowledge", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: existing, withIntermediateDirectories: false)
        var included = URLResourceValues()
        included.isExcludedFromBackup = false
        try existing.setResourceValues(included)
        let marker = existing.appending(path: "saved")
        try Data([42]).write(to: marker)

        for _ in 0..<2 {
            let data = try CoreDirectories.fake.prepareData(in: support)
            XCTAssertEqual(try data.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        }
        XCTAssertEqual(try Data(contentsOf: marker), Data([42]))
    }

    func testUnusableDataDirectoryReportsFileUnreadable() throws {
        let support = try temporarySupportDirectory()
        try Data().write(to: support.appending(path: "MineKnowledge"))

        XCTAssertThrowsError(try CoreDirectories.fake.prepareData(in: support)) { error in
            guard case AdapterError.Failure(code: 50001) = error else {
                return XCTFail("Expected FileUnreadable")
            }
        }
    }

    private func temporarySupportDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }
}
