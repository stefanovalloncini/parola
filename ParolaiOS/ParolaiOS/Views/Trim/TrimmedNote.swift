import SwiftUI
import ParolaCore

/// Under the title of a trimmed recording, for as long as its original can come back.
struct TrimmedNote: View {
    let entry: LibraryEntry
    @Environment(AppModel.self) private var model
    @State private var isAsking = false

    var body: some View {
        // Entries compare by id, so the list alone doesn't say that one of them changed.
        let _ = model.libraryRevision
        if let note = AudioTrims.note(for: entry, among: model.deletedEntries) {
            VStack(alignment: .leading, spacing: 0) {
                Label { Text(verbatim: note) } icon: { Image(systemName: "scissors") }
                    .foregroundStyle(.secondary)
                Button { isAsking = true } label: {
                    Text("Restore Original")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                // A finger's height to tap, a line's height to look at.
                .padding(.vertical, -DS.Spacing.small)
                .disabled(model.trims.isBusy(entry.id))
            }
            .font(.footnote)
            .padding(.top, DS.Spacing.tight)
            .alert("Restore the original recording?", isPresented: $isAsking) {
                Button("Restore Original", action: restore)
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("“\(LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed))” goes back to how it was before you trimmed it. The trimmed version moves to Recently Deleted.")
            }
        }
    }

    private func restore() {
        model.playback.pause()
        Task {
            do throws(TrimNotDone) { try await model.trims.restoreOriginal(of: entry.id) } catch { model.lastError = error.reason }
        }
    }
}

/// Over a summary or a chat written from words that a trim took out since.
struct BeforeTrimNote: View {
    let part: TrimStalePart

    var body: some View {
        Label {
            part == .chat ? Text("This chat started before the recording was trimmed.") : Text("Written before the recording was trimmed.")
        } icon: {
            Image(systemName: "scissors")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
