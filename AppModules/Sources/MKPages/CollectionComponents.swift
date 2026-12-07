import MKCore
import SwiftUI

func collectionText(_ key: String) -> String {
    String(localized: String.LocalizationValue(key), table: "Collections", bundle: .module)
}

func collectionText(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: collectionText(key), locale: .current, arguments: arguments)
}

func collectionGroupName(_ group: DocGroup) -> String {
    group.isDefault ? collectionText("groups.default") : group.name
}

func collectionIsPending(_ status: Status) -> Bool {
    status.code / 10_000 == 1
}

struct CollectionFailure: View {
    let status: Status
    var retry: (() -> Void)?

    var body: some View {
        Text(verbatim: statusMessage(for: status.code))
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("collection-error")
        if status.retryable, let retry {
            Button(collectionText("common.retry"), action: retry)
        }
    }
}

struct CollectionEmpty: View {
    let title: String
    let icon: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon)
                .font(.system(size: 38, weight: .light))
                .padding(22)
                .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 22))
                .accessibilityHidden(true)
            Text(title).font(.title3.bold())
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .listRowSeparator(.hidden)
    }
}

struct CollectionNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var saving = false
    @State private var failure: Status?
    let title: String
    let save: (String) async throws -> Void

    init(title: String, name: String, save: @escaping (String) async throws -> Void) {
        self.title = title
        self.save = save
        _name = State(initialValue: name)
    }

    private var enteredName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                TextField(collectionText("common.name"), text: $name)
                    .accessibilityIdentifier("collection-name")
                if let failure { CollectionFailure(status: failure) }
            }
            .disabled(saving)
            .interactiveDismissDisabled(saving)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(collectionText("common.cancel")) { dismiss() }.disabled(saving)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(collectionText("common.save")) { Task { await commit() } }
                        .disabled(enteredName.isEmpty || saving)
                        .accessibilityIdentifier("collection-save")
                }
            }
        }
    }

    private func commit() async {
        saving = true
        defer { saving = false }
        do {
            try await save(enteredName)
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}

@MainActor
@Observable
final class CollectionDocumentPager {
    private(set) var items: [MKCore.Document]?
    private(set) var nextCursor: String?
    private(set) var isLoading = false
    private(set) var failure: Status?

    private let documents: DocumentService
    private let pageSize: Int32 = 20
    private var query: DocumentQuery?
    private var request = 0

    init(core: Core) { documents = core.documents() }

    func reload(_ query: DocumentQuery) async {
        let sameQuery = self.query == query
        let visibleCount = sameQuery ? items?.count ?? 0 : 0
        self.query = query
        if !sameQuery {
            items = nil
            nextCursor = nil
        }
        request += 1
        let activeRequest = request
        isLoading = true
        failure = nil
        defer { if request == activeRequest { isLoading = false } }

        do {
            let targetCount = max(visibleCount, Int(pageSize))
            var page = try await documents.listDocuments(
                query: query,
                page: PageRequest(cursor: nil, limit: Int32(min(targetCount, 200)))
            )
            var loaded = page.items
            while loaded.count < targetCount, let cursor = page.nextCursor {
                try Task.checkCancellation()
                guard request == activeRequest else { return }
                page = try await documents.listDocuments(
                    query: query,
                    page: PageRequest(cursor: cursor, limit: Int32(min(targetCount - loaded.count, 200)))
                )
                loaded.append(contentsOf: page.items)
            }
            try Task.checkCancellation()
            guard request == activeRequest else { return }
            items = loaded
            nextCursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard request == activeRequest else { return }
            failure = pageError(error)
        }
    }

    func loadMore() async {
        guard !isLoading, let query, let cursor = nextCursor, let items else { return }
        let activeRequest = request
        isLoading = true
        failure = nil
        defer { if request == activeRequest { isLoading = false } }
        do {
            let page = try await documents.listDocuments(query: query, page: PageRequest(cursor: cursor, limit: pageSize))
            try Task.checkCancellation()
            guard request == activeRequest else { return }
            self.items = items + page.items
            nextCursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard request == activeRequest else { return }
            failure = pageError(error)
        }
    }
}

struct CollectionProgressView: View {
    let done: Int64
    let total: Int64

    var body: some View {
        if total > 0 {
            ProgressView(value: Double(done), total: Double(total)) {
                Text(collectionText("common.progress", done, total)).monospacedDigit()
            }
        } else {
            ProgressView()
        }
    }
}
