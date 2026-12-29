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

    private func library(_ texts: [String: [String]]) async throws -> (LibraryStore, [String: LibraryEntry.ID]) {
        let library = LibraryStore(libraryURL: FileManager.default.temporaryDirectory.appendingPathComponent("parola-search-\(UUID().uuidString)", isDirectory: true))
        var ids: [String: LibraryEntry.ID] = [:]
        for (title, texts) in texts {
            let lines = texts.enumerated().map { TranscriptSegment(id: $0.offset, start: Double($0.offset) * 5, end: Double($0.offset) * 5 + 4, text: $0.element) }
            ids[title] = try await library.add(transcript: Transcript(segments: lines, language: "en", modelName: "test"), audioSource: nil, title: title, titleSource: .user).id
        }
        return (library, ids)
    }

    @Test("a sentence half remembered finds its recording and its line, and not everything with a \u{201C}the\u{201D} in it")
    func remembered() async throws {
        let (library, ids) = try await library([
            "Interview": ["Thanks for making the time at the office.", "Asphalt stores the heat.", "It is released at night, and the city never cools down."],
            "Shopping": ["The milk is at the shop.", "Get the eggs."],
            "Sync": ["The printer is late.", "I sent the quote.", "The quote of the printer came in high."],
        ])
        let found = await SearchHits.matches(for: "the city stays hot at night", in: library, detailed: 25)
        #expect(found.map(\.entryID) == [ids["Interview"]] && found.first?.isPartial == true)
        #expect(found.first?.firstHit?.segmentIndex == 2 && found.first?.snippet.contains("city never cools") == true)

        let (two, found2) = try await self.library(["Heat": ["A city is warmer than the country, as we have measured for many years.", "Stone gives it back at night.", "So the city never cools down.", "Night after night."]])
        let across = await SearchHits.matches(for: "the city stays hot at night", in: two, detailed: 25)
        #expect(across.map(\.entryID) == [found2["Heat"]] && across.first?.firstHit?.segmentIndex == 1, "a sentence over two lines")

        let whole = await SearchHits.matches(for: "the quote of the printer", in: library, detailed: 25)
        #expect(whole.map(\.entryID) == [ids["Sync"]] && whole.first?.isPartial == false && whole.first?.firstHit?.segmentIndex == 2)

        let (weather, found3) = try await self.library(["Weather": ["天気予報を見ました。", "明日は図書館に行きます。", "明日は天気がいいです。"], "Other": ["図書館です。"]])
        let unspaced = await SearchHits.matches(for: "天気がいい", in: weather, detailed: 25)
        #expect(unspaced.map(\.entryID) == [found3["Weather"]] && unspaced.first?.firstHit?.segmentIndex == 2, "words without a space between them")

        #expect(await SearchHits.matches(for: "asphalt", in: library, detailed: 25) == library.search("asphalt", snippetLimit: 25))
        #expect(await SearchHits.matches(for: "the", in: library, detailed: 25).count == 3)
    }

    @Test("words that are nowhere bring up no recordings for the short ones beside them, unless those are few")
    func nowhere() async throws {
        let (library, _) = try await library(Dictionary(uniqueKeysWithValues: (0..<12).map { ("Note \($0)", $0 == 7 ? ["The gas is on."] : ["The door is open."]) }))
        #expect(await SearchHits.matches(for: "the zeppelin", in: library, detailed: 25).isEmpty)
        #expect(await SearchHits.matches(for: "gas zeppelin", in: library, detailed: 25).count == 1)
    }

    @Test("a word is marked from where it starts, and a short one only as a whole beside a longer one")
    func marks() {
        func marked(_ query: String, _ text: String) -> [String] { SearchWords(query).ranges(in: text).map { String(text[$0]) }.sorted() }
        #expect(marked("S equals k log", "She writes: S equals k log W, so it stays") == ["equals"])
        #expect(marked("altro", "Un'altra, l'altro") == ["altro"])
        #expect(marked("the city and heat", "The heat and the city") == ["city", "heat"], "a short word isn't marked beside a longer one that was found")
        #expect(marked("the zeppelin", "The door") == ["The"])
        #expect(marked("\"urban heat\" and", "Urban heat and more") == ["Urban heat"])
        #expect(marked("天気がいい", "明日は天気がとてもいいです") == ["いい", "天気"], "words without a space between them")
        #expect(marked("図書館", "今日は図書館に行きました") == ["図書館"])
        #expect(marked("e-mail", "Send the e-mail") == ["e-mail"])
        #expect(marked("heat", "Wheat and heated stones") == ["heat"])
        #expect(marked("me", "Some meetings, me too") == ["me", "me"])
        #expect(marked("\"urban heat\"", "Urban heat stays") == ["Urban heat"])
        #expect(marked("天気", "今日は天気です") == ["天気"])
        #expect(SearchWords("the TGV at 9, night?").telling == ["TGV", "9", "night"])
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
