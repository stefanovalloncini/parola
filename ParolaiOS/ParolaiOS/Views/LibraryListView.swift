import SwiftUI
import ParolaCore

enum LibrarySort: String, CaseIterable, Identifiable {
    case newestFirst
    case oldestFirst
    case titleAscending
    case titleDescending
    case longestFirst
    case shortestFirst
    case lastOpened
    case lastEdited

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .newestFirst: "Newest first"
        case .oldestFirst: "Oldest first"
        case .titleAscending: "Title A→Z"
        case .titleDescending: "Title Z→A"
        case .longestFirst: "Longest first"
        case .shortestFirst: "Shortest first"
        case .lastOpened: "Last opened"
        case .lastEdited: "Last edited"
        }
    }

    var shared: LibrarySortOrder {
        switch self {
        case .newestFirst: .newest
        case .oldestFirst: .oldest
        case .titleAscending: .titleAZ
        case .titleDescending: .titleZA
        case .longestFirst: .longest
        case .shortestFirst: .shortest
        case .lastOpened: .lastOpened
        case .lastEdited: .lastEdited
        }
    }

    /// An entry never opened goes after every opened one; edited is the later of the last save and the creation.
    func sorted(_ entries: [LibraryEntry]) -> [LibraryEntry] {
        switch self {
        case .newestFirst: entries.sorted { $0.createdAt > $1.createdAt }
        case .oldestFirst: entries.sorted { $0.createdAt < $1.createdAt }
        case .titleAscending: Self.byTitle(entries, .orderedAscending)
        case .titleDescending: Self.byTitle(entries, .orderedDescending)
        case .longestFirst: entries.sorted { ($0.durationSeconds ?? 0) > ($1.durationSeconds ?? 0) }
        case .shortestFirst: entries.sorted { ($0.durationSeconds ?? 0) < ($1.durationSeconds ?? 0) }
        case .lastOpened:
            entries.sorted { lhs, rhs in
                switch (lhs.lastOpenedAt, rhs.lastOpenedAt) {
                case let (l?, r?): l > r
                case (_?, nil): true
                case (nil, _?): false
                case (nil, nil): lhs.createdAt > rhs.createdAt
                }
            }
        case .lastEdited:
            entries.sorted { Self.edited($0) > Self.edited($1) }
        }
    }

    /// By the title the rows show, worked out once for each entry.
    static func byTitle(_ entries: [LibraryEntry], _ order: ComparisonResult) -> [LibraryEntry] {
        entries
            .map { (entry: $0, title: LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed)) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == order }
            .map { $0.entry }
    }

    private static func edited(_ entry: LibraryEntry) -> Date {
        max(entry.updatedAt ?? entry.createdAt, entry.createdAt)
    }
}

struct LibraryListView: View {
    struct Actions {
        let record: () -> Void
        let importFile: () -> Void
        let openSettings: () -> Void
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @Binding var selection: LibraryEntry.ID?
    @Binding var category: EntryCategory?
    @Binding var span: LibrarySpan?
    let sort: LibrarySort
    let picking: LibrarySelection
    /// Beside an open transcript, whose row then stays marked.
    var isSidebar = false
    let zoomNamespace: Namespace.ID
    let actions: Actions

    @State private var groups: [LibraryDateGroups.Group] = []
    @State private var resultCount = 0
    @State private var cache = LibraryRowDisplayCache()
    @State private var renaming: LibraryEntry?
    @State private var renameText = ""
    @State private var sharing: SharePayload?
    @State private var deletingAudio: LibraryEntry?
    @State private var labeling: LibraryEntry?

    private var isSearching: Bool { model.searchScores != nil }

    var body: some View {
        VStack(spacing: 0) {
            if !model.libraryEntries.isEmpty {
                filterChips
                if isNarrowed { filterTags }
            }
            content
        }
        .onAppear { recompute() }
        .onChange(of: model.libraryRevision) { _, _ in recompute() }
        .onChange(of: model.searchResults) { _, _ in recompute() }
        .onChange(of: model.searchSnippets) { _, _ in recompute() }
        .onChange(of: category) { _, _ in recompute() }
        .onChange(of: model.labels.filter) { _, _ in recompute() }
        .onChange(of: model.people.filter) { _, _ in recompute() }
        .onChange(of: model.people.revision) { _, _ in if model.people.filter != nil { recompute() } }
        .onChange(of: span) { _, _ in recompute() }
        .onChange(of: model.coordinator.transcribingEntryID) { _, _ in listForPicking() }
        .onChange(of: sort) { _, _ in recompute() }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $renameText)
            Button("Rename") {
                if let renaming {
                    let name = renameText
                    Task { await model.renameEntry(renaming.id, to: name) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
        .alert(
            AudioDeletionCopy.title(for: deletingAudio),
            isPresented: Binding(get: { deletingAudio != nil }, set: { if !$0 { deletingAudio = nil } }),
            presenting: deletingAudio
        ) { entry in
            Button("Delete Audio", role: .destructive) { deleteAudio(of: entry) }
            Button("Cancel", role: .cancel) { deletingAudio = nil }
        } message: { _ in
            Text(AudioDeletionCopy.message)
        }
        .sheet(item: $labeling) { entry in
            LabelsSheet(entry: entry)
                .halfHeightForm()
                .pageMessages()
        }
        .sheet(item: $sharing) { payload in
            ActivityView(items: [payload.activityItem])
                .presentationDetents([.medium, .large])
        }
    }

    private func recompute() {
        let searching = model.searchResults != nil
        let earliest = span?.start()
        let filtered = (model.searchResults ?? model.libraryEntries).filter { entry in
            (category.map { entry.category == $0 } ?? true)
                && (earliest.map { entry.createdAt >= $0 } ?? true)
                && (model.labels.filter.map { LibraryLabel.contains($0, in: entry.labels) } ?? true)
                && (model.people.filter.map { model.people.isHeard($0, in: entry.id) } ?? true)
        }
        let ordered = searching ? filtered : sort.sorted(filtered)
        cache.prune(keeping: ordered.map(\.id))
        let headers = LibraryDateGroups.Headers(sortOrder: sort.shared, groupsByDate: !searching)
        let rows = ordered.map { entry in
            cache.display(
                for: entry,
                excerpt: model.searchSnippets[entry.id],
                when: searching ? nil : headers.when(for: entry),
                showsAITitle: .unlessNamed
            )
        }
        resultCount = rows.count
        groups = searching ? LibraryDateGroups.ungrouped(rows) : headers.groups(for: rows)
        listForPicking()
    }

    private func listForPicking() {
        picking.list(groups.flatMap { $0.rows.map(\.id) }, except: model.coordinator.transcribingEntryID)
    }

    /// The recording being written stays as it is while others are picked.
    private func isLeftOut(_ id: LibraryEntry.ID) -> Bool { picking.isOn && model.coordinator.transcribingEntryID == id }

    private var isNarrowed: Bool { model.labels.filter != nil || model.people.filter != nil || span != nil }

    private func showAll() {
        model.labels.filter = nil
        model.people.filter = nil
        span = nil
        category = nil
    }

    @ViewBuilder
    private var content: some View {
        if groups.isEmpty {
            if isNarrowed {
                ContentUnavailableView {
                    Label("Nothing Found", systemImage: isSearching ? "magnifyingglass" : "line.3.horizontal.decrease")
                } description: {
                    Text("No recording matches everything chosen here.")
                } actions: {
                    Button("Show All", action: showAll)
                }
            } else if isSearching {
                ContentUnavailableView.search
            } else if let category {
                ContentUnavailableView(
                    Self.emptyTitle(for: category),
                    systemImage: Self.emptySymbol(for: category),
                    description: Text(Self.emptyMessage(for: category))
                )
            } else {
                EmptyLibraryView(actions: actions)
            }
        } else {
            list
        }
    }

    private var list: some View {
        List(selection: chosen) {
            ForEach(groups) { group in
                Section {
                    ForEach(group.rows) { display in
                        row(display)
                            .tag(display.id)
                            .selectionDisabled(isLeftOut(display.id))
                    }
                } header: {
                    groupHeader(group)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        // A pinned heading has no ground of its own on iOS 26, and the rows run through it.
                        .background {
                            if !isSidebar {
                                Color(.systemBackground)
                                    .padding(.horizontal, -DS.Layout.screenMargin)
                                    .padding(.vertical, -DS.Spacing.small)
                            }
                        }
                }
            }
        }
        .listStyle(.plain)
        .environment(\.editMode, Bindable(picking).mode)
        .animation(DS.Motion.listRows, value: groups.map(\.id))
    }

    /// One set for both: the open recording's row, and the rows picked for an action. Two at once, as with a keyboard's Shift key, are picked.
    private var chosen: Binding<Set<LibraryEntry.ID>> {
        Binding(
            get: { picking.isOn ? picking.chosen : Set(selection.map { [$0] } ?? []) },
            set: { ids in
                if ids.count > 1, !picking.isOn { picking.mode = .active }
                if picking.isOn { picking.chosen = ids } else if let id = ids.first { selection = id }
            }
        )
    }

    @ViewBuilder
    private func groupHeader(_ group: LibraryDateGroups.Group) -> some View {
        if let title = group.title {
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .textCase(nil)
        } else if isSearching {
            Text("\(resultCount) results")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
                .textCase(nil)
        }
    }

    private var filterChips: some View {
        FilterChipRow(
            items: Self.categories.map { .init(value: $0, title: String(localized: Self.label(for: $0))) },
            allTitle: nil,
            menuTitle: "Show",
            clearHint: "Shows all transcripts",
            selection: $category
        )
        .padding(.top, DS.Spacing.snug)
        // A plain list brings a gap of its own above its first heading; a sidebar's doesn't.
        .padding(.bottom, isSidebar ? DS.Spacing.snug : 0)
    }

    private var filterTags: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: DS.Spacing.small) { tags }
        }
        .contentMargins(.horizontal, DS.Layout.screenMargin, for: .scrollContent)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    @ViewBuilder
    private var tags: some View {
        if let label = model.labels.filter {
            FilterTag(title: Text(verbatim: label)) { model.labels.filter = nil } icon: { LabelDot(tint: model.labels.tint(of: label)) }
                .accessibilityLabel(Text("Labels: \(label)"))
        }
        if let person = model.people.filter {
            FilterTag(title: Text(verbatim: person)) { model.people.filter = nil } icon: { Image(systemName: "person") }
                .accessibilityLabel(Text("People: \(person)"))
        }
        if let span {
            FilterTag(title: Text(span.label)) { self.span = nil } icon: { Image(systemName: "calendar") }
        }
    }

    /// Without the keyboard no dictation can be made; one from before is in the whole list.
    private static var categories: [EntryCategory] {
        EntryCategory.allCases.filter { KeyboardSupport.isIncluded || $0 != .dictation }
    }

    private static func label(for category: EntryCategory) -> LocalizedStringResource {
        switch category {
        case .transcription: "Transcriptions"
        case .meeting: "Meetings"
        case .dictation: "Dictations"
        }
    }

    static func emptyTitle(for category: EntryCategory) -> LocalizedStringResource {
        switch category {
        case .transcription: "No Transcriptions Yet"
        case .meeting: "No Meetings Yet"
        case .dictation: "No Dictations Yet"
        }
    }

    static func emptySymbol(for category: EntryCategory) -> String {
        switch category {
        case .transcription: "waveform"
        case .meeting: "person.2"
        case .dictation: "keyboard"
        }
    }

    static func emptyMessage(for category: EntryCategory) -> LocalizedStringResource {
        switch category {
        case .transcription: "Files you transcribe and takes you record land here."
        case .meeting: "Meetings you record land here."
        case .dictation: "Dictations you make with the Parola keyboard land here."
        }
    }

    private func row(_ display: LibraryRowDisplay) -> some View {
        let entry = display.entry
        return HStack(spacing: DS.Spacing.regular) {
            EntryTile(kind: display.sourceKind)
                .matchedTransitionSource(id: entry.id, in: zoomNamespace)
            VStack(alignment: .leading, spacing: 3) {
                titleLine(display)
                if let meta = Self.meta(for: display, isRunning: model.coordinator.transcribingEntryID == entry.id, isWaiting: model.settings.takesWaitingForText[entry.id] != nil) {
                    metaLine(meta, of: display)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if !display.labels.isEmpty { LabelNames(names: display.labels) }
                if isSearching, let snippet = display.excerpt {
                    Text(FindHighlight.attributed(snippet, query: model.currentQuery, current: true))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // A selected row turns its text white, for a fill this list doesn't draw.
        .foregroundStyle(Color.primary, Color.secondary)
        .padding(.vertical, DS.Spacing.tight)
        .contentShape(Rectangle())
        .opacity(isLeftOut(entry.id) ? DS.Opacity.disabled : 1)
        // Without a circle of its own the row would stand out to the left of the others.
        .listRowInsets(EdgeInsets(top: 6, leading: DS.Layout.screenMargin + (isLeftOut(entry.id) ? 40 : 0), bottom: 6, trailing: DS.Layout.screenMargin))
        .alignmentGuide(.listRowSeparatorLeading) { _ in 36 + DS.Spacing.regular }
        .listRowSeparator(isSidebar && !picking.isOn && selection == entry.id ? .hidden : .automatic)
        .listRowBackground(rowBackground(for: entry.id))
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { model.deleteEntry(entry.id) } label: {
                Label("Delete", systemImage: "trash")
            }
            Button { labeling = entry } label: { Label("Labels", systemImage: "tag") }
            if AppModel.offersShare(entry) {
                Button { share(entry) } label: { Label("Share", systemImage: "square.and.arrow.up") }
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { model.setPinned(!entry.pinned, for: entry.id) } label: {
                entry.pinned
                    ? Label("Unpin", systemImage: "pin.slash")
                    : Label("Pin", systemImage: "pin")
            }
            .tint(DS.Color.accentFill)
        }
        .contextMenu {
            if !picking.isOn { contextActions(for: entry) }
        } preview: {
            preview(for: display)
        }
    }

    /// The sound stands at the end of the line where the facts leave it the room.
    @ViewBuilder
    private func metaLine(_ meta: String, of display: LibraryRowDisplay) -> some View {
        if let sound = SoundPictures.Key(display.entry), !typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    Text(meta).lineLimit(1)
                    Spacer(minLength: DS.Spacing.regular)
                    RowSound(entry: display.entry, key: sound, kind: display.sourceKind)
                        .frame(width: 72, height: 16)
                }
                Text(meta).lineLimit(1)
            }
        } else {
            Text(meta).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
        }
    }

    private func titleLine(_ display: LibraryRowDisplay) -> some View {
        let opening = model.openings.title(for: display.entry)
        return HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.snug) {
            Text(opening ?? display.displayTitle)
                .font(.body.weight(.semibold))
                .lineLimit(typeSize.isAccessibilitySize ? 4 : opening == nil ? 2 : 1)
            if display.pinned {
                Image(systemName: "pin.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(DS.Color.accentInk)
                    .accessibilityLabel(Text("Pinned"))
            }
        }
    }

    @ViewBuilder
    private func rowBackground(for id: LibraryEntry.ID) -> some View {
        if picking.isOn {
            picking.chosen.contains(id) ? DS.Color.selectionWash : Color.clear
        } else if isSidebar, selection == id {
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(DS.Color.selectionWash)
                .padding(.horizontal, DS.Spacing.small)
        } else {
            Color.clear
        }
    }

    /// Without its words a recording says so: its row is otherwise like any that has been transcribed.
    static func meta(for display: LibraryRowDisplay, isRunning: Bool = false, isWaiting: Bool = false) -> String? {
        let manifest = display.entry.manifest
        let waitsForWords = manifest.modelName.isEmpty && !manifest.originalAudioName.isEmpty
            && manifest.audioDeletedAt == nil && (manifest.wordCount ?? 0) == 0
        let text = isRunning ? String(localized: "Transcribing…")
            : !waitsForWords ? nil : isWaiting ? String(localized: "Waiting for its text") : String(localized: "Not transcribed")
        let parts = [display.when, display.duration, text].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func contextActions(for entry: LibraryEntry) -> some View {
        Button { selection = entry.id } label: { Label("Open", systemImage: "arrow.up.forward.app") }
        if AppModel.offersShare(entry) {
            Button { share(entry) } label: { Label("Share", systemImage: "square.and.arrow.up") }
        }
        Button { labeling = entry } label: { Label("Labels…", systemImage: "tag") }
        Button { model.setPinned(!entry.pinned, for: entry.id) } label: {
            entry.pinned ? Label("Unpin", systemImage: "pin.slash") : Label("Pin", systemImage: "pin")
        }
        Divider()
        Button {
            renameText = LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed)
            renaming = entry
        } label: { Label("Rename…", systemImage: "pencil") }
        ForEach(Self.categories.filter { $0 != entry.category }, id: \.self) { target in
            Button { model.setCategory(target, for: entry.id) } label: {
                Label("Move to \(String(localized: Self.label(for: target)))", systemImage: "folder")
            }
        }
        Divider()
        if model.canDeleteAudio(of: entry) {
            Button(role: .destructive) { deletingAudio = entry } label: {
                Label("Delete Audio…", systemImage: "speaker.slash")
            }
        }
        Button(role: .destructive) { model.deleteEntry(entry.id) } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    private func deleteAudio(of entry: LibraryEntry) {
        deletingAudio = nil
        if selection == entry.id { model.playback.pause() }
        Task { await model.deleteAudio(of: entry.id) }
    }

    private func preview(for display: LibraryRowDisplay) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            Text(model.openings.title(for: display.entry) ?? display.displayTitle).font(.headline).lineLimit(4)
            if let meta = Self.meta(for: display, isWaiting: model.settings.takesWaitingForText[display.entry.id] != nil) {
                Text(meta).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let summary = display.entry.shortSummary ?? display.excerpt {
                Text(summary).font(.body).lineLimit(6)
            }
        }
        .padding(DS.Spacing.medium)
        .frame(width: 320, alignment: .leading)
    }

    private func share(_ entry: LibraryEntry) {
        Task {
            guard let item = await model.shareItem(for: entry.id) else { return }
            sharing = SharePayload(item: item)
        }
    }
}

struct SharePayload: Identifiable {
    let id = UUID()
    let item: AppModel.ShareItem

    var activityItem: Any {
        switch item {
        case .text(let text): text
        case .audio(let url): url
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct EmptyLibraryView: View {
    let actions: LibraryListView.Actions
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathing = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 0) {
                Button(action: actions.record) {
                    Circle()
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 96, height: 96)
                        .overlay {
                            Circle()
                                .fill(DS.Color.recordingFill)
                                .frame(width: 32, height: 32)
                                .scaleEffect(breathing ? 1.06 : 1)
                        }
                }
                .buttonStyle(RecordHeroStyle())
                .sensoryFeedback(.impact(weight: .medium), trigger: false)
                .accessibilityLabel(Text("Record"))

                Text("Record")
                    .font(.headline)
                    .padding(.top, DS.Spacing.regular)

                Button(action: actions.openSettings) {
                    HStack(spacing: DS.Spacing.tight) {
                        Text(engineLine)
                        Image(systemName: "chevron.right").font(.system(size: 10))
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .padding(.top, DS.Spacing.tight)

                Button(action: actions.importFile) {
                    Text("Import a File…")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(DS.Color.accentInk)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .padding(.top, DS.Spacing.small)
            }
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.6).repeatForever(autoreverses: true)) { breathing = true }
        }
    }

    private var engineLine: String {
        let name = AppModel.modelLabel(model.settings.modelName)
        let option = LanguageCatalog.extended.first { $0.code == model.settings.runLanguage } ?? LanguageCatalog.auto
        return "\(name) · \(LanguageCatalog.displayName(for: option))"
    }
}

private struct RecordHeroStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}
