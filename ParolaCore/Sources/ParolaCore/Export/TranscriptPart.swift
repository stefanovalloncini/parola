import Foundation

/// Some of a transcript's lines, and where they are in the recording. Lines that follow one another are one stretch, with the pauses between them.
public struct TranscriptPart: Sendable, Equatable {
    public let stretches: [Range<Double>]
    /// How many lines it holds.
    public let count: Int

    /// Nil when none of `lines` is in the transcript.
    public init?(_ lines: Set<TranscriptSegment.ID>, of transcript: Transcript) {
        let segments = transcript.segments
        var stretches: [Range<Double>] = []
        var count = 0
        var index = 0
        while index < segments.count {
            guard lines.contains(segments[index].id) else {
                index += 1
                continue
            }
            let first = index
            while index + 1 < segments.count, lines.contains(segments[index + 1].id) { index += 1 }
            count += index - first + 1
            let start = segments[first].start
            stretches.append(start..<max(start, segments[first...index].map(\.end).max() ?? start))
            index += 1
        }
        guard !stretches.isEmpty else { return nil }
        self.stretches = stretches
        self.count = count
    }

    /// From its first line to the end of its last one.
    public var span: Range<Double> { stretches[0].lowerBound..<(stretches.map(\.upperBound).max() ?? stretches[0].upperBound) }

    /// Whether a moment of the recording is in one of its stretches, not merely between two of them.
    public func holds(_ time: Double) -> Bool { stretches.contains { $0.contains(time) } }

    /// The stretches with a breath on either side, so no first or last sound is clipped; it takes at most half of the pause to the next line,
    /// and none where another line is spoken over the edge.
    public func sound(in transcript: Transcript, breath: Double = 0.25) -> [Range<Double>] {
        stretches.map { stretch in
            let before = transcript.segments.filter { $0.start < stretch.lowerBound }.map(\.end).max() ?? 0
            let after = transcript.segments.filter { $0.end > stretch.upperBound }.map(\.start).min() ?? .infinity
            return max(0, stretch.lowerBound - min(breath, max(0, stretch.lowerBound - before) / 2))
                ..< stretch.upperBound + min(breath, max(0, after - stretch.upperBound) / 2)
        }
    }
}
