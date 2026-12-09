@testable import MKPages
import UIKit
import XCTest

@MainActor
final class ImportPickerCallbackTests: XCTestCase {
    func testEmptySelectionReportsAReadFailure() {
        for kind in [ImportPicker.Kind.files, .folder] {
            let controller = UIDocumentPickerViewController(forOpeningContentTypes: [kind.contentType])
            var selection: ImportPicker.Selection?
            let coordinator = ImportPicker(kind: kind) { selection = $0 }.makeCoordinator()

            coordinator.documentPicker(controller, didPickDocumentsAt: [])

            guard case .failed(let status) = selection else {
                XCTFail("An empty \(kind) selection must report a read failure")
                continue
            }
            XCTAssertEqual(status.code, 50001)
            XCTAssertTrue(status.retryable)
            XCTAssertEqual(statusMessage(for: status.code), "读取文件失败")
        }
    }

    func testCancellationDoesNotReportAReadFailure() {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [ImportPicker.Kind.files.contentType])
        var selection: ImportPicker.Selection?
        let coordinator = ImportPicker(kind: .files) { selection = $0 }.makeCoordinator()

        coordinator.documentPickerWasCancelled(controller)

        guard case .cancelled = selection else {
            return XCTFail("Closing the picker must report cancellation")
        }
    }

    func testNonemptySelectionReturnsTheSelectedURLs() {
        let controller = UIDocumentPickerViewController(forOpeningContentTypes: [ImportPicker.Kind.files.contentType])
        let url = URL(fileURLWithPath: "/test/document.pdf")
        var selection: ImportPicker.Selection?
        let coordinator = ImportPicker(kind: .files) { selection = $0 }.makeCoordinator()

        coordinator.documentPicker(controller, didPickDocumentsAt: [url])

        guard case .selected(let urls) = selection else {
            return XCTFail("Selecting a document must deliver its URL")
        }
        XCTAssertEqual(urls, [url])
    }
}
