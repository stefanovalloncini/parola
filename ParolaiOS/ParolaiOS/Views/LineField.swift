import Observation
import ParolaCore
import SwiftUI

/// The words of one line while they are corrected where the line stands. The page holds them: a line scrolled away or a window made smaller loses none.
@MainActor
@Observable
final class LineDraft {
    private(set) var line: TranscriptSegment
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

    /// The library has `saved`, and the line is `line` there. False if more was typed meanwhile: that is still to be saved, on the line as it is now.
    func isDone(with saved: String, as line: TranscriptSegment?) -> Bool {
        guard words != saved, let line else { return true }
        self.line = line
        return false
    }

    /// Saves the words of a page that is gone. If the line takes them no more, they have no field left to be copied from: then they are copied, and what to say comes back.
    func keep(in edits: LineEdits, copy: (String) -> Void = { UIPasteboard.general.string = $0 }) async -> String? {
        do {
            try await edits.reword(line, to: words)
            return nil
        } catch {
            copy(words)
            return FailureText.message(for: error) + " " + String(localized: "Your words are copied, so you can paste them.")
        }
    }

    /// True for Return, which saves, as on the Mac.
    func isEnded(after old: String) -> Bool {
        guard let input = LineInput(text, after: old) else { return false }
        text = input.text
        return input.isReturn
    }
}

/// What came into the field of a line with a line break in it. At its end that is Return, also where the letter before it or its correction came in the same moment. Pasted text loses its breaks, which would end a subtitle early.
struct LineInput {
    let text: String
    let isReturn: Bool

    /// Nil without a line break.
    init?(_ new: String, after old: String) {
        guard new.contains(where: \.isNewline) else { return nil }
        let before = zip(old, new).prefix { $0 == $1 }.count
        let rest = new.dropFirst(before), after = zip(old.dropFirst(before).reversed(), rest.reversed()).prefix { $0 == $1 }.count
        let input = rest.dropLast(after)
        isReturn = input.last?.isNewline == true && !input.dropLast().contains(where: \.isNewline)
        text = isReturn ? String(new.prefix(before)) + String(input.dropLast()) + String(rest.suffix(after)) : new.split(whereSeparator: \.isNewline).joined(separator: " ")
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
