import ParolaCore
import SwiftUI

/// Beside the list while recordings are picked in it and none is open: how many, how long and how large they are together.
struct PickedPage: View {
    let selection: LibrarySelection
    @Environment(AppModel.self) private var model
    @State private var bytes: Int64?

    var body: some View {
        let ids = Set(selection.ids)
        let picked = model.libraryEntries.filter { ids.contains($0.id) }
        VStack(spacing: DS.Spacing.small) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            selection.title.font(.title2.weight(.semibold)).monospacedDigit().contentTransition(.numericText())
            Text(verbatim: facts(of: picked))
                .font(.subheadline)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .animation(DS.Motion.crossfade, value: ids)
        .task(id: ids) {
            let folders = picked.map(\.bundleURL)
            bytes = await Task.detached(priority: .userInitiated) { folders.reduce(0) { $0 + LibraryStore.mediaBytes(in: $1) } }.value
        }
    }

    private func facts(of picked: [LibraryEntry]) -> String {
        let length = LibraryRowFormat.duration(picked.reduce(0) { $0 + ($1.durationSeconds ?? 0) })
        let size = bytes.flatMap { $0 > 0 && !picked.isEmpty ? $0.formatted(.byteCount(style: .file)) : nil }
        return [length, size].compactMap(\.self).joined(separator: " · ")
    }
}
