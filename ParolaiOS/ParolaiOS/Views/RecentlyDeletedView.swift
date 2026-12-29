import SwiftUI
import ParolaCore

struct RecentlyDeletedView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// The entries the question on screen counts, and the only ones its answer deletes.
    @ScaledMetric(relativeTo: .subheadline) private var gaugeSide: CGFloat = 12
    @State private var confirming: [LibraryEntry.ID] = []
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
        List(selection: Bindable(picking).chosen) {
            Section {
                ForEach(visibleEntries) { entry in
                    row(entry)
                }
            } header: {
                Text("Transcripts are removed for good \(AppModel.trashRetentionDays) days after you delete them.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .textCase(nil)
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, Bindable(picking).mode)
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        if picking.isOn {
            ToolbarItem(placement: .topBarLeading) {
                Button(picking.hasAll ? "Deselect All" : "Select All") { picking.chooseAll(!picking.hasAll) }
                    .disabled(picking.choosable.isEmpty)
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Done", role: .confirm) { stopPicking() }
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
            Button { model.restoreAllDeleted() } label: {
                Label("Recover All", systemImage: "arrow.uturn.backward")
            }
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
        return HStack(spacing: DS.Spacing.regular) {
            EntryTile(kind: EntrySourceKind(entry: entry))
            VStack(alignment: .leading, spacing: 3) {
                Text(model.openings.name(of: entry))
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                facts(of: entry, left: left, urgent: urgent)
                    .font(.subheadline.monospacedDigit())
                if let kind = entry.replacedBy?.kind {
                    HStack(spacing: DS.Spacing.small) {
                        Image(systemName: "scissors").font(.caption2).frame(width: gaugeSide)
                        kind == .beforeTrim ? Text("Before trimming") : Text("Trimmed version")
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // Beside a keyboard an iPad fills a selected row with the accent, and the days on it can't be read.
        .foregroundStyle(Color.primary, Color.secondary)
        .listRowBackground(picking.chosen.contains(entry.id) ? DS.Color.selectionWash : Color.clear)
        .padding(.vertical, DS.Spacing.tight)
        .listRowInsets(EdgeInsets(top: 6, leading: DS.Layout.screenMargin, bottom: 6, trailing: DS.Layout.screenMargin))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 36 + DS.Spacing.regular }
        .accessibilityElement(children: .combine)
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
        let duration = LibraryRowFormat.duration(entry.durationSeconds)
        let days = left.map { left in
            HStack(spacing: DS.Spacing.small) {
                daysGauge(left, urgent: urgent)
                Text("\(left) days left").foregroundStyle(urgent ? Color.red : Color.secondary)
            }
        }
        if typeSize.isAccessibilitySize {
            days
            if let duration { Text(verbatim: duration).foregroundStyle(Color.secondary) }
        } else {
            let line = HStack(spacing: DS.Spacing.tight) {
                days
                if let duration { Text(verbatim: left == nil ? duration : "· " + duration).foregroundStyle(Color.secondary) }
            }
            .lineLimit(1)
            if let sound = SoundPictures.Key(entry) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        line
                        Spacer(minLength: DS.Spacing.regular)
                        RowSound(entry: entry, key: sound, kind: EntrySourceKind(entry: entry))
                            .frame(width: 72, height: 20)
                    }
                    line
                }
            } else {
                line
            }
        }
    }

    /// A small ring that empties as the days run out.
    private func daysGauge(_ daysLeft: Int, urgent: Bool) -> some View {
        let share = min(max(Double(daysLeft) / Double(AppModel.trashRetentionDays), 0), 1)
        return Circle()
            .stroke(Color(.tertiarySystemFill), lineWidth: 2.5)
            .overlay {
                Circle()
                    .trim(from: 0, to: share)
                    .stroke(urgent ? Color.red : DS.Color.accentFill, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: gaugeSide, height: gaugeSide)
            .accessibilityHidden(true)
    }

    private var empty: some View {
        ContentUnavailableView(
            "No Deleted Transcripts",
            systemImage: "trash",
            description: Text("Transcripts you delete stay here for \(AppModel.trashRetentionDays) days.")
        )
    }
}
