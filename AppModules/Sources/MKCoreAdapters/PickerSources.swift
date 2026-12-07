import FileProvider
import Foundation
import MKCore
import Synchronization

public final class PickerFileSource: FileSource {
    private enum State {
        case unopened
        case reading(scope: SecurityScope?, handle: FileHandle?)
        case finished
    }

    private let url: URL
    private let acquiresScope: Bool
    private let state = Mutex(State.unopened)

    public convenience init(url: URL) {
        self.init(url: url, acquiresScope: true)
    }

    fileprivate init(url: URL, acquiresScope: Bool) {
        self.url = url
        self.acquiresScope = acquiresScope
    }

    public func name() -> String { url.lastPathComponent }

    public func size() -> Int64? {
        withMetadataAccess {
            do {
                return try url.resourceValues(forKeys: [.fileSizeKey]).fileSize.map(Int64.init)
            } catch {
                // The source contract allows an unknown size, including cloud provider metadata failures.
                return nil
            }
        }
    }

    public func read(maxLen: Int32) throws -> Data {
        precondition(maxLen > 0, "FileSource read length must be positive")
        return try state.withLock { state in
            let scope: SecurityScope?
            let existingHandle: FileHandle?
            switch state {
            case .unopened:
                scope = acquiresScope ? SecurityScope(url) : nil
                existingHandle = nil
                state = .reading(scope: scope, handle: nil)
            case let .reading(currentScope, handle):
                scope = currentScope
                existingHandle = handle
            case .finished:
                preconditionFailure("Reading a finished FileSource")
            }

            return try coordinatedRead(at: url) { coordinatedURL in
                let handle = try existingHandle ?? FileHandle(forReadingFrom: coordinatedURL)
                state = .reading(scope: scope, handle: handle)
                // FileHandle returns nil at EOF. Core expects empty data.
                return try handle.read(upToCount: Int(maxLen)) ?? Data()
            }
        }
    }

    public func persistentToken() -> String? {
        withMetadataAccess { bookmarkToken(for: url) }
    }

    public func finish() {
        state.withLock { state in
            if case .finished = state {
                preconditionFailure("FileSource.finish() called more than once")
            }
            // Both the file descriptor and its scope are released by their owners.
            state = .finished
        }
    }

    private func withMetadataAccess<Value: Sendable>(_ read: () -> Value) -> Value {
        state.withLock { state in
            switch state {
            case .unopened where acquiresScope:
                // Core can ask for a bookmark before the first read.
                return withExtendedLifetime(SecurityScope(url), read)
            case .unopened, .reading:
                return read()
            case .finished:
                preconditionFailure("Reading metadata from a finished FileSource")
            }
        }
    }
}

public final class PickerFolderSource: FolderSource {
    private let url: URL
    private let scope: Mutex<SecurityScope?>

    public init(url: URL) {
        self.url = url
        scope = Mutex(SecurityScope(url))
    }

    public func name() -> String { url.lastPathComponent }

    public func listEntries() throws -> [FolderEntry] {
        try coordinatedRead(at: url, options: [.immediatelyAvailableMetadataOnly]) { folder in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            var enumerationError: Error?
            guard let enumerator = FileManager.default.enumerator(
                at: folder,
                includingPropertiesForKeys: Array(keys),
                errorHandler: { _, error in
                    enumerationError = error
                    return false
                }
            ) else {
                throw AdapterError.Failure(code: 50001)
            }
            var entries: [FolderEntry] = []
            for item in enumerator {
                guard let file = item as? URL else {
                    preconditionFailure("URL directory enumerator returned a non-URL entry")
                }
                let values = try file.resourceValues(forKeys: keys)
                guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
                let name = file.lastPathComponent
                let isPlaceholder = name.unicodeScalars.first == "." && name.lowercased().hasSuffix(".pdf.icloud")
                guard isPlaceholder || file.pathExtension.lowercased() == "pdf" else { continue }

                // Enumerated URLs can canonicalize the selected folder's path.
                let directories = file.pathComponents.suffix(enumerator.level).dropLast()
                let filename = isPlaceholder
                    ? String(name.unicodeScalars.dropFirst().dropLast(".icloud".count))
                    : name
                let relativePath = (directories + [filename]).joined(separator: "/")
                let size = isPlaceholder ? nil : values.fileSize.map(Int64.init)
                entries.append(FolderEntry(relativePath: relativePath, size: size))
            }
            if let enumerationError { throw enumerationError }
            return entries
        }
    }

    public func openFile(relativePath: String) throws -> FileSource {
        let components = relativePath.unicodeScalars
            .split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init)
        guard components.allSatisfy({ !$0.isEmpty && $0 != "." && $0 != ".." }) else {
            throw AdapterError.Failure(code: 40301)
        }
        // The folder keeps its grant active until Core finishes all children.
        return PickerFileSource(url: url.appending(path: relativePath), acquiresScope: false)
    }

    public func persistentToken() -> String? { bookmarkToken(for: url) }

    public func finish() {
        scope.withLock { scope in
            precondition(scope != nil, "FolderSource.finish() called more than once")
            scope = nil
        }
    }
}

public final class BookmarkSourceResolver: SourceResolver {
    public init() {}

    public func resolveFile(token: String) throws -> FileSource {
        PickerFileSource(url: try resolveBookmark(token))
    }

    public func resolveFolder(token: String) throws -> FolderSource {
        PickerFolderSource(url: try resolveBookmark(token))
    }

    public func release(token: String) {
        // iOS bookmarks are data. Only an active URL scope needs to be stopped.
    }

    private func resolveBookmark(_ token: String) throws -> URL {
        guard let data = Data(base64Encoded: token) else {
            throw AdapterError.Failure(code: 40301)
        }
        var stale = false
        let url: URL
        do {
            url = try URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale)
        } catch {
            throw AdapterError.Failure(code: 40301)
        }
        guard !stale else { throw AdapterError.Failure(code: 40301) }
        return url
    }
}

private final class SecurityScope: Sendable {
    private let url: URL
    private let acquired: Bool

    init(_ url: URL) {
        self.url = url
        acquired = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if acquired { url.stopAccessingSecurityScopedResource() }
    }
}

private func bookmarkToken(for url: URL) -> String? {
    do {
        return try url.bookmarkData().base64EncodedString()
    } catch {
        // Some providers do not allow reopening a selected URL after app termination.
        return nil
    }
}

private func coordinatedRead<Value>(
    at url: URL,
    options: NSFileCoordinator.ReadingOptions = [],
    _ read: (URL) throws -> Value
) throws -> Value {
    var result: Result<Value, Error>?
    var coordinationError: NSError?
    NSFileCoordinator().coordinate(readingItemAt: url, options: options, error: &coordinationError) { coordinatedURL in
        result = Result { try read(coordinatedURL) }
    }
    if let coordinationError { throw fileError(coordinationError) }
    guard let result else {
        preconditionFailure("File coordination did not return a result or an error")
    }
    switch result {
    case let .success(value): return value
    case let .failure(error): throw fileError(error)
    }
}

private func fileError(_ error: Error) -> AdapterError {
    if let adapterError = error as? AdapterError { return adapterError }
    let underlying = error as NSError
    switch (underlying.domain, underlying.code) {
    case (NSCocoaErrorDomain, CocoaError.fileNoSuchFile.rawValue),
         (NSCocoaErrorDomain, CocoaError.fileReadNoSuchFile.rawValue),
         (NSFileProviderErrorDomain, NSFileProviderError.noSuchItem.rawValue):
        return .Failure(code: 40400)
    case (NSCocoaErrorDomain, CocoaError.fileReadNoPermission.rawValue),
         (NSFileProviderErrorDomain, NSFileProviderError.notAuthenticated.rawValue):
        return .Failure(code: 40301)
    case (NSCocoaErrorDomain, CocoaError.ubiquitousFileUnavailable.rawValue),
         (NSCocoaErrorDomain, CocoaError.ubiquitousFileUbiquityServerNotAvailable.rawValue),
         (NSFileProviderErrorDomain, NSFileProviderError.serverUnreachable.rawValue),
         (NSFileProviderErrorDomain, NSFileProviderError.cannotSynchronize.rawValue):
        return .Failure(code: 50303)
    default:
        return .Failure(code: 50001)
    }
}
