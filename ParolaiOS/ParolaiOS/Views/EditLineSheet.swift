import SwiftUI
import ParolaCore

/// The words of one line, to correct them while listening to it. An empty line asks before it leaves the transcript.
struct EditLineSheet: View {
    let line: TranscriptSegment
    /// Nil where the page names nobody.
    let speaker: String?
    let color: Color
    /// Whether the words are in the library: until they are, they stay in the field.
    let save: (String) async -> Bool
    let remove: () async -> Bool
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text: String
    @State private var isSaving = false
    @State private var confirmingRemoval = false
    @FocusState private var isWriting: Bool

    init(
        line: TranscriptSegment, speaker: String?, color: Color,
        save: @escaping (String) async -> Bool, remove: @escaping () async -> Bool
    ) {
        self.line = line
        self.speaker = speaker
        self.color = color
        self.save = save
        self.remove = remove
        _text = State(initialValue: TranscriptDetailView.displayText(line.text))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Text", text: $text, axis: .vertical)
                        .lineSpacing(DS.Spacing.transcriptLeading)
                        .focused($isWriting)
                        .submitLabel(.done)
                        .onChange(of: text) { old, new in keepOnOneLine(old, new) }
                } header: {
                    HStack(spacing: DS.Spacing.small) {
                        if let speaker {
                            Text(verbatim: speaker)
                                .fontWeight(.semibold)
                                .foregroundStyle(color)
                                .lineLimit(1)
                        }
                        Text(verbatim: TranscriptDetailView.segmentTimecode(line.start))
                            .monospacedDigit()
                        Spacer(minLength: DS.Spacing.small)
                        if playback.hasAudio { playButton }
                    }
                    .font(.subheadline)
                    .textCase(nil)
                }
            }
            .formColors()
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save", role: .confirm, action: finish)
                        .disabled(isSaving)
                }
            }
            .alert("Delete this line?", isPresented: $confirmingRemoval) {
                Button("Delete Line", role: .destructive) { write(remove) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Without words the line leaves the transcript, with its star and its note. You can undo this while the transcript is open.")
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .onAppear {
            playback.pause()
            isWriting = true
        }
    }

    private var playButton: some View {
        Button {
            playback.isPlaying ? playback.pause() : playback.play(from: line.start, to: line.end)
        } label: {
            // Both stand in it, so the button keeps its width.
            ZStack {
                playFace("Play", symbol: "play.fill").opacity(playback.isPlaying ? 0 : 1)
                playFace("Pause", symbol: "pause.fill").opacity(playback.isPlaying ? 1 : 0)
            }
            .font(.subheadline.weight(.medium))
            .fixedSize()
        }
        .buttonBorderShape(.capsule)
        .quietButton()
        .accessibilityLabel(playback.isPlaying ? Text("Pause") : Text("Play"))
    }

    /// Large text leaves no room for the word beside a name and a time.
    @ViewBuilder
    private func playFace(_ title: LocalizedStringKey, symbol: String) -> some View {
        if typeSize.isAccessibilitySize {
            Image(systemName: symbol)
        } else {
            Label(title, systemImage: symbol)
        }
    }

    private var typed: String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var hasChanges: Bool { typed != TranscriptDetailView.displayText(line.text) }

    /// Return saves, as on the Mac; pasted text loses its line breaks, which would end a subtitle early.
    private func keepOnOneLine(_ old: String, _ new: String) {
        guard new.contains(where: \.isNewline) else { return }
        if new.count == old.count + 1 {
            text = old
            finish()
        } else {
            text = new.split(whereSeparator: \.isNewline).joined(separator: " ")
        }
    }

    private func finish() {
        guard !isSaving else { return }
        guard hasChanges else { return dismiss() }
        if typed.isEmpty {
            confirmingRemoval = true
        } else {
            let words = typed
            write { await save(words) }
        }
    }

    private func write(_ change: @escaping () async -> Bool) {
        isSaving = true
        Task {
            if await change() { dismiss() }
            isSaving = false
        }
    }
}
