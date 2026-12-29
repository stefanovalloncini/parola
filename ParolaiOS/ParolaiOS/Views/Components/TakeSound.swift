import ParolaCore
import SwiftUI

/// The last moments of the recording that runs, kept apart from the views that draw them, so that none of them starts from nothing.
@MainActor
final class TakeSound {
    /// As many as the widest page draws.
    private static let capacity = 240
    private var trace = LevelTrace(capacity: capacity)
    private weak var meter: LevelMeter?

    func samples(at date: Date, reading meter: LevelMeter) -> [Float] {
        if meter !== self.meter {
            self.meter = meter
            trace = LevelTrace(capacity: Self.capacity)
        }
        return trace.samples(at: date, reading: meter)
    }

    var held: [Float] { trace.history.samples }
}

/// The sound as it comes in. A pause holds the bars where they are, at half strength.
struct TakeSoundBars: View {
    let sound: TakeSound
    let meter: LevelMeter?
    let isPaused: Bool
    let count: Int
    var barWidth: CGFloat = 3
    var spacing: CGFloat = 2
    let height: CGFloat

    var body: some View {
        Group {
            if let meter, !isPaused {
                TimelineView(LevelMeterSchedule(meter: meter)) { timeline in
                    bars(sound.samples(at: timeline.date, reading: meter))
                }
            } else {
                bars(sound.held)
            }
        }
        .opacity(isPaused ? SoundInk.paused : 1)
        .accessibilityHidden(true)
    }

    private func bars(_ samples: [Float]) -> some View {
        WaveformHistory(
            samples: Array(samples.suffix(count)),
            barWidth: barWidth, spacing: spacing, maxHeight: height, idleHeight: barWidth, fill: SoundInk.audio.full
        )
    }
}
