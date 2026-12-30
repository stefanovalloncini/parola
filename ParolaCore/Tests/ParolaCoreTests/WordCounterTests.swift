import Foundation
import Testing
@testable import ParolaCore

@Suite("Words counted as the script writes them")
struct WordCounterTests {
    @Test("text between spaces counts as it always did", arguments: [
        "Hello there, it's 3:45 p.m.", "L'amministratore ha detto: sì — subito.", "¿Cuándo llega el autobús? A las 12:30.",
        "Aujourd'hui, c'est l'été : 25 °C !", "Die Straßenbahn fährt um 8 Uhr.", "안녕하세요 여러분, 오늘은 여행 이야기예요.",
        "Привет, как дела?", "مرحبا كيف حالك", "नमस्ते आप कैसे हैं", "  two \n\t lines\u{00A0}here  ", "👍🏽 ok", "", "   ", "—",
    ])
    func spacedTextIsUnchanged(text: String) {
        #expect(!WordCounter.hasUnspacedLetters(text))
        #expect(WordCounter.count(text) == text.split(whereSeparator: \.isWhitespace).count)
        #expect(WordCounter.words(in: text).map(String.init) == text.split(whereSeparator: \.isWhitespace).map(String.init))
    }

    @Test("a sentence without spaces counts its words, not one", arguments: [
        ("今日は先週の温泉旅行のお話をしたいと思います。", 10...18), ("大家好，今天想和大家聊聊上周的温泉旅行。", 9...15),
        ("大家好，今天想和大家聊聊上週的溫泉旅行。", 9...15), ("วันนี้ฉันจะเล่าเรื่องการเดินทางไปบ่อน้ำพุร้อน", 7...16),
        ("ມື້ນີ້ຂ້ອຍຈະເລົ່າເລື່ອງການເດີນທາງ", 4...14), ("ថ្ងៃនេះខ្ញុំនឹងនិយាយអំពីដំណើរកម្សាន្ត", 4...14), ("ဒီနေ့ခရီးသွားတဲ့အကြောင်းပြောမယ်", 4...16),
    ])
    func unspacedTextIsCounted(text: String, expected: ClosedRange<Int>) {
        #expect(WordCounter.hasUnspacedLetters(text))
        #expect(expected.contains(WordCounter.count(text)), "\(WordCounter.count(text)): \(WordCounter.words(in: text))")
    }

    @Test("a name in another script keeps its place in the count")
    func mixedText() {
        #expect(WordCounter.count("We met at 東京 yesterday") == 5)
        #expect(WordCounter.count("iPhone を 買いました") >= 4)
        // Only the name differs from the same line without one, so nothing else may.
        #expect(TranscriptOutline.title(from: "We met at 東京. Then we all went home and slept") == "We met at 東京")
        #expect(WordCounter.opening(of: "It's well-known that 東京 is big, isn't it", words: 6) == "It's well-known that 東京 is big,")
        func line(_ id: Int, _ text: String) -> TranscriptSegment { TranscriptSegment(id: id, start: Double(id), end: Double(id) + 1, text: text) }
        let merged = SentenceMerger.merged([line(0, "So we went to 東京 and we looked at the towers there"), line(1, "and at the river and at the bridge over it too")])
        #expect(merged.count == 2, "21 words are too many for an English line")
    }

    @Test("lines counted on many threads at once count as they do one after another")
    func countsFromManyThreads() async {
        let lines = ["今日は先週の温泉旅行のお話をしたいと思います。", "大家好，今天想和大家聊聊上周的温泉旅行。", "วันนี้ฉันจะเล่าเรื่องการเดินทางไปบ่อน้ำพุร้อน", "We met at 東京 yesterday"]
        let alone = lines.map { WordCounter.count($0) }
        await withTaskGroup(of: Bool.self) { group in
            for round in 0..<400 { group.addTask { WordCounter.count(lines[round % 4]) == alone[round % 4] } }
            for await same in group { #expect(same) }
        }
    }

    @Test("a name made of the opening words is as long in Japanese as in English, and unchanged there")
    func openings() {
        #expect(WordCounter.opening(of: "So  the budget is set and we meet again", words: 4) == "So the budget is")
        let line = "そうですね、すごく楽しかったですね。久しぶりに家族みんなで行けたのが本当によかったです。"
        let opening = WordCounter.opening(of: line, words: 6)
        #expect(line.hasPrefix(opening) && (6...20).contains(opening.count), "\(opening)")
        #expect(TranscriptOutline.title(from: line) == opening + "…")
        #expect(TranscriptOutline.title(from: "はい。") == "はい。")
    }

    @Test("a confirmed Japanese line leaves the words that are still coming")
    func captionsKeepTheRest() {
        var captions = LiveCaptionsState(maxLines: 3)
        captions.apply(.partial(text: "今日は温泉の話です。次に"))
        let line = TranscriptSegment(id: 0, start: 0, end: 2, text: "今日は温泉の話です。")
        captions.confirm(line, printing: line)
        #expect(captions.partial == "次に")
    }

    @Test("every count of a transcript agrees")
    func countsAgree() throws {
        let segments = [
            TranscriptSegment(id: 0, start: 0, end: 4, text: "そうですね、すごく楽しかったですね。温泉、最高でした。", speaker: "A"),
            TranscriptSegment(id: 1, start: 4, end: 8, text: "Yes, it was. 温泉は最高！", speaker: "A"),
        ]
        let transcript = Transcript(segments: segments, language: "ja", modelName: "m")
        let stats = try TranscriptTextStats.compute(segments: segments)

        #expect(stats.wordCount == transcript.wordCount)
        #expect(stats.wordCount == segments.reduce(0) { $0 + WordCounter.count($1.text) })
        #expect(stats.wordCount > 15)
        #expect(SpeakerStats.compute(for: transcript).first?.wordCount == transcript.wordCount)
        #expect(stats.sentenceCount == 4)
        #expect(stats.segmentWordCounts.allSatisfy { $0 > 5 })
        #expect(stats.topWords.first == WordFrequency.Entry(word: "温泉", count: 2) || stats.topWords.first?.count == 2)
        #expect(!stats.topWords.contains { $0.word == "です" || $0.word.count > 8 })
    }

    @Test("Auto-detect trusts a Japanese window it hears clearly, and still doubts two words of it")
    func japaneseIsEvidence() {
        let japanese = LanguageProbe(
            locale: Locale(identifier: "ja_JP"),
            outcome: LanguageProbeOutcome(text: "今日は先週の温泉旅行のお話とお土産の紹介をしたいと思います。", confidence: 0.92)
        )
        let english = LanguageProbe(locale: Locale(identifier: "en_US"), outcome: LanguageProbeOutcome(text: "Kill our central no on sen ryoko", confidence: 0.41))
        #expect(AutoLanguage.decide(probes: [english, japanese], fallback: Locale(identifier: "en_US")).detection == .detected("ja"))

        let little = LanguageProbe(locale: Locale(identifier: "ja_JP"), outcome: LanguageProbeOutcome(text: "はい。", confidence: 0.92))
        #expect(AutoLanguage.decide(probes: [little], fallback: Locale(identifier: "en_US")).detection == .assumed("ja"))
    }

    @Test("where no language says how sure it is, English words are not outnumbered by Japanese word breaks")
    func yieldsAreComparedBySpaces() {
        let english = LanguageProbe(
            locale: Locale(identifier: "en_US"), outcome: LanguageProbeOutcome(text: "so today I want to talk about our trip to the hot springs last week")
        )
        let japanese = LanguageProbe(
            locale: Locale(identifier: "ja_JP"), outcome: LanguageProbeOutcome(text: "ソートゥデイアイウォントゥトークアバウトアワートリップトゥザホットスプリングスラストウィークでした")
        )
        #expect(AutoLanguage.decide(probes: [english, japanese], fallback: Locale(identifier: "ja_JP")).detection == .detected("en"))
    }

    @Test("Japanese fragments join without a space and stop at a readable length")
    func fragmentsJoin() {
        func line(_ id: Int, _ text: String) -> TranscriptSegment { TranscriptSegment(id: id, start: Double(id), end: Double(id) + 1, text: text) }
        #expect(SentenceMerger.merged([line(0, "今日は先週の"), line(1, "温泉旅行のお話です。")]).map(\.text) == ["今日は先週の温泉旅行のお話です。"])
        let long = (0..<8).map { line($0, "今日は先週の温泉旅行のお話を") }
        let merged = SentenceMerger.merged(long)
        #expect(merged.count >= 3, "\(merged.map(\.text))")
        #expect(SentenceMerger.merged([line(0, "Today I want"), line(1, "to talk about it.")]).map(\.text) == ["Today I want to talk about it."])
    }

    @Test("counting a long meeting takes no longer than splitting it, but for the script that needs word breaks")
    func speed() {
        let english = String(repeating: "So the budget is set and we meet again on Friday at ten. ", count: 4_000)
        let japanese = String(repeating: "今日は先週の温泉旅行のお話とお土産の紹介をしたいと思います。", count: 1_000)
        let clock = ContinuousClock()
        let split = clock.measure { _ = english.split(whereSeparator: \.isWhitespace).count }
        let counted = clock.measure { _ = WordCounter.count(english) }
        let broken = clock.measure { _ = WordCounter.count(japanese) }
        print("JP speed: split \(split), counted \(counted), Japanese of the same length \(broken)")
        #expect(counted < split * 3 + .milliseconds(50))
    }
}
