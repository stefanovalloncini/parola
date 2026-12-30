import Foundation
import Testing
@testable import Parola
import ParolaCore

@MainActor
@Suite("Chat sheet send gate")
struct ChatSheetComposerTests {
    @Test("a real prompt enables send")
    func realPromptEnables() {
        #expect(QuestionField.isSendDisabled(draft: "What is this about?", isAnswering: false) == false)
    }

    @Test("empty input disables send")
    func emptyDisables() {
        #expect(QuestionField.isSendDisabled(draft: "", isAnswering: false) == true)
    }

    @Test("spaces-only input disables send")
    func spacesDisable() {
        #expect(QuestionField.isSendDisabled(draft: "   ", isAnswering: false) == true)
    }

    @Test("newline-only input disables send")
    func newlinesDisable() {
        #expect(QuestionField.isSendDisabled(draft: "\n\n", isAnswering: false) == true)
    }

    @Test("mixed whitespace and newlines disable send")
    func mixedWhitespaceDisables() {
        #expect(QuestionField.isSendDisabled(draft: " \n \t\n", isAnswering: false) == true)
    }

    @Test("while an answer is written the button stops it, with or without a draft")
    func stopIsAlwaysThere() {
        #expect(!QuestionField.isSendDisabled(draft: "", isAnswering: true))
        #expect(!QuestionField.isSendDisabled(draft: "follow up question", isAnswering: true))
    }

    @Test("a chat reopened while its first answer was coming saves both turns")
    func turnsOfTwoSessionsAreKept() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("parola-ios-turns-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let library = LibraryStore(libraryURL: dir, extraIndexer: nil)
        let transcript = Transcript(
            segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: "hello")],
            language: "en",
            modelName: "openai_whisper-tiny"
        )
        let entry = try await library.add(transcript: transcript, audioSource: nil)
        let first = [ChatMessage(role: .user, text: "One?"), ChatMessage(role: .assistant, text: "One.")]
        let second = [ChatMessage(role: .user, text: "Two?"), ChatMessage(role: .assistant, text: "Two.")]

        _ = try await Chats.keep(turns: first, for: entry.id, library: library)
        let saved = try await Chats.keep(turns: second, for: entry.id, library: library)

        #expect(saved.chatHistory?.map(\.text) == ["One?", "One.", "Two?", "Two."])
        let again = try await Chats.keep(turns: first + second, for: entry.id, library: library)
        #expect(again.chatHistory?.count == 4)
    }
}
