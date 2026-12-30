import Foundation
import ParolaCore
import ParolaDictation

/// A pair on its way into the word list, waiting for a person to confirm it: what Parola writes, and what it should write.
struct WordDraft: Identifiable, Equatable {
    let id = UUID()
    var heard: String
    var written: String
    /// The dictation the word is in, shown to copy it from.
    var sample: String?
    /// The transcript the word was picked in, which can change with it.
    var openedOn: OpenTranscriptID?
    var language: String?
    var changesTranscript = true

    /// Both sides as the list keeps them; nil while one is empty or the two are the same.
    var pair: LearnedPair? {
        let heard = Self.trimmed(heard), written = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !heard.isEmpty, !written.isEmpty, heard != written else { return nil }
        return LearnedPair(heard: heard, written: written)
    }

    private static let opening = CharacterSet(charactersIn: "\"“”„«»‹›([{¿¡…–—")
    private static let closing = CharacterSet(charactersIn: "\"“”«»‹›)]}.,;:!?…–—")

    /// Without the marks of the sentence around it; the ones that belong to a name stay, as in .NET, C# and po'.
    static func trimmed(_ word: String) -> String {
        var scalars = Substring(word).unicodeScalars
        while let first = scalars.first, opening.union(.whitespacesAndNewlines).contains(first) { scalars.removeFirst() }
        while let last = scalars.last, closing.union(.whitespacesAndNewlines).contains(last) { scalars.removeLast() }
        return String(scalars)
    }
}

/// The offer after a correction by hand: the word that went and the one that came.
struct WordOffer: Identifiable, Equatable {
    let id = UUID()
    let pair: LearnedPair
    let openedOn: OpenTranscriptID
    var language: String?
}

extension RuleListsController {
    static let longestWord = 4

    /// A word or a short name can join the list; a sentence is no correction.
    static func offersAlwaysWriting(_ selection: String) -> Bool {
        let words = WordDraft.trimmed(selection).split(whereSeparator: \.isWhitespace)
        return (1...longestWord).contains(words.count) && selection.contains { $0.isLetter || $0.isNumber } && !selection.contains(where: \.isNewline)
    }

    func beginAlwaysWriting(_ selection: String, language: String?, in opened: OpenTranscriptID) {
        let word = WordDraft.trimmed(selection)
        wordDraft = WordDraft(heard: word, written: word, openedOn: opened, language: language)
    }

    func beginAlwaysWriting(fromDictation text: String) {
        wordDraft = WordDraft(heard: "", written: "", sample: text)
    }

    func takeWordOffer() {
        guard let offer = wordOffer else { return }
        wordOffer = nil
        wordDraft = WordDraft(heard: offer.pair.heard, written: offer.pair.written, openedOn: offer.openedOn, language: offer.language)
    }

    /// Closed by hand, a pair isn't offered again; one that only timed out may be.
    func refuseWordOffer() {
        guard let offer = wordOffer else { return }
        wordOffer = nil
        defaults.set(Array(rejectedLearnedWords.union([offer.pair.key])).sorted(), for: .learnedWordsRejected)
    }

    /// After a line was corrected by hand: a misheard name or term is offered for the list, by the rule that learns from a fixed dictation.
    func offerWord(correcting old: String, to new: String, language: String?, in opened: OpenTranscriptID) {
        guard settings.learnsFromFixes,
              let found = FixLearning.learnedPair(inserted: old, edited: new, typingOnAllowed: false) else { return }
        let pair = bare(found, language: language)
        // An entry for dictation alone doesn't help a transcript, so its word is offered again.
        let listed = wordRules.filter { !$0.enabled || $0.appliesTo.includesTranscripts }
        guard FixLearning.isWorthLearning(pair, isKnownWord: { spellingKnows($0, language) }),
              pair.heard != pair.heard.lowercased() || !isOrdinary(pair.heard, language: language),
              FixLearning.entry(for: pair, in: listed, rejected: rejectedLearnedWords) != nil else { return }
        wordOffer = WordOffer(pair: pair, openedOn: opened, language: language)
    }

    /// The word alone: "Nayar" out of "dell'Nayar" and "Nayar's", and small when only the start of a sentence gave it its capital.
    private func bare(_ pair: LearnedPair, language: String?) -> LearnedPair {
        var heard = pair.heard[...], written = pair.written[...]
        if let article = Self.article(of: heard), Self.article(of: written) == article {
            heard = heard.dropFirst(article.count)
            written = written.dropFirst(article.count)
        }
        for ending in ["'s", "’s"] where heard.hasSuffix(ending) && written.hasSuffix(ending) {
            let name = written.dropLast(ending.count)
            guard name.first?.isUppercase == true, !isOrdinary(String(name), language: language) else { continue }
            heard = heard.dropLast(ending.count)
            written = name
        }
        let startsSentence = !pair.writtenLooksLikeName && Self.isCapitalized(heard) && Self.isCapitalized(written)
        if startsSentence, isOrdinary(String(written), language: language) {
            return LearnedPair(heard: heard.lowercased(), written: written.lowercased())
        }
        return LearnedPair(heard: String(heard), written: String(written), writtenLooksLikeName: pair.writtenLooksLikeName)
    }

    /// "dell'" in "dell'Nayar". A capital before the apostrophe belongs to the name, as in O'Brien.
    private static func article(of word: Substring) -> String? {
        guard let mark = word.firstIndex(where: { "'’".contains($0) }), word.first?.isLowercase == true,
              word[word.index(after: mark)...].first?.isUppercase == true else { return nil }
        return word[..<mark] + "'"
    }

    private static func isCapitalized(_ word: Substring) -> Bool {
        word.first?.isUppercase == true && !word.dropFirst().contains(where: \.isUppercase)
    }

    /// Whether the dictionary knows every word of it written small, as it knows "bill" for "Bill".
    private func isOrdinary(_ words: String, language: String?) -> Bool {
        words.lowercased().split(whereSeparator: \.isWhitespace).allSatisfy { spellingKnows(WordDraft.trimmed(String($0)), language) }
    }

    func confirmWordDraft() {
        guard let draft = wordDraft, let rule = rule(for: draft) else { return }
        wordDraft = nil
        wordOffer = nil
        alwaysWrite(rule)
        if draft.changesTranscript, let opened = draft.openedOn { host?.write(rule, in: opened) }
    }

    /// The entry a draft makes. A name that is a word too, as Bill is, keeps to its capital, so "the bill" stays one.
    func rule(for draft: WordDraft) -> FindReplaceRule? {
        guard let pair = draft.pair else { return nil }
        let isName = pair.heard != pair.heard.lowercased() && isOrdinary(pair.heard, language: draft.language)
        return FindReplaceRule(find: pair.heard, replace: pair.written, caseSensitive: isName, wholeWord: true, source: .learned)
    }

    /// The list keeps one entry for what is heard: a second correction of the same word changes the first.
    func alwaysWrite(_ entry: FindReplaceRule) {
        let word = entry.find.lowercased()
        let first = wordRules.firstIndex { !$0.regex && Self.word(of: $0).lowercased() == word }
        let known = wordRules.firstIndex { rule in
            !rule.regex && (rule.caseSensitive || entry.caseSensitive ? Self.word(of: rule) == entry.find : Self.word(of: rule).lowercased() == word)
        }
        guard let known else {
            // A name goes ahead of an entry for the same letters in any case, which would take it first.
            wordRules.insert(entry, at: entry.caseSensitive ? first ?? wordRules.endIndex : wordRules.endIndex)
            return
        }
        var rule = wordRules[known]
        rule.find = entry.find
        rule.replace = entry.replace
        rule.caseSensitive = entry.caseSensitive
        rule.setWholeWord(true)
        rule.enabled = true
        rule.appliesTo = .both
        wordRules[known] = rule
    }

    private static func word(of rule: FindReplaceRule) -> String {
        rule.find.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
