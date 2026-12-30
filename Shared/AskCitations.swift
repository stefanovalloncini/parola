import Foundation
import ParolaCore

/// A recording an answer cites, once however often it does, under the numbers the answer shows for it.
struct AskSource: Identifiable, Equatable {
    let first: LibraryCitation
    var numbers: [Int]

    var id: String { first.entryID }

    static func all(in answer: LibraryAnswer) -> [AskSource] {
        var sources: [AskSource] = []
        for (index, citation) in answer.citations.enumerated() {
            if let known = sources.firstIndex(where: { $0.id == citation.entryID }) {
                sources[known].numbers.append(index + 1)
            } else {
                sources.append(AskSource(first: citation, numbers: [index + 1]))
            }
        }
        return sources
    }
}

/// The [n] of an answer as links to the passages they name.
enum AskCitationLinks {
    static let scheme = "parola-citation"

    /// The answer as the chat shows a reply, with its citations linked.
    static func blocks(of answer: LibraryAnswer) -> [ChatMarkdown.Block] {
        blocks(of: answer.text, from: answer.passages)
    }

    /// The same for the words of an answer still being written from `passages`.
    static func blocks(of text: String, from passages: [LibraryPassage], words: SpeakerWords = .app) -> [ChatMarkdown.Block] {
        let shown = shownNumbers(in: text, from: passages)
        let mentions = SpeakerMentions(of: LibraryAnswer.speakers(citedIn: text, from: passages), words: words)
        return ChatMarkdown.blocks(text) { mentions.drawn(linking(passages, in: $0, shown: shown)) }
    }

    /// The model cites passages under the numbers it was given, which can start at [39]. A reader sees them counted from 1, in the
    /// order the answer first uses them.
    static func shownNumbers(in text: String, from passages: [LibraryPassage]) -> [Int: Int] {
        let cited = LibraryAnswer(question: "", text: text, passages: passages).citations
        return Dictionary(uniqueKeysWithValues: cited.enumerated().map { ($1.number, $0 + 1) })
    }

    /// Links [2] whole, and each number of [2, 5] on its own, written as `shown` has it; a number no passage has stays text.
    static func linking(_ passages: [LibraryPassage], in words: AttributedString, shown: [Int: Int]) -> AttributedString {
        let known = Set(passages.map(\.number))
        var text = words
        var cursor = text.startIndex
        for match in String(text.characters).matches(of: /\[(\d+)(?:\s*[,;]\s*\d+)*\]/) {
            guard let whole = text[cursor...].range(of: String(match.output.0)) else { continue }
            var inner = whole.lowerBound
            for digits in match.output.0.split(whereSeparator: { !$0.isNumber }) {
                guard let range = text[inner..<whole.upperBound].range(of: String(digits)) else { break }
                inner = range.upperBound
                guard let number = Int(digits), known.contains(number) else { continue }
                let isAlone = match.output.0.count == digits.count + 2
                text[isAlone ? whole : range].link = URL(string: "\(scheme)://\(number)")
            }
            cursor = whole.upperBound
        }
        return renumbered(text, as: shown)
    }

    /// The answer's plain text with the numbers a reader sees.
    static func shownText(of answer: LibraryAnswer) -> String {
        let shown = shownNumbers(in: answer.text, from: answer.passages)
        return answer.text.replacing(/\[\d+(?:\s*[,;]\s*\d+)*\]/) { match in
            String(match.output).replacing(/\d+/) { digits in
                Int(digits.output).flatMap { shown[$0] }.map(String.init) ?? String(digits.output)
            }
        }
    }

    private static func renumbered(_ linked: AttributedString, as shown: [Int: Int]) -> AttributedString {
        var out = AttributedString()
        for run in linked.runs {
            var piece = AttributedString(linked[run.range])
            if let link = run.link, link.scheme == scheme, let number = link.host().flatMap(Int.init), let new = shown[number],
               let digits = piece.range(of: String(number)) {
                piece.characters.replaceSubrange(digits, with: String(new))
            }
            out += piece
        }
        return out
    }

    static func citation(for url: URL, in passages: [LibraryPassage]) -> LibraryCitation? {
        guard url.scheme == scheme, let number = url.host().flatMap(Int.init) else { return nil }
        return passages.first { $0.number == number }.map(LibraryCitation.init)
    }
}
