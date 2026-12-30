import ParolaCore
import SwiftUI

/// The sound of a recording without text, as wide as its page. It is the page's player too: it fills as it plays and goes where the finger goes.
/// While the text is written it takes its colour from left to right.
struct PlayableSound: View {
    let media: URL
    let kind: EntrySourceKind
    /// The part whose text is written; nil while nobody writes.
    let written: Double?

    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var peaks: LoudnessPeaks?
    @State private var heights: [Double] = []
    @State private var width: CGFloat = 0
    /// Where the finger is, until it lets go.
    @State private var scrubbed: Double?

    nonisolated private static let barWidth: CGFloat = 3
    nonisolated private static let gap: CGFloat = 2

    private var count: Int { max(0, Int((width + Self.gap) / (Self.barWidth + Self.gap))) }
    private var time: Double { scrubbed ?? playback.currentTime }
    private var ratio: Double { playback.duration > 0 ? min(1, max(0, time / playback.duration)) : 0 }
    private var hasBegun: Bool { playback.isPlaying || time > 0 }

    var body: some View {
        VStack(spacing: DS.Spacing.small) {
            SoundBars(heights: heights, colors: colors, width: Self.barWidth)
                .overlay(alignment: .leading) {
                    if hasBegun {
                        Capsule().fill(Color.primary).frame(width: 2).offset(x: width * ratio - 1)
                    }
                }
                .frame(height: typeSize.isAccessibilitySize ? 96 : 160)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { playback.seek(to: time(at: $0.location.x)) })
                .gesture(SidewaysPan(
                    moved: { scrubbed = time(at: $0) },
                    ended: {
                        if let scrubbed { playback.seek(to: scrubbed) }
                        scrubbed = nil
                    }
                ))
            HStack {
                Text(verbatim: ClockTime.string(time))
                Spacer()
                Text(verbatim: ClockTime.remaining(duration: playback.duration, elapsed: time))
            }
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .opacity(playback.duration > 0 ? 1 : 0)
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        }
        .allowsHitTesting(playback.duration > 0)
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityValue(Text("\(ClockTime.string(time)) of \(ClockTime.string(playback.duration))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: playback.skip(by: 5)
            case .decrement: playback.skip(by: -5)
            @unknown default: break
            }
        }
        .task(id: media) {
            let found = await model.sounds.peaks(for: media, again: SoundPictures.patience)
            if !Task.isCancelled { peaks = found }
        }
        .task(id: Layout(count: count, peaks: peaks)) {
            // A long recording takes a moment to be measured, and is a line of dots until then.
            if heights.count != count { heights = Array(repeating: 0, count: count) }
            guard let peaks, count > 0 else { return }
            let drawn = await Task.detached(priority: .userInitiated) { [count] in
                SoundPicture.heights(of: peaks, duration: Double(peaks.levels.count) * LoudnessPeaks.secondsPerLevel, count: count)
            }.value
            if !Task.isCancelled { heights = drawn }
        }
    }

    private struct Layout: Equatable {
        let count: Int
        let peaks: LoudnessPeaks?
    }

    private var colors: [Color] {
        SoundFill.colors(count: heights.count, part: written ?? (hasBegun ? ratio : 1), ink: DS.KindSound.ink(of: kind))
    }

    private func time(at x: CGFloat) -> Double {
        width > 0 ? Double(min(1, max(0, x / width))) * playback.duration : 0
    }
}

/// A sound that has its colour up to a part of it.
enum SoundFill {
    static func colors(count: Int, part: Double, ink: SoundInk) -> [Color] {
        (0..<max(0, count)).map { (Double($0) + 0.5) / Double(count) <= part ? ink.full : ink.ahead }
    }
}

/// A finger moving to the side; one moving up or down is the page's, which scrolls.
private struct SidewaysPan: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        switch recognizer.state {
        case .began, .changed: moved(context.converter.localLocation.x)
        case .ended, .cancelled, .failed: ended()
        default: break
        }
    }
}
