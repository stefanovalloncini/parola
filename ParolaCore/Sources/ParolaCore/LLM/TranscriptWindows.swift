import Foundation

/// Cuts a transcript into consecutive runs of segments that each fit one call to the model.
/// How long a call's answer can run, which decides how much input each window may carry.
public enum AnswerLength: Sendable, Hashable {
    /// A few hundred tokens whatever the input: summaries, chapters, lists.
    case brief
    /// Up to as long as the input: a rewrite hands back what it was given.
    case asLongAsInput
}

enum TranscriptWindows {
    struct Window: Sendable {
        let transcript: Transcript
        let text: String
    }

    /// Where a window sits among the others and how many of the chapters it should mark.
    struct Part: Equatable, Sendable {
        let index: Int
        let count: Int
        let chapters: Int

        /// The longest a part's note can read, so a window is measured with room for it.
        static let widest = Part(index: 99, count: 99, chapters: 99)
    }

    /// The most chapters a transcript gets, however many windows it was read in.
    static let chapterLimit = 10

    /// How many chapters a transcript read in one piece is asked for: a minute doesn't hold five subjects.
    static func wholeChapterCount(of transcript: Transcript) -> String {
        let seconds = (transcript.segments.map(\.end).max() ?? 0) - (transcript.segments.first?.start ?? 0)
        return switch seconds {
        case ..<180: "one to three"
        case ..<600: "two to five"
        case ..<1_200: "four to eight"
        default: "five to ten"
        }
    }

    /// Each window's share of `chapterLimit`, by the stretch of the recording it covers.
    static func parts(of windows: [Window], in transcript: Transcript) -> [Part] {
        let end = transcript.segments.map(\.end).max() ?? 0
        return windows.indices.map { index in
            let start = index == 0 ? 0 : windows[index].transcript.segments.first?.start ?? 0
            let stop = index + 1 < windows.count ? windows[index + 1].transcript.segments.first?.start ?? end : end
            let share = end > 0 ? (Double(chapterLimit) * (stop - start) / end).rounded() : 1
            return Part(index: index + 1, count: windows.count, chapters: max(1, Int(share)))
        }
    }

    /// `line` is one segment's share of the text, `render` a window's whole text; never returns an empty list.
    static func split(
        _ transcript: Transcript,
        budget: TokenBudget,
        instructions: String,
        answer: AnswerLength = .brief,
        line: (TranscriptSegment) -> String?,
        render: (Transcript) -> String
    ) async -> [Window] {
        let limit = await inputLimit(budget: budget, instructions: instructions, answer: answer)
        let whole = render(transcript)
        if whole.utf8.count <= limit {
            return [Window(transcript: transcript, text: whole)]
        }
        let wholeCount = await budget.count(whole)
        if wholeCount <= limit {
            return [Window(transcript: transcript, text: whole)]
        }
        // Calibrated against the one real count; the 5 % slack absorbs windows denser than the average.
        let scale = Double(wholeCount) / Double(budget.estimate(whole))
        func cost(_ segment: TranscriptSegment) -> Double {
            line(segment).map { Double(budget.estimate($0)) * scale } ?? 0
        }
        let frame = Double(budget.estimate(render(transcript.windowed([])))) * scale
        let lineLimit = max(1, (Double(limit) - frame) * 0.95)

        var runs: [[TranscriptSegment]] = []
        var current: [TranscriptSegment] = []
        var used = 0.0
        for segment in transcript.segments {
            let segmentCost = cost(segment)
            if !current.isEmpty && used + segmentCost > lineLimit {
                runs.append(current)
                current = []
                used = 0
            }
            current.append(segment)
            used += segmentCost
        }
        if !current.isEmpty { runs.append(current) }

        var windows: [Window] = []
        var carried: [TranscriptSegment] = []
        var next = 0
        while next < runs.count || !carried.isEmpty {
            let run = carried + (next < runs.count ? runs[next] : [])
            next += 1
            let (kept, rest) = await trimmed(run, of: transcript, limit: limit, budget: budget, cost: cost, render: render)
            windows += kept
            carried = rest
        }
        return windows.isEmpty ? [Window(transcript: transcript, text: whole)] : windows
    }

    /// Fits a run by handing its last segments on to the next run, a few tries at most, then by halving.
    private static func trimmed(
        _ run: [TranscriptSegment],
        of transcript: Transcript,
        limit: Int,
        budget: TokenBudget,
        cost: (TranscriptSegment) -> Double,
        render: (Transcript) -> String
    ) async -> (windows: [Window], carried: [TranscriptSegment]) {
        var kept = run
        var carried: [TranscriptSegment] = []
        for _ in 0..<3 {
            let window = transcript.windowed(kept)
            let text = render(window)
            if kept.count == 1 || text.utf8.count <= limit { return ([Window(transcript: window, text: text)], carried) }
            let over = await budget.count(text) - limit
            if over <= 0 { return ([Window(transcript: window, text: text)], carried) }
            var dropped = 0.0
            var moved = 0
            while kept.count > 1, dropped < Double(over) || moved == 0 {
                let last = kept.removeLast()
                dropped += cost(last)
                moved += 1
                carried.insert(last, at: 0)
            }
        }
        return (await fitted(kept, of: transcript, limit: limit, budget: budget, render: render), carried)
    }

    /// What a model answered about a stretch of the transcript, in pieces where the whole of it got no answer.
    struct Answers<Answer> {
        var given: [Answer] = []
        /// The stretches no answer covers.
        var leftOut: [Range<Double>] = []

        mutating func leave(out part: Transcript) {
            guard let start = part.segments.first?.start, let end = part.segments.map(\.end).max(), end > start else { return }
            leftOut.append(start..<end)
        }
    }

    /// How long one job goes on asking about halves. An answer that runs on takes minutes on this Mac and money online, and there are models and
    /// services that cut off whatever they are asked.
    struct Patience {
        /// Answers in a row that may run on: enough to reach the shortest half of a full window, which is where a loop at its start sits.
        static let inARow = 8
        private var halvings: Int
        private var ranOn = 0
        private var hasAnswer = false

        init(windows: Int) { halvings = max(24, 6 * windows) }

        /// Nothing was answered yet, and nothing suggests that anything will be.
        var isOver: Bool { !hasAnswer && ranOn >= Self.inARow }

        mutating func heardAnswer() {
            ranOn = 0
            hasAnswer = true
        }

        mutating func heardNone() { ranOn += 1 }

        mutating func allowsHalving() -> Bool {
            guard halvings > 0, ranOn < Self.inARow else { return false }
            halvings -= 1
            return true
        }
    }

    /// Asks about `part`, and about each half of it when the answer runs on until the model's window is full, down to `smallestHalf` and as far as
    /// `patience` goes. A half that still gets none is left out and said to be; the error is thrown only when nothing of the part got an answer.
    static func answers<Answer>(
        about part: Transcript, patience: inout Patience, isolation: isolated (any Actor)? = #isolation, ask: (Transcript) async throws -> Answer
    ) async throws -> Answers<Answer> {
        do {
            let answer = try await ask(part)
            patience.heardAnswer()
            return Answers(given: [answer])
        } catch where LanguageModelFactory.ranOn(error) {
            try Task.checkCancellation()
            patience.heardNone()
            guard let halves = halves(of: part), patience.allowsHalving() else { throw error }
            ParolaLog.notice(.ai, "an answer about part of a transcript ran on, asking about each half", [.count: .int(part.segments.count)])
            var found = Answers<Answer>()
            for half in halves {
                do {
                    let answers = try await answers(about: half, patience: &patience, ask: ask)
                    found.given += answers.given
                    found.leftOut += answers.leftOut
                } catch where LanguageModelFactory.ranOn(error) {
                    if patience.isOver { throw error }
                    found.leave(out: half)
                }
            }
            guard !found.given.isEmpty else { throw error }
            return found
        }
    }

    /// The same about each of `windows`: one that gets no answer at all is left out too, unless none gets any.
    static func answers<Answer>(
        about windows: [Window], isolation: isolated (any Actor)? = #isolation, ask: (Transcript) async throws -> Answer
    ) async throws -> Answers<Answer> {
        var found = Answers<Answer>()
        var failure: (any Error)?
        var patience = Patience(windows: windows.count)
        for window in windows {
            do {
                let answers = try await answers(about: window.transcript, patience: &patience, ask: ask)
                found.given += answers.given
                found.leftOut += answers.leftOut
            } catch where LanguageModelFactory.ranOn(error) {
                if patience.isOver { throw error }
                failure = error
                found.leave(out: window.transcript)
            }
        }
        if let failure, found.given.isEmpty { throw failure }
        return found
    }

    /// UTF-8 bytes a half must hold: some fifteen seconds of speech. A model that loses its way over less doesn't do so for its length.
    static let smallestHalf = 200

    /// A stretch cut in two between the lines nearest its middle, or inside its one line; nil when it is too short for that.
    static func halves(of part: Transcript) -> [Transcript]? {
        let sizes = part.segments.map(\.text.utf8.count), total = sizes.reduce(0, +)
        guard total >= 2 * smallestHalf else { return nil }
        guard part.segments.count > 1 else {
            return part.segments.first.flatMap(halves).map { $0.map { part.windowed([$0]) } }
        }
        var passed = 0, cut = 1, nearest = Int.max
        for index in 1..<sizes.count {
            passed += sizes[index - 1]
            guard abs(2 * passed - total) < nearest else { break }
            nearest = abs(2 * passed - total)
            cut = index
        }
        return [Array(part.segments[..<cut]), Array(part.segments[cut...])].map(part.windowed)
    }

    /// A line cut at the end of a sentence near its middle, else between two words.
    private static func halves(of line: TranscriptSegment) -> [TranscriptSegment]? {
        let text = Array(line.text), middle = text.count / 2, reach = text.count / 4
        /// The full stop of "3.5" or "example.com" ends nothing.
        func isSentenceEnd(_ index: Int) -> Bool {
            guard index > 0, index < text.count else { return false }
            return "。！？".contains(text[index - 1]) || (".!?".contains(text[index - 1]) && text[index].isWhitespace)
        }
        let sentence = (0..<reach).lazy.flatMap { [middle + $0, middle - $0] }.first(where: isSentenceEnd)
        guard let cut = sentence ?? ScriptSpacing.firstCut(in: text, from: middle, before: text.count), cut > 0, cut < text.count else { return nil }
        var head = line, tail = line
        head.text = String(text[..<cut])
        tail.text = String(text[cut...])
        head.words = nil
        tail.words = nil
        head.end = line.start + line.duration * Double(cut) / Double(text.count)
        tail.start = head.end
        return [head, tail]
    }

    /// Tokens left for a window's text once the instructions and the answer are set aside.
    static func inputLimit(budget: TokenBudget, instructions: String, answer: AnswerLength) async -> Int {
        // Short instructions are prose, which the estimate never undercounts; only a long block is worth asking the model about.
        let fixed = instructions.utf8.count <= 1024 ? budget.estimate(instructions) : await budget.count(instructions)
        var limit = budget.tokens - fixed
        if case .asLongAsInput = answer {
            limit = min(limit, (budget.contextTokens - fixed) / 2, budget.maxAnswerTokens)
        }
        return max(1, limit)
    }

    /// The last resort: halves a run until each half fits; a single segment over the limit goes alone.
    private static func fitted(
        _ run: [TranscriptSegment],
        of transcript: Transcript,
        limit: Int,
        budget: TokenBudget,
        render: (Transcript) -> String
    ) async -> [Window] {
        let window = transcript.windowed(run)
        let text = render(window)
        let fits = await budget.fits(text, within: limit)
        if run.count == 1 || fits {
            return [Window(transcript: window, text: text)]
        }
        let middle = run.count / 2
        let head = await fitted(Array(run[..<middle]), of: transcript, limit: limit, budget: budget, render: render)
        let tail = await fitted(Array(run[middle...]), of: transcript, limit: limit, budget: budget, render: render)
        return head + tail
    }
}

extension Transcript {
    /// A slice of this transcript's segments that keeps its language and model, for one window's prompt.
    func windowed(_ segments: [TranscriptSegment]) -> Transcript {
        Transcript(segments: segments, language: language, modelName: modelName)
    }
}
