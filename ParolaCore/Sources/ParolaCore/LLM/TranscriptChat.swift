import Foundation

public enum TranscriptChatProvider: Sendable, Hashable {
    case onDevice
    case cloud(CloudLLMProviderID)
}

public enum TranscriptChat {
    /// Chat on the on-device model. `digest` builds the summary a long transcript is condensed around
    /// when it has none saved; without one the session summarises it itself, for its own life only.
    public static func makeSession(
        transcript: Transcript,
        history: [ChatMessage] = [],
        budget: TokenBudget? = nil,
        digest: (@Sendable () async throws -> Summary)? = nil,
        features: FeatureSet = .resolve()
    ) async throws -> TranscriptChatSession {
        try features.require(.ai)
        let budget = budget ?? .onDevice
        return try await session(
            transcript: transcript,
            history: history,
            budget: budget,
            makeDigest: digestProvider(for: transcript, budget: budget, digest: digest),
            makeModel: { try await LanguageModelFactory.makeOnDevice(instructions: $0, keepsConversation: true) }
        )
    }

    public static func makeSession(
        transcript: Transcript,
        history: [ChatMessage] = [],
        provider: TranscriptChatProvider,
        keyStore: APIKeyStore = KeychainAPIKeyStore.shared,
        managed: ManagedConfiguration = .shared,
        budget: TokenBudget? = nil,
        digest: (@Sendable () async throws -> Summary)? = nil,
        features: FeatureSet = .resolve()
    ) async throws -> TranscriptChatSession {
        try features.require(.ai)
        switch provider {
        case .onDevice:
            return try await makeSession(transcript: transcript, history: history, budget: budget, digest: digest, features: features)
        case .cloud(let id):
            return try await makeSession(
                transcript: transcript,
                history: history,
                budget: budget ?? .cloud(id),
                digest: digest,
                features: features,
                makeModel: { instructions in
                    try await LanguageModelFactory.makeBYOKCloud(
                        provider: id,
                        instructions: instructions,
                        keyStore: keyStore,
                        managed: managed
                    )
                }
            )
        }
    }

    /// Chat through a model the caller builds for the instructions it is handed. A transcript over
    /// `budget` is condensed the same way the on-device and cloud paths condense it.
    public static func makeSession(
        transcript: Transcript,
        history: [ChatMessage] = [],
        budget: TokenBudget,
        digest: (@Sendable () async throws -> Summary)? = nil,
        features: FeatureSet = .resolve(),
        makeModel: @escaping @Sendable (String) async throws -> any LanguageModel
    ) async throws -> TranscriptChatSession {
        try features.require(.ai)
        return try await session(
            transcript: transcript,
            history: history,
            budget: budget,
            makeDigest: digestProvider(for: transcript, budget: budget, digest: digest, summariseModel: {
                try await makeModel(SummaryService.textInstructions(for: SummaryOptions(actionItems: false)))
            }),
            makeModel: makeModel
        )
    }

    private static func session(
        transcript: Transcript,
        history: [ChatMessage],
        budget: TokenBudget,
        makeDigest: @escaping @Sendable () async throws -> Summary,
        makeModel: @escaping @Sendable (String) async throws -> any LanguageModel
    ) async throws -> TranscriptChatSession {
        if usesCondensedContext(for: transcript, budget: budget) {
            // Probe availability, key and policy now so an over-budget session fails at creation like the plain path.
            _ = try await makeModel("")
            let model = CondensedChatModel(transcript: transcript, budget: budget, makeDigest: makeDigest, makeModel: makeModel)
            return TranscriptChatSession(
                transcript: transcript, history: history, model: model, budget: budget,
                instructionTokens: budget.tokens - budget.condensedTurnTokens
            )
        }
        let instructions = systemInstructions(for: transcript)
        return TranscriptChatSession(
            transcript: transcript,
            history: history,
            model: try await makeModel(instructions),
            budget: budget,
            instructionTokens: budget.estimate(instructions)
        )
    }

    /// The system prompt a chat session runs with: the instructions plus the whole transcript,
    /// one timestamped line per segment. A caller that builds its own model needs these.
    public static func systemInstructions(for transcript: Transcript) -> String {
        systemInstructionsHeader + TranscriptPromptContext.timestampedLines(for: transcript) + systemInstructionsFooter
    }

    /// Behind a long transcript a small model has lost sight of the header, and opens its answers with who made it.
    private static let systemInstructionsFooter = """


        That was all of it. Answer the user's questions about the recording at once, in one or two sentences unless they ask for more, and don't say who you are.
        """

    private static func preamble(_ rule: String = "") -> String {
        """
        You answer questions about a transcript. \(rule)Be concise — one or two sentences unless the user asks for more. When you reference a moment from the audio, include its timestamp in MM:SS or HH:MM:SS form. If a message asks nothing about the transcript, answer it kindly in a few words and ask what the user would like to know about the recording; never quote the transcript then.
        """
    }

    /// Without it a small model makes one of two: Nora asks for the tables, Leo talks to the band, and the answer is that Leo talks to the band about the
    /// tables. Only with the whole transcript at hand: from excerpts it left out people who are in them.
    private static let apart = "Say only what is said in it. Keep apart who says what, and join no two statements into one. "

    private static let systemInstructionsHeader = """
        \(preamble(apart))

        Transcript follows. Each line is prefixed with its timestamp.


        """

    /// Sized from the lines' lengths: a long transcript is condensed without ever building its full instructions.
    static func usesCondensedContext(for transcript: Transcript, budget: TokenBudget) -> Bool {
        let utf8Count = systemInstructionsHeader.utf8.count + systemInstructionsFooter.utf8.count
            + TranscriptPromptContext.timestampedLinesUTF8Count(for: transcript)
        return budget.estimate(utf8Count: utf8Count) > budget.tokens
    }

    static func digestProvider(
        for transcript: Transcript,
        budget: TokenBudget,
        digest: (@Sendable () async throws -> Summary)? = nil,
        summariseModel: (@Sendable () async throws -> any LanguageModel)? = nil
    ) -> @Sendable () async throws -> Summary {
        if let summary = transcript.summary, !summary.text.isEmpty {
            return { summary }
        }
        if let digest { return digest }
        return {
            let service = SummaryService(budget: budget)
            if let summariseModel {
                return try await service.summarise(transcript, model: try await summariseModel())
            }
            return try await service.summarise(transcript)
        }
    }

    /// A transcript's segments with their words, so a condensed session tokenises once
    /// instead of once per question.
    struct KeywordIndex {
        let segments: [TranscriptSegment]
        let words: LibraryPassages.Words

        init(_ transcript: Transcript) {
            segments = transcript.segments
            words = LibraryPassages.Words(lines: transcript.segments.map(LibraryPassages.words(of:)))
        }
    }

    static func condensedInstructions(
        for transcript: Transcript,
        question: String,
        digest: Summary,
        budget: TokenBudget
    ) -> String {
        condensedInstructions(
            for: KeywordIndex(transcript),
            question: question,
            digest: digest,
            budget: budget
        )
    }

    static func condensedInstructions(
        for index: KeywordIndex,
        question: String,
        digest: Summary,
        budget: TokenBudget
    ) -> String {
        var out = """
        \(preamble())

        The transcript is too long to include whole. Below are its summary and the excerpts most relevant to the latest question. Timestamps are from the original recording.

        SUMMARY:
        \(digest.text)
        """
        if !digest.chapters.isEmpty {
            out += "\n\nCHAPTERS:\n"
            for chapter in digest.chapters {
                out += "\(Timecode.format(chapter.start))  \(chapter.title)\n"
            }
        }
        out += "\nRELEVANT EXCERPTS:\n"
        let remaining = budget.tokens - budget.condensedTurnTokens - budget.estimate(out) - budget.estimate(systemInstructionsFooter)
        for segment in relevantSegments(in: index, question: question, maxTokens: remaining, budget: budget) {
            out += TranscriptPromptContext.timestampedLine(for: segment) ?? ""
        }
        return out + systemInstructionsFooter
    }

    static func relevantSegments(
        in transcript: Transcript,
        question: String,
        maxTokens: Int,
        budget: TokenBudget
    ) -> [TranscriptSegment] {
        relevantSegments(in: KeywordIndex(transcript), question: question, maxTokens: maxTokens, budget: budget)
    }

    static func relevantSegments(
        in index: KeywordIndex,
        question: String,
        maxTokens: Int,
        budget: TokenBudget
    ) -> [TranscriptSegment] {
        let terms = LibraryPassages.terms(of: question)
        guard !terms.isEmpty, maxTokens > 0 else { return [] }
        let ranked = zip(index.segments, LibraryPassages.Hits(index.words, terms: terms).scores(in: 0))
            .compactMap { segment, score -> (segment: TranscriptSegment, score: Double)? in score > 0 ? (segment, score) : nil }
            .sorted { $0.score == $1.score ? $0.segment.start < $1.segment.start : $0.score > $1.score }
        var left = maxTokens
        var picked: [TranscriptSegment] = []
        for (segment, _) in ranked {
            let cost = budget.estimate(segment.text) + 4
            guard cost <= left else { continue }
            left -= cost
            picked.append(segment)
        }
        return picked.sorted { $0.start < $1.start }
    }
}
