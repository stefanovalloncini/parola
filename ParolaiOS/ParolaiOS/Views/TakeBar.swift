import ParolaCore
import SwiftUI

extension TranscriptionCoordinator {
    /// What the stop button is called: with "Only when I ask" no text follows.
    var stopTitle: Text { savesAudioOnly ? Text("Stop") : Text("Stop and transcribe") }
}

/// The running recording while its page is put aside: how long it is, its last sound and Stop. A tap brings the page back.
struct TakeBar: View {
    /// Says so where the player would be.
    var replacesPlayer = false
    /// Beside the library, whose own bar has the time and Stop: two clocks would not tick as one.
    var isBesideAnother = false
    /// Under a recording that is read meanwhile, where there is room to write.
    var takesNotes = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var coordinator: TranscriptionCoordinator { model.coordinator }
    private var isFinishing: Bool { coordinator.takePhase == .finishing }

    var body: some View {
        if isBesideAnother { reference } else { bar }
    }

    private var reference: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            HStack(spacing: DS.Spacing.regular) {
                sign
                if takesNotes, !isFinishing {
                    TakeNoteField(coordinator: coordinator)
                } else if replacesPlayer {
                    note(Text("Playing waits until the recording is over."), alignment: .leading)
                }
                Spacer(minLength: 0)
                Button("Show the Recording") { model.recordingPage.isOpen = true }
                    .quietButton()
            }
            .frame(minHeight: 56)
            if replacesPlayer, takesNotes, !isFinishing {
                note(Text("Playing waits until the recording is over."), alignment: .leading)
                    // Under the words in the field.
                    .padding(.leading, 16 + 2 * DS.Spacing.regular)
            }
        }
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.small)
    }

    private var bar: some View {
        VStack(spacing: DS.Spacing.small) {
            if replacesPlayer { note(Text("Playing waits until the recording is over.")) }
            if takesNotes, !isFinishing { TakeNoteField(coordinator: coordinator) }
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
        .accessibilityLabel(coordinator.stopTitle)
    }
}

/// A note for the recording that runs, written without opening its page, and a mark at this moment.
private struct TakeNoteField: View {
    let coordinator: TranscriptionCoordinator
    /// The note being written: it is in the recording from its first letter.
    @State private var line = UUID()
    @FocusState private var isWriting: Bool

    var body: some View {
        let notes = coordinator.notes
        HStack(spacing: DS.Spacing.small) {
            TextField("Type a note…", text: Binding(get: { notes.pad.text(of: line) ?? "" }, set: { notes.write(line, text: $0) }))
                .focused($isWriting)
                .submitLabel(.next)
                .onSubmit {
                    notes.leave()
                    line = UUID()
                    isWriting = true
                }
                .padding(.horizontal, DS.Spacing.regular)
                .frame(height: 40)
                .background(Capsule(style: .continuous).fill(Color(.secondarySystemFill)))
                .accessibilityLabel(Text("New note"))
            Button { coordinator.markMoment() } label: {
                Image(systemName: "star.fill")
                    .font(.system(size: 17))
                    .symbolEffect(.bounce, value: coordinator.takeMarkers.count)
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .hoverEffect()
            .accessibilityLabel(Text("Mark this moment"))
        }
        .sensoryFeedback(.selection, trigger: coordinator.takeMarkers.count) { _, count in count > 0 }
        .onChange(of: isWriting) { _, writes in
            guard !writes else { return }
            notes.leave()
            // A line left empty is gone for good, and would take no more words.
            if notes.pad.text(of: line) == nil { line = UUID() }
        }
        .onDisappear { notes.leave() }
    }
}
