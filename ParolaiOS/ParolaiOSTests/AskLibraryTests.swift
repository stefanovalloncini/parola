import Foundation
import Testing
import ParolaCore
@testable import Parola

@MainActor
@Suite("Ask Library")
struct AskLibraryTests {
    private struct OneRecording: LibraryQuestionSource {
        func entryIDs(in scope: LibraryQuestionScope) async -> [String]? { ["a"] }
        func search(_ query: String, among allowed: Set<String>?) async -> [String] { ["a"] }
        func document(_ id: String) async -> LibraryQuestionDocument? {
            LibraryQuestionDocument(
                id: id, title: "Launch", createdAt: .now, language: "en",
                segments: [TranscriptSegment(id: 3, start: 12, end: 15, text: "The printer sends the posters on Friday.")]
            )
        }
    }

    /// Says `words` one by one, then waits to be stopped, fails or ends.
    private struct ScriptedModel: LanguageModel {
        enum Ending { case done, waits, fails }
        struct Broken: Error {}
        let words: [String]
        let ending: Ending

        func respond(history: [ChatTurn]) async throws -> String { words.joined() }
        func stream(history: [ChatTurn]) -> AsyncThrowingStream<String, any Error> {
            AsyncThrowingStream { continuation in
                for word in words { continuation.yield(word) }
                switch ending {
                case .done: continuation.finish()
                case .fails: continuation.finish(throwing: Broken())
                case .waits: break
                }
            }
        }
    }

    private func library(_ words: [String], _ ending: ScriptedModel.Ending = .done) -> AskLibrary {
        AskLibrary {
            LibraryQuestionSession(scope: .all, source: OneRecording(), budget: TokenBudget(tokens: 3_000)) { _ in
                ScriptedModel(words: words, ending: ending)
            }
        }
    }

    private func wait(until done: () -> Bool) async {
        for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(10)) }
    }

    @Test("an answer lands under its question, with the line it cites")
    func answers() async throws {
        let ask = library(["The posters come ", "on Friday [1]."])
        await ask.ask("When does the printer send the posters?")?.value
        let answer = try #require(ask.turns.last?.answer)
        #expect(answer.text == "The posters come on Friday [1].")
        #expect(answer.citations.map(\.segmentID) == [3])
        #expect(!ask.isAnswering)
    }

    @Test("Stop before the first word gives the question back")
    func stopBeforeFirstWord() async {
        let ask = library([], .waits)
        ask.draft = "When does the printer send the posters?"
        ask.sendDraft()
        await wait { ask.turns.last?.passages.isEmpty == false }
        ask.stop()
        #expect(ask.turns.isEmpty)
        #expect(ask.draft == "When does the printer send the posters?")
        #expect(!ask.isAnswering)
    }

    @Test("Stop keeps the words said so far")
    func stopKeepsWords() async {
        let ask = library(["The posters come"], .waits)
        let work = ask.ask("When does the printer send the posters?")
        await wait { ask.turns.last?.words.isEmpty == false }
        ask.stop()
        await work?.value
        #expect(ask.turns.last?.answer?.text == "The posters come")
        #expect(ask.draft.isEmpty)
    }

    @Test("a question that fails stays, and is asked again over the recordings it was about")
    func failureIsAskedAgain() async throws {
        let ask = library([], .fails)
        ask.scope = .lastDays(7)
        await ask.ask("When does the printer send the posters?")?.value
        let failed = try #require(ask.turns.last)
        #expect(failed.failure != nil)
        #expect(ask.draft.isEmpty)
        ask.scope = .all
        ask.askAgain(failed)
        await wait { !ask.isAnswering }
        #expect(ask.turns.count == 1, "it takes the place of the one that failed")
        #expect(ask.turns.last?.id != failed.id)
        #expect(ask.turns.last?.scope == .lastDays(7))
    }

    @Test("an answer cleared away doesn't come back")
    func clearedStaysAway() async {
        let ask = library(["The posters come"], .waits)
        let work = ask.ask("When does the printer send the posters?")
        await wait { ask.turns.last?.words.isEmpty == false }
        ask.clear()
        await work?.value
        #expect(ask.turns.isEmpty)
        #expect(!ask.isAnswering)
    }
}
