import ParolaCore
import SwiftUI

/// The running recording while its page is put aside: how long it is, its last sound and Stop. A tap brings the page back.
struct TakeBar: View {
    /// Says so where the player would be.
    var replacesPlayer = false
    /// Beside the library, whose own bar has the time and Stop: two clocks would not tick as one.
    var isBesideAnother = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var coordinator: TranscriptionCoordinator { model.coordinator }
    private var isFinishing: Bool { coordinator.takePhase == .finishing }

    var body: some View {
        Group {
            if isBesideAnother { reference } else { bar }
        }
        // Under the page, which has the same buttons.
        .accessibilityHidden(model.recordingPage.isOpen)
    }

    private var reference: some View {
        HStack(spacing: DS.Spacing.regular) {
            sign
            if replacesPlayer {
                note(Text("Playing waits until the recording is over."), alignment: .leading)
            }
            Spacer(minLength: 0)
            Button("Show the Recording") { model.recordingPage.isOpen = true }
                .quietButton()
                .buttonBorderShape(.capsule)
        }
        .frame(minHeight: 56)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.small)
    }

    private var bar: some View {
        VStack(spacing: DS.Spacing.small) {
            if replacesPlayer { note(Text("Playing waits until the recording is over.")) }
            HStack(spacing: DS.Spacing.small) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Button { model.recordingPage.isOpen = true } label: {
                        summary
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Show the Recording"))
                    .accessibilityValue(isFinishing ? Text("Finishing…") : Text(verbatim: ClockTime.string(coordinator.takeSeconds())))
                }
                if !isFinishing { buttons }
            }
            .padding(.leading, DS.Spacing.medium)
            .padding(.trailing, DS.Spacing.snug)
            .frame(minHeight: 56)
            .glassEffect(.regular, in: .capsule)
            if let reason = coordinator.interruptionNote, coordinator.isPaused { note(Text(verbatim: reason)) }
        }
        // Any larger and the time runs into the buttons.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .frame(maxWidth: 560)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.top, DS.Spacing.small)
        .frame(maxWidth: .infinity)
    }

    private func note(_ text: Text, alignment: TextAlignment = .center) -> some View {
        text
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(alignment)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var summary: some View {
        HStack(spacing: DS.Spacing.regular) {
            sign
            if isFinishing {
                Text("Finishing the recording…").font(.subheadline)
            } else {
                Text(verbatim: ClockTime.string(coordinator.takeSeconds()))
                    .font(.body.weight(.semibold).monospacedDigit())
                    .foregroundStyle(coordinator.isPaused ? Color.secondary : Color.primary)
                sound
            }
        }
    }

    private var sign: some View {
        Group {
            if isFinishing {
                ProgressView().controlSize(.small)
            } else if coordinator.isPaused {
                Image(systemName: "pause.fill").font(.footnote).foregroundStyle(.secondary)
            } else {
                StatusDot(isPulsing: !reduceMotion)
            }
        }
        .frame(width: 16)
    }

    private var sound: some View {
        let width: CGFloat = 2, gap: CGFloat = 1.5
        return GeometryReader { proxy in
            TakeSoundBars(
                sound: model.recordingPage.sound, meter: model.recordingPage.isOpen ? nil : coordinator.levelMeter, isPaused: coordinator.isPaused,
                count: max(1, Int((proxy.size.width + gap) / (width + gap))), barWidth: width, spacing: gap, height: proxy.size.height
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: 24)
    }

    @ViewBuilder
    private var buttons: some View {
        if coordinator.isPaused {
            Button { coordinator.setPaused(false) } label: {
                Image(systemName: "play.fill")
                    .font(.system(size: 17))
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Resume recording"))
        }
        Button {
            model.recordingPage.opensWhenSaved = true
            coordinator.stopRecording()
        } label: {
            Image(systemName: "stop.fill")
                .font(.system(size: 16))
                .foregroundStyle(DS.Color.onAccent)
                .frame(width: 44, height: 44)
                .background(Circle().fill(DS.Color.recordingFill))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Stop and transcribe"))
    }
}
