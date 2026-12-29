import Observation
import ParolaCore
import SwiftUI

/// Whether a transcript's page goes along with the player, and where the player's line is while it doesn't.
@MainActor
@Observable
final class PageFollowing {
    enum Side { case above, below }

    /// Set while the line to go on at is off the screen.
    private(set) var side: Side?
    /// Where to go on, while that isn't where the player is.
    private(set) var left: Double?
    /// While a finger moves the player's line, its card stands where the way back is.
    var isPlayerHeld = false
    /// Off once a finger scrolls the page, until somebody plays or picks a place.
    @ObservationIgnored var follows = true
    @ObservationIgnored private(set) var isTouched = false
    /// The last of the page's lines that has begun where the player stands.
    @ObservationIgnored private(set) var line: TranscriptSegment.ID?
    @ObservationIgnored private var leftLine: TranscriptSegment.ID?
    @ObservationIgnored private var time: Double?
    @ObservationIgnored private var lines: [TranscriptSegment] = []
    @ObservationIgnored private var places: [TranscriptSegment.ID: Int] = [:]
    @ObservationIgnored private var onScreen: [TranscriptSegment.ID] = []
    @ObservationIgnored private var seen: ClosedRange<Int>?

    func isOnScreen(_ id: TranscriptSegment.ID) -> Bool { onScreen.contains(id) }

    var firstSeen: TranscriptSegment? { seen.map { lines[$0.lowerBound] } }

    func show(_ lines: [TranscriptSegment]) {
        self.lines = lines
        places = Dictionary(lines.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        // An edited page stands where it stood, and says nothing about it.
        see()
        moved(to: time)
        leaves(left)
    }

    func saw(_ ids: [TranscriptSegment.ID]) {
        // Between two lines, or on a title that fills the screen, the page is still where it was.
        guard !ids.isEmpty else { return }
        onScreen = ids
        see()
        settle()
    }

    private func see() {
        let indexes = onScreen.compactMap { places[$0] }
        seen = if let first = indexes.min(), let last = indexes.max() { first...last } else { nil }
    }

    /// Nil while the player stands at no place.
    func moved(to time: Double?) {
        self.time = time
        line = time.flatMap { time in Self.lastBegun(at: time, in: lines)?.id }
        settle()
    }

    /// Somebody went elsewhere, or has listened there by now.
    func leaves(_ place: Double?) {
        if place != left { left = place }
        leftLine = place.flatMap { Self.lastBegun(at: $0, in: lines)?.id }
        settle()
    }

    func scrolled(_ phase: ScrollPhase) {
        isTouched = phase == .tracking || phase == .interacting
        if phase == .interacting { follows = false }
    }

    nonisolated static func lastBegun(at time: Double, in lines: [TranscriptSegment]) -> TranscriptSegment? {
        let begun = begun(at: time, in: lines)
        return begun > 0 ? lines[begun - 1] : lines.first
    }

    /// The line spoken at `time`, or in a pause the nearer of the two around it.
    nonisolated static func nearest(to time: Double, in lines: [TranscriptSegment]) -> TranscriptSegment? {
        let next = begun(at: time, in: lines)
        guard let last = lastBegun(at: time, in: lines), lines.indices.contains(next) else { return lines.last }
        return next > 0 && time - last.end <= lines[next].start - time ? last : lines[next]
    }

    /// How many of the lines have begun.
    private nonisolated static func begun(at time: Double, in lines: [TranscriptSegment]) -> Int {
        var low = 0, high = lines.count
        while low < high {
            let middle = (low + high) / 2
            if lines[middle].start <= time { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private func settle() {
        var now: Side?
        if let seen, let index = (leftLine ?? line).flatMap({ places[$0] }) {
            now = index < seen.lowerBound ? .above : index > seen.upperBound ? .below : nil
        }
        if now != side { side = now }
    }
}

/// The way back to where somebody listens, while that line is off the screen.
struct GoOnCapsule: View {
    let following: PageFollowing
    let goOn: () -> Void
    @State private var shown: PageFollowing.Side?

    var body: some View {
        ZStack {
            if let shown, !following.isPlayerHeld {
                Button(action: goOn) {
                    HStack(spacing: DS.Spacing.snug) {
                        Image(systemName: shown == .above ? "arrow.up" : "arrow.down")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(DS.Color.accentInk)
                        GoOnWords(left: following.left)
                    }
                    .padding(.horizontal, DS.Spacing.medium)
                    .frame(height: 40)
                    .floatingGround(in: .capsule)
                    .padding(.vertical, 2)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .transition(.opacity)
            }
        }
        .animation(DS.Motion.crossfade, value: shown)
        .animation(DS.Motion.rowState, value: following.isPlayerHeld)
        .task(id: following.side) {
            // While the page goes along with the player, each new line is off the screen for a moment.
            if following.side != nil {
                guard (try? await Task.sleep(for: .milliseconds(400))) != nil else { return }
            }
            shown = following.side
        }
    }
}

private struct GoOnWords: View {
    let left: Double?
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        Text("Go on at \(ClockTime.string(left ?? playback.currentTime))")
            .font(.subheadline.weight(.medium))
            .monospacedDigit()
    }
}
