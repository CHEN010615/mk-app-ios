import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

struct CollectionPage: View {
    let core: Core
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource

    @State private var pager: CollectionDocumentPager
    @State private var selectedGroup: String?
    @State private var section = Section.documents

    private enum Section { case documents, libraries }

    init(
        core: Core,
        fileSource: @escaping (URL) -> any FileSource,
        folderSource: @escaping (URL) -> any FolderSource
    ) {
        self.core = core
        self.fileSource = fileSource
        self.folderSource = folderSource
        _pager = State(initialValue: CollectionDocumentPager(core: core))
    }

    var body: some View {
        VStack(spacing: 0) {
            WorkspacePicker(title: pageText("tab.collection"), selection: $section, choices: [
                (collectionText("documents.title"), .documents),
                (collectionText("libraries.title"), .libraries)
            ])
            .accessibilityIdentifier("collection.section")
            .padding(.horizontal)
            .padding(.vertical, 8)

            switch section {
            case .documents:
                DocumentsPage(
                    core: core, fileSource: fileSource, folderSource: folderSource,
                    pager: pager, selectedGroup: $selectedGroup
                )
            case .libraries:
                LibrariesPage(core: core)
            }
        }
        .navigationTitle(pageText("tab.collection"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct DocumentsPage: View {
    let core: Core
    let fileSource: (URL) -> any FileSource
    let folderSource: (URL) -> any FolderSource
    let pager: CollectionDocumentPager
    @Binding var selectedGroup: String?
    @State private var groups: [DocGroup]?
    @State private var imports: [JobInfo] = []
    @State private var sheet: Sheet?
    @State private var deleting: MKCore.Document?
    @State private var failure: Status?
    @State private var actionFailure: Status?

    private enum Sheet: Identifiable {
        case imports(String?)
        case groups
        case rename(MKCore.Document)
        case move(MKCore.Document)

        var id: String {
            switch self {
            case .imports: "imports"
            case .groups: "groups"
            case .rename(let document): "rename-\(document.id)"
            case .move(let document): "move-\(document.id)"
            }
        }
    }

    private var query: DocumentQuery {
        DocumentQuery(groupId: selectedGroup, nameContains: nil, sort: .importedAtDesc)
    }

    var body: some View {
        List {
            if let groups {
                Picker(collectionText("documents.group"), selection: $selectedGroup) {
                    Text(collectionText("groups.all")).tag(String?.none)
                    ForEach(groups, id: \.id) { group in
                        Text(verbatim: collectionGroupName(group)).tag(Optional(group.id))
                    }
                }
                .accessibilityIdentifier("documents.group")
            }
            if let failure {
                CollectionFailure(status: failure) { Task { await refresh() } }
            }
            if let actionFailure { CollectionFailure(status: actionFailure) }
            if !imports.isEmpty {
                Section(collectionText("documents.imports")) {
                    ForEach(imports, id: \.id) { job in
                        NavigationLink {
                            ImportJobPage(core: core, id: job.id, reselect: presentImport)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(importTitle(for: job))
                                Text(verbatim: statusMessage(for: job.state.status.code))
                                    .foregroundStyle(.secondary)
                                    .font(.subheadline)
                                Text(Date(timeIntervalSince1970: Double(job.createdAt) / 1000), format: .dateTime.month().day().hour().minute())
                                    .foregroundStyle(.secondary)
                                    .font(.caption)
                            }
                        }
                    }
                }
            }
            if let items = pager.items {
                if items.isEmpty {
                    CollectionEmpty(title: collectionText("documents.empty"), icon: "doc")
                }
                ForEach(items, id: \.id) { document in
                    NavigationLink {
                        PDFReaderPage(core: core, documentID: document.id)
                    } label: {
                        documentLabel(document)
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        Button(role: .destructive) { deleting = document } label: {
                            Label(collectionText("common.delete"), systemImage: "trash")
                        }
                        Button { sheet = .rename(document) } label: {
                            Label(collectionText("common.rename"), systemImage: "pencil")
                        }
                        Button { sheet = .move(document) } label: {
                            Label(collectionText("documents.move"), systemImage: "folder")
                        }
                    }
                    .contextMenu {
                        Button(collectionText("common.rename")) { sheet = .rename(document) }
                        Button(collectionText("documents.move")) { sheet = .move(document) }
                        Button(collectionText("common.delete"), role: .destructive) { deleting = document }
                    }
                }
            }
            if let failure = pager.failure {
                CollectionFailure(status: failure) { Task { await pager.reload(query) } }
            }
            if pager.isLoading {
                ProgressView()
            } else if pager.nextCursor != nil {
                Button(collectionText("common.load-more")) { Task { await pager.loadMore() } }
            }
        }
        .listStyle(.plain)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { sheet = .groups } label: {
                    Label(collectionText("groups.manage"), systemImage: "folder")
                }
                .accessibilityIdentifier("documents.groups")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { presentImport(nil) } label: {
                    Label(collectionText("documents.import"), systemImage: "plus")
                }
                .accessibilityIdentifier("documents.import")
                .disabled(groups == nil)
            }
        }
        .task(id: selectedGroup) { await observe() }
        .refreshable { await refresh() }
        .sheet(item: $sheet) { selection in
            switch selection {
            case .imports(let groupID):
                ImportPage(core: core, fileSource: fileSource, folderSource: folderSource, initialGroupID: groupID)
            case .groups:
                GroupsPage(core: core)
            case .rename(let document):
                CollectionNameEditor(title: collectionText("documents.rename"), name: document.name) { name in
                    _ = try await core.documents().renameDocument(id: document.id, name: name)
                }
            case .move(let document):
                MoveDocumentPage(core: core, document: document)
            }
        }
        .confirmationDialog(
            collectionText("documents.delete"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible,
            presenting: deleting
        ) { document in
            Button(collectionText("common.delete"), role: .destructive) {
                Task {
                    actionFailure = nil
                    do { try await core.documents().deleteDocuments(ids: [document.id]) }
                    catch { actionFailure = pageError(error) }
                }
            }
        } message: { document in
            Text(collectionText("documents.delete-message", document.name))
        }
    }

    private func documentLabel(_ document: MKCore.Document) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: document.name).font(.headline)
            HStack {
                Text(collectionText("documents.page-count", document.pageCount))
                Text(
                    Date(timeIntervalSince1970: Double(document.importedAt) / 1000),
                    format: .dateTime.year().month().day()
                )
                CollectionEmbeddingLabel(embedding: document.embedding)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }

    private func presentImport(_ groupID: String?) {
        sheet = .imports(groupID)
    }

    private func importTitle(for job: JobInfo) -> String {
        if case .import(let id) = job.kind, let group = groups?.first(where: { $0.id == id }) {
            return collectionText("import.task-group", collectionGroupName(group))
        }
        return collectionText("import.task")
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await refresh()
        do {
            for try await change in changes {
                try Task.checkCancellation()
                do {
                    switch change {
                    case .documents:
                        await pager.reload(query)
                    case .groups:
                        try await reloadGroups()
                    case .jobs:
                        try await reloadJobs()
                    default:
                        break
                    }
                } catch is CancellationError {
                    return
                } catch {
                    failure = pageError(error)
                }
            }
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func refresh() async {
        failure = nil
        do {
            try await reloadGroups()
            try await reloadJobs()
            await pager.reload(query)
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func reloadGroups() async throws {
        let updated = try await core.groups().listGroups()
        try Task.checkCancellation()
        groups = updated
        if let selectedGroup, !updated.contains(where: { $0.id == selectedGroup }) {
            self.selectedGroup = nil
        }
    }

    private func reloadJobs() async throws {
        let updated = try await core.jobs().listJobs()
        try Task.checkCancellation()
        imports = updated.filter {
            if case .import = $0.kind { return true }
            return false
        }
    }
}

private struct GroupsPage: View {
    @Environment(\.dismiss) private var dismiss
    let core: Core
    @State private var groups: [DocGroup]?
    @State private var editing: EditGroup?
    @State private var deleting: DocGroup?
    @State private var failure: Status?
    @State private var actionFailure: Status?

    private enum EditGroup: Identifiable {
        case create
        case rename(DocGroup)

        var id: String {
            switch self {
            case .create: "new"
            case .rename(let group): group.id
            }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    CollectionFailure(status: failure) { Task { await load() } }
                }
                if let actionFailure { CollectionFailure(status: actionFailure) }
                if let groups {
                    ForEach(groups, id: \.id) { group in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: collectionGroupName(group))
                            Text(collectionText("libraries.member-count", group.documentCount))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            if !group.isDefault {
                                Button(role: .destructive) { deleting = group } label: {
                                    Label(collectionText("common.delete"), systemImage: "trash")
                                }
                                Button { editing = .rename(group) } label: {
                                    Label(collectionText("common.rename"), systemImage: "pencil")
                                }
                            }
                        }
                        .contextMenu {
                            if !group.isDefault {
                                Button(collectionText("common.rename")) { editing = .rename(group) }
                                Button(collectionText("common.delete"), role: .destructive) { deleting = group }
                            }
                        }
                    }
                } else if failure == nil {
                    ProgressView()
                }
            }
            .navigationTitle(collectionText("groups.title"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(collectionText("common.close")) { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button { editing = .create } label: {
                        Label(collectionText("groups.create"), systemImage: "plus")
                    }
                    .accessibilityIdentifier("groups.create")
                }
            }
            .task { await observe() }
            .refreshable { await load() }
            .sheet(item: $editing) { entry in
                switch entry {
                case .create:
                    CollectionNameEditor(title: collectionText("groups.create"), name: "") { name in
                        _ = try await core.groups().createGroup(name: name)
                    }
                case .rename(let group):
                    CollectionNameEditor(title: collectionText("groups.rename"), name: group.name) { name in
                        _ = try await core.groups().renameGroup(id: group.id, name: name)
                    }
                }
            }
            .confirmationDialog(
                collectionText("groups.delete"),
                isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                titleVisibility: .visible,
                presenting: deleting
            ) { group in
                Button(collectionText("common.delete"), role: .destructive) {
                    Task {
                        actionFailure = nil
                        do { try await core.groups().deleteGroup(id: group.id) }
                        catch { actionFailure = pageError(error) }
                    }
                }
            } message: { group in
                Text(collectionText("groups.delete-message", group.name))
            }
        }
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await load()
        do {
            for try await change in changes {
                if case .groups = change { await load() }
                if case .documents = change { await load() }
            }
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func load() async {
        do {
            let updated = try await core.groups().listGroups()
            try Task.checkCancellation()
            groups = updated
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }
}

private struct MoveDocumentPage: View {
    @Environment(\.dismiss) private var dismiss
    let core: Core
    let document: MKCore.Document
    @State private var groups: [DocGroup]?
    @State private var failure: Status?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    if groups == nil {
                        CollectionFailure(status: failure) { Task { await load() } }
                    } else {
                        CollectionFailure(status: failure)
                    }
                }
                if let groups {
                    ForEach(groups, id: \.id) { group in
                        Button {
                            Task { await move(to: group.id) }
                        } label: {
                            HStack {
                                Text(verbatim: collectionGroupName(group))
                                Spacer()
                                if group.id == document.groupId { Image(systemName: "checkmark") }
                            }
                        }
                        .disabled(saving || group.id == document.groupId)
                    }
                } else if failure == nil {
                    ProgressView()
                }
            }
            .navigationTitle(collectionText("documents.move"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(collectionText("common.cancel")) { dismiss() }.disabled(saving)
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        do {
            let updated = try await core.groups().listGroups()
            try Task.checkCancellation()
            groups = updated
            failure = nil
        } catch is CancellationError {
            return
        } catch {
            failure = pageError(error)
        }
    }

    private func move(to id: String) async {
        saving = true
        failure = nil
        defer { saving = false }
        do {
            try await core.documents().moveDocuments(ids: [document.id], groupId: id)
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}

struct CollectionEmbeddingLabel: View {
    let embedding: EmbeddingState

    var body: some View {
        switch embedding.status.code {
        case 10000:
            Text(collectionText("embedding.not-started"))
        case 20000:
            Text(collectionText("embedding.ready"))
        case 10200:
            if let done = embedding.doneChunks, let total = embedding.totalChunks {
                Text(collectionText("embedding.progress", Int64(done), Int64(total)))
            } else {
                preconditionFailure("Running embedding must contain chunk progress")
            }
        default:
            Text(verbatim: statusMessage(for: embedding.status.code))
        }
    }
}
