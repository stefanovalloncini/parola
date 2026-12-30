import Foundation
import NaturalLanguage
import os

/// Counts words as the text's script writes them: what stands between spaces, and, in Chinese, Japanese, Thai, Lao, Khmer and Burmese, which put
/// none between words, what the system's word breaks find.
public enum WordCounter {
    public static func count(_ text: some StringProtocol) -> Int {
        guard hasUnspacedLetters(text) else { return text.split(whereSeparator: \.isWhitespace).count }
        return text.split(whereSeparator: \.isWhitespace).reduce(0) { $0 + words(in: $1).count }
    }

    /// Whether `text` is written without spaces, and doesn't only hold a name or a word that is.
    static func isUnspaced(_ text: some StringProtocol) -> Bool {
        hasUnspacedLetters(text) && count(text) >= 2 * text.split(whereSeparator: \.isWhitespace).count
    }

    /// The words of `text`, those of an unspaced script without the punctuation between them.
    static func words(in text: some StringProtocol) -> [Substring] {
        guard hasUnspacedLetters(text) else { return text.split(whereSeparator: \.isWhitespace).map { Substring($0) } }
        return text.split(whereSeparator: \.isWhitespace).flatMap { run -> [Substring] in
            guard hasUnspacedLetters(run) else { return [Substring(run)] }
            let run = String(run)
            let found = breaks(in: run).map { run[$0] }
            return found.isEmpty ? [run[...]] : found
        }
    }

    /// `text` in pieces that each begin with a word and keep what follows it, so that joined they are the text again.
    static func pieces(of text: String) -> [String] {
        let starts = breaks(in: text).dropFirst().map(\.lowerBound)
        return zip([text.startIndex] + starts, starts + [text.endIndex]).map { String(text[$0..<$1]) }
    }

    /// The first `count` words of `text`, for a name made of how something begins. Without spaces it takes half as many again, as word breaks count
    /// endings and particles.
    public static func opening(of text: String, words count: Int) -> String {
        guard isUnspaced(text) else { return text.split(whereSeparator: \.isWhitespace).prefix(count).joined(separator: " ") }
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return breaks(in: line).prefix(count * 3 / 2).last.map { String(line[..<$0.upperBound]) } ?? line
    }

    /// One for all counts: a new tokenizer loads its dictionary, which takes thirty times as long as breaking a line. Only the holder of the lock uses it.
    private static let tokenizer = OSAllocatedUnfairLock(uncheckedState: NLTokenizer(unit: .word))

    private static func breaks(in text: String) -> [Range<String.Index>] {
        tokenizer.withLockUnchecked { tokenizer in
            tokenizer.string = text
            return tokenizer.tokens(for: text.startIndex..<text.endIndex)
        }
    }

    /// Whether `text` holds a letter of a script that is written without spaces. Its bytes are read, so a text in any other costs next to nothing.
    static func hasUnspacedLetters(_ text: some StringProtocol) -> Bool {
        text.utf8.withContiguousStorageIfAvailable(hasUnspacedLetters) ?? Array(text.utf8).withUnsafeBufferPointer(hasUnspacedLetters)
    }

    private static func hasUnspacedLetters(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var index = 0
        while index < bytes.count {
            let lead = bytes[index]
            guard lead >= 0xE0 else {
                index += 1
                continue
            }
            let length = lead < 0xF0 ? 3 : 4
            guard index + length <= bytes.count else { return false }
            var scalar = UInt32(lead & (lead < 0xF0 ? 0x0F : 0x07))
            for offset in 1..<length { scalar = scalar << 6 | UInt32(bytes[index + offset] & 0x3F) }
            if unspaced.contains(where: { $0.contains(scalar) }) { return true }
            index += length
        }
        return false
    }

    private static let unspaced: [ClosedRange<UInt32>] = [
        0x4E00...0x9FFF, 0x3041...0x30FF, 0x31F0...0x31FF, 0x3400...0x4DBF, 0x20000...0x323AF, 0xF900...0xFAFF, 0xFF66...0xFF9F,
        0x0E01...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF,
    ]
}
