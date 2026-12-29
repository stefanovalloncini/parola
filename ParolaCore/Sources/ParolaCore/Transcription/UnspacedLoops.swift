import Foundation

/// A decoder that lost its way over laughter or music writes "カタカタカタ…" until its window is full. Between spaces that is one word, so no loop of
/// words is found in it: here the same few characters again and again come down to one copy, in Chinese, Japanese and other text without spaces.
enum UnspacedLoops {
    static let longestPhrase = 24

    /// Copies back to back past which nobody is speaking. A laugh runs longer than any word said again.
    static func runawayCopies(phraseLength: Int) -> Int {
        switch phraseLength {
        case 1: 12
        case 2...3: 8
        case 4...7: 5
        default: 4
        }
    }

    static func cut(_ text: String) -> String {
        guard WordCounter.hasUnspacedLetters(text) else { return text }
        let characters = Array(text)
        var kept: [Character] = []
        var at = 0
        while at < characters.count {
            guard let loop = loop(in: characters, at: at) else {
                kept.append(characters[at])
                at += 1
                continue
            }
            kept += characters[at..<at + loop.phrase]
            at += loop.length
        }
        return kept.count == characters.count ? text : String(kept)
    }

    /// The loop that starts at `start`: the characters in its phrase, and in all its copies. One broken off part way counts only where the text
    /// ends, as what follows a loop and opens like it may be speech again.
    private static func loop(in characters: [Character], at start: Int) -> (phrase: Int, length: Int)? {
        guard characters[start].isLetter else { return nil }
        for phrase in 1...longestPhrase where start + 2 * phrase <= characters.count {
            var end = start + phrase
            while end < characters.count, characters[end] == characters[end - phrase] { end += 1 }
            let copies = (end - start) / phrase
            guard copies >= runawayCopies(phraseLength: phrase) else { continue }
            // Words between spaces are counted as words: "yes yes yes yes yes" is somebody, beside Japanese too.
            guard WordCounter.hasUnspacedLetters(String(characters[start..<start + phrase])) else { return nil }
            return (phrase, end == characters.count ? end - start : copies * phrase)
        }
        return nil
    }
}
