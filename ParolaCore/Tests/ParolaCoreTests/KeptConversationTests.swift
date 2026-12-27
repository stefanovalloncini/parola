import Testing
@testable import ParolaCore

@Suite("Kept conversation")
struct KeptConversationTests {
    private let question = ChatTurn(role: .user, text: "What was decided?")
    private let next = [ChatTurn(role: .user, text: "What was decided?"), ChatTurn(role: .assistant, text: "To ship on Friday.")]

    @Test("the next question of a conversation gets its session, once")
    func goesOn() {
        let kept = KeptConversation<Int>()
        kept.keep(7, after: [question], answer: "To ship on Friday.\n")
        #expect(kept.isKept(for: next))
        #expect(kept.take(for: next) == 7)
        #expect(kept.take(for: next) == nil, "a question that fails must not find the session again")
    }

    @Test("a conversation the session hasn't read starts anew", arguments: [
        [],
        [ChatTurn(role: .user, text: "What was decided?"), ChatTurn(role: .assistant, text: "To ship")],
        [ChatTurn(role: .assistant, text: "To ship on Friday.")],
    ])
    func startsAnew(turns: [ChatTurn]) {
        let kept = KeptConversation<Int>()
        kept.keep(7, after: [question], answer: "To ship on Friday.")
        #expect(kept.take(for: turns) == nil)
        #expect(kept.take(for: next) == nil)
    }

    @Test("a session made ready is there for the first question")
    func readied() {
        let kept = KeptConversation<Int>()
        kept.keep(3, holding: [])
        #expect(kept.take(for: []) == 3)
    }
}
