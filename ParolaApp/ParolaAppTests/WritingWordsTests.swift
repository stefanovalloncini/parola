import QuartzCore
import Testing
@testable import Parola

@MainActor
@Suite("Blank words of a text on its way")
struct WritingWordsTests {
    @Test("the words fill their lines without touching, and come in reading order", arguments: [CGSize(width: 700, height: 78), CGSize(width: 340, height: 66)])
    func wordsFillTheLines(size: CGSize) {
        let words = WritingWords.words(in: size, lines: 3)
        let rows = Dictionary(grouping: words, by: \.frame.minY).sorted { $0.key < $1.key }.map(\.value)
        let ends = rows.map { ($0.map(\.frame.maxX).max() ?? 0) / size.width }
        let apart = rows.allSatisfy { row in zip(row, row.dropFirst()).allSatisfy { $0.frame.maxX < $1.frame.minX } }
        let ordered = zip(words, words.dropFirst()).allSatisfy { $0.comes < $1.comes }
        #expect(rows.count == 3)
        #expect(apart)
        #expect(ordered)
        #expect(ends[0] > 0.85 && ends[0] <= 0.98)
        #expect(ends[2] < 0.55)
        #expect(words.first?.comes == 0)
    }

    @Test("no room holds no words, and one line is the short one")
    func fewLines() {
        #expect(WritingWords.words(in: .zero, lines: 3).isEmpty)
        #expect(WritingWords.words(in: CGSize(width: 300, height: 22), lines: 0).isEmpty)
        let end = WritingWords.words(in: CGSize(width: 300, height: 22), lines: 1).map(\.frame.maxX).max() ?? 0
        #expect(end < 165)
        let long = WritingWords.words(in: CGSize(width: 300, height: 110), lines: 5)
        #expect(Set(long.map(\.frame.minY)).count == 5)
    }

    @Test("they move at fifteen frames a second, and stand still when told to")
    func movesWithFewFrames() throws {
        let words = WritingWords()
        words.lay(out: CGSize(width: 500, height: 78), lines: 3)
        let first = try #require(words.layer.sublayers?.first)
        #expect(first.animation(forKey: "come") == nil)
        words.moves = true
        #expect(first.animation(forKey: "come")?.preferredFrameRateRange == WritingWords.frames)
        #expect(words.layer.animation(forKey: "fade") != nil)
        words.moves = false
        #expect(first.animation(forKey: "come") == nil)
        #expect(words.layer.animation(forKey: "fade") == nil)
    }
}
