import ParolaCore
import SwiftUI

/// The library's bars while recordings are being picked: all or none at the top, and at the foot what can be done with them, in the order of a row's own menu.
struct LibrarySelecting: ViewModifier {
    let selection: LibrarySelection
    let isSidebar: Bool

    @Environment(AppModel.self) private var model
    @State private var labeling: Picked?
    @State private var sharing: SharedFiles?
    @State private var makingFiles: Task<Void, Never>?
    @State private var showsWait = false

    private struct Picked: Identifiable {
        let id = UUID()
        let entries: [LibraryEntry]
    }

    private struct SharedFiles: Identifiable {
        let id = UUID()
        let files: [URL]
    }

    func body(content: Content) -> some View {
        content
            .toolbar { if selection.isOn { head } }
            .onChange(of: selection.isOn, initial: true) { _, isOn in model.menu.isPicking = isOn }
            .background {
                if PadLayout.isPad, selection.isOn { KeyFocus(isActive: !model.menu.isTyping && model.isPageInFront, keys: keys) }
            }
            .safeAreaBar(edge: .bottom) {
                if selection.isOn { foot.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .sheet(item: $labeling, onDismiss: close) { picked in
                LabelsSheet(entries: picked.entries)
                    .halfHeightForm()
                    .pageMessages()
            }
            .sheet(item: $sharing) { shared in
                ActivityView(items: shared.files)
                    .presentationDetents([.medium, .large])
            }
    }

    private var keys: [KeyFocus.Key] {
        [
            .init(input: "a", modifiers: .command) { selection.chooseAll(true) },
            .init(input: UIKeyCommand.inputDelete) { if UIApplication.shared.sheetsOpen == 0 { delete() } },
        ]
    }

    private func delete() {
        guard !selection.ids.isEmpty else { return }
        model.deleteEntries(selection.ids)
        close()
    }

    @ToolbarContentBuilder
    private var head: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button(selection.hasAll ? "Deselect All" : "Select All") { selection.chooseAll(!selection.hasAll) }
                .disabled(selection.choosable.isEmpty)
        }
        ToolbarItem(placement: .topBarTrailing) {
            // A sidebar's bar leaves the confirming button's fill out and keeps its white text.
            if isSidebar {
                Button(action: close) { Text("Done").fontWeight(.semibold).foregroundStyle(DS.Color.accentInk) }
            } else {
                ConfirmButton("Done", action: close)
            }
        }
    }

    private var foot: some View {
        VStack(spacing: DS.Spacing.snug) {
            // A search hides the page's title, and a sidebar has no room for it beside the buttons.
            if isSidebar || model.searchResults != nil {
                selection.title
                    .font(.footnote.weight(.semibold))
                    .monospacedDigit()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            actions
        }
        .padding(.horizontal, DS.Spacing.small)
        .padding(.vertical, DS.Spacing.small)
        .barBackdrop()
    }

    private var actions: some View {
        let picked = picked
        let allPinned = !picked.isEmpty && picked.allSatisfy(\.pinned)
        return HStack(alignment: .top, spacing: 0) {
            FootAction(title: "Share", symbol: "square.and.arrow.up", waits: showsWait, run: share)
                .disabled(makingFiles != nil || !picked.contains(where: AppModel.offersShare))
            FootAction(title: "Labels", symbol: "tag") { labeling = Picked(entries: picked) }
                .disabled(picked.isEmpty)
            FootAction(title: allPinned ? "Unpin" : "Pin", symbol: allPinned ? "pin.slash" : "pin") {
                model.setPinned(!allPinned, for: selection.ids)
                close()
            }
            .disabled(picked.isEmpty)
            FootAction(title: "Delete", symbol: "trash", role: .destructive, run: delete)
            .disabled(picked.isEmpty)
        }
    }

    private var picked: [LibraryEntry] {
        let ids = Set(selection.ids)
        return ids.isEmpty ? [] : model.libraryEntries.filter { ids.contains($0.id) }
    }

    private func close() {
        makingFiles?.cancel()
        makingFiles = nil
        showsWait = false
        withAnimation { selection.mode = .inactive }
    }

    /// A spinner stands in for the button only when the files take longer than a moment.
    private func share() {
        let ids = selection.ids
        makingFiles = Task {
            let wait = Task {
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { showsWait = true }
            }
            defer {
                wait.cancel()
                if !Task.isCancelled {
                    makingFiles = nil
                    showsWait = false
                }
            }
            do {
                let files = try await model.shareFiles(for: ids)
                if !Task.isCancelled, !files.isEmpty { sharing = SharedFiles(files: files) }
            } catch {
                if !Task.isCancelled { model.lastError = FailureText.message(for: error) }
            }
        }
    }
}
