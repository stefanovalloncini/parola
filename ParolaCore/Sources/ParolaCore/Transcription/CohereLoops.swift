import Foundation

/// Over voices it can't follow, Cohere writes the same few words until its window is full: "le" sixty times over a memo's
/// far voices. Such a run comes down to one copy; a repetition short enough to be someone talking stays. Takes one window's
/// words, since no loop outlives its window and a "yeah" now and then over ten minutes is speech.
enum CohereLoops {
    static func cut(_ words: [CohereWindows.Word]) -> [CohereWindows.Word] {
        // A loop leaves the heads too few frames to time it, so all of a window's Japanese can be one word.
        let words = words.map { word in
            guard word.spaceless else { return word }
            var word = word
            word.text = UnspacedLoops.cut(word.text)
            return word
        }
        let spoken = words.indices.compactMap { index -> (index: Int, key: String)? in
            let key = words[index].text.lowercased().filter { $0.isLetter || $0.isNumber }
            return key.isEmpty ? nil : (index, key)
        }
        let keys = spoken.map(\.key), isSpaceless = words.contains(where: \.spaceless)
        var kept: [CohereWindows.Word] = []
        var from = 0
        var at = 0
        while at < spoken.count {
            guard let loop = loop(in: keys, at: at, isSpaceless: isSpaceless) else {
                at += 1
                continue
            }
            kept += words[from..<spoken[at + loop.phrase].index]
            at += loop.length
            from = at < spoken.count ? spoken[at].index : words.count
        }
        return kept + words[from...]
    }

    /// The loop that starts at `start`: the words in its phrase, and in all its copies. One broken off part way counts only
    /// where the window ends, as words after a loop that open like it may be speech again. Japanese comes in pieces, not words: "いや" is one or two
    /// of them, so there the characters of a phrase say how often somebody would repeat it.
    private static func loop(in keys: [String], at start: Int, isSpaceless: Bool) -> (phrase: Int, length: Int)? {
        for phrase in 1...RepetitionLoop.longestRunawayPhrase where start + 2 * phrase <= keys.count {
            var end = start + phrase
            while end < keys.count, keys[end] == keys[end - phrase] { end += 1 }
            let copies = (end - start) / phrase
            let most = isSpaceless
                ? UnspacedLoops.runawayCopies(phraseLength: keys[start..<start + phrase].reduce(0) { $0 + $1.count })
                : RepetitionLoop.runawayCopies(phraseLength: phrase)
            guard copies >= most else { continue }
            return (phrase, end == keys.count ? end - start : copies * phrase)
        }
        return nil
    }
}
