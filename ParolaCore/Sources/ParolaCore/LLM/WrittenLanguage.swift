import Foundation
import NaturalLanguage

/// The language a model is asked to answer in, and whether it did. Japanese, Chinese and Korean are told apart by the script on the page: the
/// recognizer takes a line of Japanese in Chinese characters for Chinese, and a model told "Chinese" picks either way of writing it.
enum WrittenLanguage {
    fileprivate struct Letters {
        var han = 0, kana = 0, hangul = 0, other = 0

        init(_ text: String) {
            for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
                switch scalar.value {
                case 0x3041...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F: kana += 1
                case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x323AF: han += 1
                case 0x1100...0x11FF, 0x3130...0x318F, 0xAC00...0xD7AF: hangul += 1
                default: other += 1
                }
            }
        }

        var eastAsian: Int { han + kana + hangul }
        /// Running Japanese is about half kana, and no Chinese text holds more than a borrowed の.
        var isJapanese: Bool { 10 * kana >= han && kana > 0 }
    }

    /// What `transcript` is written in, with the script for Chinese. The words decide, as a translated run keeps the tag of the language that was
    /// spoken; between Japanese and Chinese the language somebody chose for the recording does.
    static func of(_ transcript: Transcript) -> String? {
        of(transcript.segments.map(\.text).joined(separator: " "), guess: TextLanguageGuess.dominantLanguage(of: transcript.segments), heardIn: transcript)
    }

    /// The same for one part of it.
    static func of(_ text: String, heardIn transcript: Transcript) -> String? {
        of(text, guess: TextLanguageGuess.dominantLanguage(of: text), heardIn: transcript)
    }

    /// The same, only where the transcript's own language agrees or the script leaves no doubt: the recognizer takes Slovenian for Croatian.
    static func surely(of transcript: Transcript) -> String? {
        of(transcript).flatMap { isSure($0, of: transcript) ? $0 : nil }
    }

    static func isSure(_ code: String, of transcript: Transcript) -> Bool {
        isToldByScript(code) || transcript.language.lowercased().hasPrefix(code)
    }

    private static func of(_ text: String, guess: String?, heardIn transcript: Transcript) -> String? {
        let letters = Letters(text)
        guard letters.eastAsian > letters.other else { return guess }
        if letters.hangul > letters.han + letters.kana { return "ko" }
        let chosen = transcript.languageDetection == nil ? String(transcript.language.lowercased().prefix(2)) : nil
        if letters.isJapanese || chosen == "ja" { return "ja" }
        return chineseScript(of: text)
    }

    private static func chineseScript(of text: String) -> String {
        likelihoods(of: text, among: [.simplifiedChinese, .traditionalChinese]).max { $0.value < $1.value }?.key.rawValue ?? "zh-Hans"
    }

    private static func likelihoods(of text: String, among languages: [NLLanguage] = []) -> [NLLanguage: Double] {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = languages
        recognizer.processString(String(text.prefix(1_200)))
        return recognizer.languageHypotheses(withMaximum: 8)
    }

    /// What the English instructions around it call `code`, and for Japanese, Chinese and Korean the same once more in the language itself, which
    /// a small model follows better than its name.
    static func sentence(_ what: String, in code: String) -> String {
        "Write \(what) in \(TranscriptLanguageName.english(code))." + (inItsOwnWords[code].map { " \($0)" } ?? "")
    }

    /// For a second try, after an answer in another language.
    static func reminder(_ code: String) -> String {
        let name = TranscriptLanguageName.english(code)
        return "Answer in \(name) and in no other language, titles included." + (inItsOwnWords[code].map { " \($0)" } ?? "")
    }

    private static let inItsOwnWords = [
        "ja": "必ず日本語で書いてください。", "zh-Hans": "请务必用简体中文书写。", "zh-Hant": "請務必用繁體中文書寫。", "ko": "반드시 한국어로 쓰세요.",
    ]

    static func isToldByScript(_ code: String) -> Bool { inItsOwnWords[code] != nil }

    /// Whether `answer` is surely written in another language than `code`. In doubt it isn't: a title can be two names.
    static func isOther(_ answer: String, than code: String) -> Bool {
        let letters = Letters(answer)
        switch code {
        case "ja":
            if letters.kana > 0 || letters.eastAsian < 4 { return letters.isForeign(besides: letters.eastAsian) }
            // Every Japanese sentence holds kana. A title may not, so one is only judged with the sentence that came with it.
            return letters.hangul > letters.han || letters.han >= shortestSentence || chinese(answer) >= 0.95 && !isInJapaneseCharacters(answer)
        case "ko":
            return letters.han + letters.kana >= 4 && letters.hangul < letters.han + letters.kana || letters.isForeign(besides: letters.hangul)
        case "zh", "zh-Hans", "zh-Hant", "yue":
            if letters.eastAsian >= 4, letters.isJapanese || letters.hangul > letters.han { return true }
            if letters.han >= 8, code.hasPrefix("zh-") {
                let other: NLLanguage = code == "zh-Hans" ? .traditionalChinese : .simplifiedChinese
                if likelihoods(of: answer, among: [.simplifiedChinese, .traditionalChinese])[other] ?? 0 >= 0.95 { return true }
            }
            return letters.isForeign(besides: letters.han)
        default:
            if letters.eastAsian >= 4, letters.eastAsian > letters.other { return true }
            guard letters.other >= shortestJudged, let own = recognized(as: code) else { return false }
            let likely = likelihoods(of: answer)
            guard let best = likely.max(by: { $0.value < $1.value }), best.value >= 0.9, !own.contains(best.key) else { return false }
            return likely.filter { own.contains($0.key) }.allSatisfy { $0.value < 0.02 }
        }
    }

    /// What the recognizer may call a text in `code`; nil for a language it doesn't know, whose texts it is just as sure are in a neighbour's:
    /// Serbian in Croatian, Malay in Indonesian, Afrikaans in Dutch.
    private static func recognized(as code: String) -> Set<NLLanguage>? {
        let code = Locale.Language(identifier: code).languageCode?.identifier ?? code
        if ["no", "nb", "nn", "da"].contains(code) { return [.norwegian, .danish] }
        return known.contains(code) ? [NLLanguage(rawValue: code)] : nil
    }

    private static let known: Set<String> = [
        "am", "ar", "bg", "bn", "ca", "cs", "de", "el", "en", "es", "fa", "fi", "fr", "gu", "he", "hi", "hr", "hu", "hy", "id", "is", "it", "ka", "kk", "km",
        "kn", "lo", "ml", "mr", "my", "nl", "or", "pa", "pl", "pt", "ro", "ru", "si", "sk", "sv", "ta", "te", "th", "tr", "uk", "ur", "vi",
    ]

    /// Letters under which a title or a line of names says too little about its language.
    private static let shortestJudged = 40
    private static let shortestSentence = 14

    private static func chinese(_ text: String) -> Double {
        let likely = likelihoods(of: text, among: [.japanese, .simplifiedChinese, .traditionalChinese])
        return (likely[.simplifiedChinese] ?? 0) + (likely[.traditionalChinese] ?? 0)
    }

    private static func isInJapaneseCharacters(_ text: String) -> Bool { text.data(using: .shiftJIS) != nil }
}

private extension WrittenLanguage.Letters {
    /// More of the text is in Latin or another alphabet than product names would explain.
    func isForeign(besides own: Int) -> Bool { other >= 40 && other > 4 * own }
}
