import Foundation
import MKCore
#if MK_REAL_CORE
import MKRealCoreAdapters
#else
import MKCoreAdapters
#endif
import SwiftUI

struct AskPage: View {
    private enum Mode { case offline, online }

    @State private var mode = Mode.offline
    @State private var creatingChat = false
    let core: Core
    @State private var libraries: [LibrarySummary] = []
    @State private var libraryID: String?
    @State private var query = ""
    @State private var result: SearchResult?
    @State private var hits: [Hit?] = []
    @State private var snapshotError: Status?
    @State private var searching = false
    @State private var listLoaded = false
    @State private var listError: Status?
    @State private var searchError: Status?
    @FocusState private var keyboard: Bool

    private var enteredQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSearch: Bool { libraryID != nil && !enteredQuery.isEmpty && !searching }

    var body: some View {
        VStack(spacing: 0) {
            WorkspacePicker(title: pageText("tab.ask"), selection: $mode, choices: [
                (pageText("search.title"), .offline),
                (pageText("ask.online"), .online)
            ])
            .disabled(creatingChat)
            .accessibilityIdentifier("ask.mode")
            .padding(.horizontal)
            .padding(.vertical, 8)

            switch mode {
            case .offline: localSearch
            case .online: ChatsPage(core: core, creating: $creatingChat)
            }
        }
        .navigationTitle(pageText("tab.ask"))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: mode) { keyboard = false }
    }

    private var localSearch: some View {
        List {
            Section {
                if let listError {
                    SearchFailure(status: listError) { Task { await loadLibraries() } }
                } else if !listLoaded {
                    ProgressView()
                } else if libraries.isEmpty {
                    Label(pageText("search.no-library"), systemImage: "square.stack.3d.up")
                } else {
                    Picker(pageText("search.library"), selection: $libraryID) {
                        ForEach(libraries, id: \.id) { library in
                            Text(verbatim: library.name).tag(Optional(library.id))
                        }
                    }
                    .disabled(searching)
                    .accessibilityIdentifier("search.library")
                }
            }
            if searching {
                ProgressView(pageText("search.running"))
            } else if let searchError {
                SearchFailure(status: searchError) { Task { await submit() } }
                if searchError.code == 40001 {
                    Text(pageText("search.empty-library")).foregroundStyle(.secondary)
                }
            } else if let result {
                Text(verbatim: result.query)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                if result.coverage.semanticDocs < result.coverage.totalDocs {
                    SearchCoverageNotice(core: core).id(result.searchId)
                }
                Section(pageText("search.hits")) {
                    if let snapshotError {
                        SearchFailure(status: snapshotError) { Task { await refreshHits() } }
                    } else if hits.isEmpty {
                        ContentUnavailableView(pageText("search.no-hits"), systemImage: "text.magnifyingglass")
                    }
                    ForEach(Array(hits.enumerated()), id: \.offset) { _, hit in
                        SearchHitRow(core: core, hit: hit)
                    }
                }
            } else if libraryID != nil {
                Label(pageText("search.local"), systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(.primary.opacity(0.6))
            }
        }
        .listStyle(.plain)
        .safeAreaInset(edge: .bottom, spacing: 0) { composer }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: enteredQuery) { clearVisibleSearch() }
        .onChange(of: libraryID) { clearVisibleSearch() }
        .task {
            let changes = core.watchChanges().events()
            await loadLibraries()
            await refreshHits()
            do {
                for try await change in changes {
                    switch change {
                    case .libraries: await loadLibraries()
                    case .documents, .history: await refreshHits()
                    default: break
                    }
                }
            } catch {
                if !Task.isCancelled { listError = pageError(error) }
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 8) {
            DismissKeyboardButton(focused: $keyboard)
            TextField(pageText("search.prompt"), text: $query)
                .focused($keyboard)
                .submitLabel(.search)
                .onSubmit { if canSearch { Task { await submit() } } }
                .accessibilityIdentifier("search.query")
                .padding(.leading, 14)
                .frame(minHeight: 44)
            Button(pageText("search.submit")) { Task { await submit() } }
                .foregroundStyle(canSearch ? Color(uiColor: .systemBackground) : .secondary)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.capsule)
                .controlSize(.large)
                .fixedSize()
                .accessibilityIdentifier("search.submit")
                .disabled(!canSearch)
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(uiColor: .systemBackground))
    }

    private func clearVisibleSearch() {
        result = nil
        hits.removeAll()
        snapshotError = nil
        searchError = nil
    }

    private func loadLibraries() async {
        do {
            let items = try await core.libraries().listLibraries()
            guard !Task.isCancelled else { return }
            libraries = items
            if !items.contains(where: { $0.id == libraryID }) { libraryID = items.first?.id }
            listLoaded = true
            listError = nil
        } catch {
            if !Task.isCancelled { listError = pageError(error) }
        }
    }

    private func refreshHits() async {
        guard let id = result?.searchId else { return }
        do {
            let record = try await core.history().getSearch(id: id)
            guard !Task.isCancelled, result?.searchId == id else { return }
            hits = record.hits
            snapshotError = nil
        } catch {
            guard !Task.isCancelled, result?.searchId == id else { return }
            let status = pageError(error)
            if status.code == 40400 {
                result = nil
            } else {
                hits = []
                snapshotError = status
            }
        }
    }

    private func submit() async {
        guard canSearch, let selected = libraryID else { return }
        let submitted = enteredQuery
        keyboard = false
        searching = true
        searchError = nil
        defer { searching = false }
        do {
            let response = try await core.search().search(libraryId: selected, query: submitted, limit: 20)
            if libraryID == selected, enteredQuery == submitted {
                result = response
                hits = response.hits.map(Optional.some)
                snapshotError = nil
            }
        } catch {
            if libraryID == selected, enteredQuery == submitted {
                searchError = pageError(error)
            }
        }
    }
}

private struct SearchCoverageNotice: View {
    let core: Core
    @State private var downloaded: Bool?
    @State private var failure: Status?

    var body: some View {
        Group {
            if let failure {
                SearchFailure(status: failure) { Task { await load() } }
            } else if let downloaded {
                Label(pageText(downloaded ? "search.partial" : "search.lexical"), systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task { await load() }
    }

    private func load() async {
        do {
            downloaded = try await core.embeddingModels().currentModel().download.status.code == 20000
            failure = nil
        } catch { failure = pageError(error) }
    }
}

struct SearchResultsPage: View {
    let core: Core
    let record: SearchRecord

    var body: some View {
        List {
            Section {
                Text(verbatim: record.summary.query)
                    .font(.title2.bold())
                    .accessibilityIdentifier("history.saved-query")
                Label(record.summary.libraryName, systemImage: "square.stack.3d.up").foregroundStyle(.secondary)
            }
            Section(pageText("search.hits")) {
                if record.hits.isEmpty {
                    Text(pageText("search.no-hits")).foregroundStyle(.secondary)
                }
                ForEach(Array(record.hits.enumerated()), id: \.offset) { _, hit in
                    SearchHitRow(core: core, hit: hit)
                }
            }
        }
        .navigationTitle(pageText("search.saved"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct SearchHitRow: View {
    let core: Core
    let hit: Hit?

    var body: some View {
        if let hit {
            link(to: hit)
        } else {
            Label(pageText("search.deleted"), systemImage: "doc.badge.minus")
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("search.deleted")
        }
    }

    private func link(to hit: Hit) -> some View {
        NavigationLink {
            PDFReaderPage(core: core, documentID: hit.docId, page: hit.location.page, rects: hit.location.rects)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: hit.docName).font(.headline)
                    .accessibilityIdentifier("search.hit-document")
                Text(String(format: pageText("reader.page"), hit.location.page + 1))
                    .font(.caption).foregroundStyle(.secondary)
                Text(highlightedSnippet(hit.snippet, ranges: hit.highlights))
                    .font(.body).lineSpacing(3)
            }
            .padding(.vertical, 6)
        }
        .accessibilityIdentifier("search.hit")
    }
}

func highlightedSnippet(_ snippet: String, ranges: [CharRange]) -> AttributedString {
    var attributed = AttributedString(snippet)
    for match in ranges {
        let offsets = NSRange(location: Int(match.start), length: Int(match.end - match.start))
        guard let indices = Range<AttributedString.Index>(offsets, in: attributed) else {
            preconditionFailure("Core supplied an invalid UTF-16 highlight")
        }
        attributed[indices].backgroundColor = .yellow.opacity(0.38)
    }
    return attributed
}

struct SearchFailure: View {
    let status: Status
    let retry: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(statusMessage(for: status.code), systemImage: "exclamationmark.circle")
            if status.retryable {
                Button(pageText("action.retry"), action: retry)
            }
        }
    }
}
