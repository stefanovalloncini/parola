import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct RecordingLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: RecordingActivityAttributes.self) { context in
            RecordingLockScreenView(state: context.shownState)
                .padding(16)
                .activityBackgroundTint(nil)
                .widgetURL(ParolaWidgetLink.recording)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        RecordingDot(state: context.shownState)
                        RecordingPhase(state: context.shownState)
                    }
                    .font(.subheadline)
                    .frame(height: 28)
                    .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    RecordingClock(state: context.shownState)
                        .font(.title3.weight(.medium))
                        .frame(height: 28)
                        .padding(.trailing, 4)
                }
                // Beside the clock the sound would leave it no room for its digits.
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 8) {
                        RecordingLevelStrip(state: context.shownState, height: 24)
                        if let line = context.shownState.line {
                            RecordingLastLine(line: line, lines: 1)
                        } else if context.shownState.phase == .paused, let note = context.shownState.note {
                            Text(verbatim: note).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        RecordingButtons(state: context.shownState)
                    }
                    .padding(.horizontal, 4)
                }
            } compactLeading: {
                RecordingDot(state: context.shownState)
            } compactTrailing: {
                RecordingClock(state: context.shownState)
            } minimal: {
                RecordingDot(state: context.shownState)
            }
            .widgetURL(ParolaWidgetLink.recording)
        }
    }
}

private typealias ActivityState = RecordingActivityAttributes.ContentState

private extension ActivityViewContext where Attributes == RecordingActivityAttributes {
    /// A card gone stale lost its app and the recording with it, so its clock must not run on.
    var shownState: ActivityState {
        guard isStale else { return state }
        var ended = state
        ended.phase = .stopped
        ended.line = nil
        ended.levels = nil
        return ended
    }
}

private struct RecordingLockScreenView: View {
    let state: ActivityState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                RecordingDot(state: state)
                RecordingPhase(state: state, saysWhy: true)
                Spacer()
                RecordingClock(state: state).font(.title2.weight(.medium))
            }
            RecordingLevelStrip(state: state, height: state.line == nil ? 32 : 24)
            if let line = state.line {
                RecordingLastLine(line: line, lines: 2)
            }
            RecordingButtons(state: state)
        }
    }
}

private struct RecordingLastLine: View {
    let line: String
    let lines: Int

    var body: some View {
        Text(verbatim: line)
            .font(.subheadline)
            .lineLimit(lines)
            .truncationMode(.head)
            .frame(maxWidth: .infinity, alignment: .leading)
            .privacySensitive()
    }
}

/// The last seconds of the sound, drawn as the recording page draws them. A pause holds them at half strength.
private struct RecordingLevelStrip: View {
    let state: ActivityState
    let height: CGFloat

    private static let bar: CGFloat = 2.5
    private static let gap: CGFloat = 2

    var body: some View {
        if let levels = state.levels, !levels.isEmpty {
            GeometryReader { space in
                let shown = levels.suffix(max(1, Int(space.size.width / (Self.bar + Self.gap))))
                SoundBars(heights: shown.map { Double($0) / 255 }, colors: shown.map { _ in SoundInk.audio.full }, width: Self.bar)
            }
            .frame(height: height)
            .opacity(state.phase == .paused ? SoundInk.paused : 1)
        }
    }
}

private struct RecordingDot: View {
    let state: ActivityState

    var body: some View {
        Image(systemName: "record.circle.fill")
            .foregroundStyle(state.phase == .recording ? Color(BrandPalette.recordingFill) : Color.secondary)
    }
}

private struct RecordingClock: View {
    let state: ActivityState

    var body: some View {
        // A running clock takes any width and is cut in the island, so the digits it needs stand in for it.
        Text(verbatim: state.elapsed >= 3_590 ? "0:00:00" : "00:00")
            .hidden()
            .overlay(alignment: .trailing) {
                Group {
                    if state.phase == .recording {
                        Text(state.timerStart, style: .timer)
                    } else {
                        Text(ClockTime.string(state.elapsed))
                    }
                }
                .multilineTextAlignment(.trailing)
            }
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }
}

private struct RecordingPhase: View {
    let state: ActivityState
    /// Why it is paused, where there is room for a sentence.
    var saysWhy = false

    var body: some View {
        phase
            .fontWeight(.semibold)
            .minimumScaleFactor(0.7)
            .lineLimit(saysWhy && state.note != nil ? 2 : 1)
    }

    private var phase: Text {
        switch state.phase {
        case .starting: Text("Getting ready…", tableName: "RecordingActivity")
        case .recording: Text("Recording", tableName: "RecordingActivity")
        case .paused: saysWhy ? state.note.map { Text(verbatim: $0) } ?? paused : paused
        case .saving: Text("Finishing…", tableName: "RecordingActivity")
        case .saved: Text("Saved", tableName: "RecordingActivity")
        case .stopped: Text("Stopped", tableName: "RecordingActivity")
        }
    }

    private var paused: Text { Text("Paused", tableName: "RecordingActivity") }
}

private struct RecordingButtons: View {
    let state: ActivityState

    var body: some View {
        if state.phase == .starting || state.phase == .recording || state.phase == .paused {
            ViewThatFits(in: .horizontal) {
                buttons(spacing: 12)
                buttons(spacing: 8).font(.footnote.weight(.medium))
                buttons(spacing: 8).font(.footnote.weight(.medium)).labelStyle(.titleOnly)
                buttons(spacing: 12).labelStyle(.iconOnly)
            }
        }
    }

    private func buttons(spacing: CGFloat) -> some View {
        HStack(spacing: spacing) {
            Group {
                if state.phase == .paused {
                    Button(intent: ResumeTakeIntent()) {
                        Label { Text("Resume", tableName: "RecordingActivity") } icon: { Image(systemName: "play.fill") }
                    }
                } else if state.phase == .recording {
                    Button(intent: PauseTakeIntent()) {
                        Label { Text("Pause", tableName: "RecordingActivity") } icon: { Image(systemName: "pause.fill") }
                    }
                }
                if state.phase != .starting {
                    Button(intent: MarkMomentIntent()) {
                        Label { Text("Mark", tableName: "RecordingActivity") } icon: { Image(systemName: "star.fill") }
                    }
                }
            }
            .buttonStyle(.bordered)
            .tint(.primary)
            Button(intent: StopTakeIntent()) {
                Label { Text("Stop", tableName: "RecordingActivity") } icon: { Image(systemName: "stop.fill") }
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(BrandPalette.recordingFill))
        }
        .lineLimit(1)
    }
}
