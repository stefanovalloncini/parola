import Foundation

public enum SmartChapters {
    public static func parseResponse(_ text: String, maxSeconds: Double? = nil) -> [Chapter] {
        var out: [Chapter] = []
        var lastStart: Double = -1
        for raw in text.split(whereSeparator: { $0.isNewline }) {
            guard let chapter = parseLine(String(raw)) else { continue }
            if chapter.start <= lastStart { continue }
            if let cap = maxSeconds, chapter.start > cap { continue }
            out.append(chapter)
            lastStart = chapter.start
        }
        return out
    }

    /// Chapter markers for the transcript. One too long for `budget` is asked about window by window,
    /// each window's markers kept to its own span and the whole merged in order.
    public static func generate(
        for transcript: Transcript,
        model: any LanguageModel,
        budget: TokenBudget
    ) async throws -> [Chapter] {
        let language = WrittenLanguage.of(transcript)
        let named = language.map { " " + WrittenLanguage.sentence("the titles", in: $0) } ?? ""
        func ask(_ reminder: String) async throws -> [Chapter] {
            try await markers(
                for: transcript, model: model, budget: budget, wholeCount: TranscriptWindows.wholeChapterCount(of: transcript),
                ask: { smartChaptersAsk($0) + named + reminder }
            ).chapters
        }
        let chapters = try await ask("")
        guard let language, isOther(chapters, than: language) else { return chapters }
        ParolaLog.notice(.ai, "chapter titles came back in another language, asking again", [.language: .safe(LanguageToken(language))])
        guard let again = try? await ask(" " + WrittenLanguage.reminder(language)), !again.isEmpty, !isOther(again, than: language) else {
            try Task.checkCancellation()
            return chapters
        }
        return again
    }

    private static func isOther(_ chapters: [Chapter], than language: String) -> Bool {
        WrittenLanguage.isOther(chapters.map(\.title).joined(separator: ". "), than: language)
    }

    struct Markers {
        let responses: [String]
        let chapters: [Chapter]
    }

    /// What a chapter prompt asks for: where the first marker goes and how many markers to write.
    struct Ask {
        let firstMarker: String
        let markers: String
        let part: TranscriptWindows.Part?

        static let widest = Ask(firstMarker: "99:59:59", markers: "between 99 and 99", part: .widest)
    }

    static func markers(
        for transcript: Transcript,
        model: any LanguageModel,
        budget: TokenBudget,
        wholeCount: String,
        ask: (Ask) -> String
    ) async throws -> Markers {
        func prompt(_ window: Transcript, _ request: Ask) -> String {
            ask(request) + (request.part == nil ? times(of: window) : "") + "\n\nTranscript:\n" + TranscriptPromptContext.timestampedLines(for: window)
        }
        let windows = await TranscriptWindows.split(
            transcript,
            budget: budget,
            instructions: LanguageModelFactory.defaultInstructions,
            line: TranscriptPromptContext.timestampedLine(for:),
            render: { prompt($0, .widest) }
        )
        let cap = transcript.segments.map(\.end).max()
        var patience = TranscriptWindows.Patience(windows: windows.count)
        func settled(_ chapters: [Chapter]) -> [Chapter] {
            SummaryService.thinChapters(SummaryService.mergeChapters(chapters), end: cap ?? 0)
        }
        /// One response where the model answers, or one for each stretch it does answer about when it runs on over the whole.
        func markers(about window: Transcript, from: Double, before next: Double?, _ request: Ask) async throws -> [(response: String, chapters: [Chapter])] {
            try await TranscriptWindows.answers(about: window, patience: &patience) { piece in
                let isWhole = piece.segments == window.segments
                let start = isWhole || piece.segments.first?.start == window.segments.first?.start ? from : piece.segments.first?.start ?? from
                let response = try await model.respond(
                    to: prompt(piece, isWhole ? request : Ask(firstMarker: Timecode.format(start), markers: "one or two", part: request.part))
                )
                let end = isWhole ? next : window.segments.first { $0.start > (piece.segments.last?.start ?? 0) }?.start ?? next
                let found = ChapterLines.settled(parseResponse(response, maxSeconds: cap), on: piece.segments)
                guard windows.count > 1 || !isWhole else { return (response, found) }
                // The model is told whole seconds, so a stretch that starts at 75.4 has its first marker at 1:15.
                return (response, found.filter { chapter in
                    chapter.start >= start.rounded(.down) && end.map { chapter.start < $0.rounded(.down) } ?? true
                })
            }.given
        }
        guard windows.count > 1 else {
            let found = try await markers(about: transcript, from: 0, before: nil, Ask(firstMarker: "00:00", markers: wholeCount, part: nil))
            guard found.count > 1 else { return Markers(responses: found.map(\.response), chapters: found.flatMap(\.chapters)) }
            return Markers(responses: found.map(\.response), chapters: settled(found.flatMap(\.chapters)))
        }
        var responses: [String] = []
        var chapters: [Chapter] = []
        for (index, (window, part)) in zip(windows, TranscriptWindows.parts(of: windows, in: transcript)).enumerated() {
            let from = index == 0 ? 0 : window.transcript.segments.first?.start ?? 0
            let request = Ask(firstMarker: Timecode.format(from), markers: "\(part.chapters)", part: part)
            let next = index + 1 < windows.count ? windows[index + 1].transcript.segments.first?.start : nil
            let found = try await markers(about: window.transcript, from: from, before: next, request)
            responses += found.map(\.response)
            chapters += found.flatMap(\.chapters)
        }
        return Markers(responses: responses, chapters: settled(chapters))
    }

    /// The times of a short recording's lines, to choose from: without them the model counts whole minutes up, past the end of the recording.
    static func times(of transcript: Transcript) -> String {
        let lines = transcript.segments.droppingBlankText()
        guard lines.count > 1, lines.count <= ChapterLines.few else { return "" }
        var times: [String] = []
        for time in lines.map({ Timecode.format($0.start) }) where times.last != time { times.append(time) }
        return " Each time is one of these, copied from the front of a line: " + times.joined(separator: ", ") + "."
    }

    static func partNote(_ part: TranscriptWindows.Part?) -> String {
        part.map { "This is part \($0.index) of \($0.count) of a longer transcript. " } ?? ""
    }

    private static func smartChaptersAsk(_ ask: Ask) -> String {
        partNote(ask.part) + "Read the transcript below and propose \(ask.markers) chapter markers that capture the major topic shifts. Output only the markers, one per line, in the form 'MM:SS Title' (or 'HH:MM:SS Title' for content over an hour). The first marker MUST start at \(ask.firstMarker). Titles are 3 to 7 plain words — no bullets, no quotes, no commentary."
    }

    /// What a model puts round a time: "**00:00**", "[00:00]", "00:00:".
    private static let timestampWrappers = CharacterSet(charactersIn: "*_[]()`:")

    private static func parseLine(_ raw: String) -> Chapter? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        let rest = stripLeadingMarkers(trimmed)
        guard let space = rest.firstIndex(where: { $0 == " " || $0 == "\t" }) else { return nil }
        let timeToken = String(rest[..<space]).trimmingCharacters(in: timestampWrappers)
        guard let seconds = Format.parseClockTimestamp(timeToken) else { return nil }
        return Chapter.cleaned(title: String(rest[rest.index(after: space)...]), start: seconds)
    }

    static func stripLeadingMarkers(_ line: String) -> Substring {
        // Loop so stacked decoration ("1. - 00:00 Title", "- 2) 02:15 Title") fully unwinds; a
        // single drop-markers-then-spaces pass can't return to strip a marker that follows a space.
        var body = line[...]
        while true {
            let next = (stripOrderedMarker(body) ?? body)
                .drop(while: { "-*•_#".contains($0) })
                .drop(while: { $0 == " " || $0 == "\t" })
            if next.startIndex == body.startIndex { return next }
            body = next
        }
    }

    private static func stripOrderedMarker(_ line: Substring) -> Substring? {
        var idx = line.startIndex
        while idx < line.endIndex, line[idx].isASCII, line[idx].isNumber {
            idx = line.index(after: idx)
        }
        guard idx > line.startIndex, idx < line.endIndex,
              line[idx] == "." || line[idx] == ")" else { return nil }
        let afterDelimiter = line.index(after: idx)
        // A digit run plus "." or ")" is a list marker only when a space or line end follows, so "3.5 mg" stays prose.
        guard afterDelimiter == line.endIndex || line[afterDelimiter].isWhitespace else { return nil }
        return line[afterDelimiter...]
    }
}
