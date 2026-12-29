import ParolaCore
import SwiftUI

/// Text on its way: one sentence, and the words so far with more to come.
struct RunningText: View {
    let phase: TranscriptionCoordinator.Phase
    let progress: FileRunProgress
    /// Where no sound is drawn to show it, a bar says how far it is.
    let showsStep: Bool
    let stop: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.large) {
            VStack(alignment: .leading, spacing: DS.Spacing.regular) {
                if showsStep {
                    RunStep(phase: phase, progress: progress)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.updatesFrequently)
                }
                sentence
                    .font(showsStep ? .subheadline : .body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Stop", action: stop)
                    .quietButton()
                    .buttonBorderShape(.capsule)
            }
            LazyVStack(alignment: .leading, spacing: DS.Spacing.medium) {
                ForEach(Array(progress.lines.enumerated()), id: \.offset) { _, line in
                    Text(verbatim: line.text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            switch progress.stage {
            case .checkingSignOffs, .checkingLanguages, .detectingSpeakers: EmptyView()
            case .transcribing, .mixingTracks: RunTail()
            case .preparingAudio, nil: RunTail(moves: false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// That Parola has to stay open counts more than the step, and a step nobody waits for less than that one can go.
    @ViewBuilder
    private var sentence: some View {
        if case .downloadingModel = phase, !showsStep {
            RunWords(phase: phase, progress: progress)
        } else if let note = model.backgroundRuns.foregroundOnlyNote ?? model.backgroundRuns.timeNote {
            Text(verbatim: note)
        } else if showsStep || progress.stage == .transcribing {
            Text("You can use the rest of Parola meanwhile.")
        } else {
            RunWords(phase: phase, progress: progress)
        }
    }
}
