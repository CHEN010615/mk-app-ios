import MKCore
import MKCoreAdapters
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ImportPage: View {
    @Environment(\.dismiss) private var dismiss
    let core: Core
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource
    var initialGroupID: String? = nil

    @State private var groups: [DocGroup]?
    @State private var groupID: String?
    @State private var choice: ImportPicker.Kind?
    @State private var jobID: String?
    @State private var failure: Failure?
    @State private var working = false

    private enum Failure {
        case groupLoad(Status)
        case pickerSelection(ImportPicker.Kind, Status)
        case importSubmission(Status)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let failure {
                    switch failure {
                    case .groupLoad(let status):
                        CollectionFailure(status: status) { Task { await loadGroups() } }
                    case .pickerSelection(let kind, let status):
                        CollectionFailure(status: status) { openPicker(kind) }
                    case .importSubmission(let status):
                        CollectionFailure(status: status)
                    }
                }
                if let groups {
                    Picker(collectionText("import.group"), selection: $groupID) {
                        ForEach(groups, id: \.id) { group in
                            Text(verbatim: collectionGroupName(group)).tag(Optional(group.id))
                        }
                    }
                    .accessibilityIdentifier("import.group")
                    Button {
                        openPicker(.files)
                    } label: {
                        Label(collectionText("import.pick-files"), systemImage: "doc")
                    }
                    .accessibilityIdentifier("import.pick-files")
                    .disabled(working)
                    Button {
                        openPicker(.folder)
                    } label: {
                        Label(collectionText("import.pick-folder"), systemImage: "folder")
                    }
                    .accessibilityIdentifier("import.pick-folder")
                    .disabled(working)
                } else if failure == nil {
                    ProgressView()
                }
            }
            .navigationTitle(collectionText("import.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(collectionText("common.close")) { dismiss() }.disabled(working)
                }
            }
            .task { await loadGroups() }
            .sheet(item: $choice) { kind in
                ImportPicker(kind: kind) { selection in
                    choice = nil
                    switch selection {
                    case .cancelled:
                        break
                    case .failed(let status):
                        failure = .pickerSelection(kind, status)
                    case .selected(let urls):
                        Task { await startImport(kind, urls: urls) }
                    }
                }
            }
            .navigationDestination(item: $jobID) { id in
                ImportJobPage(core: core, id: id) { _ in
                    jobID = nil
                    openPicker(.files)
                }
            }
        }
        .interactiveDismissDisabled(working)
    }

    private func openPicker(_ kind: ImportPicker.Kind) {
        failure = nil
        choice = kind
    }

    private func loadGroups() async {
        do {
            let updated = try await core.groups().listGroups()
            try Task.checkCancellation()
            guard let defaultGroup = updated.first(where: \.isDefault) else {
                preconditionFailure("Group service did not return the default group")
            }
            groups = updated
            if let initialGroupID, groupID == nil, updated.contains(where: { $0.id == initialGroupID }) {
                groupID = initialGroupID
            } else if groupID == nil || !updated.contains(where: { $0.id == groupID }) {
                groupID = defaultGroup.id
            }
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = .groupLoad(pageError(error))
        }
    }

    private func startImport(_ kind: ImportPicker.Kind, urls: [URL]) async {
        guard let groupID else { preconditionFailure("Import requires a selected group") }
        working = true
        failure = nil
        defer { working = false }
        do {
            let documents = core.documents()
            switch kind {
            case .files:
                jobID = try await documents.importFiles(files: urls.map(fileSource), groupId: groupID)
            case .folder:
                guard let folder = urls.first else { preconditionFailure("Folder picker returned no selection") }
                jobID = try await documents.importFolder(folder: folderSource(folder), groupId: groupID)
            }
        } catch {
            failure = .importSubmission(pageError(error))
        }
    }
}

struct ImportPicker: UIViewControllerRepresentable {
    enum Selection {
        case cancelled
        case selected([URL])
        case failed(Status)
    }

    enum Kind: String, Identifiable {
        case files
        case folder

        var id: Self { self }
        var contentType: UTType { self == .files ? .pdf : .folder }
    }

    let kind: Kind
    let selected: (Selection) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(selected: selected) }

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [kind.contentType], asCopy: false)
        #if DEBUG && targetEnvironment(simulator)
        if let run = ProcessInfo.processInfo.environment["MK_UI_TEST_IMPORT_RUN_ID"] {
            picker.directoryURL = URL.documentsDirectory.appending(path: "B1B Fixtures-" + run, directoryHint: .isDirectory)
        }
        #endif
        picker.allowsMultipleSelection = kind == .files
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let selected: (Selection) -> Void

        init(selected: @escaping (Selection) -> Void) {
            self.selected = selected
        }

        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if urls.isEmpty {
                // Files can fail to materialize the selection before returning it to the app.
                selected(.failed(Status(code: 50001, retryable: true)))
            } else {
                selected(.selected(urls))
            }
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
            selected(.cancelled)
        }
    }
}

struct ImportJobPage: View {
    @Environment(\.dismiss) private var dismiss
    let core: Core
    let id: String
    let reselect: (String?) -> Void

    @State private var job: JobInfo?
    @State private var items: [ImportItem] = []
    @State private var failure: Status?
    @State private var actionFailure: Status?
    @State private var confirmingCancel = false
    @State private var working = false
    @State private var observation = 0

    var body: some View {
        List {
            if let failure {
                CollectionFailure(status: failure) { observation += 1 }
            }
            if let actionFailure { CollectionFailure(status: actionFailure) }
            if let job {
                Section {
                    Text(verbatim: statusMessage(for: job.state.status.code))
                        .accessibilityIdentifier("import.job-status")
                    if collectionIsPending(job.state.status) {
                        CollectionProgressView(done: job.progress.done, total: job.progress.total)
                        if let seconds = job.progress.etaSeconds {
                            Text(collectionText("common.eta", Duration.seconds(seconds).formatted(.units())))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        Button(collectionText("import.cancel"), role: .destructive) { confirmingCancel = true }
                            .disabled(working)
                    } else {
                        Button(collectionText("import.dismiss")) { Task { await dismissResult() } }
                            .disabled(working)
                            .accessibilityIdentifier("import.dismiss-result")
                    }
                }
                ForEach(OutcomeGroup.allCases, id: \.self) { group in
                    let entries = items.filter { OutcomeGroup(code: $0.outcome.status.code) == group }
                    if !entries.isEmpty {
                        Section(collectionText(group.key, Int32(entries.count))) {
                            ForEach(Array(entries.enumerated()), id: \.offset) { _, item in
                                resultRow(item)
                            }
                            if group == .interrupted, case .import(let groupID) = job.kind {
                                Button(collectionText("import.reselect")) { reselect(groupID) }
                            }
                        }
                    }
                }
            } else if failure == nil {
                ProgressView()
            }
        }
        .navigationTitle(collectionText("import.results"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: observation) { await observe() }
        .confirmationDialog(
            collectionText("import.cancel-title"),
            isPresented: $confirmingCancel,
            titleVisibility: .visible
        ) {
            Button(collectionText("import.cancel"), role: .destructive) { Task { await cancel() } }
        } message: {
            Text(collectionText("import.cancel-message"))
        }
    }

    @ViewBuilder
    private func resultRow(_ item: ImportItem) -> some View {
        switch item.outcome.status.code {
        case 20000:
            if let doc = item.outcome.docId {
                NavigationLink {
                    PDFReaderPage(core: core, documentID: doc)
                } label: {
                    Text(verbatim: item.relativePath)
                }
            } else {
                preconditionFailure("An imported item must include its document ID")
            }
        case 20800:
            if let doc = item.outcome.existingDocId, let name = item.outcome.existingName {
                NavigationLink {
                    PDFReaderPage(core: core, documentID: doc)
                } label: {
                    resultLabel(item, detail: collectionText("import.existing", name))
                }
            } else {
                preconditionFailure("A skipped duplicate must include the existing document")
            }
        default:
            resultLabel(item, detail: statusMessage(for: item.outcome.status.code))
        }
    }

    private func resultLabel(_ item: ImportItem, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: item.relativePath)
            Text(verbatim: detail).font(.subheadline).foregroundStyle(.secondary)
        }
    }

    private func observe() async {
        let jobs = core.jobs()
        let events = jobs.watchJob(id: id).events()
        failure = nil
        do {
            var current = try await jobs.getJob(id: id)
            try Task.checkCancellation()
            job = current
            if collectionIsPending(current.state.status) {
                for try await event in events {
                    try Task.checkCancellation()
                    switch event {
                    case .stateChanged(let state):
                        current.state = state
                    case .progressChanged(let progress):
                        current.progress = progress
                    case .importItemDone(let item):
                        items.append(item)
                    @unknown default:
                        break
                    }
                    job = current
                }
                try Task.checkCancellation()
            }
            let result = try await jobs.jobResult(id: id)
            try Task.checkCancellation()
            guard case .import(let finished) = result else {
                preconditionFailure("An import job returned a non-import result")
            }
            items = finished
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func cancel() async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            try await core.jobs().cancelJob(id: id)
        } catch {
            actionFailure = pageError(error)
        }
    }

    private func dismissResult() async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            try await core.jobs().dismissJob(id: id)
            dismiss()
        } catch {
            actionFailure = pageError(error)
        }
    }

    private enum OutcomeGroup: CaseIterable {
        case added
        case skipped
        case failed
        case interrupted
        case unprocessed
        case pending
        case completed
        case other

        init(code: UInt32) {
            switch code {
            case 20000: self = .added
            case 20800: self = .skipped
            case 41000: self = .interrupted
            case 49901: self = .unprocessed
            default:
                switch code / 10_000 {
                case 1: self = .pending
                case 2: self = .completed
                case 4, 5: self = .failed
                default: self = .other
                }
            }
        }

        var key: String {
            switch self {
            case .added: "import.added"
            case .skipped: "import.skipped"
            case .failed: "import.failed"
            case .interrupted: "import.interrupted"
            case .unprocessed: "import.unprocessed"
            case .pending: "import.pending"
            case .completed: "import.completed"
            case .other: "import.other"
            }
        }
    }
}
