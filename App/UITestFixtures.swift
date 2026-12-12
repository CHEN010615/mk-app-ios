#if DEBUG
import MKCore
import MKCoreAdapters
import SwiftUI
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
                bytes = pdf(containing: path)
            }
            try bytes.write(to: url, options: .atomic)
        }
    }

    static func pdf(containing text: String) -> Data {
        let renderer = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 420, height: 600))
        return renderer.pdfData { context in
            context.beginPage()
            (text as NSString).draw(at: CGPoint(x: 24, y: 40), withAttributes: [.font: UIFont.systemFont(ofSize: 14)])
        }
    }

    @MainActor
    static func importDocument(core: Core, directory: URL) async throws -> String {
        let jobs = core.jobs()
        try await jobs.enterForeground()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = directory.appending(path: "fixture.pdf")
        try pdf(containing: "Fixture").write(to: source)
        let groups = try await core.groups().listGroups()
        guard let group = groups.first(where: \.isDefault) else {
            preconditionFailure("The fixture requires the default document group")
        }
        let importID = try await core.documents().importFiles(files: [PickerFileSource(url: source)], groupId: group.id)
        for try await _ in jobs.watchJob(id: importID).events() {}
        guard case let .import(items) = try await jobs.jobResult(id: importID),
              let item = items.first, item.outcome.status.code == 20000, let documentID = item.outcome.docId else {
            preconditionFailure("The fixture PDF must import successfully")
        }
        return documentID
    }

    @MainActor
    static func prepareFirstChat(core: Core, directory: URL) async throws {
        let id = try await importDocument(core: core, directory: directory)
        _ = try await core.libraries().createLibrary(name: "测试资料库", selection: [.document(id: id)])
        let providers = core.providers()
        let provider = try await providers.createCustomProvider(input: CustomProviderInput(
            name: "测试厂商", apiFormat: .openAi, baseUrl: "https://example.com/v1"
        ))
        let model = try await providers.addModel(id: provider.id, input: ChatModelInput(
            name: "test-model", contextWindow: nil, maxOutput: nil
        ))
        try await providers.setApiKey(id: provider.id, key: String(repeating: "d", count: 16))
        try await providers.setDefaultModel(model: ModelRef(providerId: provider.id, modelId: model.id))
    }
}

#if targetEnvironment(simulator)
struct UITestEmbeddingCancellation {
    enum Timing: String {
        case queued
        case running
    }

    let initialCode: UInt32
    let original: JobInfo
    let memberRetryable: Bool
    var retryID: String?
    var jobs: [JobInfo] = []

    @MainActor
    static func prepare(core: Core, timing: Timing, directory: URL) async throws -> Self {
        let jobs = core.jobs()
        let documentID = try await UITestFixtures.importDocument(core: core, directory: directory)
        if let download = try await core.embeddingModels().downloadCurrent() {
            for try await _ in jobs.watchJob(id: download).events() {}
            let job = try await jobs.getJob(id: download)
            precondition(job.state.status.code == 20000, "The fixture model must download successfully")
        }

        try await jobs.enterBackground()
        let library = try await core.libraries().createLibrary(
            name: "A9 取消向量化", selection: [.document(id: documentID)]
        )
        guard let id = library.embedJob else {
            preconditionFailure("A new document must have an embedding task")
        }
        let background = try await jobs.getJob(id: id)
        // A9's queued case is created while backgrounded, so Core reports it as paused.
        precondition(background.state.status.code == 10300, "Embedding must be paused before it can run")
        let events = jobs.watchJob(id: id).events()
        var initialCode = background.state.status.code
        switch timing {
        case .queued:
            try await jobs.cancelJob(id: id)
            for try await _ in events {}
        case .running:
            try await jobs.enterForeground()
            for try await event in events {
                if case let .stateChanged(state) = event, state.status.code == 10200, initialCode == 10300 {
                    initialCode = state.status.code
                    try await jobs.cancelJob(id: id)
                }
            }
        }

        let detail = try await core.libraries().getLibrary(id: library.library.id)
        guard detail.members.count == 1, let member = detail.members.first else {
            preconditionFailure("The fixture library must have one member")
        }
        return Self(
            initialCode: initialCode, original: try await jobs.getJob(id: id),
            memberRetryable: member.embedding.status.retryable
        )
    }

    var diagnostics: some View {
        VStack {
            Text(verbatim: "\(initialCode) → \(original.state.status.code), retryable=\(memberRetryable)")
                .accessibilityIdentifier("a9.original-job")
                .accessibilityValue(Text(verbatim: original.id))
            if let retry = jobs.first(where: { $0.id == retryID }) {
                Text(verbatim: String(retry.state.status.code))
                    .accessibilityIdentifier("a9.retry-job")
                    .accessibilityValue(Text(verbatim: retry.id))
            }
        }
        .font(.caption2)
    }
}
#endif
#endif
