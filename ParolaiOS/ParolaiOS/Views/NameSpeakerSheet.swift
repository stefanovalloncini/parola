import SwiftUI
import ParolaCore

/// Names the speaker of one line: in every turn of theirs, or in the turn the line is part of.
struct NameSpeakerSheet: View {
    let entryID: LibraryEntry.ID
    let transcript: Transcript
    let line: TranscriptSegment
    let speaker: String
    let edits: LineEdits?
    let onApply: (Transcript) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The names go to the voices as they were when this opened.
    @State private var opened: Transcript
    @State private var name: String
    /// Chosen by hand. Until then it follows from the name.
    @State private var turnOnly: Bool?
    /// A speaker of the recording that was tapped.
    @State private var tapped: String?
    @State private var recent: [String] = []
    @State private var isApplying = false
    @FocusState private var nameFocused: Bool
    private let hasOtherTurns: Bool
    private let others: [String]

    /// With `everyTurn` it was the speaker that was picked, and not one of their lines.
    init(
        entryID: LibraryEntry.ID, transcript: Transcript, line: TranscriptSegment, speaker: String, everyTurn: Bool, edits: LineEdits?,
        onApply: @escaping (Transcript) -> Void
    ) {
        self.entryID = entryID
        self.transcript = transcript
        self.line = line
        self.speaker = speaker
        self.edits = edits
        self.onApply = onApply
        _opened = State(initialValue: transcript)
        _name = State(initialValue: SpeakerWords.field(for: speaker))
        hasOtherTurns = !everyTurn && SpeakerTurns(of: speaker, in: transcript.segments, chapters: []).count > 1
        others = transcript.uniqueSpeakers.filter { $0 != speaker }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: DS.Spacing.regular) {
                        SpeakerBadge(name: name.isEmpty ? SpeakerWords.app.drawn(speaker) : name, color: DS.speakerColor(for: speaker, slots: DS.speakerSlots(labels: transcript.uniqueSpeakers)))
                        TextField("Name", text: $name, prompt: Text(verbatim: SpeakerWords.app.placeholder(for: speaker)))
                            .focused($nameFocused)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                            .onSubmit { apply() }
                    }
                    if hasOtherTurns {
                        Picker("Turns to change", selection: Binding(get: { onlyThisTurn }, set: { turnOnly = $0 })) {
                            Text("All turns").tag(false)
                            Text("This turn only").tag(true)
                        }
                        .pickerStyle(.segmented)
                    }
                } footer: {
                    if let blocker {
                        Text(verbatim: blocker)
                    } else if let merged {
                        Text("\(SpeakerWords.app.drawn(speaker)) and \(SpeakerWords.app.drawn(merged)) become one person.")
                    }
                }
                if !others.isEmpty {
                    Section("Speakers in this transcript") {
                        NameChips(names: others) {
                            name = SpeakerWords.app.drawn($0)
                            tapped = $0
                        }
                    }
                }
                if !recent.isEmpty {
                    Section("Recent") {
                        NameChips(names: recent) { name = $0 }
                    }
                }
            }
            .tint(DS.Color.accentInk)
            .navigationTitle("Rename Speaker")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ConfirmButton(merged == nil ? "Apply" : "Merge") { apply() }
                        .disabled(!canApply)
                }
            }
        }
        .task {
            let labels = Set(transcript.uniqueSpeakers)
            recent = await model.peopleStore.suggestions(limit: 8).map(\.name).filter { !labels.contains($0) }
        }
    }

    /// The speaker of the recording that was tapped, while the field still says so.
    private var picked: String? { tapped.flatMap { SpeakerWords.app.drawn($0) == name ? $0 : nil } }

    /// The name to give: a tapped speaker by their label, since a voice can read like somebody's name.
    private var given: String { picked ?? name }

    /// Who is in the recording already said this line, most likely, and not all the others.
    private var onlyThisTurn: Bool { hasOtherTurns && (turnOnly ?? (picked != nil)) }

    /// Who the speaker becomes one with.
    private var merged: String? { onlyThisTurn ? nil : others.speaker(named: given) }

    private var canApply: Bool {
        let isBlank = name.allSatisfy(\.isWhitespace)
        return !isApplying && !isBlank && SpeakerWords.app.label(typed: given, among: [speaker]) != speaker && blocker == nil
    }

    private var blocker: String? { model.namingBlocker(for: entryID) }

    private func apply() {
        guard canApply else { return }
        isApplying = true
        let turnOnly = onlyThisTurn, given = given
        Task {
            let updated = turnOnly
                ? await model.nameTurn(at: line, given, on: opened, entryID: entryID, by: edits)
                : await model.applySpeakerRenames([speaker: given], on: opened, entryID: entryID, by: edits)
            if updated != opened { onApply(updated) }
            dismiss()
        }
    }
}
