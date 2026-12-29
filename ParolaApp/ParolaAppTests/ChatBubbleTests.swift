import Foundation
import Testing
import ParolaCore
@testable import Parola

@MainActor
@Suite("Chat bubble display text")
struct ChatBubbleTests {
    @Test("trims surrounding whitespace and newlines")
    func trimsWhitespace() {
        #expect(ChatBubble.displayText("\n\n  Hello there.  \n") == "Hello there.")
    }

    @Test("whitespace-only reply collapses to empty so the placeholder shows")
    func whitespaceOnlyIsEmpty() {
        #expect(ChatBubble.displayText("   \n\t ").isEmpty)
    }

    @Test("keeps internal newlines of a multi-line reply")
    func keepsInternalNewlines() {
        #expect(ChatBubble.displayText("Point one.\nPoint two.") == "Point one.\nPoint two.")
    }

    @Test("a built-in prompt shows its name, and a question somebody typed shows as it is")
    func promptsGoByName() throws {
        let prompt = try #require(Prompt.builtIns.first { $0.name == "Action items" })
        #expect(ChatBubble.question(prompt.instructions) == prompt.displayName())
        #expect(ChatBubble.question(" What about Tuesday? ") == "What about Tuesday?")
    }

    @Test("keeps already-clean text unchanged")
    func keepsCleanText() {
        #expect(ChatBubble.displayText("Done") == "Done")
    }
}
