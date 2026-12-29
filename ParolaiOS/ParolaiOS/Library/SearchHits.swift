import Foundation
import NaturalLanguage
import Observation
import ParolaCore

/// The words of a search, and which of them tell one place from another: "the" stands in every line.
struct SearchWords: Sendable {
    private let query: LibrarySearchQuery
    private let words: [String]
    /// The words that tell a place. All of them where they are all short.
    let telling: [String]

    init(_ text: String) {
        query = LibrarySearchQuery(text)
        words = Self.words(in: query.plain)
        let long = words.filter { !Self.isShort($0) }
        telling = long.isEmpty && query.phrases.isEmpty ? words : long
    }

    var isSingle: Bool { words.count + query.phrases.count < 2 }

    /// The same search without the words that tell nothing.
    var tellingQuery: String {
        LibrarySearchQuery.compose(query.tokens, text: (telling + query.phrases.map { "\"\($0)\"" }).joined(separator: " "))
    }

    /// The places of the words in `text`, each from where a word starts, as the search finds them. The ones that tell nothing only where no other is found.
    func ranges(in text: String) -> [Range<String.Index>] {
        let typed = query.plain.split(whereSeparator: \.isWhitespace).map { $0.trimmingCharacters(in: .punctuationCharacters) }.filter { !$0.isEmpty }
        let found = query.phrases.flatMap { Self.places(of: $0, in: text, isWhole: false) } + typed.flatMap { typed in
            let words = Self.words(in: typed).filter(telling.contains)
            guard !words.isEmpty else { return [Range<String.Index>]() }
            let whole = Self.places(of: typed, in: text, isWhole: false)
            return whole.isEmpty ? words.flatMap { Self.places(of: $0, in: text, isWhole: false) } : whole
        }
        return found.isEmpty ? words.filter { !telling.contains($0) }.flatMap { Self.places(of: $0, in: text, isWhole: true) } : found
    }

    private static func places(of term: String, in text: String, isWhole: Bool) -> [Range<String.Index>] {
        var found: [Range<String.Index>] = [], start = text.startIndex
        while start < text.endIndex, let range = text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], range: start..<text.endIndex) {
            if startsWord(range.lowerBound, in: text, isWhole: isWhole), !isWhole || endsWord(range.upperBound, in: text) { found.append(range) }
            start = range.upperBound
        }
        return found
    }

    /// As the index cuts them, also where no space stands between them.
    private static func words(in text: String) -> [String] {
        let tokenizer = NLTokenizer(unit: .word)
        tokenizer.string = text
        return tokenizer.tokens(for: text.startIndex..<text.endIndex).map { String(text[$0]) }
    }

    /// Where the words stand closest together: the line that has the most of them with the one after it. A sentence often runs over two.
    func best(of hits: [LibrarySearchHit]) -> LibrarySearchHit? {
        let folded = (telling + query.phrases).map(Self.fold)
        let held = hits.map { hit -> Set<Int> in
            let letters = Array(hit.snippet)
            let marked = hit.highlights.map { Self.fold(String(letters[min($0.start, letters.count)..<min($0.start + $0.length, letters.count)])) }
            return Set(folded.indices.filter { word in marked.contains { $0.hasPrefix(folded[word]) } })
        }
        /// The words, those of them in the line itself, and how close the others are.
        func score(_ index: Int) -> (Int, Int, Int) {
            let own = held[index], next = index + 1
            guard hits.indices.contains(next), hits[next].segmentIndex == hits[index].segmentIndex + 1, !held[next].isSubset(of: own) else { return (own.count, own.count, 0) }
            return (own.union(held[next]).count, own.count, hits[index].textOffset - hits[next].textOffset)
        }
        // The first of the best ones.
        return hits.indices.max { score($0) < score($1) || score($0) == score($1) && $0 > $1 }.map { hits[$0] }
    }

    private static func fold(_ word: String) -> String { word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil) }

    /// Not a number or an abbreviation, and not Chinese or Japanese, where two characters are a word.
    private static func isShort(_ word: String) -> Bool {
        word.count <= 3 && !word.contains(where: \.isNumber) && (word.count == 1 || !word.contains(where: hasNoSpaces) && word != word.uppercased())
    }

    private static func hasNoSpaces(_ character: Character) -> Bool { character.unicodeScalars.contains { $0.value >= 0x2E80 && $0.properties.isAlphabetic } }

    /// "altro" starts one in "l'altro", but the "s" of "let's" is none.
    private static func startsWord(_ index: String.Index, in text: String, isWhole: Bool) -> Bool {
        guard index > text.startIndex else { return true }
        let before = text[text.index(before: index)]
        if isWhole, "'\u{2019}".contains(before) { return false }
        return !(before.isLetter || before.isNumber) || hasNoSpaces(before) || hasNoSpaces(text[index])
    }

    private static func endsWord(_ index: String.Index, in text: String) -> Bool {
        index == text.endIndex || !(text[index].isLetter || text[index].isNumber)
    }
}

/// Where the library's search found its words, for a recording opened from the results to open there.
@MainActor
@Observable
final class SearchHits {
    struct Hit: Equatable {
        let entryID: LibraryEntry.ID
        let query: String
        let place: LibrarySearchIndex.Match.FirstHit

        /// The line the words were found in.
        func line(in lines: [TranscriptSegment]) -> TranscriptSegment? {
            // The index keeps hundredths of a second.
            if lines.indices.contains(place.segmentIndex), abs(lines[place.segmentIndex].start - place.seconds) <= 0.005 { return lines[place.segmentIndex] }
            return PageFollowing.lastBegun(at: place.seconds + 0.005, in: lines)
        }

        /// What Find looks for on the page, and the line it begins at: all that was typed if a line holds it, else the longest of its words in the line that was found. The library finds words apart from each other, Find only what stands together.
        func search(in lines: [TranscriptSegment]) -> (words: String, line: TranscriptSegment.ID)? {
            let query = LibrarySearchQuery(query)
            guard let found = line(in: lines) else { return nil }
            func holds(_ words: String, _ line: TranscriptSegment) -> Bool { !TranscriptFind.matches(of: .init(query: words), in: [line]).isEmpty }
            let whole = query.findText
            if holds(whole, found) { return (whole, found.id) }
            if let match = TranscriptFind.matches(of: .init(query: whole), in: lines).first { return (whole, match.segmentID) }
            let words = query.freeText.split(whereSeparator: \.isWhitespace).map(String.init).sorted { $0.count > $1.count }
            return words.first { holds($0, found) }.map { ($0, found.id) }
        }
    }

    /// No recording has all the words, and these have some.
    private(set) var isPartial = false
    /// Set from the tap on a result until its page has opened there.
    private(set) var opened: Hit?
    @ObservationIgnored private var query = ""
    @ObservationIgnored private var places: [LibraryEntry.ID: LibrarySearchIndex.Match.FirstHit] = [:]

    /// How many are worth looking at when none has all the words.
    static let mostPartial = 10

    /// Best first, each with the line that has most of the words. Only the first `detailed` say where that is.
    static func matches(for query: String, in library: LibraryStore, detailed: Int) async -> [LibrarySearchIndex.Match] {
        var matches = await library.search(query, snippetLimit: detailed)
        let words = SearchWords(query)
        guard !matches.isEmpty, !words.isSingle else { return matches }
        if matches[0].isPartial {
            let told = Set(await library.search(words.tellingQuery, snippetLimit: 0).map(\.entryID))
            // Nobody looks for the recordings that have only a "the" in common with what was typed.
            if told.isEmpty, matches.count > mostPartial { return [] }
            if !told.isEmpty { matches.removeAll { !told.contains($0.entryID) } }
            matches = Array(matches.prefix(mostPartial))
        }
        guard !Task.isCancelled else { return [] }
        // With one word to go by, the first line that has it is the place.
        let hits = await library.hits(for: matches.prefix(detailed).map(\.entryID), query: words.tellingQuery, limit: SearchWords(words.tellingQuery).isSingle ? 1 : nil)
        let places = await Task.detached(priority: .userInitiated) { hits.compactMapValues { words.best(of: $0.hits) } }.value
        return matches.map { match in
            guard let place = places[match.entryID] else { return match }
            return LibrarySearchIndex.Match(
                entryID: match.entryID, score: match.score, matchCount: match.matchCount, snippet: place.snippet, highlights: place.highlights,
                firstHit: .init(seconds: place.seconds, segmentIndex: place.segmentIndex, textOffset: place.textOffset),
                titleMatch: match.titleMatch, titleHighlights: match.titleHighlights, isPartial: match.isPartial
            )
        }
    }

    func found(_ matches: [LibrarySearchIndex.Match], for query: String) {
        self.query = query
        isPartial = matches.first?.isPartial == true
        places = Dictionary(matches.compactMap { match in match.firstHit.map { (match.entryID, $0) } }, uniquingKeysWith: { first, _ in first })
    }

    /// One found by its name alone opens at its top.
    func open(_ id: LibraryEntry.ID) {
        opened = places[id].map { Hit(entryID: id, query: query, place: $0) }
    }

    func take(for id: LibraryEntry.ID) -> Hit? {
        guard let hit = opened, hit.entryID == id else { return nil }
        opened = nil
        return hit
    }
}
