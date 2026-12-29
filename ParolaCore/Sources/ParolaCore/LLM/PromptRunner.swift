import Foundation

public enum PromptRunner {
    public static func run(
        _ prompt: Prompt,
        on text: String,
        model: any LanguageModel,
        features: FeatureSet = .resolve()
    ) async throws -> String {
        try features.require(.ai)
        let envelope = buildUserMessage(for: prompt, text: text)
        return try await model.respond(to: envelope)
    }

    /// Runs `prompt` over the transcript's `promptText`, speaker labels kept. A transcript too long for
    /// `budget` is sent window by window, each small enough for the answer `answer` expects (the prompt's
    /// own by default), and the answers are joined in order.
    public static func run(
        _ prompt: Prompt,
        on transcript: Transcript,
        model: any LanguageModel,
        budget: TokenBudget,
        answer: AnswerLength? = nil,
        features: FeatureSet = .resolve()
    ) async throws -> String {
        try await self.answer(prompt, on: transcript, model: model, budget: budget, length: answer, features: features).text
    }

    /// The same, with the stretches of the recording the model gave no answer about.
    public static func answer(
        _ prompt: Prompt,
        on transcript: Transcript,
        model: any LanguageModel,
        budget: TokenBudget,
        length: AnswerLength? = nil,
        features: FeatureSet = .resolve()
    ) async throws -> Answer {
        try features.require(.ai)
        let windows = await windows(of: transcript, for: prompt, budget: budget, answer: length ?? prompt.answerLength)
        return try await joinedAnswer(prompt, about: windows, in: prompt.answerLanguage(for: transcript), model: model)
    }

    /// The answers about each window, in order. A window whose answer runs on is asked about in halves.
    /// One in another language than `language` is asked for once more, and stays when the second is no better.
    private static func joinedAnswer(
        _ prompt: Prompt, about windows: [TranscriptWindows.Window], in language: String?, model: any LanguageModel
    ) async throws -> Answer {
        let found = try await TranscriptWindows.answers(about: windows) { part in
            let message = buildUserMessage(for: prompt, text: part.promptText)
            let answer = try await model.respond(to: message)
            // A part of a meeting in two languages may be answered in its own.
            guard let language, WrittenLanguage.isOther(answer, than: language),
                  WrittenLanguage.isOther(answer, than: WrittenLanguage.of(part) ?? language) else { return answer }
            ParolaLog.notice(.ai, "a prompt was answered in another language, asking again", [.language: .safe(LanguageToken(language))])
            let again = try? await model.respond(to: message + "\n\n" + WrittenLanguage.reminder(language))
            try Task.checkCancellation()
            return again.map { WrittenLanguage.isOther($0, than: language) || $0.isEmpty ? answer : $0 } ?? answer
        }
        guard found.given.count > 1 else { return Answer(text: found.given.first ?? "", leftOut: found.leftOut) }
        let texts = found.given.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        return Answer(text: texts.joined(separator: "\n\n"), leftOut: found.leftOut)
    }

    /// Runs `prompt` over the transcript on a model `makeModel` sets up with the instructions it is given.
    /// A meeting too long for one call gives a follow-up email for each window; a second run makes them one, and they stay
    /// as they are when it can't.
    public static func run(
        _ prompt: Prompt,
        on transcript: Transcript,
        budget: TokenBudget,
        features: FeatureSet = .resolve(),
        makeModel: @Sendable (_ instructions: String) async throws -> any LanguageModel
    ) async throws -> String {
        try await answer(prompt, on: transcript, budget: budget, features: features, makeModel: makeModel).text
    }

    /// What a prompt made of a transcript.
    public struct Answer: Sendable, Equatable {
        public var text: String
        /// The numbers, times, dates and amounts in it that the transcript doesn't state, for someone to look at. Only a prompt that promises to
        /// state nothing new is checked.
        public var unsaid: [String]
        /// Stretches of the recording the model gave no answer about, however short a piece it was asked for.
        public var leftOut: [Range<Double>]

        public init(text: String, unsaid: [String] = [], leftOut: [Range<Double>] = []) {
            self.text = text
            self.unsaid = unsaid
            self.leftOut = leftOut
        }
    }

    /// Runs `prompt` as ``run(_:on:budget:features:makeModel:)`` does and checks the answer of one that promises to state nothing new. Where it
    /// does, that part of the transcript is asked for once more; what is still there comes back beside the text, which is never thrown away.
    public static func answer(
        _ prompt: Prompt,
        on transcript: Transcript,
        budget: TokenBudget,
        features: FeatureSet = .resolve(),
        makeModel: @Sendable (_ instructions: String) async throws -> any LanguageModel
    ) async throws -> Answer {
        let prompt = prompt.namingLanguage(of: transcript)
        guard prompt.promise == .nothingNew else {
            return try await merged(prompt, on: transcript, budget: budget, features: features, makeModel: makeModel)
        }
        try features.require(.ai)
        let windows = await windows(of: transcript, for: prompt, budget: budget, answer: prompt.answerLength)
        let model = try await makeModel(prompt.instructions)
        func answer(about part: Transcript) async throws -> Answer {
            let message = buildUserMessage(for: prompt, text: part.promptText)
            let said = StatedFacts(in: part.promptText, language: transcript.language)
            func check(_ text: String) -> Answer {
                let reply = StatedFacts(in: text, language: StatedFacts.language(of: text, expecting: transcript.language))
                return Answer(text: text.trimmingCharacters(in: .whitespacesAndNewlines), unsaid: said.phrasesAdded(by: reply))
            }
            var answer = check(try await model.respond(to: message))
            if !answer.unsaid.isEmpty {
                do {
                    let again = try await makeModel(prompt.asked(againAfter: [], madeUp: answer.unsaid).instructions)
                    let second = check(try await again.respond(to: message))
                    if !second.text.isEmpty, second.unsaid.count < answer.unsaid.count { answer = second }
                } catch {
                    try Task.checkCancellation()
                }
            }
            return answer
        }
        let found = try await TranscriptWindows.answers(about: windows, ask: answer(about:))
        let unsaid = found.given.flatMap(\.unsaid).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return Answer(text: found.given.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n"), unsaid: unsaid, leftOut: found.leftOut)
    }

    private static func merged(
        _ prompt: Prompt,
        on transcript: Transcript,
        budget: TokenBudget,
        features: FeatureSet,
        makeModel: @Sendable (_ instructions: String) async throws -> any LanguageModel
    ) async throws -> Answer {
        try features.require(.ai)
        let whole = try await answer(prompt, on: transcript, model: makeModel(prompt.instructions), budget: budget, features: features)
        guard prompt.id == Prompt.followUpEmailID, EmailDraft.subjectLineCount(in: whole.text) > 1 else { return whole }
        let merge = Prompt.followUpEmailMerge
        do {
            let merged = try await run(merge, on: whole.text, model: makeModel(merge.instructions), features: features)
            return merged.allSatisfy(\.isWhitespace) ? whole : Answer(text: merged, leftOut: whole.leftOut)
        } catch {
            try Task.checkCancellation()
            return whole
        }
    }

    /// The user turn for `text`. The prompt's instructions travel once, as the model's own
    /// instructions, so this carries only the input, marked as such unless the prompt answers it directly.
    public static func buildUserMessage(for prompt: Prompt, text: String) -> String {
        prompt.useSystemInstructions ? "Input:\n\(text)" : text
    }

    private static func windows(
        of transcript: Transcript, for prompt: Prompt, budget: TokenBudget, answer: AnswerLength
    ) async -> [TranscriptWindows.Window] {
        await TranscriptWindows.split(
            transcript, budget: budget, instructions: prompt.instructions, answer: answer, line: promptLine(for:),
            render: { buildUserMessage(for: prompt, text: $0.promptText) }
        )
    }

    /// A segment's share of `promptText`, counted as if it opened a new speaker's turn.
    private static func promptLine(for segment: TranscriptSegment) -> String? {
        let body = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        guard let speaker = segment.speaker?.trimmingCharacters(in: .whitespacesAndNewlines), !speaker.isEmpty else {
            return body + "\n"
        }
        return "\(speaker): \(body)\n"
    }
}
