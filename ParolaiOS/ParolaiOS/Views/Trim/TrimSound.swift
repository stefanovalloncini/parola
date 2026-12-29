import SwiftUI
import ParolaCore

/// A recording's sound as the trim page draws it, in the colours of the people who speak.
struct TrimSound {
    let heights: [Double]
    /// Who speaks in each bar; empty with one voice.
    let speakers: [String?]
    let duration: Double

    static let none = TrimSound(heights: [], speakers: [], duration: 0)

    init(heights: [Double], speakers: [String?], duration: Double) {
        self.heights = heights
        self.speakers = speakers
        self.duration = duration
    }

    init(peaks: LoudnessPeaks, spans: [SpeakerSpan], duration: Double, count: Int) {
        heights = peaks.barHeights(count: count, duration: duration)
        speakers = spans.isEmpty ? [] : SpeakerTimeline.speakers(in: spans, duration: duration, count: count)
        self.duration = duration
    }

    /// The seconds one bar stands for.
    var step: Double { heights.isEmpty ? 0 : duration / Double(heights.count) }

    func speaker(_ index: Int) -> String? { speakers.indices.contains(index) ? speakers[index] : nil }
}

/// Where the preview is, in the recording's own time. Apart from the page, which would be drawn again with each of its steps.
@MainActor
@Observable
final class TrimPlayhead {
    var time: Double?
}

struct TrimPlayheadLine: View {
    let playhead: TrimPlayhead
    /// Nil where the picture doesn't show that time.
    let x: (Double) -> CGFloat?

    var body: some View {
        if let time = playhead.time, let x = x(time) {
            Capsule().fill(Color.primary).frame(width: 2).padding(.vertical, DS.Spacing.snug).offset(x: x - 1).allowsHitTesting(false)
        }
    }
}

/// What a bar of the trim page's pictures is painted with.
struct TrimPaint {
    /// The colour of a recording with one voice.
    let single: Color
    let voices: [String: Color]
    let removed = Color.primary.opacity(0.18)

    func color(_ speaker: String?, isKept: Bool) -> Color {
        guard isKept else { return removed }
        guard !voices.isEmpty else { return single }
        return speaker.flatMap { voices[$0] } ?? Color.primary.opacity(0.35)
    }
}

extension TrimDraft {
    func name(of edge: Edge) -> String {
        switch edge {
        case .start: String(localized: "Start")
        // "End" alone is the button that ends a dictation.
        case .end: String(localized: "Trim.End", defaultValue: "End")
        case .cutFrom(let id): String(localized: "Cut \(number(of: id)) from")
        case .cutTo(let id): String(localized: "Cut \(number(of: id)) to")
        }
    }

    func number(of cut: Cut.ID) -> Int { (cuts.firstIndex { $0.id == cut } ?? 0) + 1 }

    /// The recording's own time for a time of the trimmed one.
    static func original(of time: Double, kept: [Range<Double>]) -> Double {
        var left = time
        for range in kept {
            let length = range.upperBound - range.lowerBound
            if left <= length { return range.lowerBound + left }
            left -= length
        }
        return kept.last?.upperBound ?? time
    }
}
