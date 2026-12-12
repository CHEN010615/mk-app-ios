import MKCore
import MKCoreAdapters
import SwiftUI

func conversationText(_ key: String, _ arguments: CVarArg...) -> String {
    let text = String(localized: String.LocalizationValue(key), table: "Conversations", bundle: .module)
    return arguments.isEmpty ? text : String(format: text, locale: .current, arguments: arguments)
}

private struct ConversationFailure: View {
    let status: Status
    let inChat: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: statusMessage(for: status.code))
            if status.code == 40402 && inChat {
                Text(conversationText("conversation.switch-missing-model"))
            } else if status.code == 40402 || status.code == 40101 {
                Text(conversationText("conversation.configure"))
            } else if status.code == 40001 {
                Text(pageText("search.empty-library"))
            }
        }
        .font(.subheadline)
        .foregroundStyle(.secondary)
    }
}

struct ChatsPage: View {
    let core: Core
    @State private var libraries: [LibrarySummary]?
    @State private var selection: ChatSummary?
    @State private var failure: Status?
    @Binding var creating: Bool

    var body: some View {
        List {
            if let failure {
                ConversationFailure(status: failure, inChat: false)
            }
            if let libraries {
                if libraries.isEmpty {
                    ContentUnavailableView(pageText("search.no-library"), systemImage: "books.vertical")
                } else {
                    Section(conversationText("conversation.choose-library")) {
                        ForEach(libraries, id: \.id) { library in
                            Button {
                                guard !creating else { return }
                                creating = true
                                Task { await create(library) }
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "books.vertical")
                                        .foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(verbatim: library.name).font(.headline)
                                        Text(conversationText("conversation.documents", library.memberCount))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                        .accessibilityHidden(true)
                                }
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("conversation.library")
                        }
                    }
                }
            } else if failure == nil {
                ProgressView()
            } else if failure?.retryable == true {
                Button(conversationText("conversation.retry-load")) { Task { await load() } }
            }
        }
        .disabled(creating)
        .navigationDestination(item: $selection) { chat in
            ConversationPage(core: core, chatID: chat.id)
        }
        .task { await observeLibraries() }
        .refreshable { await load() }
    }

    private func observeLibraries() async {
        let changes = core.watchChanges().events()
        await load()
        do {
            for try await change in changes {
                if case .libraries = change { await load() }
            }
        } catch {
            if !Task.isCancelled { failure = pageError(error) }
        }
    }

    private func load() async {
        do {
            let fresh = try await core.libraries().listLibraries()
            guard !Task.isCancelled else { return }
            libraries = fresh
            failure = nil
        } catch {
            if !Task.isCancelled { failure = pageError(error) }
        }
    }

    private func create(_ library: LibrarySummary) async {
        failure = nil
        defer { creating = false }
        do {
            selection = try await core.chats().createChat(libraryId: library.id, model: nil)
        } catch {
            failure = pageError(error)
        }
    }
}

struct ConversationPage: View {
    @Environment(\.beginConversationAnswer) private var beginAnswer
    @FocusState private var questionFocused: Bool
    @State private var detail: ConversationDetail
    @State private var renaming = false
    @State private var title = ""
    @State private var pickingModel = false
    @State private var citedHit: Hit?

    init(core: Core, chatID: String) {
        _detail = State(initialValue: ConversationDetail(core: core, id: chatID))
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                if let chat = detail.chat {
                    transcript(chat)
                } else if detail.failure == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 180)
                } else if let failure = detail.failure {
                    VStack(spacing: 12) {
                        Text(verbatim: statusMessage(for: failure.code)).foregroundStyle(.secondary)
                        if failure.retryable {
                            Button(conversationText("conversation.retry-load")) { Task { await detail.attach() } }
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 180)
                }
            }
            .onChange(of: detail.submittedTurnID) { _, turnID in
                if let turnID { scroll.scrollTo(turnID, anchor: .top) }
            }
        }
        .background(Color(uiColor: .systemBackground))
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let chat = detail.chat, !chat.summary.readOnly {
                composer
            }
        }
        .navigationTitle(navigationTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let chat = detail.chat, !chat.summary.readOnly {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button(conversationText("conversation.choose-model"), systemImage: "cpu") {
                            pickingModel = true
                        }
                        .disabled(detail.isBusy)
                        Button(conversationText("conversation.rename"), systemImage: "pencil") {
                            title = chat.summary.title
                            renaming = true
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .accessibilityLabel(conversationText("conversation.actions"))
                    }
                }
            }
        }
        .alert(conversationText("conversation.rename"), isPresented: $renaming) {
            TextField(conversationText("conversation.title-field"), text: $title)
            Button(conversationText("conversation.cancel"), role: .cancel) {}
            Button(conversationText("conversation.save")) {
                Task { await detail.rename(title.trimmingCharacters(in: .whitespacesAndNewlines)) }
            }
            .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
        .alert(conversationText("conversation.consent-title"), isPresented: showingConsent, presenting: detail.consent) { request in
            Button(conversationText("conversation.cancel"), role: .cancel) {}
            Button(conversationText("conversation.consent-allow")) {
                detail.send(request, acknowledgingPrivacy: true, begin: beginAnswer)
            }
        } message: { _ in
            Text(conversationText("conversation.consent-message"))
        }
        .sheet(isPresented: $pickingModel) {
            if let chat = detail.chat {
                ConversationModelPicker(detail: detail, currentModel: chat.summary.model)
            }
        }
        .navigationDestination(item: $citedHit) { hit in
            PDFReaderPage(core: detail.core, documentID: hit.docId, page: hit.location.page, rects: hit.location.rects)
        }
        .task { await detail.attach() }
        .task { await detail.observeSourceChanges() }
    }

    private var navigationTitle: String {
        if let title = detail.chat?.summary.title, !title.isEmpty { return title }
        return conversationText("conversation.new")
    }

    private var showingConsent: Binding<Bool> {
        Binding(get: { detail.consent != nil }, set: { if !$0 { detail.consent = nil } })
    }

    private var composer: some View {
        @Bindable var detail = detail
        let question = detail.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let canSend = !question.isEmpty && !detail.isBusy
        return HStack(alignment: .bottom, spacing: 8) {
            DismissKeyboardButton(focused: $questionFocused)
            TextField(conversationText("conversation.question"), text: $detail.draft, axis: .vertical)
                .lineLimit(1...5)
                .focused($questionFocused)
                .padding(.leading, 14)
                .frame(minHeight: 44)
                .accessibilityIdentifier("conversation.question")

            if detail.live != nil {
                Button {
                    Task { await detail.stop() }
                } label: {
                    Image(systemName: "stop.fill").frame(width: 44, height: 44)
                }
                .foregroundStyle(Color(uiColor: .systemBackground))
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .accessibilityLabel(conversationText("conversation.stop"))
                .accessibilityIdentifier("conversation.stop")
            } else {
                Button {
                    questionFocused = false
                    detail.send(.question(question), begin: beginAnswer)
                } label: {
                    Image(systemName: "arrow.up").frame(width: 44, height: 44)
                }
                .foregroundStyle(canSend ? Color(uiColor: .systemBackground) : .secondary)
                .buttonStyle(.borderedProminent)
                .buttonBorderShape(.circle)
                .disabled(!canSend)
                .accessibilityLabel(conversationText("conversation.send"))
                .accessibilityIdentifier("conversation.send")
            }
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(.primary.opacity(0.12)) }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.regularMaterial)
    }

    private func transcript(_ chat: ChatDetail) -> some View {
        LazyVStack(alignment: .leading, spacing: 22) {
            Label(conversationText("conversation.library-title", chat.summary.libraryName), systemImage: "books.vertical")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if chat.summary.readOnly {
                Label(statusMessage(for: 40303), systemImage: "lock")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if chat.turns.isEmpty && detail.live == nil {
                Text(conversationText("conversation.empty"))
                    .font(.title3.weight(.semibold))
            }
            ForEach(chat.turns, id: \.id) { turn in
                if detail.live?.id != turn.id {
                    turnContent(
                        turnID: turn.id,
                        question: turn.question,
                        answer: turn.answer,
                        citations: turn.citations,
                        spans: turn.citationSpans
                    )
                    .id(turn.id)
                    if turn.status.status.code != 20000 && turn.status.status.code != 10200 {
                        ConversationFailure(status: turn.status.status, inChat: true)
                    }
                }
            }
            if let live = detail.live {
                turnContent(turnID: live.id, question: live.question, answer: live.answer, citations: live.citations, spans: [])
                    .id(live.id)
                ProgressView(conversationText("conversation.generating"))
                    .accessibilityIdentifier("conversation.generating")
            } else if detail.isBusy {
                ProgressView()
            } else if !chat.summary.readOnly, let last = chat.turns.last,
                      (40_000..<60_000).contains(last.status.status.code) {
                Button(conversationText("conversation.regenerate")) {
                    detail.send(.retryLast, begin: beginAnswer)
                }
            }
            if let failure = detail.failure {
                ConversationFailure(status: failure, inChat: true)
                if let request = detail.retryRequest, !detail.isBusy, !chat.summary.readOnly {
                    Button(conversationText("conversation.retry-answer")) {
                        detail.send(request, begin: beginAnswer)
                    }
                }
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func turnContent(turnID: String, question: String, answer: String, citations: [Citation], spans: [CitationSpan]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: question)
                .font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if !answer.isEmpty {
                Text(ConversationCitationText.answer(answer, references: citations, spans: spans))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("conversation.answer")
                    .environment(\.openURL, OpenURLAction { url in
                        if let index = Int32(url.lastPathComponent),
                           let hit = citations.first(where: { $0.index == index })?.source {
                            citedHit = hit
                            return .handled
                        }
                        return .discarded
                    })
            }
            ForEach(citations, id: \.index) { citation in
                if let source = citation.source {
                    Button {
                        citedHit = source
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(conversationText("conversation.reference", citation.index, source.docName))
                                .font(.subheadline.weight(.semibold))
                            Text(conversationText("conversation.page", source.location.page + 1))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(verbatim: source.snippet)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(3)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .padding(12)
                        .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("conversation.citation.\(turnID).\(citation.index)")
                } else {
                    Text(conversationText("conversation.reference", citation.index, conversationText("conversation.deleted-document")))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ConversationModelPicker: View {
    let detail: ConversationDetail
    let currentModel: ModelRef
    @Environment(\.dismiss) private var dismiss
    @State private var providers: [Provider]?
    @State private var failure: Status?
    @State private var saving = false

    var body: some View {
        NavigationStack {
            List {
                if let failure {
                    Text(verbatim: statusMessage(for: failure.code))
                        .foregroundStyle(.secondary)
                }
                if let providers {
                    if providers.isEmpty {
                        ContentUnavailableView(conversationText("conversation.no-model"), systemImage: "cpu")
                    }
                    ForEach(providers, id: \.id) { provider in
                        Section(provider.name) {
                            ForEach(provider.models, id: \.id) { model in
                                let selected = ModelRef(providerId: provider.id, modelId: model.id)
                                Button {
                                    Task { await save(selected) }
                                } label: {
                                    HStack {
                                        Text(verbatim: model.name)
                                        Spacer()
                                        if currentModel == selected { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                    }
                } else if failure == nil {
                    ProgressView()
                } else if failure?.retryable == true {
                    Button(conversationText("conversation.retry-load")) { Task { await load() } }
                }
            }
            .disabled(saving)
            .navigationTitle(conversationText("conversation.choose-model"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(conversationText("conversation.cancel")) { dismiss() }
                }
            }
            .task { await load() }
        }
        .interactiveDismissDisabled(saving)
    }

    private func load() async {
        do {
            providers = try await detail.core.providers().listProviders().filter { $0.hasApiKey && !$0.models.isEmpty }
            failure = nil
        } catch {
            failure = pageError(error)
        }
    }

    private func save(_ model: ModelRef) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await detail.switchModel(model)
            dismiss()
        } catch {
            failure = pageError(error)
        }
    }
}

private enum ConversationCitationText {
    static func answer(_ text: String, references: [Citation], spans: [CitationSpan]) -> AttributedString {
        let result = NSMutableAttributedString(string: text)
        for span in spans {
            if references.first(where: { $0.index == span.index })?.source != nil {
                let location = Int(span.range.start)
                let length = Int(span.range.end) - location
                let range = NSRange(location: location, length: length)
                precondition(location >= 0 && length > 0 && NSMaxRange(range) <= result.length,
                             "Citation span must lie inside the answer's UTF-16 range")
                guard let url = URL(string: "mk-citation://citation/\(span.index)") else {
                    preconditionFailure("A citation index must form a URL path")
                }
                result.addAttribute(.link, value: url, range: range)
            }
        }
        return AttributedString(result)
    }
}
