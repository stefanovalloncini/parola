import SwiftUI

/// The title of a recording nobody has named, ready to be typed. In grey stands what it goes by until then, with a pencil at its end.
struct NameField: View {
    let goesBy: String
    /// The name it got, here or elsewhere.
    let name: String?
    let save: (String) -> Void
    @State private var text = ""
    @State private var saved = ""
    @FocusState private var isFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        ZStack(alignment: .topLeading) {
            // A field's own placeholder is cut at one line. Clear, it is still what VoiceOver reads.
            if text.isEmpty { waiting.accessibilityHidden(true) }
            field
        }
        .font(.title2.weight(.bold))
        .tracking(-0.3)
        .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
    }

    private var waiting: some View {
        let pencil = Text(Image(systemName: "pencil")).font(.headline).foregroundStyle(isFocused ? Color.clear : DS.Color.accentInk)
        // The space keeps the pencil on the line of the last word.
        let words = Text(verbatim: goesBy + "\u{00A0}").foregroundStyle(Color(.secondaryLabel))
        return Text("\(words)\(pencil)")
    }

    private var field: some View {
        TextField("Title", text: $text, prompt: Text(verbatim: goesBy).foregroundStyle(.clear), axis: .vertical)
            .submitLabel(.done)
            .focused($isFocused)
            .accessibilityLabel(Text("Title"))
            .accessibilityHint(Text("Name this recording"))
            .onChange(of: text) { _, typed in
                // Return in a field that wraps is a new line, not the end.
                guard typed.contains(where: \.isNewline) else { return }
                text = typed.filter { !$0.isNewline }
                isFocused = false
            }
            .onChange(of: isFocused) { _, focused in if !focused { commit() } }
            .onChange(of: scenePhase) { _, phase in if phase != .active { commit() } }
            .onChange(of: name, initial: true) { _, name in
                guard let name, !isFocused else { return }
                text = name
                saved = name
            }
            .onDisappear(perform: commit)
    }

    private func commit() {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard name != saved else { return }
        guard !name.isEmpty else { return text = saved }
        saved = name
        save(name)
    }
}
