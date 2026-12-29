import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("From a search to its sentence")
struct SearchHitsTests {
    private let lines = [
        "Thanks for making the time.", "The heat stays in the street.", "Asphalt stores it by day.", "That is urban heat, in short.",
    ].enumerated().map { TranscriptSegment(id: $0.offset + 10, start: Double($0.offset) * 5.123, end: Double($0.offset) * 5.123 + 4, text: $0.element) }

    private func hit(_ query: String, line: Int) -> SearchHits.Hit {
        SearchHits.Hit(entryID: "a", query: query, place: .init(seconds: (lines[line].start * 100).rounded() / 100, segmentIndex: line, textOffset: 0))
    }

    @Test("Find gets what was typed, or the word of it that the line has")
    func words() throws {
        #expect(try #require(hit("asphalt", line: 2).search(in: lines)) == ("asphalt", 12))
        #expect(try #require(hit("\"urban heat\"", line: 1).search(in: lines)) == ("urban heat", 13), "the first word stands alone earlier")
        #expect(try #require(hit("day asphalt", line: 2).search(in: lines)) == ("asphalt", 12))
        #expect(hit("asphalts", line: 2).search(in: lines) == nil)
        #expect(hit("asphalts", line: 2).line(in: Array(lines.dropFirst()))?.id == 12, "a line gone since the index was made")
    }

    @Test("only a recording whose words were found opens at them, once")
    func opens() async {
        let hits = SearchHits(), place = hit("asphalt", line: 2).place
        hits.found([.init(entryID: "a", score: 1, snippet: "", firstHit: place), .init(entryID: "b", score: 1, snippet: "")], for: "asphalt")
        hits.open("a")
        #expect(hits.take(for: "b") == nil)
        #expect(hits.take(for: "a")?.query == "asphalt")
        #expect(hits.take(for: "a") == nil)
        hits.open("b")
        #expect(hits.opened == nil)
    }

    @Test("Find begins at the line that was found, and goes on from there")
    func begins() async {
        let find = TranscriptFindState()
        find.linesChanged(lines)
        find.open(at: 13)
        await find.searchChanged("heat")
        #expect(find.targetMatchID == 13 && find.currentMatchIndex == 1 && find.isOpening)
        find.advance()
        #expect(find.targetMatchID == 11 && !find.isOpening)
    }
}
