import Foundation

/// The voices of one transcript, as a text about it mentions them: "Voce 1 ha detto" where a model wrote "Speaker 1 ha detto".
/// Like ``SpeakerWords`` it is for drawing only. The text it was given is what is stored, edited and sent to a model.
public struct SpeakerMentions: Hashable, Sendable {
    /// Draws nothing.
    public static let none = SpeakerMentions(of: [], words: SpeakerWords(numbered: "", unknown: ""))

    private let words: SpeakerWords
    private let labels: Set<String>

    /// Only the numbered voices among `labels` are drawn: any other number is something the text speaks of, or a voice named since.
    public init(of labels: some Sequence<String>, words: SpeakerWords) {
        self.words = words
        self.labels = Set(labels.filter { SpeakerWords.isNumbered($0) && words.drawn($0) != $0 })
    }

    /// `text` with every mention drawn, and an article right before one fitted to the word.
    public func drawn(_ text: String) -> String {
        edits(in: text).reversed().reduce(into: text) { $0.replaceSubrange($1.range, with: $1.words) }
    }

    /// The same for a text with links and styles, which stay on their words.
    public func drawn(_ text: AttributedString) -> AttributedString {
        let plain = String(text.characters)
        var out = text
        for edit in edits(in: plain).reversed() {
            let start = out.index(out.startIndex, offsetByCharacters: plain.distance(from: plain.startIndex, to: edit.range.lowerBound))
            let end = out.index(start, offsetByCharacters: plain.distance(from: edit.range.lowerBound, to: edit.range.upperBound))
            out.characters.replaceSubrange(start..<end, with: edit.words)
        }
        return out
    }

    /// A typed text with every voice it names by its drawn words given its stored label again: "Cosa dice Voce 1?" asks about "Speaker 1".
    public func stored(_ text: String) -> String {
        guard !labels.isEmpty else { return text }
        let drawn = words.numbered.components(separatedBy: "%lld").map(NSRegularExpression.escapedPattern(for:)).joined(separator: "([1-9][0-9]*)")
        guard let pattern = try? NSRegularExpression(pattern: "(?<![\\p{L}\\p{N}])\(drawn)(?![\\p{L}\\p{N}])", options: .caseInsensitive) else { return text }
        return pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed().reduce(into: text) { text, match in
            guard let mention = Range(match.range, in: text), let number = Range(match.range(at: 1), in: text) else { return }
            let label = "Speaker " + text[number]
            if labels.contains(label) { text.replaceSubrange(mention, with: label) }
        }
    }

    private struct Edit {
        let range: Range<String.Index>
        let words: String
    }

    private func edits(in text: String) -> [Edit] {
        guard !labels.isEmpty, text.contains("Speaker") else { return [] }
        let articles = Articles(language: words.language)
        return articles.pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)).flatMap { match -> [Edit] in
            guard let mention = Range(match.range(withName: "mention"), in: text), let number = Range(match.range(withName: "number"), in: text)
            else { return [] }
            let label = "Speaker " + text[number]
            guard labels.contains(label) else { return [] }
            let drawn = Edit(range: mention, words: words.drawn(label))
            guard let article = Range(match.range(withName: "article"), in: text), let gap = Range(match.range(withName: "gap"), in: text),
                  let fitted = articles.fitted(String(text[article])) else { return [drawn] }
            return [Edit(range: articles.joins ? article.lowerBound..<gap.upperBound : article, words: fitted), drawn]
        }
    }

    /// What the articles before "Speaker" become before the word it is drawn with: "la voce" in Italian, "l'intervenant" in French.
    private enum Articles {
        case none, italian, french

        init(language: String) {
            self = switch language.prefix(2) {
            case "it": .italian
            case "fr": .french
            default: .none
            }
        }

        /// The French ones lose the space after them.
        var joins: Bool { self == .french }

        var pattern: NSRegularExpression {
            switch self {
            case .none: Self.plain
            case .italian: Self.withItalian
            case .french: Self.withFrench
            }
        }

        func fitted(_ article: String) -> String? {
            let table = switch self {
            case .none: [String: String]()
            case .italian: Self.italianForms
            case .french: Self.frenchForms
            }
            guard let form = table[article.lowercased()] else { return nil }
            return article.first?.isUppercase == true ? form.prefix(1).uppercased() + form.dropFirst() : form
        }

        private static let italianForms = [
            "lo": "la", "il": "la", "dello": "della", "del": "della", "allo": "alla", "al": "alla", "dallo": "dalla", "dal": "dalla",
            "nello": "nella", "nel": "nella", "sullo": "sulla", "sul": "sulla",
        ]
        private static let frenchForms = ["le": "l'", "du": "de l'", "au": "à l'", "de": "d'"]

        private static let plain = pattern(articles: [])
        private static let withItalian = pattern(articles: italianForms.keys.sorted())
        private static let withFrench = pattern(articles: frenchForms.keys.sorted())

        /// A whole word "Speaker N" whose number isn't the start of a decimal, with Markdown's marks allowed between an article and it.
        private static func pattern(articles: [String]) -> NSRegularExpression {
            let boundary = #"(?<![\p{L}\p{M}\p{N}])"#
            let article = articles.isEmpty
                ? "(?<article>(?!))?(?<gap>(?!))?" : "(?:\(boundary)(?<article>(?i:\(articles.joined(separator: "|"))))(?<gap>[ \\u00A0]+)[*_]{0,3})?"
            let mention = #"(?<mention>Speaker[ \u00A0](?<number>[1-9][0-9]*))(?![\p{L}\p{M}\p{N}]|[.,][0-9])"#
            // Built from the constants above, so it always compiles.
            return try! NSRegularExpression(pattern: article + boundary + mention)
        }
    }
}
