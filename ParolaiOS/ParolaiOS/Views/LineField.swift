import Observation
import ParolaCore
import SwiftUI

/// The words of one line while they are corrected where the line stands. The page holds them: a line scrolled away or a window made smaller loses none.
@MainActor
@Observable
final class LineDraft {
    let line: TranscriptSegment
    var text: String
    var isSaving = false

    init(line: TranscriptSegment) {
        self.line = line
        text = TranscriptDetailView.displayText(line.text)
    }

    /// Without the line breaks of pasted text, which would end a subtitle early.
    var words: String {
        text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var hasChanges: Bool { words != TranscriptDetailView.displayText(line.text) }

    /// True for Return, which saves, as on the Mac. Pasted text only loses its line breaks: one that stayed would make a Return of the next letter.
    func isEnded(after old: String) -> Bool {
        guard text.contains(where: \.isNewline) else { return false }
        guard text.count != old.count + 1 else {
            text = old
            return true
        }
        text = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return false
    }
}

/// What the page does with a line that is corrected on it.
struct LineFieldActions {
    let save: () -> Void
    let leave: () -> Void
    let split: (LineCut) -> Void
}

struct LineField: View {
    @Bindable var draft: LineDraft
    let speaker: String?
    let actions: LineFieldActions
    @State private var selection: TextSelection?
    @FocusState private var isWriting: Bool
    @Environment(\.speakerSlots) private var slots

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            LineHeader(line: draft.line, speaker: speaker, color: speaker.map { DS.speakerColor(for: $0, slots: slots) } ?? .primary)
                .foregroundStyle(.secondary)
            TextField("Text", text: $draft.text, selection: $selection, axis: .vertical)
                .font(.body)
                .lineSpacing(DS.Spacing.transcriptLeading)
                .focused($isWriting)
                .submitLabel(.done)
                .onChange(of: draft.text) { old, new in
                    // The cursor is one of the text before this one.
                    if new.contains(where: \.isNewline) { selection = nil }
                    if draft.isEnded(after: old) { actions.save() }
                }
            HStack(spacing: DS.Spacing.small) {
                Button("Split at the Cursor", systemImage: "scissors") { cut.map(actions.split) }
                    .disabled(cut == nil)
                Spacer(minLength: 0)
                Button("Cancel", role: .cancel, action: actions.leave)
                    .keyboardShortcut(.cancelAction)
                Button(action: actions.save) { Text("Save").fontWeight(.semibold) }
            }
            .quietButton()
            .disabled(draft.isSaving)
        }
        .padding(DS.Spacing.medium)
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(Color(.secondarySystemBackground)))
        .padding(.horizontal, -DS.Spacing.medium)
        .padding(.vertical, DS.Spacing.small)
        .task {
            isWriting = true
            // With a selection to report, the field puts the cursor after the first letter as it takes the keyboard.
            try? await Task.sleep(for: .milliseconds(100))
            selection = TextSelection(insertionPoint: draft.text.endIndex)
        }
    }

    /// Where the cursor cuts the line; nil at its ends.
    private var cut: LineCut? {
        guard case .selection(let range)? = selection?.indices, let index = String.Index(range.lowerBound, within: draft.text) else { return nil }
        return LineCut(draft.text, at: index)
    }
}
