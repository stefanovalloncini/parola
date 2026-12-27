import Foundation
import ParolaCore

/// A recording an answer cites, once however often it does.
struct AskSource: Identifiable, Equatable {
    let first: LibraryCitation
    var numbers: [Int]

    var id: String { first.entryID }

    static func all(in answer: LibraryAnswer) -> [AskSource] {
        var sources: [AskSource] = []
        for citation in answer.citations.sorted(by: { $0.number < $1.number }) {
            if let index = sources.firstIndex(where: { $0.id == citation.entryID }) {
                sources[index].numbers.append(citation.number)
            } else {
                sources.append(AskSource(first: citation, numbers: [citation.number]))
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
        ChatMarkdown.blocks(answer.text) { linking(answer.passages, in: $0) }
    }

    /// Links [2] whole, and each number of [2, 5] on its own; a number no passage has stays text.
    static func linking(_ passages: [LibraryPassage], in words: AttributedString) -> AttributedString {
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
        return text
    }

    static func citation(for url: URL, in passages: [LibraryPassage]) -> LibraryCitation? {
        guard url.scheme == scheme, let number = url.host().flatMap(Int.init) else { return nil }
        return passages.first { $0.number == number }.map(LibraryCitation.init)
    }
}
