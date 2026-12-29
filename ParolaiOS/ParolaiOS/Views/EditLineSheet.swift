import SwiftUI
import ParolaCore

/// The words of one line, to correct them while listening to it, or to cut the line in two. An empty line asks before it leaves the transcript.
struct EditLineSheet: View {
    let line: TranscriptSegment
    /// Nil where the page names nobody.
    let speaker: String?
    let color: Color
    /// Whether the words are in the library: until they are, they stay in the field.
    let save: (String) async -> Bool
    let remove: () async -> Bool
    /// The speakers of the transcript, one of whom may say the second part of a line cut in two.
    let speakers: [String]
    let split: (_ cut: LineCut, _ name: String?) async -> Bool
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var selection: TextSelection?
    /// The cut whose two lines are on the page after this one.
    @State private var chosenCut: LineCut?
    @State private var detent = PresentationDetent.medium
    @State private var isSaving = false
    @State private var confirmingRemoval = false
    @FocusState private var isWriting: Bool

    init(
        line: TranscriptSegment, words: String? = nil, cut: LineCut? = nil, speaker: String?, color: Color,
        save: @escaping (String) async -> Bool, remove: @escaping () async -> Bool,
        speakers: [String], split: @escaping (_ cut: LineCut, _ name: String?) async -> Bool
    ) {
        self.line = line
        self.speaker = speaker
        self.color = color
        self.save = save
        self.remove = remove
        self.speakers = speakers
        self.split = split
        _text = State(initialValue: words ?? TranscriptDetailView.displayText(line.text))
        _chosenCut = State(initialValue: cut)
        if cut != nil { _detent = State(initialValue: .large) }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Text", text: $text, selection: $selection, axis: .vertical)
                        .lineSpacing(DS.Spacing.transcriptLeading)
                        .focused($isWriting)
                        .submitLabel(.done)
                        .onChange(of: text) { old, new in keepOnOneLine(old, new) }
                } header: {
                    LineHeader(line: line, speaker: speaker, color: color)
                }
                Section {
                    Button("Split at the Cursor", systemImage: "scissors", action: splitAtCursor)
                        .foregroundStyle(cut == nil ? Color.secondary : DS.Color.accentInk)
                        .disabled(isSaving || cut == nil)
                } footer: {
                    Text("Put the cursor where the second line begins.")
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
                    ConfirmButton("Save", action: finish)
                        .disabled(isSaving)
                }
            }
            .navigationDestination(item: $chosenCut) { cut in
                SplitLinePage(line: line, cut: cut, speakers: speakers, split: { await split(cut, $0) }, done: { dismiss() })
            }
            .alert("Delete this line?", isPresented: $confirmingRemoval) {
                Button("Delete Line", role: .destructive) { write(remove) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Without words the line leaves the transcript, with its star and its note. You can undo this while the transcript is open.")
            }
        }
        .interactiveDismissDisabled(hasChanges)
        .closesOnEscape(takesFocus: false, hasChanges ? nil : { dismiss() })
        .halfHeightForm(detent: $detent)
        .onAppear {
            playback.pause()
            isWriting = true
        }
        .task {
            // With a selection to report, the field puts the cursor after the first letter as it takes the keyboard.
            try? await Task.sleep(for: .milliseconds(100))
            selection = TextSelection(insertionPoint: text.endIndex)
        }
    }

    private var typed: String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Where the cursor cuts the line; nil at its ends.
    private var cut: LineCut? {
        // The cursor can still be one of the text before this one.
        guard case .selection(let range)? = selection?.indices, let index = String.Index(range.lowerBound, within: text) else { return nil }
        return LineCut(text, at: index)
    }

    /// Where the page names nobody there is nothing to ask.
    private func splitAtCursor() {
        guard !isSaving, let cut else { return }
        playback.pause()
        if speakers.isEmpty {
            write { await split(cut, nil) }
        } else {
            // Who says the second line is chosen at the foot of that page.
            detent = .large
            chosenCut = cut
        }
    }

    private var hasChanges: Bool { typed != TranscriptDetailView.displayText(line.text) }

    /// Return saves, as on the Mac; pasted text loses its line breaks, which would end a subtitle early.
    private func keepOnOneLine(_ old: String, _ new: String) {
        guard new.contains(where: \.isNewline) else { return }
        if new.count == old.count + 1 {
            text = old
            finish()
        } else {
            selection = nil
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
