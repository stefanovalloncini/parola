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
                Button("Done", role: .confirm, action: close)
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
            action("Share", "square.and.arrow.up", waits: showsWait, run: share)
                .disabled(makingFiles != nil || !picked.contains(where: AppModel.offersShare))
            action("Labels", "tag") { labeling = Picked(entries: picked) }
                .disabled(picked.isEmpty)
            action(allPinned ? "Unpin" : "Pin", allPinned ? "pin.slash" : "pin") {
                model.setPinned(!allPinned, for: selection.ids)
                close()
            }
            .disabled(picked.isEmpty)
            action("Delete", "trash", role: .destructive) {
                model.deleteEntries(selection.ids)
                close()
            }
            .disabled(picked.isEmpty)
        }
    }

    private func action(
        _ title: LocalizedStringKey, _ symbol: String, role: ButtonRole? = nil, waits: Bool = false, run: @escaping () -> Void
    ) -> some View {
        Button(role: role, action: run) {
            VStack(spacing: DS.Spacing.tight) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .opacity(waits ? 0 : 1)
                    .overlay { if waits { ProgressView() } }
                    .frame(height: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(FootButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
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

private struct FootButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : DS.Color.accentInk)
            .opacity(!isEnabled ? DS.Opacity.disabled : configuration.isPressed ? 0.6 : 1)
    }
}
