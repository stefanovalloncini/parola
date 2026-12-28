import Testing
import Foundation
@testable import Parola
import ParolaCore

@Suite("TranscriptFind")
struct TranscriptFindTests {
    private static func lines(_ texts: String...) -> [TranscriptSegment] {
        texts.enumerated().map { TranscriptSegment(id: $0.offset, start: Double($0.offset), end: Double($0.offset) + 1, text: $0.element) }
    }

    private static func found(_ query: String, exact: Bool = false, whole: Bool = false, in lines: [TranscriptSegment]) -> [TranscriptSegment.ID] {
        TranscriptFind.matches(of: .init(query: query, rule: .init(isExact: exact, wholeWords: whole)), in: lines).map(\.segmentID)
    }

    @Test("every match counts, without regard to case and accents until exact matching is on")
    func matching() {
        let lines = Self.lines("Perché no, perche?", "PERCHÉ sì.", "concat")
        #expect(Self.found("perche", in: lines) == [0, 0, 1])
        #expect(Self.found("perche", exact: true, in: lines) == [0])
        #expect(Self.found("cat", in: lines) == [2])
        #expect(Self.found("cat", whole: true, in: lines).isEmpty)
        #expect(Self.found("", in: lines).isEmpty)
    }

    @Test("Replace All writes over what was counted, and a word taken out takes a space with it")
    func replacing() {
        let lines = Self.lines("Um, the cat and um the category.", "Um", "The dog.")
        let search = TranscriptFind.Search(query: "cat", rule: .init(wholeWords: true))
        #expect(TranscriptFind.replacing(search, with: "dog", at: nil, in: lines).map(\.text) == ["Um, the dog and um the category."])
        let out = TranscriptFind.replacing(.init(query: "um"), with: "", at: nil, in: lines)
        #expect(out.map(\.line.id) == [0, 1] && out.map(\.text) == [", the cat and the category.", ""])
    }
}

@Suite("TranscriptFindState")
@MainActor
struct TranscriptFindStateTests {
    private func makeState(_ lines: [TranscriptSegment]) -> TranscriptFindState {
        let state = TranscriptFindState()
        state.debounce = .milliseconds(100)
        state.linesChanged(lines)
        return state
    }

    private var long: [TranscriptSegment] { Fixtures.makeLongTranscript(segments: 50, wordsPerSegment: 5).segments }

    private func line(_ id: Int, _ text: String) -> TranscriptSegment {
        TranscriptSegment(id: id, start: Double(id), end: Double(id) + 1, text: text)
    }

    @Test("the applied query, matches and position change together once the debounce fires")
    func appliesAfterDebounce() async {
        let state = makeState(long)
        state.currentMatchIndex = 3
        let task = Task { await state.searchChanged("budget") }
        #expect(state.applied.query.isEmpty)
        #expect(state.matchSet.isEmpty)
        #expect(state.currentMatchIndex == 3)
        await task.value
        #expect(state.applied.query == "budget")
        #expect(!state.matchSet.isEmpty)
        #expect(state.currentMatchIndex == 0)
    }

    @Test("a keystroke that supersedes the pending query leaves it unapplied")
    func supersededQueryNeverApplies() async {
        let state = makeState(long)
        let first = Task { await state.searchChanged("bud") }
        first.cancel()
        await first.value
        #expect(state.applied.query.isEmpty)
    }

    @Test("clearing the field applies at once")
    func clearApplies() async {
        let state = makeState(long)
        await state.searchChanged("budget")
        await state.searchChanged("  ")
        #expect(state.applied.query.isEmpty)
        #expect(state.matches.isEmpty)
    }

    @Test("advance goes through the matches of a line, then to the next line, and wraps around")
    func advanceWraps() async {
        let state = makeState([line(0, "one two one"), line(1, "one")])
        await state.searchChanged("one")
        #expect(state.matches.map(\.segmentID) == [0, 0, 1])
        state.advance()
        #expect(state.targetMatchID == 0 && state.currentPlaceInLine == 1)
        state.advance()
        #expect(state.targetMatchID == 1 && state.currentPlaceInLine == 0)
        state.advance()
        #expect(state.targetMatchID == 0 && state.currentPlaceInLine == 0)
    }

    @Test("lines that changed while a search ran are searched again")
    func linesChangeUnderASearch() async {
        let state = makeState([line(0, "a budget")])
        let search = Task { await state.searchChanged("budget") }
        await Task.yield()
        state.linesChanged([line(0, "the new budget")])
        await search.value
        #expect(state.matches.map(\.range) == [8..<14])
    }

    @Test("after Replace the next match is the one after it, not one inside the new words")
    func goesOnAfterReplacing() async throws {
        let state = makeState([line(0, "cat and cat"), line(1, "cat")])
        await state.searchChanged("cat")
        state.replacement = "cats"

        var step = try #require(state.replacing(all: false))
        #expect(step.lines.map(\.text) == ["cats and cat"] && step.count == 1)
        state.linesChanged([line(0, "cats and cat"), line(1, "cat")])
        state.replaced(step)
        #expect(state.currentMatchIndex == 1 && state.current?.range == 9..<12 && state.replaced == 1)

        step = try #require(state.replacing(all: false))
        #expect(step.lines.map(\.text) == ["cats and cats"])
        state.linesChanged([line(0, "cats and cats"), line(1, "cat")])
        state.replaced(step)
        #expect(state.targetMatchID == 1)

        state.replacement = "Cat"
        #expect(state.replaced == nil)
        step = try #require(state.replacing(all: true))
        #expect(step.count == 3 && step.lines.map(\.text) == ["Cats and Cats", "Cat"])
    }
}
