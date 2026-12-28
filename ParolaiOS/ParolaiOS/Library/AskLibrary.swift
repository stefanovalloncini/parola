import Foundation
import Observation
import ParolaCore

/// The questions asked about the whole library, with their answers. They last as long as the app stays open, and an answer goes on when the page closes.
@MainActor
@Observable
final class AskLibrary {
    enum Scope: Hashable {
        case all
        case lastDays(Int)
        case entry(LibraryEntry.ID)

        func recordings(now: Date = Date()) -> LibraryQuestionScope {
            switch self {
            case .all: return .all
            case .entry(let id): return .entries([id])
            case .lastDays(let days):
                let today = Calendar.current.startOfDay(for: now)
                return .dates(DateInterval(start: Calendar.current.date(byAdding: .day, value: -days, to: today) ?? today, end: now.addingTimeInterval(1)))
            }
        }
    }

    struct Turn: Identifiable {
        let id = UUID()
        let question: String
        let scope: Scope
        fileprivate let reading: LibraryQuestionReading
        /// The answer so far, and the lines it is written from.
        fileprivate(set) var words = ""
        fileprivate(set) var passages: [LibraryPassage] = []
        fileprivate var readPartsOf: Int?
        fileprivate(set) var answer: LibraryAnswer?
        /// It asked nothing, so no recording was read and no model ran.
        fileprivate(set) var smallTalk: SmallTalk?
        fileprivate(set) var failure: String?

        /// It ended with nothing from the recordings.
        var gaveNothing: Bool { smallTalk != nil || failure != nil || answer?.foundNothing == true }
    }

    static let dayRanges = [7, 30, 90]

    private(set) var turns: [Turn] = []
    /// The turn that got its reply last, for the page to say aloud. One that was stopped isn't it.
    private(set) var landed: Turn.ID?
    var scope = Scope.all
    var draft = ""
    /// The line a source was tapped for, until its recording has opened there.
    var cited: LibraryCitation?
    private var work: Task<Void, Never>?
    @ObservationIgnored private var keepingStopped: Task<Void, Never>?
    /// A question offered, not typed: sent again from the field, it still reads every recording.
    @ObservationIgnored private var offered: String?
    @ObservationIgnored private var session: LibraryQuestionSession?
    @ObservationIgnored var makeSession: () -> LibraryQuestionSession

    init(makeSession: @escaping () -> LibraryQuestionSession) {
        self.makeSession = makeSession
    }

    convenience init(library: LibraryStore) {
        self.init { Self.session(over: library) }
    }

    nonisolated static func session(
        over library: LibraryStore,
        makeModel: @escaping @Sendable (String) async throws -> any LanguageModel = { try await LanguageModelFactory.makeOnDevice(instructions: $0) }
    ) -> LibraryQuestionSession {
        LibraryQuestionSession(
            scope: .all,
            source: LibraryStoreQuestionSource(
                store: library, folders: { .empty }, title: { LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) }
            ),
            budget: .onDevice,
            makeModel: makeModel
        )
    }

    var isAnswering: Bool { work != nil }

    func sendDraft() {
        guard !isAnswering else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        draft = ""
        ask(text, reading: text == offered ? .everyRecording : .matches)
    }

    /// `everyRecording` reads a share of each recording in scope, for a question whose words need not be in them.
    @discardableResult
    func ask(_ question: String, reading: LibraryQuestionReading = .matches, in asked: Scope? = nil) -> Task<Void, Never>? {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = asked ?? scope
        guard !question.isEmpty, !isAnswering else { return nil }
        if reading == .everyRecording { offered = question }
        if let last = turns.last, last.failure != nil, last.question == question { turns.removeLast() }
        var turn = Turn(question: question, scope: scope, reading: reading)
        turn.smallTalk = SmallTalk(question)
        turns.append(turn)
        guard turn.smallTalk == nil else {
            landed = turn.id
            return nil
        }
        let session = session ?? makeSession()
        self.session = session
        let task = Task { [id = turn.id, recordings = scope.recordings(), keepingStopped] in
            let time = BackgroundTime(named: "Ask Library")
            defer { time.end() }
            await keepingStopped?.value
            do {
                for try await event in session.stream(question, reading: reading, in: recordings) {
                    // Stop has let go of this answer already, and another may be on its way.
                    guard !Task.isCancelled else { return }
                    take(event, for: id)
                }
                guard !Task.isCancelled else { return }
            } catch {
                guard !Task.isCancelled else { return }
                update(id) { $0.failure = FailureText.cardMessage(for: error) }
            }
            work = nil
            landed = id
        }
        work = task
        return task
    }

    /// Asks a question that failed once more, over the recordings it was about.
    func askAgain(_ turn: Turn) {
        guard !isAnswering, turn.failure != nil else { return }
        turns.removeAll { $0.id == turn.id }
        ask(turn.question, reading: turn.reading, in: turn.scope)
    }

    /// Ends the answer at the words it has; one stopped before its first word gives the question back.
    func stop() {
        guard let work, let turn = turns.last else { return }
        work.cancel()
        self.work = nil
        let said = turn.words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !said.isEmpty else {
            turns.removeLast()
            giveBack(turn.question)
            return
        }
        let answer = LibraryAnswer(question: turn.question, text: said, passages: turn.passages, readPartsOf: turn.readPartsOf)
        update(turn.id) { $0.answer = answer }
        if let session { keepingStopped = Task { await session.keepStopped(answer) } }
    }

    func clear() {
        work?.cancel()
        work = nil
        turns = []
        session = nil
    }

    private func take(_ event: LibraryAnswerEvent, for id: Turn.ID) {
        update(id) { turn in
            switch event {
            case .began(let passages, let readPartsOf):
                turn.words = ""
                turn.passages = passages
                turn.readPartsOf = readPartsOf
            case .delta(let words): turn.words += words
            case .completed(let answer): turn.answer = answer
            }
        }
    }

    private func update(_ id: Turn.ID, _ change: (inout Turn) -> Void) {
        guard let index = turns.firstIndex(where: { $0.id == id }) else { return }
        change(&turns[index])
    }

    private func giveBack(_ question: String) {
        if draft.allSatisfy(\.isWhitespace) { draft = question }
    }
}
