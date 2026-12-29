import CoreML
import Foundation
import Testing
import WhisperKit
@testable import ParolaCore

/// A prompt stands in front of the prefill. These pin that WhisperKit's own filters still find their place behind it:
/// up to 1.1 they didn't, and a word list let windows open on blanks and timestamps run backwards.
@Suite("Whisper initial prompt")
struct WhisperInitialPromptTests {
    @Test("a prompt is encoded with a leading space and without special tokens")
    func promptIsEncodedForTheDecoder() {
        #expect(promptTokens("Parola", tokenizer: StubTokenizer()) == [32, 80, 97, 114, 111, 108, 97])
        #expect(promptTokens("Pa™", tokenizer: StubTokenizer()) == [32, 80, 97])
    }

    @Test("nothing to say leaves the prefill alone")
    func blankPromptsTokenizeToNothing() {
        #expect(promptTokens(nil, tokenizer: StubTokenizer()) == nil)
        #expect(promptTokens("   ", tokenizer: StubTokenizer()) == nil)
        #expect(promptTokens("Parola", tokenizer: nil) == nil)
    }

    @Test("a run without a prompt keeps the decoding as it was")
    func noPromptChangesNothing() {
        var decoding = DecodingOptions()
        applyInitialPrompt(nil, to: &decoding, tokenizer: StubTokenizer())
        #expect(decoding.promptTokens == nil)
        #expect(!decoding.suppressBlank)
    }

    @Test("a prompt goes in front of the prefill, and the first token may not be blank")
    func promptIsPutOnTheDecoding() {
        var decoding = DecodingOptions()
        applyInitialPrompt("Parola", to: &decoding, tokenizer: StubTokenizer())
        #expect(decoding.promptTokens == [32, 80, 97, 114, 111, 108, 97])
        #expect(decoding.usePrefillPrompt)
        #expect(decoding.suppressBlank)
    }

    @Test("WhisperKit's filters mask behind a prompt what they mask without one", arguments: [
        [], [96, 97], [96, 97, SpecialTokens.stub.timeTokenBegin + 5],
    ])
    func filtersFindTheirPlaceBehindAPrompt(tail: [Int]) throws {
        let promptFree = try filtered(unpromptedPrefill, tail: tail), prompted = try filtered(promptedPrefill, tail: tail)
        #expect(prompted == promptFree)
        #expect(prompted[SpecialTokens.stub.noTimestampsToken] == -.infinity)
        if tail.isEmpty {
            #expect(prompted[SpecialTokens.stub.endToken] == -.infinity)
            #expect(prompted[SpecialTokens.stub.whitespaceToken] == -.infinity)
        }
    }

    @Test("a streaming session decodes with a decoder of its own")
    func theStreamingSessionLeavesTheCachedDecoderAlone() throws {
        let shared = TextDecoder()
        shared.isModelMultilingual = true
        let own = StreamingTranscriptionSession.ownDecoder(borrowing: shared, tokenizer: StubTokenizer())
        #expect(own.isModelMultilingual)
        #expect(try #require(own as? TextDecoder) !== shared)
    }

    @Test("a run that transcribed nothing but the prompt back returns nothing")
    func thePromptEchoIsDropped() {
        let echo = [segment("  parola ")]
        #expect(TranscriptFinisher.droppingPromptEcho(echo, prompt: "Parola").isEmpty)
        #expect(TranscriptFinisher.droppingPromptEcho(echo, prompt: nil).count == 1)
        #expect(TranscriptFinisher.droppingPromptEcho([segment("Parola is an app.")], prompt: "Parola").count == 1)
        #expect(
            TranscriptFinisher.droppingPromptEcho(
                [segment("Parola"), segment("Parola")], prompt: "Parola"
            ).count == 2
        )
    }

    // MARK: - Fixtures

    private func segment(_ text: String) -> TranscriptSegment {
        TranscriptSegment(id: 0, start: 0, end: 1, text: text)
    }

    /// Mirrors `TextDecoder.prefillDecoderInputs`: start token, language and task for a
    /// multilingual model, then one timestamp token.
    private var unpromptedPrefill: [Int] {
        let tokens = SpecialTokens.stub
        return [tokens.startOfTranscriptToken, tokens.englishToken, tokens.transcribeToken, tokens.timeTokenBegin]
    }

    private var promptedPrefill: [Int] {
        [SpecialTokens.stub.startOfPreviousToken, 80, 97] + unpromptedPrefill
    }

    /// What the filters `TextDecoder` builds for a prefill leave of the logits after `tail`.
    private func filtered(_ prefill: [Int], tail: [Int]) throws -> [Float] {
        var decoding = DecodingOptions()
        applyInitialPrompt("Parola", to: &decoding, tokenizer: StubTokenizer())
        let decoder = TextDecoder()
        decoder.isModelMultilingual = true
        let filters = decoder.createLogitsFilters(options: decoding, initialPromptIndex: prefill.count, tokenizer: StubTokenizer())
        let logits = try filters.reduce(makeLogits()) { $1.filterLogits($0, withTokens: prefill + tail) }
        return readValues(logits)
    }

    private func makeLogits() throws -> MLMultiArray {
        let count = SpecialTokens.stub.timeTokenBegin + 20
        let logits = try MLMultiArray(shape: [1, 1, NSNumber(value: count)], dataType: .float16)
        logits.withUnsafeMutableBufferPointer(ofType: Float16.self) { buffer, _ in
            for index in 0..<count {
                buffer[index] = Float16(Float(index % 11) * 0.25 - 1.5)
            }
        }
        return logits
    }

    private func readValues(_ logits: MLMultiArray) -> [Float] {
        logits.withUnsafeBufferPointer(ofType: Float16.self) { buffer in buffer.map { Float($0) } }
    }
}

extension SpecialTokens {
    /// Whisper's real ids are five digits apart; these keep the same ordering in a vocabulary
    /// small enough to build a logits vector for.
    static let stub = SpecialTokens(
        endToken: 200,
        englishToken: 202,
        noSpeechToken: 207,
        noTimestampsToken: 205,
        specialTokenBegin: 200,
        startOfPreviousToken: 206,
        startOfTranscriptToken: 201,
        timeTokenBegin: 210,
        transcribeToken: 204,
        translateToken: 203,
        whitespaceToken: 32
    )
}

private struct StubTokenizer: WhisperTokenizer {
    let specialTokens = SpecialTokens.stub
    let allLanguageTokens: Set<Int> = []

    /// One token per Unicode scalar, so a character above `specialTokenBegin` stands in for the
    /// special token a prompt must not carry into the prefill.
    func encode(text: String) -> [Int] { text.unicodeScalars.map { Int($0.value) } }
    func decode(tokens: [Int]) -> String { "" }
    func convertTokenToId(_ token: String) -> Int? { nil }
    func convertIdToToken(_ id: Int) -> String? { nil }
    func splitToWordTokens(tokenIds: [Int]) -> (words: [String], wordTokens: [[Int]]) { ([], []) }
}
