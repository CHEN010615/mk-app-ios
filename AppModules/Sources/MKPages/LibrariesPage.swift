import MKCore
import MKCoreAdapters
import SwiftUI

#if DEBUG && targetEnvironment(simulator)
private struct EmbeddingRetryUITestKey: EnvironmentKey {
    static let defaultValue: (@MainActor @Sendable (String?) -> Void)? = nil
}

public extension EnvironmentValues {
    var observeEmbeddingRetryForUITest: (@MainActor @Sendable (String?) -> Void)? {
        get { self[EmbeddingRetryUITestKey.self] }
        set { self[EmbeddingRetryUITestKey.self] = newValue }
    }
}
#endif

public struct LibrariesPage: View {
    let core: Core
    @State private var summaries: [LibrarySummary]?
    @State private var jobs: [JobInfo] = []
    @State private var failure: Status?
    @State private var creating = false
    @State private var newLibraryID: String?
    @State private var destinationAfterCreation: String?

    public init(core: Core) {
        self.core = core
    }

    public var body: some View {
        List {
            ForEach(jobs, id: \.id) { job in
                LibraryWorkProgress(jobs: core.jobs(), initial: job)
            }
            if let failure { CollectionFailure(status: failure) { Task { await load() } } }
            if let summaries {
                if summaries.isEmpty {
                    CollectionEmpty(title: collectionText("libraries.empty"), icon: "square.stack")
                }
                ForEach(summaries, id: \.id) { library in
                    NavigationLink {
                        LibraryDetailPage(core: core, id: library.id)
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: library.name).font(.headline)
                            Text(collectionText("libraries.member-count", library.memberCount))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            CollectionLibraryStatus(state: library.status)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 5)
                    }
                    .accessibilityIdentifier("libraries.row.\(library.id)")
                }
            } else if failure == nil {
                ProgressView()
            }
        }
        .listStyle(.plain)
        .navigationTitle(collectionText("libraries.title"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { creating = true } label: {
                    Label(collectionText("libraries.create"), systemImage: "plus")
                }
                .accessibilityIdentifier("libraries.create")
            }
        }
        .sheet(isPresented: $creating, onDismiss: openCreatedLibrary) {
            LibraryEditor(core: core, mode: .create) { change in
                destinationAfterCreation = change.library.id
            }
        }
        .navigationDestination(item: $newLibraryID) { id in
            LibraryDetailPage(core: core, id: id)
        }
        .task { await observe() }
        .refreshable { await load() }
    }

    private func openCreatedLibrary() {
        if let destinationAfterCreation {
            newLibraryID = destinationAfterCreation
            self.destinationAfterCreation = nil
        }
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await load()
        do {
            for try await change in changes {
                switch change {
                case .libraries, .documents, .jobs:
                    await load()
                default:
                    break
                }
            }
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func load() async {
        do {
            let libraries = try await core.libraries().listLibraries()
            let jobs = try await libraryWork(in: core.jobs())
            try Task.checkCancellation()
            summaries = libraries
            self.jobs = jobs
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }
}

extension LibraryDetail {
    var canRetryFailedMembers: Bool { summary.status.status.code == 20600 }
}

private struct LibraryDetailPage: View {
    @Environment(\.dismiss) private var dismiss
    #if DEBUG && targetEnvironment(simulator)
    @Environment(\.observeEmbeddingRetryForUITest) private var observeEmbeddingRetry
    #endif
    let core: Core
    let id: String

    @State private var detail: LibraryDetail?
    @State private var jobs: [JobInfo] = []
    @State private var failure: Status?
    @State private var actionFailure: Status?
    @State private var editing: Edit?
    @State private var removing: LibraryMember?
    @State private var confirmingDelete = false
    @State private var working = false

    private enum Edit: String, Identifiable {
        case add
        case rename
        var id: Self { self }
    }

    var body: some View {
        List {
            ForEach(jobs, id: \.id) { job in
                LibraryWorkProgress(jobs: core.jobs(), initial: job)
            }
            if let failure { CollectionFailure(status: failure) { Task { await load() } } }
            if let actionFailure { CollectionFailure(status: actionFailure) }
            if let detail {
                Section {
                    CollectionLibraryStatus(state: detail.summary.status)
                    if detail.canRetryFailedMembers {
                        Button(collectionText("libraries.retry")) {
                            Task {
                                await change {
                                    let retried = try await core.libraries().retryFailed(id: id)
                                    #if DEBUG && targetEnvironment(simulator)
                                    observeEmbeddingRetry?(retried.embedJob)
                                    #else
                                    _ = retried
                                    #endif
                                }
                            }
                        }
                        .disabled(working)
                    }
                }
                if detail.members.isEmpty {
                    CollectionEmpty(title: collectionText("libraries.no-members"), icon: "doc.on.doc")
                }
                let failures = detail.members.filter { memberFailed($0) }
                if !failures.isEmpty {
                    Section(collectionText("libraries.failed")) {
                        ForEach(failures, id: \.docId) { memberRow($0) }
                    }
                }
                Section(collectionText("libraries.members")) {
                    ForEach(detail.members.filter { !memberFailed($0) }, id: \.docId) { memberRow($0) }
                }
            } else if failure == nil {
                ProgressView()
            }
        }
        .navigationTitle(detail?.summary.name ?? collectionText("libraries.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button(collectionText("libraries.add"), systemImage: "plus") { editing = .add }
                    Button(collectionText("common.rename"), systemImage: "pencil") { editing = .rename }
                    Button(collectionText("libraries.delete"), systemImage: "trash", role: .destructive) {
                        confirmingDelete = true
                    }
                } label: {
                    Label(collectionText("common.actions"), systemImage: "ellipsis.circle")
                }
                .disabled(detail == nil || working)
            }
        }
        .sheet(item: $editing) { edit in
            if let detail {
                switch edit {
                case .add:
                    LibraryEditor(
                        core: core,
                        mode: .add(id, existing: Set(detail.members.map(\.docId)))
                    ) { _ in }
                case .rename:
                    CollectionNameEditor(title: collectionText("libraries.rename"), name: detail.summary.name) { name in
                        _ = try await core.libraries().renameLibrary(id: id, name: name)
                        await load()
                    }
                }
            }
        }
        .confirmationDialog(
            collectionText("libraries.remove"),
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button(collectionText("libraries.remove"), role: .destructive) {
                Task { await change { _ = try await core.libraries().removeMembers(id: id, docIds: [member.docId]) } }
            }
        } message: { member in
            Text(collectionText("libraries.remove-message", member.name))
        }
        .confirmationDialog(
            collectionText("libraries.delete"),
            isPresented: $confirmingDelete,
            titleVisibility: .visible,
            presenting: detail
        ) { _ in
            Button(collectionText("common.delete"), role: .destructive) { Task { await delete() } }
        } message: { detail in
            Text(collectionText("libraries.delete-message", detail.summary.name))
        }
        .task { await observe() }
        .refreshable { await load() }
    }

    private func memberFailed(_ member: LibraryMember) -> Bool {
        switch member.embedding.status.code / 10_000 {
        case 4, 5: true
        default: false
        }
    }

    private func memberRow(_ member: LibraryMember) -> some View {
        NavigationLink {
            PDFReaderPage(core: core, documentID: member.docId)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: member.name)
                CollectionEmbeddingLabel(embedding: member.embedding)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("libraries.member-status.\(member.embedding.status.code)")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { removing = member } label: {
                Label(collectionText("libraries.remove"), systemImage: "minus.circle")
            }
            .disabled(working)
        }
        .contextMenu {
            Button(collectionText("libraries.remove"), role: .destructive) { removing = member }
                .disabled(working)
        }
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await load()
        do {
            for try await change in changes {
                switch change {
                case .libraries, .documents, .jobs:
                    await load()
                default:
                    break
                }
            }
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func load() async {
        do {
            let current = try await core.libraries().getLibrary(id: id)
            let jobs = try await libraryWork(in: core.jobs())
            try Task.checkCancellation()
            detail = current
            self.jobs = jobs
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func change(_ update: () async throws -> Void) async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            try await update()
            await load()
        } catch {
            actionFailure = pageError(error)
        }
    }

    private func delete() async {
        working = true
        actionFailure = nil
        defer { working = false }
        do {
            try await core.libraries().deleteLibrary(id: id)
            dismiss()
        } catch {
            actionFailure = pageError(error)
        }
    }
}

private struct CollectionLibraryStatus: View {
    let state: LibraryStatus

    var body: some View {
        switch state.status.code {
        case 20000:
            Text(collectionText("libraries.ready"))
        case 10200:
            if let done = state.doneDocs, let total = state.totalDocs {
                VStack(alignment: .leading, spacing: 5) {
                    Text(collectionText("libraries.embedding"))
                    CollectionProgressView(done: Int64(done), total: Int64(total))
                }
            } else {
                preconditionFailure("A running library must contain document progress")
            }
        case 20600:
            if let failed = state.failedDocs {
                Text(collectionText("libraries.failed-count", failed))
            } else {
                preconditionFailure("A partial library failure must include a failed document count")
            }
        default:
            Text(verbatim: statusMessage(for: state.status.code))
        }
    }
}

private struct LibraryEditor: View {
    enum Mode {
        case create
        case add(String, existing: Set<String>)
    }

    @Environment(\.dismiss) private var dismiss
    let core: Core
    let mode: Mode
    let saved: (MembershipChange) -> Void
    @State private var pager: CollectionDocumentPager
    @State private var groups: [DocGroup]?
    @State private var selectedGroups: Set<String> = []
    @State private var selectedDocuments: Set<String> = []
    @State private var name = ""
    @FocusState private var nameFocused: Bool
    @State private var model: EmbeddingModelInfo?
    @State private var confirmingDownload = false
    @State private var working = false
    @State private var failure: Status?

    init(core: Core, mode: Mode, saved: @escaping (MembershipChange) -> Void) {
        self.core = core
        self.mode = mode
        self.saved = saved
        _pager = State(initialValue: CollectionDocumentPager(core: core))
    }

    private var query: DocumentQuery {
        DocumentQuery(groupId: nil, nameContains: nil, sort: .nameAsc)
    }

    private var title: String {
        switch mode {
        case .create: collectionText("libraries.create")
        case .add: collectionText("libraries.add")
        }
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSave: Bool {
        if working || (selectedGroups.isEmpty && selectedDocuments.isEmpty) { return false }
        if case .create = mode { return !trimmedName.isEmpty }
        return true
    }

    var body: some View {
        NavigationStack {
            Form {
                if case .create = mode {
                    TextField(collectionText("common.name"), text: $name)
                        .accessibilityIdentifier("libraryEditor.name")
                        .focused($nameFocused)
                        .submitLabel(.done)
                        .onSubmit { nameFocused = false }
                }
                if let failure { CollectionFailure(status: failure) }
                if let groups {
                    Section {
                        ForEach(groups, id: \.id) { group in
                            LibrarySelectionRow(title: collectionGroupName(group), selected: selection(group.id, values: $selectedGroups))
                            .disabled(group.documentCount == 0)
                        }
                    } header: {
                        Text(collectionText("libraries.select-groups"))
                    } footer: {
                        Text(collectionText("libraries.group-note"))
                    }
                }
                Section(collectionText("libraries.select-documents")) {
                    if let items = pager.items {
                        ForEach(items, id: \.id) { document in
                            let existing = alreadyMember(document.id)
                            LibrarySelectionRow(
                                title: document.name,
                                selected: existing ? .constant(true) : selection(document.id, values: $selectedDocuments)
                            )
                                .disabled(existing)
                                .accessibilityIdentifier("libraryEditor.document.\(document.id)")
                        }
                    }
                    if let failure = pager.failure {
                        CollectionFailure(status: failure) { Task { await pager.reload(query) } }
                    } else if pager.isLoading {
                        ProgressView()
                    } else if pager.nextCursor != nil {
                        Button(collectionText("common.load-more")) { Task { await pager.loadMore() } }
                    }
                }
            }
            .disabled(working)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(collectionText("common.cancel")) { dismiss() }.disabled(working)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(collectionText("common.save")) { Task { await verifyDownload() } }
                        .disabled(!canSave)
                        .accessibilityIdentifier("libraryEditor.save")
                }
            }
            .confirmationDialog(
                collectionText("libraries.download"),
                isPresented: $confirmingDownload,
                titleVisibility: .visible,
                presenting: model
            ) { _ in
                Button(collectionText("libraries.download-confirm")) { Task { await save() } }
                    .accessibilityIdentifier("libraryEditor.confirm-download")
            } message: { model in
                Text(collectionText(
                    "libraries.download-message",
                    model.name,
                    ByteCountFormatter.string(fromByteCount: model.downloadSize, countStyle: .file)
                ))
            }
            .task { await load() }
        }
        .interactiveDismissDisabled(working)
    }

    private func selection(_ id: String, values: Binding<Set<String>>) -> Binding<Bool> {
        Binding {
            values.wrappedValue.contains(id)
        } set: { selected in
            nameFocused = false
            if selected {
                values.wrappedValue.insert(id)
            } else {
                values.wrappedValue.remove(id)
            }
        }
    }

    private func alreadyMember(_ id: String) -> Bool {
        guard case .add(_, let existing) = mode else { return false }
        return existing.contains(id)
    }

    private func load() async {
        do {
            let loaded = try await core.groups().listGroups()
            try Task.checkCancellation()
            groups = loaded
            await pager.reload(query)
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func verifyDownload() async {
        working = true
        failure = nil
        defer { working = false }
        do {
            let current = try await core.embeddingModels().currentModel()
            if current.download.status.code == 10000 {
                model = current
                confirmingDownload = true
            } else {
                await save()
            }
        } catch {
            failure = pageError(error)
        }
    }

    private func save() async {
        working = true
        failure = nil
        defer { working = false }
        let members = selectedGroups.map { MemberSelection.group(id: $0) }
            + selectedDocuments.map { MemberSelection.document(id: $0) }
        do {
            let result: MembershipChange
            switch mode {
            case .create:
                result = try await core.libraries().createLibrary(name: trimmedName, selection: members)
            case .add(let id, _):
                result = try await core.libraries().addMembers(id: id, selection: members)
            }
            saved(result)
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}

private struct LibrarySelectionRow: View {
    let title: String
    @Binding var selected: Bool

    var body: some View {
        Button {
            selected.toggle()
        } label: {
            HStack {
                Text(verbatim: title)
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private func libraryWork(in jobs: JobService) async throws -> [JobInfo] {
    try await jobs.listJobs().filter {
        switch $0.kind {
        case .downloadModel: $0.state.status.code / 10_000 != 2
        case .embed: collectionIsPending($0.state.status)
        default: false
        }
    }
}

private struct LibraryWorkProgress: View {
    let jobs: JobService
    @State private var job: JobInfo
    @State private var failure: Status?
    @State private var dismissing = false

    init(jobs: JobService, initial: JobInfo) {
        self.jobs = jobs
        _job = State(initialValue: initial)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(collectionText(titleKey)).font(.headline)
            Text(verbatim: statusMessage(for: job.state.status.code))
                .font(.subheadline)
                .accessibilityIdentifier("libraries.job-status.\(job.state.status.code)")
            if collectionIsPending(job.state.status) {
                if job.progress.unit == .bytes && job.progress.total > 0 {
                    ProgressView(value: Double(job.progress.done), total: Double(job.progress.total)) {
                        Text(collectionText(
                            "libraries.download-count",
                            ByteCountFormatter.string(fromByteCount: job.progress.done, countStyle: .file),
                            ByteCountFormatter.string(fromByteCount: job.progress.total, countStyle: .file)
                        ))
                    }
                } else {
                    CollectionProgressView(done: job.progress.done, total: job.progress.total)
                }
                if let seconds = job.progress.etaSeconds {
                    Text(collectionText("common.eta", Duration.seconds(seconds).formatted(.units())))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                Button(collectionText("common.close")) { Task { await dismissJob() } }
                    .disabled(dismissing)
            }
            if let failure { CollectionFailure(status: failure) }
        }
        .task {
            do {
                for try await event in jobs.watchJob(id: job.id).events() {
                    switch event {
                    case .stateChanged(let state): job.state = state
                    case .progressChanged(let progress): job.progress = progress
                    default: break
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                failure = pageError(error)
            }
        }
    }

    private var titleKey: String {
        if case .downloadModel = job.kind { return "libraries.download-progress" }
        return "libraries.embedding-progress"
    }

    private func dismissJob() async {
        dismissing = true
        defer { dismissing = false }
        do {
            try await jobs.dismissJob(id: job.id)
        } catch {
            failure = pageError(error)
        }
    }
}
