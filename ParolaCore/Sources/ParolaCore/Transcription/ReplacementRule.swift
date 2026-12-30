import Foundation
import os

/// A find-and-replace rule as dictation corrections, snippets and transcript rules all compile it; `match` keeps each one's semantics.
package struct ReplacementRule: Sendable {
    package enum Match: Sendable {
        /// Foundation's substring search, as `replacingOccurrences(of:with:options:)` runs it.
        case substring
        /// `find` taken literally, anchored at each edge that is a letter, mark, digit or `_`.
        case literalWord
        /// Like `literalWord`, and a composed "é" also matches a decomposed one, as `substring` does.
        case wholeWord
        /// `find` is a regular expression and `replace` a template.
        case regex
    }

    package var find: String
    package var replace: String
    package var match: Match
    package var caseSensitive: Bool
    /// A word written small on both sides takes the capital the text gave it, as at the start of a sentence.
    package var keepsCapital: Bool

    package init(find: String, replace: String, match: Match, caseSensitive: Bool, keepsCapital: Bool = false) {
        self.find = find
        self.replace = replace
        self.match = match
        self.caseSensitive = caseSensitive
        self.keepsCapital = keepsCapital && match == .wholeWord && !caseSensitive
            && find == find.lowercased() && replace == replace.lowercased() && find != replace
    }

    /// Whether the rule has anything to find: a blank `find` would rewrite every gap between words.
    package var isBlank: Bool {
        find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Nil for a blank rule and for a pattern that doesn't compile.
    package func compiled() -> CompiledReplacement? {
        guard !isBlank else { return nil }
        switch match {
        case .substring:
            return CompiledReplacement(rule: self, regex: nil)
        case .regex:
            return RegexCache.shared.regex(find, caseSensitive: caseSensitive).map { CompiledReplacement(rule: self, regex: $0) }
        case .literalWord:
            return compiledWord(underscoreIsWordCharacter: true, canonicallyEquivalent: false)
        case .wholeWord:
            return compiledWord(underscoreIsWordCharacter: true, canonicallyEquivalent: true)
        }
    }

    private func compiledWord(underscoreIsWordCharacter: Bool, canonicallyEquivalent: Bool) -> CompiledReplacement? {
        let isWord: (Character) -> Bool = { $0.isLetter || $0.isNumber || $0.unicodeScalars.first?.properties.generalCategory == .nonspacingMark || (underscoreIsWordCharacter && $0 == "_") }
        let edgeClass = underscoreIsWordCharacter ? "[\\p{L}\\p{M}\\p{N}_]" : "[\\p{L}\\p{M}\\p{N}]"
        func pattern(for text: String) -> String? {
            guard let first = text.first, let last = text.last else { return nil }
            // An anchor on a punctuation edge ("...", "(c)") could never match next to a letter, so only word edges get one.
            let lead = isWord(first) ? "(?<!\(edgeClass))" : ""
            let trail = isWord(last) ? "(?!\(edgeClass))" : ""
            let body = canonicallyEquivalent ? Self.canonicallyEquivalentPattern(for: text) : NSRegularExpression.escapedPattern(for: text)
            return lead + body + trail
        }
        guard let whole = pattern(for: find), let regex = RegexCache.shared.regex(whole, caseSensitive: caseSensitive) else { return nil }
        // "Rossi" into "De Rossi" takes a "De Rossi" that stands there as one, or it would come out "De De Rossi".
        if match == .wholeWord, replace.count > find.count, let written = pattern(for: replace),
           regex.firstMatch(in: replace, range: NSRange(replace.startIndex..., in: replace)) != nil {
            return RegexCache.shared.regex("(?:\(written)|\(whole))", caseSensitive: caseSensitive).map { CompiledReplacement(rule: self, regex: $0) }
        }
        return CompiledReplacement(rule: self, regex: regex)
    }
}

extension ReplacementRule {
    /// ICU doesn't equate "é" with "e\u{301}", so each character that has two forms matches either.
    fileprivate static func canonicallyEquivalentPattern(for text: String) -> String {
        text.map { character in
            let composed = String(character).precomposedStringWithCanonicalMapping
            let decomposed = String(character).decomposedStringWithCanonicalMapping
            guard !composed.unicodeScalars.elementsEqual(decomposed.unicodeScalars) else { return NSRegularExpression.escapedPattern(for: composed) }
            return "(?:\(NSRegularExpression.escapedPattern(for: composed))|\(NSRegularExpression.escapedPattern(for: decomposed)))"
        }.joined()
    }
}

package struct CompiledReplacement: Sendable {
    private let rule: ReplacementRule
    private let regex: NSRegularExpression?
    private let template: String

    fileprivate init(rule: ReplacementRule, regex: NSRegularExpression?) {
        self.rule = rule
        self.regex = regex
        self.template = Self.template(for: rule.replace, match: rule.match)
    }

    package func apply(to text: String) -> String {
        apply(to: text, template: template)
    }

    /// For a replacement written afresh on each use, such as a snippet's placeholders: the pattern stays compiled.
    package func apply(to text: String, replacement: String) -> String {
        apply(to: text, template: Self.template(for: replacement, match: rule.match))
    }

    package func hasMatch(in text: String) -> Bool {
        guard let regex else {
            return text.range(of: rule.find, options: rule.caseSensitive ? [] : [.caseInsensitive]) != nil
        }
        return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    private func apply(to text: String, template: String) -> String {
        guard let regex else {
            let options: NSString.CompareOptions = rule.caseSensitive ? [] : [.caseInsensitive]
            return text.replacingOccurrences(of: rule.find, with: template, options: options)
        }
        let whole = NSRange(text.startIndex..., in: text)
        guard rule.keepsCapital else { return regex.stringByReplacingMatches(in: text, range: whole, withTemplate: template) }
        let out = NSMutableString(string: text)
        for match in regex.matches(in: text, range: whole).reversed() {
            let isCapital = Range(match.range, in: text).map { text[$0].first?.isUppercase == true } ?? false
            out.replaceCharacters(in: match.range, with: isCapital ? rule.replace.prefix(1).uppercased() + rule.replace.dropFirst() : rule.replace)
        }
        return out as String
    }

    private static func template(for replacement: String, match: ReplacementRule.Match) -> String {
        switch match {
        case .substring, .regex: return replacement
        case .literalWord, .wholeWord: return NSRegularExpression.escapedTemplate(for: replacement)
        }
    }
}

/// Patterns compiled once per process: a Unicode-class lookaround costs ~0.3 ms, and rule lists rebuild on every edit.
private final class RegexCache: Sendable {
    static let shared = RegexCache()

    /// Bytes, not the `String`: Swift equates "café" with "cafe\u{301}", ICU matches them as different patterns.
    private struct Key: Hashable {
        let pattern: [UInt8]
        let caseSensitive: Bool
    }

    /// Enough for a rule list imported from a file; past it the cache starts over rather than growing with each edit.
    private static let limit = 4096

    private let entries = OSAllocatedUnfairLock<[Key: NSRegularExpression?]>(initialState: [:])

    func regex(_ pattern: String, caseSensitive: Bool) -> NSRegularExpression? {
        let key = Key(pattern: Array(pattern.utf8), caseSensitive: caseSensitive)
        if let cached = entries.withLock({ $0[key] }) { return cached }
        let compiled = try? NSRegularExpression(pattern: pattern, options: caseSensitive ? [] : [.caseInsensitive])
        entries.withLock { entries in
            if entries.count >= Self.limit { entries.removeAll(keepingCapacity: true) }
            entries[key] = compiled
        }
        return compiled
    }
}
