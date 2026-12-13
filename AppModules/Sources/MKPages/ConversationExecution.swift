import Foundation
import MKCore
import MKCoreAdapters
import SwiftUI

public typealias BeginConversationAnswer = @MainActor @Sendable (JobService) -> (@MainActor @Sendable () -> Void)

private enum ConversationAnswerKey: EnvironmentKey {
    static let defaultValue: BeginConversationAnswer = { _ in
        preconditionFailure("The app must provide conversation background execution")
    }
}

public extension EnvironmentValues {
    var beginConversationAnswer: BeginConversationAnswer {
        get { self[ConversationAnswerKey.self] }
        set { self[ConversationAnswerKey.self] = newValue }
    }
}

@MainActor
@Observable
final class ConversationDetail {
    enum Request: Equatable {
        case question(String)
        case retryLast
    }

    struct LiveTurn {
        let id: String
        let question: String
        var answer = ""
        var citations: [Citation] = []
    }

    let core: Core
    let id: String
    private(set) var chat: ChatDetail? {
        didSet {
            // 向量库删除后，旧的发送失败和重试操作已失效。历史轮次仍按原状态展示。
            if oldValue?.summary.readOnly == false, chat?.summary.readOnly == true {
                failure = nil
                retryRequest = nil
            }
        }
    }
    private(set) var live: LiveTurn?
    private(set) var submittedTurnID: String?
    private(set) var isSubmitting = false
    private(set) var isObserving = false
    private(set) var failure: Status?
    private(set) var retryRequest: Request?
    private var observerID: UUID?
    var consent: Request?
    var draft = ""

    init(core: Core, id: String) {
        self.core = core
        self.id = id
    }

    var isBusy: Bool { isSubmitting || isObserving }

    func attach() async {
        guard !isSubmitting else { return }
        let observer = UUID()
        observerID = observer
        isObserving = true
        defer {
            if observerID == observer {
                isObserving = false
                observerID = nil
            }
        }

        do {
            let chats = core.chats()
            let stream = try await chats.watchActiveTurn(id: id)
            let fresh = try await chats.getChat(id: id)
            guard !Task.isCancelled, observerID == observer else { return }
            chat = fresh
            live = nil
            if let stream {
                try await consume(stream, replacingLast: false, observer: observer)
            }
        } catch {
            if !Task.isCancelled, observerID == observer { show(error) }
        }
    }

    func send(_ request: Request, acknowledgingPrivacy: Bool = false, begin: BeginConversationAnswer) {
        guard let chat, !chat.summary.readOnly, !isBusy else { return }
        observerID = nil
        isSubmitting = true
        failure = nil
        retryRequest = nil
        let end = begin(core.jobs())
        let submittedDraft: String?
        if case let .question(question) = request,
           draft.trimmingCharacters(in: .whitespacesAndNewlines) == question {
            submittedDraft = draft
        } else {
            submittedDraft = nil
        }
        // This request owns its answer observation and UIKit grant through the
        // terminal event, even when the user leaves this detail page.
        Task {
            var unstartedRequest: Request? = request
            defer {
                end()
                isSubmitting = false
            }
            do {
                if acknowledgingPrivacy {
                    try await core.providers().acknowledgePrivacyNotice()
                }
                let chats = core.chats()
                let stream: AnswerStream
                switch request {
                case let .question(question):
                    stream = try await chats.ask(id: id, question: question)
                    if let submittedDraft, draft == submittedDraft { draft = "" }
                case .retryLast:
                    stream = try await chats.retryLast(id: id)
                }
                unstartedRequest = nil
                try await consume(stream, replacingLast: request == .retryLast, observer: nil)
            } catch CoreError.Failure(let status) where status.code == 40302 {
                consent = request
            } catch {
                show(error, retry: unstartedRequest)
            }
        }
    }

    func stop() async {
        do {
            try await core.chats().stop(id: id)
        } catch {
            show(error)
        }
    }

    func rename(_ title: String) async {
        do {
            let summary = try await core.chats().renameChat(id: id, title: title)
            chat?.summary = summary
        } catch {
            show(error)
        }
    }

    func switchModel(_ model: ModelRef) async throws {
        let summary = try await core.chats().switchModel(id: id, model: model)
        chat?.summary = summary
        if failure?.code == 40402 { failure = nil }
    }

    func observeSourceChanges() async {
        let changes = core.watchChanges().events()
        do {
            try await refreshSources()
            for try await change in changes {
                switch change {
                case .documents, .libraries:
                    try await refreshSources()
                default:
                    break
                }
            }
        } catch {
            if !Task.isCancelled { show(error) }
        }
    }

    private func refreshSources() async throws {
        guard chat != nil else { return }
        let fresh = try await core.chats().getChat(id: id)
        guard !Task.isCancelled, var current = chat else { return }
        current.summary = fresh.summary
        let snapshots = Dictionary(uniqueKeysWithValues: fresh.turns.map { ($0.id, $0.citations) })
        for index in current.turns.indices {
            if let citations = snapshots[current.turns[index].id] {
                current.turns[index].citations = citations
            }
        }
        chat = current
        if var active = live {
            if let citations = snapshots[active.id] {
                active.citations = citations
            } else {
                // Pending citations may precede the first persisted Core snapshot.
                active.citations.removeAll()
            }
            live = active
        }
    }

    private func consume(_ stream: AnswerStream, replacingLast: Bool, observer: UUID?) async throws {
        for try await event in stream.events() {
            // 历史页可在回答期间删除本会话，此后不再显示流中的事件。
            guard !Task.isCancelled, observer == observerID, var current = chat else { return }
            switch event {
            case let .started(turnID, question):
                if replacingLast {
                    current.turns.removeLast()
                    chat = current
                }
                var active = LiveTurn(id: turnID, question: question)
                if let persisted = current.turns.first(where: { $0.id == turnID }) {
                    active.citations = persisted.citations
                }
                live = active
                if observer == nil { submittedTurnID = turnID }
            case let .delta(text):
                precondition(live != nil, "An answer delta must follow Started")
                live?.answer += text
            case let .citationAdded(citation):
                guard var active = live else {
                    preconditionFailure("An answer citation must follow Started")
                }
                if !active.citations.contains(where: { $0.index == citation.index }) {
                    active.citations.append(citation)
                    live = active
                }
            case .finished(let turn):
                if let index = current.turns.firstIndex(where: { $0.id == turn.id }) {
                    current.turns[index] = turn
                } else {
                    current.turns.append(turn)
                }
                chat = current
                live = nil
                let fresh = try await core.chats().getChat(id: id)
                guard !Task.isCancelled, observer == observerID else { return }
                chat = fresh
                return
            default:
                break
            }
        }
    }

    private func show(_ error: Error, retry: Request? = nil) {
        let status = pageError(error)
        if status.code == 40400 {
            chat = nil
            live = nil
        }
        failure = status
        retryRequest = status.retryable ? retry : nil
    }
}
