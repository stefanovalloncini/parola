import Foundation
import ParolaCore
import SwiftUI

/// An answer about the library under one number for each recording, small and after the words it proves. The model writes one for every line
/// it read, as "[2][3][4] Launch notes: …".
enum NumberedAnswer {
    /// A recording an answer draws on, with the moments it cites from first to last.
    struct Recording: Identifiable {
        let number: Int
        let moments: [LibraryCitation]
        var id: String { moments[0].entryID }
    }

    static func recordings(in answer: LibraryAnswer) -> [Recording] {
        recordings(citedBy: answer.citations)
    }

    /// `isArriving` for the words of an answer still being written: its last line gets its numbers when it ends.
    static func blocks(of text: String, from passages: [LibraryPassage], isArriving: Bool = false, words: SpeakerWords = .app) -> [ChatMarkdown.Block] {
        let numbers = numbers(in: text, from: passages)
        let mentions = SpeakerMentions(of: LibraryAnswer.speakers(citedIn: text, from: passages), words: words)
        return ChatMarkdown.blocks(settled(text, from: passages, isArriving: isArriving)) { mentions.drawn(linking(numbers, in: $0)) }
    }

    /// The text with the numbers of one recording as one, and those before a sentence moved to its end.
    static func settled(_ text: String, from passages: [LibraryPassage], isArriving: Bool = false) -> String {
        let recordings = Dictionary(passages.map { ($0.number, $0.entryID) }, uniquingKeysWith: { first, _ in first })
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.enumerated().map { index, line in
            settled(line, recordings: recordings, isGrowing: isArriving && index == lines.count - 1)
        }.joined(separator: "\n")
    }

    private static func recordings(citedBy citations: [LibraryCitation]) -> [Recording] {
        var order: [String] = []
        var moments: [String: [LibraryCitation]] = [:]
        for citation in citations {
            if moments[citation.entryID] == nil { order.append(citation.entryID) }
            moments[citation.entryID, default: []].append(citation)
        }
        return order.enumerated().map { index, id in
            Recording(number: index + 1, moments: (moments[id] ?? []).sorted { $0.start < $1.start })
        }
    }

    /// The number a reader sees for each passage the text cites.
    private static func numbers(in text: String, from passages: [LibraryPassage]) -> [Int: Int] {
        let cited = recordings(citedBy: LibraryAnswer(question: "", text: text, passages: passages).citations)
        return Dictionary(cited.flatMap { recording in recording.moments.map { ($0.number, recording.number) } }, uniquingKeysWith: { first, _ in first })
    }

    private static func settled(_ line: Substring, recordings: [Int: String], isGrowing: Bool) -> String {
        var line = line
        if isGrowing, let half = line.firstMatch(of: /\s*\[[\d,;\s]*$/) { line = line[..<half.range.lowerBound] }
        let opening = line.prefixMatch(of: /\s*(?:(?:[-*+•]|\d+[.)]|#{1,6})\s+)?(?:\*\*|__)?/)?.range.upperBound ?? line.startIndex
        let runs = line[opening...].matches(of: /\s*\[\d+(?:\s*[,;]\s*\d+)*\](?:\s*[,;]?\s*\[\d+(?:\s*[,;]\s*\d+)*\])*/).map(\.range)
        guard let first = runs.first else { return String(line) }

        let leads = first.lowerBound == opening
        var out = String(line[..<opening])
        var held: [Int] = []
        var end = opening
        for run in runs {
            let words = line[end..<run.lowerBound]
            let numbers = line[run].matches(of: /\d+/).compactMap { Int($0.output) }
            let opensSentence = leads && run.upperBound < line.endIndex && (words.isEmpty || words.last.map { ".!?…。！？".contains($0) } == true)
            out += end == first.upperBound && leads ? words.drop(while: \.isWhitespace) : words
            if opensSentence {
                out += marks(held, recordings: recordings)
                held = numbers
            } else {
                out += marks(run.upperBound == line.endIndex ? held + numbers : numbers, recordings: recordings)
                if run.upperBound == line.endIndex { held = [] }
            }
            end = run.upperBound
        }
        var tail = line[end...]
        if out.count == line[..<opening].count { tail = tail.drop(while: \.isWhitespace) }
        out += tail
        guard !held.isEmpty, !isGrowing else { return out }
        while out.last?.isWhitespace == true { out.removeLast() }
        return out + marks(held, recordings: recordings)
    }

    /// The first of each recording's numbers; one that no passage has stays as it was written.
    private static func marks(_ numbers: [Int], recordings: [Int: String]) -> String {
        var seen = Set<String>()
        let known = numbers.filter { number in recordings[number].map { seen.insert($0).inserted } ?? false }
        let unknown = numbers.filter { recordings[$0] == nil }
        return known.map { "[\($0)]" }.joined() + unknown.map { " [\($0)]" }.joined()
    }

    private static func linking(_ numbers: [Int: Int], in words: AttributedString) -> AttributedString {
        var out = words
        let plain = String(words.characters)
        for match in plain.matches(of: /\[(\d+)\]/).reversed() {
            guard let passage = Int(match.output.1), let number = numbers[passage] else { continue }
            let start = out.characters.index(out.startIndex, offsetBy: plain.distance(from: plain.startIndex, to: match.range.lowerBound))
            let end = out.characters.index(start, offsetBy: match.output.0.count)
            let followsAnother = plain[..<match.range.lowerBound].hasSuffix("]")
            // A narrow space that doesn't break keeps the number on the line of its word.
            var mark = AttributedString(followsAnother ? ",\u{202F}\(number)" : "\u{202F}\(number)")
            mark.link = URL(string: "\(AskCitationLinks.scheme)://\(passage)")
            mark.font = .caption.weight(.medium)
            mark.foregroundColor = .secondary
            mark.baselineOffset = 5
            out.replaceSubrange(start..<end, with: mark)
        }
        return out
    }
}
