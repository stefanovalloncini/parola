import ParolaCore
import SwiftUI

/// Always Write It This Way: the word as Parola hears it, the word as it should be, and the open transcript's own copies of it.
struct AlwaysWriteSheet: View {
    @Environment(AppModel.self) private var model
    /// What the sheet shows as it closes, when the live one is gone.
    let opened: WordDraft

    private enum Field {
        case heard
        case written
    }

    @FocusState private var focus: Field?

    var body: some View {
        let rules = model.ruleLists
        let draft = rules.wordDraft ?? opened
        SheetFrame(
            title: "Always Write It This Way",
            onClose: { rules.wordDraft = nil },
            content: { content(draft) },
            footer: { footer(draft) }
        )
        .sheetDescription(Text("New transcripts and dictations will write it this way. The pair joins your Words list."))
        .sheetSize(width: 460, minHeight: 200, maxHeight: 460)
        .footerHasCancel()
        .onAppear { focus = draft.heard.isEmpty ? .heard : .written }
        .axBranch("AlwaysWrite")
    }

    private func content(_ draft: WordDraft) -> some View {
        SettingsForm {
            SettingsSection {
                if let sample = draft.sample {
                    Text(verbatim: sample)
                        .foregroundStyle(DS.Color.secondaryText)
                        .lineLimit(5)
                        .textSelection(.enabled)
                        .axLeaf("Text.Sample")
                }
                SettingRow("Parola hears") {
                    field("Parola hears", text(\.heard), .heard, leaf: "TextField.Heard")
                }
                SettingRow("Parola writes") {
                    field("Parola writes", text(\.written), .written, leaf: "TextField.Written")
                }
                if let lines = lines(draft) {
                    SettingToggle(
                        "Change it in this transcript too",
                        description: lines == 1 ? "1 line has it." : "\(lines) lines have it.",
                        isOn: Binding(get: { draft.changesTranscript }, set: { model.ruleLists.wordDraft?.changesTranscript = $0 })
                    )
                    .axLeaf("Toggle.ThisTranscript")
                }
            }
        }
        .sheetForm()
    }

    private func lines(_ draft: WordDraft) -> Int? {
        guard let opened = draft.openedOn, model.isStillOpen(opened), let rule = model.ruleLists.rule(for: draft) else { return nil }
        return model.openTranscript(applying: rule)?.lines
    }

    private func text(_ side: WritableKeyPath<WordDraft, String>) -> Binding<String> {
        Binding(
            get: { (model.ruleLists.wordDraft ?? opened)[keyPath: side] },
            set: { model.ruleLists.wordDraft?[keyPath: side] = $0 }
        )
    }

    private func field(_ name: LocalizedStringKey, _ text: Binding<String>, _ field: Field, leaf: String) -> some View {
        TextField(name, text: text)
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.leading)
            .frame(width: 220)
            .focused($focus, equals: field)
            .axLeaf(leaf)
    }

    private func footer(_ draft: WordDraft) -> some View {
        HStack(spacing: DS.Spacing.small) {
            Spacer(minLength: DS.Spacing.small)
            Button("Cancel") { model.ruleLists.wordDraft = nil }
                .sheetSecondaryAction()
                .keyboardShortcut(.cancelAction)
                .axLeaf("Button.Cancel")
            Button("Add to Words") { model.ruleLists.confirmWordDraft() }
                .sheetPrimaryAction()
                .keyboardShortcut(.defaultAction)
                .disabled(draft.pair == nil)
                .axLeaf("Button.Add")
        }
    }
}

/// After a name was corrected by hand: asks once, and goes by itself.
struct WordOfferToast: View {
    @Environment(AppModel.self) private var model
    let offer: WordOffer

    private static let seconds: Double = 10

    var body: some View {
        ToastCard(
            status: .info,
            message: Text("Always write “\(offer.pair.written)” for “\(offer.pair.heard)”?"),
            actions: [ToastAction(id: "Always", title: "Always…") { model.ruleLists.takeWordOffer() }],
            axPrefix: "WordOffer",
            dismiss: { model.ruleLists.refuseWordOffer() }
        )
        .axBranch("WordOfferToast")
        .task {
            try? await Task.sleep(for: .seconds(Self.seconds))
            if !Task.isCancelled, model.ruleLists.wordOffer == offer { model.ruleLists.wordOffer = nil }
        }
    }
}
