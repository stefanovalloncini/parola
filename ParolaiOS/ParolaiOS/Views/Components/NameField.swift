import SwiftUI

/// The title of a recording nobody has named, ready to be typed. In grey stands what it goes by until then.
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
        TextField("Title", text: $text, prompt: Text(verbatim: goesBy).foregroundStyle(Color(.secondaryLabel)), axis: .vertical)
            .font(.title2.weight(.bold))
            .tracking(-0.3)
            .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
            .submitLabel(.done)
            .focused($isFocused)
            .accessibilityLabel(Text("Title"))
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
