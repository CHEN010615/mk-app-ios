import MKCore
import MKCoreAdapters
@testable import MKPages
import PDFKit
import UIKit
import XCTest

@MainActor
final class ReaderHighlightTests: XCTestCase {
    func testReaderOpensAtNinthPage() throws {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 595, height: 842))
        let data = renderer.pdfData { context in
            for number in 1...12 {
                context.beginPage()
                ("Page \(number)" as NSString).draw(at: CGPoint(x: 70, y: 70), withAttributes: nil)
            }
        }
        let document = try XCTUnwrap(PDFDocument(data: data))
        let pdf = PDFReaderCanvas.ReaderView(
            displaying: document, page: 8, rects: [PdfRect(x: 70, y: 750, width: 100, height: 20)]
        )
        pdf.frame = CGRect(x: 0, y: 0, width: 402, height: 874)
        pdf.layoutIfNeeded()
        let target = try XCTUnwrap(document.page(at: 8))
        let positioned = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            MainActor.assumeIsolated { pdf.currentPage === target && pdf.visiblePages.contains(target) }
        }, object: nil)
        let result = XCTWaiter.wait(for: [positioned], timeout: 2)
        let current = pdf.currentPage.map(document.index(for:))
        let visible = pdf.visiblePages.map(document.index(for:))
        XCTAssertEqual(result, .completed, "Expected page index 8 to be current and visible. Current \(String(describing: current)), visible \(visible)")
    }

    func testRectanglesStayInPageSpaceOnRotatedCroppedPage() {
        let page = PDFPage()
        page.setBounds(CGRect(x: 0, y: 0, width: 600, height: 800), for: .mediaBox)
        page.setBounds(CGRect(x: 36, y: 48, width: 500, height: 700), for: .cropBox)
        page.rotation = 90
        let lines = [
            PdfRect(x: 60, y: 510, width: 240, height: 15),
            PdfRect(x: 60, y: 489, width: 110, height: 15),
        ]
        PDFReaderCanvas.highlight(lines, on: page)
        XCTAssertEqual(page.annotations.map(\.bounds), [
            CGRect(x: 60, y: 510, width: 240, height: 15),
            CGRect(x: 60, y: 489, width: 110, height: 15),
        ])
        XCTAssertTrue(page.annotations.allSatisfy { $0.type == "Highlight" })
    }

    func testReleasedPDFLocationsCoverRotationCropAndMultipleLines() async throws {
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { XCTAssertNoThrow(try FileManager.default.removeItem(at: directory)) }
        let core = try await openCore(
            config: CoreConfig(
                dataDir: directory.appending(path: "data").path, cacheDir: directory.appending(path: "cache").path,
                device: DeviceProfile(maxThreads: 2, memoryBudgetMb: 256, embedBatchSize: 8),
                fake: FakeOptions(scenario: "default", speed: 1, persist: false)
            ), secretStore: DiagnosticSecretStore(),
            backgroundScheduler: ForegroundOnlyScheduler(), sourceResolver: BookmarkSourceResolver()
        )
        let libraries = try await core.libraries().listLibraries()
        let library = try XCTUnwrap(libraries.first(where: { $0.status.status.code == 20000 }))
        let results = try await core.search().search(libraryId: library.id, query: "PDF", limit: 100)
        let cases: [(String, (Location) -> Bool)] = [
            ("pdf-rotated-90", { $0.rotation == 90 }),
            ("pdf-offset-crop", { $0.cropBox.x != 0 || $0.cropBox.y != 0 }),
            ("pdf-multiline", {
                $0.rotation == 0 && $0.cropBox.x == 0 && $0.cropBox.y == 0 && $0.rects.count > 1
            }),
        ]
        for (name, matches) in cases {
            let hit = try XCTUnwrap(results.hits.first { matches($0.location) }, name)
            let path = try await core.documents().pdfFilePath(id: hit.docId)
            let document = try XCTUnwrap(PDFDocument(url: URL(fileURLWithPath: path)))
            let page = try XCTUnwrap(document.page(at: Int(hit.location.page)))
            PDFReaderCanvas.highlight(hit.location.rects, on: page)
            XCTAssertEqual(page.rotation, Int(hit.location.rotation))
            let annotations = page.annotations.filter { $0.type == "Highlight" }
            XCTAssertEqual(annotations.count, hit.location.rects.count)
            // PDFKit text extraction is an independent check of Core's geometry, used only in this test.
            let text = try annotations.map { try XCTUnwrap(page.selection(for: $0.bounds)?.string) }.joined()
            XCTAssertEqual(text.filter { !$0.isWhitespace }, hit.snippet.filter { !$0.isWhitespace }, name)
            let thumbnail = page.thumbnail(of: CGSize(width: 760, height: 920), for: .cropBox)
            try assertRenderedHighlight(thumbnail, within: hit.location.displayRects, name: name)
            let shot = XCTAttachment(image: thumbnail)
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
    }

    func testHighlightRangeUsesUTF16AfterEmoji() {
        let result = highlightedSnippet("📖原文命中", ranges: [CharRange(start: 4, end: 6)])
        XCTAssertEqual(result.runs.filter { $0.backgroundColor != nil }.map {
            String(result[$0.range].characters)
        }, ["命中"])
    }

    private func assertRenderedHighlight(_ thumbnail: UIImage, within rects: [PdfRect], name: String) throws {
        let image = try XCTUnwrap(thumbnail.cgImage)
        let colors = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let bytesPerRow = image.width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * image.height)
        try pixels.withUnsafeMutableBytes { storage in
            let context = try XCTUnwrap(CGContext(
                data: storage.baseAddress, width: image.width, height: image.height,
                bitsPerComponent: 8, bytesPerRow: bytesPerRow, space: colors,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            ))
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }

        // Display rectangles independently describe the rendered top-left coordinates.
        let expected = rects.map {
            CGRect(x: CGFloat($0.x), y: CGFloat($0.y), width: CGFloat($0.width), height: CGFloat($0.height))
        }
        let tolerances = expected.map { $0.insetBy(dx: -0.004, dy: -0.004) }
        var linePixels = [Int](repeating: 0, count: expected.count)
        var yellow = 0
        var outside = 0
        for y in stride(from: 0, to: image.height, by: 2) {
            for x in stride(from: 0, to: image.width, by: 2) {
                let offset = y * bytesPerRow + x * 4
                guard pixels[offset] > 191, pixels[offset + 1] > 153, pixels[offset + 2] < 204 else { continue }
                yellow += 1
                let point = CGPoint(
                    x: (Double(x) + 0.5) / Double(image.width), y: (Double(y) + 0.5) / Double(image.height)
                )
                if let index = expected.firstIndex(where: { $0.contains(point) }) { linePixels[index] += 1 }
                if !tolerances.contains(where: { $0.contains(point) }) { outside += 1 }
            }
        }
        XCTAssertTrue(linePixels.allSatisfy { $0 > 0 }, "\(name) must render yellow in each highlighted line")
        // Permit native rounded ends, but reject the large lobes from misoriented quads.
        XCTAssertLessThan(Double(outside), Double(yellow) * 0.12, "\(name) highlight leaks outside the text")
    }
}
