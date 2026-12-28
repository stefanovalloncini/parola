import ParolaCore

/// What Skip Silences leaves out: the pauses between a transcript's lines, before the first and after the last.
enum SilenceSkip {
    static let minimumGap = 0.5
    /// How long before the next line the sound comes back.
    static let lead = 0.1

    /// Where to go on from `time`: just before the next line, or the end after the last; nil while somebody speaks.
    static func target(
        at time: Double,
        in segments: [TranscriptSegment],
        duration: Double,
        minimumGap: Double = Self.minimumGap,
        lead: Double = Self.lead
    ) -> Double? {
        var spokenUntil: Double?
        var next: TranscriptSegment?
        for segment in segments {
            if segment.start > time {
                next = segment
                break
            }
            spokenUntil = max(spokenUntil ?? segment.end, segment.end)
        }
        if let spokenUntil, spokenUntil >= time { return nil }
        let silenceStart = spokenUntil ?? 0
        let silenceEnd: Double
        let target: Double
        if let next {
            silenceEnd = next.start
            target = max(silenceStart, next.start - lead)
        } else {
            guard spokenUntil != nil, duration > 0 else { return nil }
            silenceEnd = duration
            target = duration
        }
        guard silenceEnd - silenceStart >= minimumGap, target - time > 0.05 else { return nil }
        return target
    }

    /// Every pause `target` jumps over, for a picture of the recording.
    static func gaps(in segments: [TranscriptSegment], duration: Double) -> [Range<Double>] {
        guard !segments.isEmpty else { return [] }
        var gaps: [Range<Double>] = []
        var spokenUntil = 0.0
        for segment in segments {
            if segment.start - spokenUntil >= minimumGap { gaps.append(spokenUntil..<segment.start) }
            spokenUntil = max(spokenUntil, segment.end)
        }
        if duration - spokenUntil >= minimumGap { gaps.append(spokenUntil..<duration) }
        return gaps
    }
}
