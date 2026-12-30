import SwiftUI
import ParolaCore

struct RecentlyDeletedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The entries the question on screen counts, and the only ones its answer deletes.
    @State private var confirming: [LibraryEntry.ID] = []
    /// The one that was tapped, which can come back or go for good.
    @State private var asking: LibraryEntry.ID?
    @State private var searchText = ""
    @State private var sortOrder: SortOrder = .recentlyDeleted
    @State private var picking = LibrarySelection()
    @Environment(\.dynamicTypeSize) private var typeSize

    enum SortOrder: String, CaseIterable, Identifiable {
        case recentlyDeleted
        case deletedEarliest
        case titleAscending
        case titleDescending

        var id: String { rawValue }

        var label: LocalizedStringResource {
            switch self {
            case .recentlyDeleted: "Recently deleted"
            case .deletedEarliest: "Deleted earliest"
            case .titleAscending: "Title A→Z"
            case .titleDescending: "Title Z→A"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.deletedEntries.isEmpty {
                    empty
                } else if visibleEntries.isEmpty {
                    ContentUnavailableView.search(text: searchText)
                } else {
                    list
                }
            }
            .navigationTitle(picking.isOn ? picking.title : Text("Recently Deleted"))
            .navigationBarTitleDisplayMode(.inline)
            // While recordings are picked, the foot belongs to them, as in the library.
            .searchable(
                when: !model.deletedEntries.isEmpty, text: $searchText,
                placement: isPhone && picking.isOn ? .navigationBarDrawer(displayMode: .automatic) : .automatic, prompt: "Search"
            )
            .toolbar { toolbarContent }
            .safeAreaBar(edge: .bottom) {
                if picking.isOn { foot.transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
            .onChange(of: visibleEntries.map(\.id), initial: true) { _, ids in
                picking.list(ids, except: nil)
                if ids.isEmpty, model.deletedEntries.isEmpty { picking.mode = .inactive }
            }
            .alert(
                confirmationTitle,
                isPresented: Binding(get: { !confirming.isEmpty }, set: { if !$0 { confirming = [] } })
            ) {
                Button("Delete permanently", role: .destructive) { purgeConfirmed() }
                Button("Cancel", role: .cancel) { confirming = [] }
            } message: {
                Text("This can’t be undone.")
            }
        }
    }

    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    private var list: some View {
        let entries = visibleEntries
        return List(selection: chosen) {
            Section {
                ForEach(entries) { entry in
                    row(entry)
                        .listRowSeparator(entry.id == entries.last?.id ? .hidden : .automatic, edges: .bottom)
                }
            } header: {
                Text("Transcripts are removed for good \(AppModel.trashRetentionDays) days after you delete them.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .textCase(nil)
            }
            .listSectionSeparator(.hidden, edges: .bottom)
        }
        .listStyle(.plain)
        .environment(\.editMode, Bindable(picking).mode)
    }

    /// The rows picked for an action. Outside of picking a tap asks what to do with the one tapped.
    private var chosen: Binding<Set<LibraryEntry.ID>> {
        Binding(
            get: { picking.chosen },
            set: { ids in
                if ids.count > 1, !picking.isOn { picking.mode = .active }
                if picking.isOn { picking.chosen = ids } else { asking = ids.first }
            }
        )
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if picking.isOn {
            ToolbarItem(placement: .topBarLeading) {
                Button(picking.hasAll ? "Deselect All" : "Select All") { picking.chooseAll(!picking.hasAll) }
                    .disabled(picking.choosable.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                ConfirmButton("Done") { stopPicking() }
            }
        } else {
            if !model.deletedEntries.isEmpty {
                if isPhone { DefaultToolbarItem(kind: .search, placement: .bottomBar) }
                ToolbarItem(placement: .topBarTrailing) { moreMenu }
                ToolbarSpacer(.fixed, placement: .topBarTrailing)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button(role: .close) { dismiss() }
            }
        }
    }

    private var moreMenu: some View {
        Menu {
            Button("Select", systemImage: "checkmark.circle") { withAnimation { picking.mode = .active } }
                .disabled(visibleEntries.isEmpty)
            Divider()
            Picker(selection: $sortOrder) {
                ForEach(SortOrder.allCases) { order in
                    Text(order.label).tag(order)
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            Divider()
            Button { model.restoreDeleted(visibleEntries.map(\.id)) } label: {
                Label("Recover All", systemImage: "arrow.uturn.backward")
            }
            .disabled(visibleEntries.isEmpty)
            Button(role: .destructive) { confirming = visibleEntries.map(\.id) } label: {
                Label("Delete All…", systemImage: "trash")
            }
            .disabled(visibleEntries.isEmpty)
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More"))
    }

    private var foot: some View {
        HStack(alignment: .top, spacing: 0) {
            FootAction(title: "Recover", symbol: "arrow.uturn.backward") {
                for id in picking.ids { model.restoreEntry(id) }
                stopPicking()
            }
            FootAction(title: "Delete", symbol: "trash", role: .destructive) { confirming = picking.ids }
        }
        .disabled(picking.ids.isEmpty)
        .padding(DS.Spacing.small)
        .barBackdrop()
    }

    private func stopPicking() { withAnimation { picking.mode = .inactive } }

    private var confirmationTitle: LocalizedStringKey {
        confirming.count > 1 ? "Delete \(confirming.count) items permanently?" : "Delete permanently?"
    }

    private func purgeConfirmed() {
        model.purgeDeleted(confirming)
        confirming = []
        stopPicking()
    }

    private var visibleEntries: [LibraryEntry] {
        let filtered: [LibraryEntry]
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            filtered = model.deletedEntries
        } else {
            let needle = trimmed.lowercased()
            filtered = model.deletedEntries.filter {
                model.openings.name(of: $0).lowercased().contains(needle)
            }
        }
        switch sortOrder {
        case .recentlyDeleted:
            return filtered.sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        case .deletedEarliest:
            return filtered.sorted { ($0.deletedAt ?? .distantFuture) < ($1.deletedAt ?? .distantFuture) }
        case .titleAscending:
            return LibrarySort.byName(filtered, .orderedAscending, name: model.openings.name)
        case .titleDescending:
            return LibrarySort.byName(filtered, .orderedDescending, name: model.openings.name)
        }
    }

    static func daysLeft(deletedAt: Date?, now: Date = Date()) -> Int? {
        guard let deletedAt else { return nil }
        let calendar = Calendar.current
        let elapsed = calendar.dateComponents([.day], from: calendar.startOfDay(for: deletedAt), to: calendar.startOfDay(for: now)).day ?? 0
        return max(AppModel.trashRetentionDays - elapsed, 0)
    }

    private func row(_ entry: LibraryEntry) -> some View {
        let left = Self.daysLeft(deletedAt: entry.deletedAt)
        let urgent = left.map { $0 <= 3 } ?? false
        return EntryRow(kind: EntrySourceKind(entry: entry)) {
            Text(model.openings.name(of: entry))
                .font(.body.weight(.semibold))
                .lineLimit(2)
            facts(of: entry, left: left, urgent: urgent)
                .font(.subheadline.monospacedDigit())
            if let kind = entry.replacedBy?.kind {
                HStack(spacing: DS.Spacing.snug) {
                    Image(systemName: "scissors").font(.caption2)
                    kind == .beforeTrim ? Text("Before trimming") : Text("Trimmed version")
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
        }
        // Beside a keyboard an iPad fills a selected row with the accent, and the days on it can't be read.
        .foregroundStyle(Color.primary, Color.secondary)
        .listRowBackground(picking.chosen.contains(entry.id) ? DS.Color.selectionWash : Color.clear)
        .padding(.vertical, DS.Spacing.tight)
        .listRowInsets(EdgeInsets(top: 6, leading: DS.Layout.screenMargin, bottom: 6, trailing: DS.Layout.screenMargin))
        .alignmentGuide(.listRowSeparatorLeading) { _ in EntryTile.indent }
        .accessibilityElement(children: .combine)
        .confirmationDialog(
            Text(verbatim: model.openings.name(of: entry)),
            isPresented: Binding(get: { asking == entry.id }, set: { if !$0, asking == entry.id { asking = nil } }), titleVisibility: .visible
        ) {
            Button("Recover") { model.restoreEntry(entry.id) }
            Button("Delete", role: .destructive) { confirming = [entry.id] }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { model.restoreEntry(entry.id) } label: {
                Label("Recover", systemImage: "arrow.uturn.backward")
            }
            .tint(DS.Color.accentFill)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) { confirming = [entry.id] } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .tag(entry.id)
    }

    /// As in the library, the sound stands at the end of the line where the facts leave it the room.
    @ViewBuilder
    private func facts(of entry: LibraryEntry, left: Int?, urgent: Bool) -> some View {
        let kind = EntrySourceKind(entry: entry)
        let duration = LibraryRowFormat.duration(entry.durationSeconds)
        let days = left.map { Text("\($0) days left").foregroundStyle(urgent ? Color.red : Color.secondary) }
        if typeSize.isAccessibilitySize {
            days
            FactsWithSound(entry: entry, kind: kind) {
                if let duration { Text(verbatim: duration).foregroundStyle(Color.secondary) }
            }
        } else {
            FactsWithSound(entry: entry, kind: kind) {
                HStack(spacing: DS.Spacing.tight) {
                    days
                    if let duration { Text(verbatim: left == nil ? duration : "· " + duration).foregroundStyle(Color.secondary) }
                }
                .lineLimit(1)
            }
        }
    }

    private var empty: some View {
        ContentUnavailableView(
            "No Deleted Transcripts",
            systemImage: "trash",
            description: Text("Transcripts you delete stay here for \(AppModel.trashRetentionDays) days.")
        )
    }
}
