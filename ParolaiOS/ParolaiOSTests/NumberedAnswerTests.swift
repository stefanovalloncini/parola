import Foundation
import Testing
@testable import ParolaCore
@testable import Parola

@Suite("Numbered answers")
struct NumberedAnswerTests {
    private let passages = ["a", "b", "b", "b", "c"].enumerated().map { index, id in
        LibraryPassage(number: index + 1, entryID: id, title: id, createdAt: .distantPast, segmentID: index, start: Double(index), text: "words")
    }

    @Test("a recording has one number, after the words it proves", arguments: [
        ("[2][3][4] Launch notes: a camera.", "Launch notes: a camera.[2]"),
        ("- **[1] Weekly sync**: the bugs.", "- **Weekly sync**: the bugs.[1]"),
        ("On Friday [1]. By post [2, 3] or [5].", "On Friday[1]. By post[2] or[5]."),
        ("[1] One. [2][3] Two.", "One.[1] Two.[2]"),
        ("One. [1] Two. [2]", "One.[1] Two.[2]"),
        ("Page [9] stays.", "Page [9] stays."),
    ])
    func settles(written: String, shown: String) {
        #expect(NumberedAnswer.settled(written, from: passages) == shown)
    }

    @Test("a line still being written waits for its numbers")
    func arriving() {
        #expect(NumberedAnswer.settled("[1] One.\n[2][3] Tw", from: passages, isArriving: true) == "One.[1]\nTw")
        #expect(NumberedAnswer.settled("Two [2][3", from: passages, isArriving: true) == "Two[2]")
    }

    @Test("numbers count recordings in the order the answer uses them, and each opens its own line")
    func numbers() throws {
        let answer = LibraryAnswer(question: "", text: "Two [4][3]. Both [1][2].", passages: passages)
        #expect(NumberedAnswer.recordings(in: answer).map(\.id) == ["b", "a"])
        #expect(NumberedAnswer.recordings(in: answer)[0].moments.map(\.number) == [2, 3, 4])
        guard case .text(let words) = NumberedAnswer.blocks(of: answer.text, from: passages).first else {
            Issue.record("no text")
            return
        }
        #expect(String(words.characters) == "Two\u{202F}1. Both\u{202F}2,\u{202F}1.")
        let opened = words.runs.compactMap(\.link).compactMap { AskCitationLinks.citation(for: $0, in: passages)?.number }
        #expect(opened == [4, 1, 2])
    }
}
