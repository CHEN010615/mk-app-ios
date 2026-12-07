import Foundation
import MKCore
import MKCoreAdapters
import Synchronization
import XCTest

final class PickerSourceTests: XCTestCase {
    func testReadsSequentialChunksAndReturnsEmptyDataAtEOF() throws {
        try withTemporaryDirectory { folder in
            let url = folder.appending(path: "example.pdf")
            try Data([1, 2, 3]).write(to: url)
            let source = PickerFileSource(url: url)
            defer { source.finish() }

            XCTAssertEqual(source.name(), "example.pdf")
            XCTAssertEqual(source.size(), 3)
            XCTAssertEqual(try source.read(maxLen: 2), Data([1, 2]))
            XCTAssertEqual(try source.read(maxLen: 2), Data([3]))
            XCTAssertEqual(try source.read(maxLen: 2), Data())
        }
    }

    func testReadingMissingFileReportsNotFound() throws {
        try withTemporaryDirectory { folder in
            let source = PickerFileSource(url: folder.appending(path: "missing.pdf"))
            defer { source.finish() }
            XCTAssertThrowsError(try source.read(maxLen: 2)) { error in
                guard case AdapterError.Failure(code: 40400) = error else {
                    return XCTFail("Expected missing file")
                }
            }
        }
    }

    func testFolderListsNestedPDFsAndConvertsCloudPlaceholderNames() throws {
        try withTemporaryDirectory { folder in
            let nested = folder.appending(path: "nested", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
            try Data([1, 2]).write(to: nested.appending(path: "file.PDF"))
            try Data([3]).write(to: nested.appending(path: ".\u{0301}waiting.pdf.icloud"))
            try Data([4]).write(to: folder.appending(path: "notes.txt"))
            let source = PickerFolderSource(url: folder)
            defer { source.finish() }

            XCTAssertEqual(Set(try source.listEntries()), [
                FolderEntry(relativePath: "nested/file.PDF", size: 2),
                FolderEntry(relativePath: "nested/\u{0301}waiting.pdf", size: nil),
            ])
            let file = try source.openFile(relativePath: "nested/file.PDF")
            defer { file.finish() }
            XCTAssertEqual(try file.read(maxLen: 5), Data([1, 2]))
            XCTAssertThrowsError(try source.openFile(relativePath: "../\u{0301}example.pdf"))
        }
    }

    func testFolderRoundTripsRelativePathThroughAncestorAlias() throws {
        try withTemporaryDirectory { directory in
            let parent = directory.appending(path: "real/parent", directoryHint: .isDirectory)
            let folder = parent.appending(path: "selected", directoryHint: .isDirectory)
            let nested = folder.appending(path: "nested", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
            let bytes = Data([1, 2])
            try bytes.write(to: nested.appending(path: "example.pdf"))

            let alias = directory.appending(path: "alias", directoryHint: .isDirectory)
            try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: parent)
            let source = PickerFolderSource(url: alias.appending(path: "selected", directoryHint: .isDirectory))
            defer { source.finish() }

            let entries = try source.listEntries()
            XCTAssertEqual(entries.map(\.relativePath), ["nested/example.pdf"])
            let relativePath = try XCTUnwrap(entries.first).relativePath
            let file = try source.openFile(relativePath: relativePath)
            defer { file.finish() }
            XCTAssertEqual(try file.read(maxLen: 5), bytes)
        }
    }

    func testCorruptedBookmarkCannotBeResolvedAsAFileOrFolder() throws {
        let resolver = BookmarkSourceResolver()
        let token = Data([0, 1, 2]).base64EncodedString()
        XCTAssertThrowsError(try resolver.resolveFile(token: token)) { error in
            guard case AdapterError.Failure(code: 40301) = error else {
                return XCTFail("Expected invalid file permission")
            }
        }
        XCTAssertThrowsError(try resolver.resolveFolder(token: token)) { error in
            guard case AdapterError.Failure(code: 40301) = error else {
                return XCTFail("Expected invalid folder permission")
            }
        }
    }

    func testFileBookmarkReopensTheSelectedFile() throws {
        try withTemporaryDirectory { folder in
            let url = folder.appending(path: "example.pdf")
            try Data([1]).write(to: url)
            let source = PickerFileSource(url: url)
            let token = try XCTUnwrap(source.persistentToken())
            source.finish()

            let resolver = BookmarkSourceResolver()
            let reopened = try resolver.resolveFile(token: token)
            defer { reopened.finish() }
            XCTAssertEqual(try reopened.read(maxLen: 2), Data([1]))
        }
    }

    func testBookmarkForRenamedFileReportsStalePermission() throws {
        try withTemporaryDirectory { folder in
            let url = folder.appending(path: "example.pdf")
            try Data([1]).write(to: url)
            let source = PickerFileSource(url: url)
            defer { source.finish() }
            let token = try XCTUnwrap(source.persistentToken())

            try FileManager.default.moveItem(at: url, to: folder.appending(path: "renamed.pdf"))
            XCTAssertThrowsError(try BookmarkSourceResolver().resolveFile(token: token)) { error in
                guard case AdapterError.Failure(code: 40301) = error else {
                    return XCTFail("Expected stale file permission")
                }
            }
        }
    }

    private func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        do {
            try body(folder)
        } catch {
            try FileManager.default.removeItem(at: folder)
            throw error
        }
        try FileManager.default.removeItem(at: folder)
    }
}

@MainActor
final class FileSourceFinishTests: XCTestCase {
    func testCompletedImportFinishesFileOnce() async throws {
        try await checkImport(expectedCode: 20000)
    }

    func testReadFailureFinishesFileOnce() async throws {
        // Import reports a failed read as FileUnreadable. The adapter's missing-file code is tested separately.
        try await checkImport(expectedCode: 50001)
    }

    func testCancelledImportFinishesUnopenedFileOnce() async throws {
        try await checkImport(expectedCode: 49901)
    }

    private func checkImport(expectedCode: UInt32) async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: folder)) }
        let file = folder.appending(path: "import.pdf")
        if expectedCode != 50001 {
            try Data("%PDF-1.4\n".utf8).write(to: file)
        }
        let source = FinishingFile(PickerFileSource(url: file))
        let core = try await openCore(
            config: CoreConfig(
                dataDir: folder.appending(path: "data").path,
                cacheDir: folder.appending(path: "cache").path,
                device: DeviceProfile(maxThreads: 2, memoryBudgetMb: 256, embedBatchSize: 8),
                fake: FakeOptions(scenario: "empty", speed: 1, persist: false)
            ),
            secretStore: ImportTestSecretStore(),
            backgroundScheduler: ForegroundOnlyScheduler(),
            sourceResolver: BookmarkSourceResolver()
        )
        let jobs = core.jobs()
        try await jobs.enterForeground()
        if expectedCode == 49901 { try await jobs.enterBackground() }

        let groups = try await core.groups().listGroups()
        let group = try XCTUnwrap(groups.first(where: \.isDefault))
        let job = try await core.documents().importFiles(files: [source], groupId: group.id)
        if expectedCode == 49901 { try await jobs.cancelJob(id: job) }
        for try await _ in jobs.watchJob(id: job).events() {}
        guard case .import(let items) = try await jobs.jobResult(id: job) else {
            return XCTFail("Expected an import result")
        }
        XCTAssertEqual(items.map(\.outcome.status.code), [expectedCode])
        XCTAssertEqual(source.finishCount.withLock { $0 }, 1)
    }
}

private final class FinishingFile: FileSource {
    private let source: PickerFileSource
    let finishCount = Mutex(0)

    init(_ source: PickerFileSource) { self.source = source }

    func name() -> String { source.name() }
    func size() -> Int64? { source.size() }
    func read(maxLen: Int32) throws -> Data { try source.read(maxLen: maxLen) }
    func persistentToken() -> String? { source.persistentToken() }

    func finish() {
        finishCount.withLock { $0 += 1 }
        source.finish()
    }
}

private final class ImportTestSecretStore: SecretStore {
    func get(key: String) throws -> String? { nil }
    func listKeys() throws -> [String] { [] }
    func set(key: String, value: String) throws { XCTFail("Unexpected key write") }
    func delete(key: String) throws { XCTFail("Unexpected key deletion") }
}
