import SwiftUI
import ParolaCore

/// How a recording is listened to: the speed, the pauses left out, and its chapters.
struct ListeningMenu: View {
    /// Without lines nobody knows where the pauses are.
    let hasLines: Bool
    let chapters: [Chapter]
    let showChapters: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        if playback.hasAudio {
            Menu {
                Picker("Playback Speed", selection: Binding(get: { playback.rate }, set: { playback.setRate($0) })) {
                    ForEach(TranscriptDetailView.playbackRates, id: \.self) { rate in
                        Text(TranscriptDetailView.rateLabel(rate)).tag(rate)
                    }
                }
            } label: {
                Label("Playback Speed", systemImage: "gauge.with.dots.needle.33percent")
            }
            if hasLines {
                Toggle(isOn: Bindable(model.settings).skipSilences) { Label("Skip Silences", systemImage: "waveform.badge.minus") }
            }
        }
        if !chapters.isEmpty {
            Button(action: showChapters) { Label("Chapters…", systemImage: "list.bullet") }
        }
    }
}
