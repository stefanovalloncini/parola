import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("A line corrected on the page")
struct LineDraftTests {
    private func draft() -> LineDraft { LineDraft(line: TranscriptSegment(id: 0, start: 0, end: 1, text: " Hello there")) }

    @Test("Return saves, and leaves no line break in the words")
    func returnSaves() {
        let draft = draft()
        draft.text = "Hello there\n"
        #expect(draft.isEnded(after: "Hello there"))
        #expect(draft.text == "Hello there")
        #expect(!draft.hasChanges)
    }

    @Test("a letter typed after several pasted lines is a letter")
    func pastedLines() {
        let draft = draft()
        draft.text = "Hello there\nGeneral\n"
        #expect(!draft.isEnded(after: "Hello there"))
        #expect(draft.text == "Hello there General")
        let pasted = draft.text
        draft.text += "s"
        #expect(!draft.isEnded(after: pasted))
        #expect(draft.words == "Hello there Generals")
    }
}
