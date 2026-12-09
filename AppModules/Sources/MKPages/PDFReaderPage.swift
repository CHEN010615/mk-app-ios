import MKCore
import PDFKit
import SwiftUI

struct PDFReaderPage: View {
    let core: Core
    let documentID: String
    var page: Int32 = 0
    var rects: [PdfRect] = []
    @State private var document: PDFDocument?
    @State private var title = ""
    @State private var failure: Status?

    var body: some View {
        Group {
            if let failure {
                SearchFailure(status: failure) { Task { await load() } }
            } else if let document {
                PDFReaderCanvas(document: document, page: Int(page), rects: rects)
            } else {
                ProgressView(pageText("reader.loading"))
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: documentID) { await load() }
    }

    private func load() async {
        do {
            let documents = core.documents()
            title = try await documents.getDocument(id: documentID).name
            let path = try await documents.pdfFilePath(id: documentID)
            guard let opened = PDFDocument(url: URL(fileURLWithPath: path)) else {
                failure = Status(code: 42200, retryable: false)
                return
            }
            guard !opened.isLocked else {
                failure = Status(code: 42201, retryable: false)
                return
            }
            document = opened
            failure = nil
        } catch {
            failure = pageError(error)
        }
    }
}

struct PDFReaderCanvas: UIViewRepresentable {
    let document: PDFDocument
    let page: Int
    let rects: [PdfRect]

    func makeUIView(context: Context) -> ReaderView {
        ReaderView(displaying: document, page: page, rects: rects)
    }

    func updateUIView(_ view: ReaderView, context: Context) {
        view.open(document, page: page, rects: rects)
    }

    final class ReaderView: PDFView {
        private var initialPosition: (page: PDFPage, rect: CGRect?)?

        convenience init(displaying document: PDFDocument, page: Int, rects: [PdfRect]) {
            self.init(frame: .zero)
            autoScales = true
            displayMode = .singlePageContinuous
            displayDirection = .vertical
            displayBox = .cropBox
            accessibilityIdentifier = "reader.pdf"
            open(document, page: page, rects: rects)
        }

        func open(_ document: PDFDocument, page: Int, rects: [PdfRect]) {
            guard self.document !== document else { return }
            self.document = document
            guard let target = document.page(at: page) else {
                preconditionFailure("Core supplied a page outside its PDF")
            }
            PDFReaderCanvas.highlight(rects, on: target)
            initialPosition = (target, rects.first.map(PDFReaderCanvas.bounds(of:)))
            setNeedsLayout()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            // PDFKit can reset a jump made before it lays out the document in its viewport.
            guard !bounds.isEmpty, let position = initialPosition else { return }
            initialPosition = nil
            if let rect = position.rect {
                go(to: rect, on: position.page)
            } else {
                go(to: position.page)
            }
        }
    }

    static func highlight(_ rects: [PdfRect], on page: PDFPage) {
        for line in rects {
            let rect = bounds(of: line)
            let annotation = PDFAnnotation(bounds: rect, forType: .highlight, withProperties: nil)
            annotation.color = .systemYellow.withAlphaComponent(0.45)
            if page.rotation % 180 != 0 {
                // PDFKit rounds the ends along the quad's first edge. On quarter turns that edge runs along page-space Y.
                let clockwise = [
                    CGPoint.zero, CGPoint(x: 0, y: rect.height),
                    CGPoint(x: rect.width, y: 0), CGPoint(x: rect.width, y: rect.height),
                ]
                let points = page.rotation % 360 == 90 ? clockwise : Array(clockwise.reversed())
                annotation.quadrilateralPoints = points.map(NSValue.init(cgPoint:))
            }
            page.addAnnotation(annotation)
        }
    }

    private static func bounds(of rect: PdfRect) -> CGRect {
        CGRect(x: CGFloat(rect.x), y: CGFloat(rect.y), width: CGFloat(rect.width), height: CGFloat(rect.height))
    }
}
