import Testing
@preconcurrency import WhisperKit
@testable import ParolaCore

@Suite("Loops in text without spaces")
struct UnspacedLoopsTests {
    @Test("a runaway comes down to one copy and the talk around it stays")
    func runawayIsCut() {
        #expect(UnspacedLoops.cut("音がするんです。" + String(repeating: "カタ", count: 90) + "箱もかわいいし。") == "音がするんです。カタ箱もかわいいし。")
        #expect(UnspacedLoops.cut(String(repeating: "は", count: 200)) == "は")
        #expect(UnspacedLoops.cut(String(repeating: "おいしい、", count: 30) + "おい") == "おいしい、")
        #expect(UnspacedLoops.cut(String(repeating: "谢谢大家。", count: 12)) == "谢谢大家。")
    }

    @Test("someone laughing or repeating a word is left alone", arguments: [
        "ははははは、そうですね。", "はいはいはい、わかりました。", "カタカタカタカタ音がする。", "おいしい、おいしい、おいしい！", "予算は1000000000000円です。", "So so so so so so so so so so so so so.",
    ])
    func speechStays(text: String) {
        #expect(UnspacedLoops.cut(text) == text)
    }

    @Test("Cohere's untimed window and an untimed Whisper line lose the loop too")
    func enginesUseIt() {
        let loop = "音がするんです。" + String(repeating: "カタ", count: 90)
        let word = CohereWindows.Word(text: loop, start: 80, end: 89, confidence: 1, estimated: true, spaceless: true)
        #expect(CohereLoops.cut([word]).map(\.text) == ["音がするんです。カタ"])
        #expect(CohereLoops.cut([word]).map(\.end) == [89])
        #expect(RepetitionLoop.cuttingRunaway(TranscriptionSegment(text: loop))?.text == "音がするんです。カタ")
        #expect(RepetitionLoop.cuttingRunaway(TranscriptionSegment(text: "音がするんです。")) == nil)
    }
}
