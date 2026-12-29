import Foundation
import Observation
import ParolaCore

enum TranscriptFind {
    static let debounce: Duration = .milliseconds(150)

    /// What counts as a match, as on the Mac.
    struct Rule: Hashable, Sendable {
        /// Case and accents together.
        var isExact = false
        var wholeWords = false
    }

    /// What is typed in the find bar and how it is looked for.
    struct Search: Hashable, Sendable {
        var query = ""
        var rule = Rule()
    }

    static func matches(of search: Search, in lines: [TranscriptSegment]) -> [TranscriptMatch] {
        transcript(lines).findMatches(
            search.query, caseSensitive: search.rule.isExact, wholeWords: search.rule.wholeWords, foldingAccents: !search.rule.isExact
        )
    }

    /// The places of the matches in `text`.
    static func ranges(of search: Search, in text: String) -> [Range<String.Index>] {
        guard !search.query.isEmpty else { return [] }
        return matches(of: search, in: [TranscriptSegment(id: 0, start: 0, end: 0, text: text)])
            .compactMap { Range(NSRange($0.range), in: text) }
    }

    private static func transcript(_ lines: [TranscriptSegment]) -> Transcript {
        Transcript(segments: lines, language: "", modelName: "")
    }

    /// The lines that say something else once `match` is replaced, or every match when it is nil.
    static func replacing(
        _ search: Search, with replacement: String, at match: TranscriptMatch?, in lines: [TranscriptSegment]
    ) -> [NewWords] {
        let bare = transcript(lines.map { TranscriptSegment(id: $0.id, start: $0.start, end: $0.end, text: $0.text) })
        let edited = if let match {
            bare.applying(replacement: replacement, to: match)
        } else {
            bare.replacingAll(
                search.query, with: replacement,
                caseSensitive: search.rule.isExact, wholeWords: search.rule.wholeWords, foldingAccents: !search.rule.isExact
            )
        }
        let isTakenOut = replacement.allSatisfy(\.isWhitespace)
        return zip(lines, edited.segments).compactMap { line, new in
            guard new.text != line.text else { return nil }
            // A word taken out leaves the spaces from both its sides.
            return NewWords(line: line, text: isTakenOut ? new.text.singleSpaced : new.text)
        }
    }
}

@MainActor
@Observable
final class TranscriptFindState {
    /// One press of Replace or Replace All, worked out on the lines the matches were found in.
    struct Replacement {
        let lines: [NewWords]
        let count: Int
        /// The match to go on with.
        let next: TranscriptMatch?
    }

    var rule = TranscriptFind.Rule()
    var replacement = "" {
        didSet { if replacement != oldValue { replaced = nil } }
    }
    /// How many the last step replaced, for as long as undoing it is the next thing to undo.
    var replaced: Int?
    /// What the matches on the page are of.
    private(set) var applied = TranscriptFind.Search()
    private(set) var matches: [TranscriptMatch] = []
    private(set) var matchSet: Set<TranscriptSegment.ID> = []
    var currentMatchIndex = 0
    /// Goes up when Find is asked for with its bar open already: the keyboard goes back to the field.
    var typeRequests = 0
    /// While the page stands where it opened: at a match nobody stepped to.
    private(set) var isOpening = false
    /// The line to begin at, in place of the first match.
    @ObservationIgnored private var firstLine: TranscriptSegment.ID?

    @ObservationIgnored var debounce: Duration = TranscriptFind.debounce
    @ObservationIgnored private var lines: [TranscriptSegment] = []
    @ObservationIgnored private var linesVersion = 0

    var current: TranscriptMatch? {
        matches.isEmpty ? nil : matches[min(max(0, currentMatchIndex), matches.count - 1)]
    }

    var targetMatchID: TranscriptSegment.ID? { current?.segmentID }

    /// Which of the matches of its line the current one is.
    var currentPlaceInLine: Int {
        guard let current else { return 0 }
        return matches.lazy.filter { $0.segmentID == current.segmentID && $0.range.lowerBound < current.range.lowerBound }.count
    }

    /// The next search is already typed, and begins at `line`.
    func open(at line: TranscriptSegment.ID) {
        firstLine = line
    }

    func searchChanged(_ raw: String) async {
        let search = TranscriptFind.Search(query: raw.trimmingCharacters(in: .whitespacesAndNewlines), rule: rule)
        var found: [TranscriptMatch] = []
        if !search.query.isEmpty {
            if firstLine == nil { try? await Task.sleep(for: debounce) }
            guard !Task.isCancelled else { return }
            let lines = lines, version = linesVersion
            found = await Task.detached(priority: .userInitiated) { TranscriptFind.matches(of: search, in: lines) }.value
            guard !Task.isCancelled else { return }
            if version != linesVersion { found = TranscriptFind.matches(of: search, in: self.lines) }
        }
        replaced = nil
        currentMatchIndex = firstLine.flatMap { line in found.firstIndex { $0.segmentID == line } } ?? 0
        isOpening = firstLine != nil
        firstLine = nil
        applied = search
        apply(found)
    }

    func linesChanged(_ lines: [TranscriptSegment], resetsPosition: Bool = false) {
        let shown = resetsPosition ? nil : current
        self.lines = lines
        linesVersion += 1
        if resetsPosition { currentMatchIndex = 0 }
        apply(TranscriptFind.matches(of: applied, in: lines))
        // A line edited above it may match no more; the one in view stays the one in view.
        if let shown { show(shown) }
    }

    func retreat() {
        guard !matches.isEmpty else { return }
        isOpening = false
        currentMatchIndex = (currentMatchIndex - 1 + matches.count) % matches.count
    }

    func advance() {
        guard !matches.isEmpty else { return }
        isOpening = false
        currentMatchIndex = (currentMatchIndex + 1) % matches.count
    }

    func replacing(all: Bool) -> Replacement? {
        guard let current else { return nil }
        let chosen = all ? matches : [current]
        let ids = Set(chosen.map(\.segmentID)), found = lines.filter { ids.contains($0.id) }
        let texts = Dictionary(found.map { ($0.id, $0.text as NSString) }, uniquingKeysWith: { first, _ in first })
        return Replacement(
            lines: TranscriptFind.replacing(applied, with: replacement, at: all ? nil : current, in: found),
            count: chosen.count(where: { texts[$0.segmentID]?.substring(with: NSRange($0.range)) != replacement }),
            next: all ? nil : matchAfterReplacing(current)
        )
    }

    /// The new lines are in: goes on with the match after the replaced one, and not with one the new words contain.
    func replaced(_ step: Replacement) {
        replaced = step.count
        if let next = step.next { show(next) }
    }

    private func matchAfterReplacing(_ match: TranscriptMatch) -> TranscriptMatch? {
        guard let index = matches.firstIndex(of: match), matches.count > 1 else { return nil }
        var next = matches[(index + 1) % matches.count]
        if next.segmentID == match.segmentID, next.range.lowerBound > match.range.lowerBound {
            let shift = replacement.utf16.count - match.range.count
            next.range = next.range.lowerBound + shift..<next.range.upperBound + shift
        }
        return next
    }

    private func show(_ match: TranscriptMatch) {
        func distance(_ index: Int) -> Int { abs(matches[index].range.lowerBound - match.range.lowerBound) }
        let nearest = matches.indices.filter { matches[$0].segmentID == match.segmentID }.min { distance($0) < distance($1) }
        if let nearest { currentMatchIndex = nearest }
    }

    private func apply(_ found: [TranscriptMatch]) {
        matches = found
        matchSet = Set(found.map(\.segmentID))
    }
}
