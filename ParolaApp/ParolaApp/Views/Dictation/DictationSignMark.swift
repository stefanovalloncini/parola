import SwiftUI
import ParolaCore

/// Parola's green circle with the voice in it: the near-field sign at the text cursor, and the head of the pill it opens into.
struct DictationSignMark: View {
    enum Content: Equatable {
        case voice
        /// The voice around a symbol, for a take that isn't typed as it is spoken.
        case voiceAround(String)
        case working
        case progress(Double)
        case done
    }

    static let side: CGFloat = 30

    let content: Content
    var meter: LevelMeter?
    var samples: [Float]?
    var opacity = 1.0
    /// Alone over another app's text, where it casts a small shadow of its own.
    var isAlone = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var bars = SignBars()
    @State private var checkDrawn = false

    private static let fill = ThemeColor.brand(BrandPalette.accentFill).color

    var body: some View {
        Circle()
            .fill(Self.fill.opacity(max(0.4, min(1, opacity))))
            .overlay { Circle().strokeBorder(.white.opacity(contrast == .increased ? 0.9 : 0.16), lineWidth: contrast == .increased ? 1 : 0.5) }
            .shadow(color: .black.opacity(isAlone ? 0.28 : 0), radius: 1.5, y: 0.5)
            .overlay { inner }
            .frame(width: Self.side, height: Self.side)
    }

    @ViewBuilder
    private var inner: some View {
        switch content {
        case .voice:
            heard { drawing(of: $0) }
        case .voiceAround(let symbol):
            ZStack {
                heard { heights in
                    Circle().strokeBorder(.white, lineWidth: 1.5).padding(2.5).opacity(0.25 + 0.65 * heights[SignBars.middle])
                }
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
            }
        case .working:
            if reduceMotion {
                drawing(of: SignBars.atRest)
            } else {
                TimelineView(.animation(minimumInterval: LevelMeterSchedule.interval)) { drawing(of: bars.working(at: $0.date)) }
            }
        case .progress(let fraction):
            ZStack {
                Circle().stroke(.white.opacity(0.3), lineWidth: 2.5)
                Circle().trim(from: 0, to: min(1, max(0.03, fraction)))
                    .stroke(.white, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : DS.Motion.progress, value: fraction)
            }
            .padding(8)
        case .done:
            Image(systemName: "checkmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.white)
                .symbolEffect(.drawOn, isActive: !checkDrawn && !reduceMotion)
                .onAppear { checkDrawn = true }
        }
    }

    /// Bars that hold still under Reduce Motion, and rest as dots without a meter.
    @ViewBuilder
    private func heard<Drawing: View>(@ViewBuilder _ draw: @escaping ([CGFloat]) -> Drawing) -> some View {
        if let samples {
            draw(samples.map { WaveformHistory.share(of: $0) })
        } else if let meter {
            if reduceMotion {
                draw(SignBars.steady)
            } else {
                TimelineView(LevelMeterSchedule(meter: meter)) { draw(bars.hearing(meter.level, at: $0.date)) }
            }
        } else {
            draw(SignBars.atRest)
        }
    }

    private func drawing(of heights: [CGFloat]) -> some View {
        Canvas { context, size in
            let width: CGFloat = 2.5, step: CGFloat = 4.5, tallest: CGFloat = 15
            for (index, height) in heights.enumerated() {
                let tall = width + (tallest - width) * height * SignBars.shape[index]
                let x = size.width / 2 + CGFloat(index - SignBars.middle) * step
                let bar = CGRect(x: x - width / 2, y: (size.height - tall) / 2, width: width, height: tall)
                context.fill(Path(roundedRect: bar, cornerRadius: width / 2), with: .color(.white))
            }
        }
    }
}

/// The five bars' heights from 0 to 1, eased from frame to frame so that no word makes them jump. A reference, not observed state: a frame moves them without invalidating the view.
final class SignBars {
    static let shape: [CGFloat] = [0.5, 0.8, 1, 0.8, 0.5]
    static let middle = shape.count / 2
    static let atRest = [CGFloat](repeating: 0, count: shape.count)
    static let steady = [CGFloat](repeating: 0.7, count: shape.count)

    private(set) var heights = atRest
    private var drawnAt: Date?

    /// The voice moves the middle bar; the ones beside it go along a moment later.
    func hearing(_ level: Float, at date: Date) -> [CGFloat] {
        ease(at: date) { heights, elapsed in
            let voice = level.isFinite ? CGFloat(min(1, max(0, level))) : 0
            heights[2] += (voice - heights[2]) * Self.part(elapsed, voice > heights[2] ? 0.06 : 0.2)
            for (inner, outer) in [(2, 1), (1, 0)] {
                heights[outer] += (heights[inner] - heights[outer]) * Self.part(elapsed, 0.08)
                heights[Self.shape.count - 1 - outer] = heights[outer]
            }
        }
    }

    /// A low wave that runs through the resting bars and pauses.
    func working(at date: Date) -> [CGFloat] {
        let turn = date.timeIntervalSinceReferenceDate / 1.6 * 2 * .pi
        return ease(at: date) { heights, elapsed in
            for index in heights.indices {
                let wave = pow(max(0, sin(turn - Double(index) * 0.7)), 2) * 0.4 / Self.shape[index]
                heights[index] += (wave - heights[index]) * Self.part(elapsed, wave > heights[index] ? 0.09 : 0.18)
            }
        }
    }

    private func ease(at date: Date, _ move: (inout [CGFloat], TimeInterval) -> Void) -> [CGFloat] {
        defer { drawnAt = date }
        guard let drawnAt, date > drawnAt else { return heights }
        move(&heights, date.timeIntervalSince(drawnAt))
        return heights
    }

    /// How much of a gap closes in `elapsed`, for a gap that shrinks to a third in `time`.
    private static func part(_ elapsed: TimeInterval, _ time: TimeInterval) -> CGFloat { 1 - exp(-elapsed / time) }
}
