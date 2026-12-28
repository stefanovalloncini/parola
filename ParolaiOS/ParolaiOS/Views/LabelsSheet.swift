import SwiftUI
import ParolaCore

/// The library's labels with a tick by the ones these transcripts have, a colour for each, and a field for a new one.
struct LabelsSheet: View {
    let entries: [LibraryEntry]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Only grows while the sheet is open: a label taken off its last transcript stays in reach.
    @State private var names: [String] = []
    @State private var carried: [LibraryEntry.ID: [String]] = [:]
    @State private var newName = ""

    init(entries: [LibraryEntry]) { self.entries = entries }

    init(entry: LibraryEntry) { self.init(entries: [entry]) }

    private var labels: LibraryLabels { model.labels }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
                    layout {
                        Label {
                            TextField("New Label", text: $newName)
                                .submitLabel(.done)
                                .onSubmit(add)
                        } icon: {
                            Image(systemName: "tag").foregroundStyle(DS.Color.accentInk)
                        }
                        if !cleanedName.isEmpty { Button("Add", action: add) }
                    }
                } footer: {
                    if names.isEmpty { Text("A label groups recordings that belong together. The library’s menu can then show only those.") }
                }
                if !names.isEmpty {
                    Section {
                        ForEach(names, id: \.self) { row($0) }
                    }
                }
            }
            .buttonStyle(.borderless)
            .tint(DS.Color.accentInk)
            .navigationTitle("Labels")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done", role: .confirm) {
                        add()
                        dismiss()
                    }
                }
            }
        }
        .onAppear {
            let listed = Dictionary(model.libraryEntries.map { ($0.id, $0.labels) }) { first, _ in first }
            for entry in entries { carried[entry.id] = listed[entry.id] ?? entry.labels }
            names = LibraryLabel.known(in: [labels.known] + carried.values)
        }
    }

    private func row(_ name: String) -> some View {
        let share = share(of: name)
        return HStack(spacing: DS.Spacing.regular) {
            colorMenu(name)
            Button { toggle(name) } label: {
                HStack {
                    Text(verbatim: name)
                        .foregroundStyle(Color.primary)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: DS.Spacing.small)
                    if share != .none {
                        Image(systemName: share == .all ? "checkmark" : "minus").fontWeight(.semibold)
                    }
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(Text(verbatim: name))
            .accessibilityAddTraits(share == .all ? .isSelected : [])
            .accessibilityValue(share == .some ? Text("On some of the recordings") : Text(verbatim: ""))
        }
    }

    private func colorMenu(_ name: String) -> some View {
        let tint = labels.tint(of: name)
        return Menu {
            Picker("Color", selection: Binding(get: { tint }, set: { labels.setTint($0, of: name) })) {
                ForEach(LibraryTint.allCases) { choice in
                    TintMenuLabel(title: Text(choice.name), tint: choice).tag(LibraryTint?.some(choice))
                }
                TintMenuLabel(title: Text("No Color"), tint: nil).tag(LibraryTint?.none)
            }
            .pickerStyle(.inline)
        } label: {
            LabelDot(tint: tint, scale: 1.6)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Color of \(name)"))
        .accessibilityValue(Text(tint?.name ?? "No Color"))
    }

    private var cleanedName: String {
        newName.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A name the list has already, in any spelling, is ticked rather than added.
    private func add() {
        let name = cleanedName
        guard !name.isEmpty else { return }
        newName = ""
        guard let listed = names.first(where: { LibraryLabel.contains($0, in: [name]) }) else {
            names.insert(name, at: 0)
            toggle(name)
            return
        }
        if share(of: listed) != .all { toggle(listed) }
    }

    private enum Share { case none, some, all }

    private func share(of name: String) -> Share {
        let count = carried.values.count { LibraryLabel.contains(name, in: $0) }
        return count == 0 ? .none : count == carried.count ? .all : .some
    }

    /// A label only some of them have goes to the others too; one they all have comes off them all.
    private func toggle(_ name: String) {
        labels.colorIfNew(name)
        let removes = share(of: name) == .all
        let changed = carried.filter { removes || !LibraryLabel.contains(name, in: $0.value) }.mapValues { LibraryLabel.toggling(name, in: $0) }
        carried.merge(changed) { _, new in new }
        labels.setLabels(changed)
    }
}
