import Foundation

/// Apple's model can lose its way, most often over a transcript that repeats itself, and write the same few words until its window is full. That took
/// three minutes, held up every other app's requests and ended as "too long" over a text that wasn't.
enum RunawayAnswer {
    static let longestPhrase = 160
    /// Characters of the same thing over again: no list, table or refrain is this long, and a model gets there in seconds.
    static let repeatedCharacters = 400
    static let fewestCopies = 4
    private static let phraseLetters = 2

    /// Whether `answer` ends in one phrase written over and over.
    static func isRunaway(_ answer: String) -> Bool {
        let tail = Array(answer.suffix(repeatedCharacters + longestPhrase))
        guard tail.count >= repeatedCharacters else { return false }
        for phrase in 1...longestPhrase {
            var index = tail.count - 1
            while index >= phrase, tail[index] == tail[index - phrase] { index -= 1 }
            let run = tail.count - 1 - index + phrase
            guard run >= repeatedCharacters, run / phrase >= fewestCopies else { continue }
            return tail.suffix(phrase).count(where: \.isLetter) >= min(phraseLetters, phrase)
        }
        return false
    }
}
