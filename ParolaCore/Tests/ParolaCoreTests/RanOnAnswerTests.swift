import Foundation
import os
import Testing
@testable import ParolaCore

@Suite("An answer that runs on")
struct RanOnAnswerTests {
    /// Runs on over any text that holds `trouble`, or that is longer than `most` characters, and echoes every other one in capitals.
    private final class Model: LanguageModel {
        let trouble: String?
        let most: Int
        let failure: any Error & Sendable
        private let asked = OSAllocatedUnfairLock(initialState: [String]())
        var questions: [String] { asked.withLock { $0 } }

        init(trouble: String? = nil, most: Int = .max, failure: any Error & Sendable = ReplyCutOff()) {
            self.trouble = trouble
            self.most = most
            self.failure = failure
        }

        func respond(history: [ChatTurn]) async throws -> String {
            let text = history.last?.text ?? ""
            asked.withLock { $0.append(text) }
            if text.count > most || trouble.map(text.contains) == true { throw failure }
            return text.replacingOccurrences(of: "Input:\n", with: "").uppercased()
        }
    }

    private func transcript(lines: Int, trouble: Int? = nil) -> Transcript {
        Transcript(segments: (0..<lines).map { index in
            let text = "line \(index) " + (index == trouble ? "loop" : "talk") + " " + String(repeating: "about the trip and the presents ", count: 3)
            return TranscriptSegment(id: index, start: Double(index) * 10, end: Double(index) * 10 + 9, text: text)
        }, language: "en", modelName: "test")
    }

    private let budget = TokenBudget(contextTokens: 4096, answerTokens: 1024, counting: .bytes(perToken: 3))

    private func run(_ name: String, on transcript: Transcript, _ model: Model) async throws -> PromptRunner.Answer {
        let prompt = try #require(Prompt.builtIns.first { $0.name == name })
        return try await PromptRunner.answer(prompt, on: transcript, budget: budget, features: .all) { _ in model }
    }

    @Test("a part the model runs on over is asked about in halves, and the answers come in order", arguments: ["Translate to English", "Professional tone"])
    func halvesAreJoined(prompt: String) async throws {
        let model = Model(most: 500)
        let answer = try await run(prompt, on: transcript(lines: 12), model)

        let order = (0..<12).map { answer.text.range(of: "LINE \($0) ")?.lowerBound }
        #expect(order.allSatisfy { $0 != nil })
        #expect(order.compactMap { $0 } == order.compactMap { $0 }.sorted())
        #expect(answer.leftOut.isEmpty)
        #expect(model.questions.count > 3)
    }

    @Test("only the lines that make the model run on are left out, and the answer says which")
    func troubleIsLeftOut() async throws {
        let answer = try await run("Translate to English", on: transcript(lines: 16, trouble: 5), Model(trouble: "loop"))

        // The shortest piece asked about holds two of these lines.
        for line in (0..<16) where !(4...5).contains(line) { #expect(answer.text.contains("LINE \(line) "), "line \(line)") }
        #expect(!answer.text.contains("LOOP"))
        let left = try #require(answer.leftOut.first)
        #expect(answer.leftOut.count == 1 && left.contains(52) && left.upperBound - left.lowerBound < 30, "\(answer.leftOut)")
    }

    @Test("a model that runs on over everything fails with its own error, after a bounded number of tries")
    func nothingAnswered() async throws {
        let model = Model(most: 0)
        await #expect(throws: ReplyCutOff.self) { try await run("Translate to English", on: transcript(lines: 16), model) }
        #expect(model.questions.count <= 8)

        // An hour's talk, with a service that charges for every one of them.
        let online = Model(most: 0)
        let translate = try #require(Prompt.builtIns.first { $0.name == "Translate to English" })
        await #expect(throws: ReplyCutOff.self) {
            try await PromptRunner.answer(translate, on: transcript(lines: 600), budget: .cloud(.openAI), features: .all) { _ in online }
        }
        #expect(online.questions.count <= 8, "\(online.questions.count)")
    }

    @Test("a long talk full of trouble is asked about a bounded number of times, and what is left out is said")
    func manyTroubles() async throws {
        let lines = (0..<400).map { index in
            TranscriptSegment(
                id: index, start: Double(index) * 10, end: Double(index) * 10 + 9,
                text: "line \(index) \(index % 5 == 0 ? "loop" : "talk") " + String(repeating: "about the trip and the presents ", count: 3)
            )
        }
        let talk = Transcript(segments: lines, language: "en", modelName: "test")
        let model = Model(trouble: "loop")
        let answer = try await run("Translate to English", on: talk, model)
        let windows = await TranscriptWindows.split(
            talk, budget: budget, instructions: "", answer: .asLongAsInput, line: { $0.text + "\n" }, render: { $0.promptText }
        ).count
        #expect(windows > 3 && model.questions.count <= windows + 2 + 2 * max(24, 6 * (windows + 2)), "\(model.questions.count) for \(windows)")
        for (index, line) in lines.enumerated() where !answer.text.contains("LINE \(index) ") {
            #expect(answer.leftOut.contains { $0.lowerBound <= line.start && $0.upperBound >= line.end }, "line \(index) is missing and nothing says so")
        }
    }

    @Test("one endless line is cut at a sentence and answered, in Japanese too")
    func oneLongLine() async throws {
        let sentence = "今日は先週の温泉旅行のお話とお土産の紹介をしたいと思います。"
        let line = TranscriptSegment(id: 0, start: 0, end: 300, text: String(repeating: sentence, count: 40))
        let halves = try #require(TranscriptWindows.halves(of: Transcript(segments: [line], language: "ja", modelName: "test")))
        #expect(halves.map { $0.text.hasSuffix("。") } == [true, true])
        #expect(halves.map(\.text).joined() == line.text)
        #expect(halves[0].segments[0].end == halves[1].segments[0].start)

        let figures = String(repeating: "we paid 3.5 million at example.com ", count: 20)
        let numbers = TranscriptSegment(id: 0, start: 0, end: 60, text: figures)
        let ofNumbers = try #require(TranscriptWindows.halves(of: Transcript(segments: [numbers], language: "en", modelName: "test")))
        #expect(ofNumbers.map(\.text).joined(separator: " ").split(separator: " ") == figures.split(separator: " "), "no number or address is cut in two")

        let answer = try await run("Translate to English", on: Transcript(segments: [line], language: "ja", modelName: "test"), Model(most: 400))
        #expect(answer.text.components(separatedBy: sentence).count - 1 == 40)
    }

    @Test("any other failure still ends the job at once")
    func otherFailures() async throws {
        let model = Model(most: 0, failure: CloudLLMError.disabledByPolicy)
        await #expect(throws: CloudLLMError.self) { try await run("Translate to English", on: transcript(lines: 16), model) }
        #expect(model.questions.count == 1)
    }

    @Test("chapters are asked for in halves too, each kept to its own stretch")
    func chapters() async throws {
        struct Chapters: LanguageModel {
            func respond(history: [ChatTurn]) async throws -> String {
                let text = history.last?.text ?? ""
                guard text.count < 1_500 else { throw ReplyCutOff() }
                let first = text.components(separatedBy: "MUST start at ").last?.prefix(5) ?? "00:00"
                return "\(first) The trip from \(first)\n59:59 Nowhere"
            }
        }
        let chapters = try await SmartChapters.generate(for: transcript(lines: 16), model: Chapters(), budget: budget)
        #expect(chapters.count >= 2)
        #expect(chapters.first?.start == 0)
        #expect(chapters.map(\.start) == chapters.map(\.start).sorted())
        #expect(chapters.allSatisfy { $0.start < 160 })

        let line = TranscriptSegment(id: 0, start: 0, end: 600, text: String(repeating: "We talked about the trip and the presents. ", count: 60))
        let ofOneLine = try await SmartChapters.generate(for: Transcript(segments: [line], language: "en", modelName: "test"), model: Chapters(), budget: budget)
        #expect(ofOneLine.count >= 2 && Set(ofOneLine.map(\.start)).count == ofOneLine.count, "\(ofOneLine.map(\.start))")
        let ofAnHour = try await SmartChapters.generate(for: transcript(lines: 360), model: Chapters(), budget: TokenBudget(tokens: 100_000))
        #expect(ofAnHour.count > 2 && ofAnHour.count <= TranscriptWindows.chapterLimit, "\(ofAnHour.count)")
    }

    @Test("the same words over and over are a runaway; lists, tables and refrains are not")
    func runaway() {
        let talk = "Today I'd like to talk about last week's trip. "
        #expect(RunawayAnswer.isRunaway(talk + String(repeating: "It makes a clattering sound. ", count: 30)))
        #expect(RunawayAnswer.isRunaway(talk + String(repeating: "カタ", count: 300)))
        #expect(RunawayAnswer.isRunaway(talk + String(repeating: "ha", count: 300) + "h"))
        #expect(!RunawayAnswer.isRunaway(talk + String(repeating: "No, no, no. ", count: 5)))
        #expect(!RunawayAnswer.isRunaway(talk + String(repeating: "| --- ", count: 100) + "|"))
        #expect(!RunawayAnswer.isRunaway(talk + String(repeating: " ", count: 900)))
        #expect(!RunawayAnswer.isRunaway((1...200).map { "- [ ] Send letter \($0)" }.joined(separator: "\n")))
        #expect(!RunawayAnswer.isRunaway(String(repeating: "It makes a clattering sound. ", count: 30) + "Then we went home and had some tea."))
    }
}
