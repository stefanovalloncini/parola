import SwiftUI

/// What can be done with one line, in the menu that holding it opens: first what is done most, then its words elsewhere, then the line itself. It lists only what this line allows.
struct LineMenu: View {
    let text: String
    let stampedText: () -> String
    let translated: String?
    let isFavorite: Bool
    let play: (() -> Void)?
    /// Nil while the lines can't be edited.
    let edit: (() -> Void)?
    /// Nil where no line is above.
    let join: (() -> Void)?
    let share: () -> Void
    let toggleFavorite: () -> Void
    let renameSpeaker: (() -> Void)?
    let ignorePhrase: (() -> Void)?

    var body: some View {
        Section {
            if let play { Button("Play from Here", systemImage: "play", action: play) }
            if let edit { Button("Edit Text…", systemImage: "pencil", action: edit) }
            Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = text }
            Button(action: toggleFavorite) {
                isFavorite ? Label("Unfavorite", systemImage: "star.slash") : Label("Favorite", systemImage: "star")
            }
        }
        Section {
            Button("Copy with Time", systemImage: "clock") { UIPasteboard.general.string = stampedText() }
            if let translated {
                Button("Copy Translation", systemImage: "translate") { UIPasteboard.general.string = translated }
            }
            Button("Share from Here…", systemImage: "square.and.arrow.up", action: share)
        }
        Section {
            if let renameSpeaker { Button("Rename Speaker…", systemImage: "person.crop.circle", action: renameSpeaker) }
            if let join { Button("Join with Line Above", systemImage: "arrow.triangle.merge", action: join) }
            if let ignorePhrase { Button("Ignore This Phrase…", systemImage: "eye.slash", action: ignorePhrase) }
        }
    }
}
