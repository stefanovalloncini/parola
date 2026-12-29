import Foundation
import Observation
import ParolaCore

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

    /// Set from the tap on a result until its page has opened there.
    private(set) var opened: Hit?
    @ObservationIgnored private var query = ""
    @ObservationIgnored private var places: [LibraryEntry.ID: LibrarySearchIndex.Match.FirstHit] = [:]

    func found(_ matches: [LibrarySearchIndex.Match], for query: String) {
        self.query = query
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
