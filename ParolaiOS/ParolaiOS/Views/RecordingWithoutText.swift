import ParolaCore
import SwiftUI

/// A recording that has no text: its sound, one sentence about its text, and the button for it.
struct RecordingWithoutText: View {
    enum TextState: Equatable {
        case written, waiting, missing
        case nothingHeard
    }

    let media: URL
    let kind: EntrySourceKind
    let text: TextState
    /// The language the last run was told to listen for.
    let language: String?
    let failure: String?
    let canTranscribe: Bool
    let onTranscribe: () -> Void

    @Environment(AppModel.self) private var model
    @Environment(\.verticalSizeClass) private var vSize

    private var coordinator: TranscriptionCoordinator { model.coordinator }

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.large) {
            // On its side the phone has room for the words or for the sound, and the player shows the sound.
            if vSize != .compact { PlayableSound(media: media, kind: kind, written: written) }
            switch text {
            case .written:
                RunningText(phase: coordinator.filePhase, progress: coordinator.progress, showsStep: vSize == .compact) { coordinator.cancelFileTranscription() }
            case .waiting: waiting
            case .missing: missing
            case .nothingHeard: silent
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var written: Double? {
        switch text {
        case .written: coordinator.progress.written
        case .waiting: 0
        case .missing, .nothingHeard: nil
        }
    }

    @ViewBuilder
    private var waiting: some View {
        if let download = model.speechModelOnItsWay {
            VStack(alignment: .leading, spacing: DS.Spacing.medium) {
                Text(verbatim: download.title + " · " + DownloadText.line(for: download))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if download.state == .metered { button("Download Now") { model.downloadAnyway(download.id) } }
            }
        } else if coordinator.takePhase.isBusy {
            sentence("Its text comes after the recording that runs now.")
        } else {
            sentence(coordinator.isOccupied ? "Its text comes after the one that is being written." : "Loading model…")
        }
    }

    private var missing: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.medium) {
            if let failure {
                Text(verbatim: failure).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                sentence("This recording hasn’t been transcribed yet.")
            }
            button("Transcribe", action: onTranscribe).disabled(!canTranscribe)
        }
    }

    private var silent: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.medium) {
            sentence("Parola didn’t find any speech in this audio.")
            if let language, let name = LanguageDisplay.midSentenceName(for: language) { sentence("The language was set to \(name).") }
            button("Transcribe Again", action: onTranscribe).disabled(!canTranscribe)
        }
    }

    private func sentence(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func button(_ title: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .pageButton()
            .frame(maxWidth: 440)
    }
}
