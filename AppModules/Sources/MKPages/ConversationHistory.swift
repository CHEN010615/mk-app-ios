import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

struct HistoryPage: View {
    @Environment(ProviderStore.self) private var providers
    let core: Core
    @State private var entries: [Entry]?
    @State private var cursor: String?
    @State private var loading = false
    @State private var request = 0
    @State private var failure: Status?
    @State private var toDelete: Entry?
    @State private var deleting = false

    var body: some View {
        List {
            if let failure {
                Text(verbatim: statusMessage(for: failure.code))
                    .foregroundStyle(.secondary)
            }
            if let entries {
                if entries.isEmpty, cursor == nil {
                    ContentUnavailableView(conversationText("history.empty"), systemImage: "clock.arrow.circlepath")
                }
                ForEach(entries) { entry in
                    destination(for: entry)
                        .swipeActions(allowsFullSwipe: false) {
                            Button(conversationText("history.delete"), role: .destructive) {
                                toDelete = entry
                            }
                        }
                }
                if let cursor {
                    Button(conversationText("history.more")) {
                        Task { await fetch(after: cursor) }
                    }
                    .disabled(loading)
                    .accessibilityIdentifier("history.more")
                }
            } else if failure == nil {
                ProgressView()
            } else if failure?.retryable == true {
                Button(conversationText("conversation.retry-load")) { Task { await fetch() } }
            }
        }
        .disabled(deleting)
        .navigationTitle(conversationText("history.title"))
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            conversationText("history.confirm-delete"),
            isPresented: confirmingDeletion,
            titleVisibility: .visible,
            presenting: toDelete
        ) { entry in
            Button(conversationText("history.delete"), role: .destructive) {
                Task { await delete(entry) }
            }
            Button(conversationText("conversation.cancel"), role: .cancel) {}
        }
        .task { await observe() }
        .refreshable { await fetch() }
    }

    private var confirmingDeletion: Binding<Bool> {
        Binding(get: { toDelete != nil }, set: { if !$0 { toDelete = nil } })
    }

    @ViewBuilder
    private func destination(for entry: Entry) -> some View {
        switch entry {
        case let .chat(chat):
            NavigationLink {
                ConversationPage(core: core, providers: providers, chatID: chat.id)
            } label: {
                row(
                    title: chat.title.isEmpty ? conversationText("conversation.new") : chat.title,
                    library: chat.libraryName,
                    kind: providers.model(chat.model) == nil
                        ? conversationText("conversation.removed-model") : conversationText("history.online"),
                    symbol: "bubble.left.and.bubble.right"
                )
            }
            .accessibilityIdentifier("history.chat")
        case let .search(search):
            NavigationLink {
                ConversationSavedSearch(core: core, id: search.id)
            } label: {
                row(
                    title: search.query,
                    library: search.libraryName,
                    kind: conversationText("history.offline"),
                    symbol: "magnifyingglass"
                )
            }
            .accessibilityIdentifier("history.search")
        }
    }

    private func row(title: String, library: String, kind: String, symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title).font(.headline)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        Text(kind)
                        Text(verbatim: library)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(kind)
                        Text(verbatim: library)
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .padding(.vertical, 4)
        } icon: {
            Image(systemName: symbol).foregroundStyle(.secondary)
        }
    }

    private func observe() async {
        let changes = core.watchChanges().events()
        await fetch()
        do {
            for try await change in changes {
                if case .history = change { await fetch() }
            }
        } catch {
            if !Task.isCancelled { failure = pageError(error) }
        }
    }

    private func fetch(after cursor: String? = nil) async {
        if cursor != nil && loading { return }
        request += 1
        let currentRequest = request
        loading = true
        failure = nil
        defer { if request == currentRequest { loading = false } }
        do {
            let page = try await core.history().listHistory(page: PageRequest(cursor: cursor, limit: 20))
            guard !Task.isCancelled, currentRequest == request else { return }
            let pageEntries = page.items.compactMap(Entry.init)
            if cursor == nil {
                entries = pageEntries
            } else {
                precondition(entries != nil, "A history cursor requires an existing page")
                entries?.append(contentsOf: pageEntries)
            }
            self.cursor = page.nextCursor
        } catch {
            if !Task.isCancelled, request == currentRequest { failure = pageError(error) }
        }
    }

    private func delete(_ entry: Entry) async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        do {
            switch entry {
            case let .chat(chat):
                providers.cancelPreparation(chatID: chat.id)
                try await core.history().deleteChat(id: chat.id)
            case let .search(search): try await core.history().deleteSearch(id: search.id)
            }
            await fetch()
        } catch {
            failure = pageError(error)
        }
    }

    private enum Entry: Identifiable {
        case chat(ChatSummary)
        case search(SearchSummary)

        enum ID: Hashable {
            case chat(String)
            case search(String)
        }

        var id: ID {
            switch self {
            case let .chat(chat): .chat(chat.id)
            case let .search(search): .search(search.id)
            }
        }

        init?(_ item: HistoryItem) {
            switch item {
            case let .chat(chat): self = .chat(chat)
            case let .search(search): self = .search(search)
            @unknown default: return nil
            }
        }
    }
}

private struct ConversationSavedSearch: View {
    let core: Core
    let id: String
    @State private var record: SearchRecord?
    @State private var failure: Status?

    var body: some View {
        Group {
            if let record {
                SearchResultsPage(core: core, record: record)
            } else if let failure {
                VStack(spacing: 12) {
                    Text(verbatim: statusMessage(for: failure.code))
                        .foregroundStyle(.secondary)
                    if failure.retryable {
                        Button(conversationText("conversation.retry-load")) { Task { await load() } }
                    }
                }
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            record = try await core.history().getSearch(id: id)
            failure = nil
        } catch {
            failure = pageError(error)
        }
    }
}
