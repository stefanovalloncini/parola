import Foundation
import Testing
import ParolaCore
@testable import Parola

@MainActor
@Suite("Chats")
struct ChatsTests {
    /// Answers with the first line it was given, after `gate` opens; without words it fails.
    private struct LineModel: LanguageModel {
        struct Busy: Error {}
        let line: String?
        let gate: Gate

        func respond(history: [ChatTurn]) async throws -> String {
            await gate.passed()
            guard let line else { throw Busy() }
            return line
        }
    }

    private actor Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func open() {
            isOpen = true
            waiting.forEach { $0.resume() }
            waiting = []
        }

        func passed() async {
            if !isOpen { await withCheckedContinuation { waiting.append($0) } }
        }
    }

    private struct Fixture {
        let library: LibraryStore
        let chats: Chats
        let entryID: LibraryEntry.ID
        let gate: Gate
    }

    /// A session over other words than the first ones waits for `reading`.
    private func fixture(fails: Bool = false, reading: Gate? = nil) async throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-ios-chats-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = LibraryStore(libraryURL: folder, extraIndexer: nil)
        let entry = try await library.add(transcript: transcript("The budget is approved."), audioSource: nil)
        let gate = Gate()
        let chats = Chats(library: library) { _, transcript, history in
            if transcript.segments.first?.text != "The budget is approved." { await reading?.passed() }
            return TranscriptChatSession(
                transcript: transcript, history: history, model: LineModel(line: fails ? nil : transcript.segments.first?.text, gate: gate)
            )
        }
        return Fixture(library: library, chats: chats, entryID: entry.id, gate: gate)
    }

    private func transcript(_ line: String) -> Transcript {
        Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 2, text: line)], language: "en", modelName: "openai_whisper-tiny")
    }

    private func wait(until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("a question that fails stays with the reason and can be asked again")
    func firstQuestionFails() async throws {
        let fixture = try await fixture(fails: true)
        let chat = fixture.chats[fixture.entryID]
        await chat.open(canAnswer: true)
        chat.draft = "What about the budget?"
        chat.sendDraft()
        await fixture.gate.open()
        await wait { !chat.isAnswering }
        #expect(chat.unanswered?.question.text == "What about the budget?")
        #expect(chat.history.isEmpty)
        #expect(chat.draft.isEmpty, "the question is on the page, not in the field as well")
        chat.askAgain()
        #expect(chat.asked?.text == "What about the budget?")
        #expect(chat.unanswered == nil)
    }

    @Test("an answer that lands after its page closed is in the library and on the page opened next")
    func answerOutlivesItsPage() async throws {
        let fixture = try await fixture()
        let chat = fixture.chats[fixture.entryID]
        await chat.open(canAnswer: true)
        chat.send("What about the budget?")
        chat.close()
        await chat.open(canAnswer: true)
        #expect(chat.asked?.text == "What about the budget?", "the question on its way shows on the new page")
        await fixture.gate.open()
        await wait { fixture.chats.saved != nil }
        #expect(chat.history.map(\.text) == ["What about the budget?", "The budget is approved."])
        #expect(fixture.chats.saved?.entryID == fixture.entryID)
        let stored = try await fixture.library.load(fixture.entryID).document.transcript.chatHistory
        #expect(stored?.map(\.text) == ["What about the budget?", "The budget is approved."])
    }

    @Test("a chat that moves from a sheet into a panel can still be asked")
    func movesToAnotherPlace() async throws {
        let fixture = try await fixture()
        let chat = fixture.chats[fixture.entryID]
        let (sheet, panel) = (UUID(), UUID())
        await chat.open(canAnswer: true, on: sheet)
        await chat.open(canAnswer: true, on: panel)
        chat.close(on: sheet)
        #expect(chat.isReady)
        chat.close(on: panel)
        #expect(!chat.isReady)
    }

    @Test("a transcript made again is what the next answer reads")
    func readsTheNewWords() async throws {
        let fixture = try await fixture()
        await fixture.gate.open()
        let chat = fixture.chats[fixture.entryID]
        await chat.open(canAnswer: true)
        let again = transcript("The budget is refused.").segments
        _ = try await fixture.library.mutateTranscript(for: fixture.entryID) { $0.segments = again }
        await chat.open(canAnswer: true)
        chat.send("What about the budget?")
        await wait { chat.history.count == 2 }
        #expect(chat.history.last?.text == "The budget is refused.")
    }

    @Test("while a changed transcript is read again the field stays, and a question asked meanwhile doesn't hide the new words from the next")
    func staysWhileReadAgain() async throws {
        let reading = Gate(), fixture = try await fixture(reading: reading)
        await fixture.gate.open()
        let chat = fixture.chats[fixture.entryID]
        await chat.open(canAnswer: true)
        chat.draft = "What about the bud"
        let again = transcript("The budget is refused.").segments
        _ = try await fixture.library.mutateTranscript(for: fixture.entryID) { $0.segments = again }
        let opening = Task { await chat.open(canAnswer: true) }
        try await Task.sleep(for: .milliseconds(100))
        #expect(chat.isReady)
        #expect(chat.draft == "What about the bud")
        chat.send("And now?")
        await wait { chat.history.count == 2 }
        #expect(chat.history.last?.text == "The budget is approved.")

        await reading.open()
        await opening.value
        chat.send("What about the budget?")
        await wait { chat.history.count == 4 }
        #expect(chat.history.last?.text == "The budget is refused.")
    }
}
