import ParolaCore
import SwiftUI

/// What the recordings and the models take, and the recordings one by one, the largest first, to tick and delete the sound of.
struct StorageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var picked: Set<LibraryEntry.ID> = []
    /// What the question on screen names, and the only sound its answer deletes.
    @State private var asking: [RecordingStorage.Item] = []
    @State private var askingToShrink: [RecordingStorage.Item] = []

    private var storage: RecordingStorage { model.storage }

    var body: some View {
        List {
            totals
            oldRecordings
            recordings
        }
        .safeAreaBar(edge: .bottom) { if !chosen.isEmpty { foot } }
        .animation(.default, value: chosen.isEmpty)
        .task { await storage.measure().value }
        .onChange(of: model.libraryRevision) { _, _ in storage.measure() }
        .alert(title, isPresented: isAsking, presenting: asking.isEmpty ? nil : asking) { items in
            Button("Delete Audio", role: .destructive) { delete(items) }
            Button("Cancel", role: .cancel) {}
        } message: { items in
            Text(verbatim: message(for: items))
        }
        .alert("Make old recordings smaller?", isPresented: isAskingToShrink) {
            Button("Make Smaller") { storage.makeSmaller(askingToShrink.map(\.id)) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Each sound is stored again the way new recordings are, and compared with the old file. Then the old file is deleted. Texts, notes and labels stay as they are.")
        }
        .alert("Some audio was kept", isPresented: Binding(get: { storage.leftOut > 0 }, set: { if !$0 { storage.leftOut = 0 } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("A recording in use keeps its audio. Try again when Parola is done with it.")
        }
    }

    // MARK: Totals

    private var totals: some View {
        Section {
            amount("Recordings", storage.totals?.recordings)
            if let deleted = storage.totals?.recentlyDeleted, deleted > 0 { amount("Recently Deleted", deleted) }
            if storage.totals?.models != 0 { amount("Models", storage.totals?.models) }
            amount("Free", storage.totals?.free)
        }
    }

    private func amount(_ title: LocalizedStringKey, _ bytes: Int64?) -> some View {
        LabeledContent(title) { Text(verbatim: bytes.map { AppFormat.byteSize($0) } ?? " ").monospacedDigit() }
    }

    // MARK: Old recordings

    @ViewBuilder
    private var oldRecordings: some View {
        let large = storage.large
        let coming = storage.beingMadeSmaller
        if !large.isEmpty {
            Section {
                Button { askingToShrink = large } label: {
                    LabeledContent {
                        Text(verbatim: "−" + AppFormat.byteSize(large.reduce(0) { $0 + $1.bytes } / 10 * 9))
                    } label: {
                        Text("Make Old Recordings Smaller").foregroundStyle(DS.Color.accentInk)
                    }
                }
            } footer: {
                Text("Earlier versions of Parola stored recordings at about ten times the size.")
            }
        } else if coming > 0 {
            Section {
                LabeledContent {
                    if !storage.lacksRoom { ProgressView() }
                } label: {
                    Text("Making recordings smaller")
                }
            } footer: {
                if storage.lacksRoom {
                    Text("There is no room for the smaller copies. Free up some space and this goes on.")
                } else {
                    Text("This goes on while Parola is open. The old files are deleted some minutes after.")
                }
            }
        }
    }

    // MARK: Recordings

    @ViewBuilder
    private var recordings: some View {
        if !storage.items.isEmpty {
            Section {
                ForEach(storage.items) { row($0) }
            } header: {
                Text("Delete Audio, Keep the Text")
            } footer: {
                Text("A recording without text keeps its audio: there is nothing else in it.")
            }
        }
    }

    private func row(_ item: RecordingStorage.Item) -> some View {
        let hold = storage.hold(item.entry)
        let isPicked = hold == nil && picked.contains(item.id)
        return Button { toggle(item.id) } label: {
            HStack(spacing: DS.Spacing.regular) {
                Image(systemName: isPicked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(isPicked ? DS.Color.onAccent : Color(.tertiaryLabel), DS.Color.accentFill)
                    .opacity(hold == nil ? 1 : 0)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                    Text(verbatim: name(of: item.entry))
                        .font(.body)
                        .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                        .foregroundStyle(Color.primary)
                    Text(verbatim: facts(item, hold))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(Color.secondary)
                    if typeSize.isAccessibilitySize { size(of: item) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize { size(of: item) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(hold != nil || storage.isDeleting)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private func size(of item: RecordingStorage.Item) -> some View {
        Text(verbatim: AppFormat.byteSize(item.bytes))
            .font(.body.monospacedDigit())
            .foregroundStyle(Color.secondary)
    }

    private func name(of entry: LibraryEntry) -> String {
        model.openings.name(of: entry)
    }

    private func facts(_ item: RecordingStorage.Item, _ hold: RecordingStorage.Hold?) -> String {
        let state: String? = switch hold {
        case .noWords: String(localized: "Not transcribed")
        case .waitsForText: String(localized: "Waiting for its text")
        case .inUse: String(localized: "In use")
        case nil: nil
        }
        return [AppFormat.dayAndMonth(item.entry.createdAt), LibraryRowFormat.duration(item.entry.durationSeconds), state]
            .compactMap { $0 }.joined(separator: typeSize.isAccessibilitySize ? "\n" : " · ")
    }

    private func toggle(_ id: LibraryEntry.ID) {
        if picked.remove(id) == nil { picked.insert(id) }
    }

    // MARK: Deleting

    /// What is ticked and may still go: a recording that has come into use since falls out.
    private var chosen: [RecordingStorage.Item] {
        storage.items.filter { picked.contains($0.id) && storage.hold($0.entry) == nil }
    }

    private var foot: some View {
        Button { asking = chosen } label: {
            Text("Delete Audio · \(AppFormat.byteSize(freed(chosen)))")
                .font(.headline)
                .monospacedDigit()
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        .tint(.red)
        .disabled(storage.isDeleting)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.regular)
        .barBackdrop(.systemGroupedBackground)
    }

    private func freed(_ items: [RecordingStorage.Item]) -> Int64 { items.reduce(0) { $0 + $1.bytes } }

    private var title: String {
        guard let first = asking.first else { return "" }
        return asking.count > 1 ? String(localized: "Delete the audio of \(asking.count) recordings?")
            : String(localized: "Delete the audio of “\(name(of: first.entry))”?")
    }

    private func message(for items: [RecordingStorage.Item]) -> String {
        [
            String(localized: "This frees \(AppFormat.byteSize(freed(items))) and can't be undone."),
            items.contains(where: \.hasOriginal) ? String(localized: "Versions kept from a trim, in Recently Deleted, lose their audio too.") : nil,
            String(localized: "Texts, notes and labels stay, but nothing can be played or transcribed again."),
        ].compactMap { $0 }.joined(separator: " ")
    }

    private func delete(_ items: [RecordingStorage.Item]) {
        picked = []
        storage.deleteAudio(of: Set(items.map(\.id)))
    }

    private var isAsking: Binding<Bool> { Binding(get: { !asking.isEmpty }, set: { if !$0 { asking = [] } }) }
    private var isAskingToShrink: Binding<Bool> { Binding(get: { !askingToShrink.isEmpty }, set: { if !$0 { askingToShrink = [] } }) }
}
