#if DEBUG && targetEnvironment(simulator)
import UIKit

enum UITestFixtures {
    static func directory(for runID: String) -> URL {
        guard let run = UUID(uuidString: runID) else { preconditionFailure("UI fixture run requires a UUID") }
        // Files can retain a previous installation's bookmark for an identically named fixture folder.
        return URL.documentsDirectory.appending(path: "00 B1B Imports-" + run.uuidString, directoryHint: .isDirectory)
    }

    static func prepare(in folder: URL) throws {
        let paths = ["B1B-Import.pdf", "B1B-Import-Folder/Nested/B1B-Nested.pdf"] + [
            "fake-encrypted", "fake-corrupted", "fake-no-text", "fake-internal", "fake-storage-full", "not-a-pdf",
        ].map { "B1B-Error-Folder/" + $0 + ".pdf" } + [
            "fake-model-not-downloaded", "fake-model-download-failed", "fake-model-checksum-mismatch",
            "fake-embedding-failed", "fake-out-of-memory",
        ].map { "B1B-Model-Folder/" + $0 + ".pdf" }
        for path in paths {
            let url = folder.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let bytes: Data
            if path.hasSuffix("/not-a-pdf.pdf") {
                bytes = Data(path.utf8)
            } else {
                let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 600))
                bytes = renderer.pdfData { context in
                    context.beginPage()
                    (path as NSString).draw(at: CGPoint(x: 24, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
                }
            }
            try bytes.write(to: url, options: .atomic)
        }
    }
}
#endif
