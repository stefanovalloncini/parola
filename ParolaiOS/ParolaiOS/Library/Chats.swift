import Foundation
import Observation
import ParolaCore

/// The chats about single recordings. An answer goes on when its page closes and lands in the library, and a question not sent yet stays as long as the app is open.
@MainActor
@Observable
final class Chats {
    /// A transcript as it was saved with new turns, for the pages that show it.
    struct Saved: Equatable {
        private let id = UUID()
        let entryID: LibraryEntry.ID
        let transcript: Transcript

        static func == (one: Saved, other: Saved) -> Bool { one.id == other.id }
    }

    fileprivate(set) var saved: Saved?
    /// Set to show the person why turns couldn't be saved.
    @ObservationIgnored var failed: (String) -> Void = { _ in }
    @ObservationIgnored fileprivate let library: LibraryStore
    @ObservationIgnored var makeSession: @MainActor (LibraryEntry.ID, Transcript, [ChatMessage]) async throws -> TranscriptChatSession
    @ObservationIgnored private var chats: [LibraryEntry.ID: Chat] = [:]

    init(
        library: LibraryStore,
        makeSession: @escaping @MainActor (LibraryEntry.ID, Transcript, [ChatMessage]) async throws -> TranscriptChatSession
    ) {
        self.library = library
        self.makeSession = makeSession
    }

    subscript(entryID: LibraryEntry.ID) -> Chat {
        if let chat = chats[entryID] { return chat }
        let chat = Chat(entryID: entryID, chats: self)
        chats[entryID] = chat
        return chat
    }

    /// Adds turns to the ones the entry has by now, which can include some the session never saw.
    static func keep(turns: [ChatMessage], for entryID: LibraryEntry.ID, library: LibraryStore) async throws -> Transcript {
        try await library.mutateTranscript(for: entryID, reindex: false) { transcript in
            transcript.chatHistory = merged(transcript.chatHistory ?? [], adding: turns)
            transcript.clearStaleAfterTrim(.chat)
        }
    }

    nonisolated static func merged(_ stored: [ChatMessage], adding turns: [ChatMessage]) -> [ChatMessage] {
        let known = Set(stored.map(\.id))
        return stored + turns.filter { !known.contains($0.id) }
    }
}

/// One recording's chat, whether or not its page is open.
@MainActor
@Observable
final class Chat {
    /// A question without an answer. It stays on the page until it is asked again or another is.
    struct Unanswered {
        let question: ChatMessage
        let reason: String
    }

    let entryID: LibraryEntry.ID
    var draft = ""
    private(set) var history: [ChatMessage] = []
    /// The question being answered, and as much of the answer as has come.
    private(set) var asked: ChatMessage?
    private(set) var reply = ""
    private(set) var unanswered: Unanswered?
    /// Why no question can be asked at all.
    private(set) var obstacle: String?
    private(set) var isReady = false
    @ObservationIgnored private var session: TranscriptChatSession?
    /// The words `session` has read.
    @ObservationIgnored private var read: [TranscriptSegment] = []
    @ObservationIgnored private var answering: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var page: UUID?
    /// The transcript changed under a question on its way: the next one needs a session that has read the new text.
    @ObservationIgnored private var isOutdated = false
    @ObservationIgnored private unowned let chats: Chats

    fileprivate init(entryID: LibraryEntry.ID, chats: Chats) {
        self.entryID = entryID
        self.chats = chats
    }

    var isAnswering: Bool { asked != nil }

    /// Gets the chat ready for its page, from what the library holds now. Call it again when the transcript has changed.
    func open(canAnswer: Bool, on page: UUID? = nil) async {
        isOpen = true
        if let page { self.page = page }
        do {
            let transcript = try await chats.library.load(entryID).document.transcript
            guard !Task.isCancelled else { return }
            let isSameText = session == nil || read == transcript.segments
            guard asked == nil else {
                isOutdated = !isSameText
                return
            }
            let stored = transcript.chatHistory ?? []
            let isUpToDate = isSameText && history.map(\.id) == stored.map(\.id)
            history = stored
            // On a device that will never have a model, a chat that came with its transcript is there to read.
            guard canAnswer, !(isReady && isUpToDate) else { return }
            obstacle = nil
            // Until the new session is there the old one stays: without either the field goes, and its keyboard with it while somebody types.
            let made = try await chats.makeSession(entryID, transcript, stored)
            guard !Task.isCancelled else { return }
            guard asked == nil else {
                isOutdated = true
                return
            }
            session = made
            read = transcript.segments
            isReady = true
            await made.prepare()
        } catch {
            guard !Task.isCancelled, asked == nil else { return }
            isReady = false
            obstacle = FailureText.cardMessage(for: error)
        }
    }

    /// The page has closed. The answer on its way goes on; without one, the model's memory of the transcript goes.
    func close(on page: UUID? = nil) {
        // From a sheet into a panel or back, the chat opens in its new place before the old one is gone.
        if let page, self.page != page { return }
        isOpen = false
        if asked == nil { letGo() }
    }

    func sendDraft() {
        guard isReady, !isAnswering, !draft.allSatisfy(\.isWhitespace) else { return }
        let text = draft
        draft = ""
        send(text, isTyped: true)
    }

    func askAgain() {
        if let unanswered { send(unanswered.question.text, isTyped: true) }
    }

    func send(_ text: String, isTyped: Bool = false) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, let session, !isAnswering else { return }
        unanswered = nil
        let question = ChatMessage(role: .user, text: text)
        if let smallTalk = SmallTalk(text) {
            Task { await keep([question, ChatMessage(role: .assistant, text: Self.words(for: smallTalk))]) }
            return
        }
        asked = question
        answering = Task {
            let time = BackgroundTime(named: "Chat")
            defer { time.end() }
            var failure: (any Error)?
            do {
                for try await event in session.stream(text, id: question.id) {
                    if case .delta(let words) = event { reply += words }
                }
            } catch {
                failure = error
            }
            await settle(question, in: session, failure: failure, isTyped: isTyped)
        }
    }

    /// Ends the answer at the words it has.
    func stop() {
        answering?.cancel()
    }

    private func settle(_ question: ChatMessage, in session: TranscriptChatSession, failure: (any Error)?, isTyped: Bool) async {
        let words = ChatBubble.displayText(reply)
        var turns: [ChatMessage] = []
        if Task.isCancelled, !words.isEmpty {
            turns = await session.keepStopped(question: question, reply: ChatMessage(role: .assistant, text: words))
        } else if failure == nil, !Task.isCancelled {
            turns = await session.history
        } else if let failure, !Task.isCancelled {
            unanswered = Unanswered(question: question, reason: FailureText.cardMessage(for: failure))
        } else if isTyped, draft.allSatisfy(\.isWhitespace) {
            draft = question.text
        }
        history = Chats.merged(history, adding: turns)
        asked = nil
        reply = ""
        if !turns.isEmpty { await keep(turns) }
        if !isOpen {
            letGo()
        } else if isOutdated {
            isOutdated = false
            await Task { await open(canAnswer: true) }.value
        }
    }

    /// In a task of its own, or a Stop would keep the turn from being saved.
    private func keep(_ turns: [ChatMessage]) async {
        history = Chats.merged(history, adding: turns)
        await Task {
            do {
                chats.saved = Chats.Saved(entryID: entryID, transcript: try await Chats.keep(turns: turns, for: entryID, library: chats.library))
            } catch {
                chats.failed(FailureText.message(for: error))
            }
        }.value
    }

    private func letGo() {
        session = nil
        read = []
        isReady = false
        isOutdated = false
    }

    /// The model takes a greeting for a question, and answers it with a line of the transcript.
    static func words(for smallTalk: SmallTalk, bundle: Bundle = .main) -> String {
        switch smallTalk {
        case .greeting: String(localized: "Hello! What would you like to know about this recording?", bundle: bundle)
        case .thanks: String(localized: "You're welcome!", bundle: bundle)
        case .help: String(localized: "Ask anything about this recording. The answer comes from what was said in it.", bundle: bundle)
        }
    }
}
