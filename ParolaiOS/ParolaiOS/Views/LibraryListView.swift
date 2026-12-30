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
    @MainActor
    func sorted(_ entries: [LibraryEntry], name: (LibraryEntry) -> String) -> [LibraryEntry] {
        switch self {
        case .newestFirst: entries.sorted { $0.createdAt > $1.createdAt }
        case .oldestFirst: entries.sorted { $0.createdAt < $1.createdAt }
        case .titleAscending: Self.byName(entries, .orderedAscending, name: name)
        case .titleDescending: Self.byName(entries, .orderedDescending, name: name)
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

    /// By the name the rows show, asked once for each entry.
    @MainActor
    static func byName(_ entries: [LibraryEntry], _ order: ComparisonResult, name: (LibraryEntry) -> String) -> [LibraryEntry] {
        entries
            .map { (entry: $0, title: name($0)) }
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
    let actions: Actions

    @State private var groups: [LibraryDateGroups.Group] = []
    /// The kinds of recording the library holds, offered as chips from two on.
    @State private var kinds: [EntryCategory] = []
    @State private var resultCount = 0
    @State private var rowsAreUnderBar = false
    @State private var cache = LibraryRowDisplayCache()
    @State private var renaming: LibraryEntry?
    @State private var renameText = ""
    @State private var sharing = TranscriptSharing()
    @State private var deletingAudio: LibraryEntry?
    @State private var labeling: LibraryEntry?
    @State private var answering: LibrarySync.Clash?

    private var isSearching: Bool { model.searchScores != nil }

    var body: some View {
        content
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
        .onChange(of: model.openings.revision) { _, _ in if sort == .titleAscending || sort == .titleDescending { recompute() } }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(text: $renameText, prompt: renaming.map { Text(verbatim: model.openings.name(of: $0)) }) { Text("Title") }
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
            AudioDeletionCopy.title(for: deletingAudio.map(model.openings.name)),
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
        .shareSheet(sharing)
        .overlay {
            if sharing.isSlow {
                ProgressView()
                    .padding(DS.Spacing.large)
                    .glassEffect(.regular, in: .rect(cornerRadius: DS.Radius.card))
                    .accessibilityLabel(Text("Preparing…"))
            }
        }
    }

    private func clashRow(_ count: Int, first clash: LibrarySync.Clash) -> some View {
        Button { answering = clash } label: {
            HStack(spacing: DS.Spacing.small) {
                Image(systemName: "exclamationmark.icloud").foregroundStyle(.orange)
                Text(count == 1 ? "A recording was changed on two devices." : "\(count) recordings were changed on two devices.")
                    .foregroundStyle(Color.primary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text("Choose").foregroundStyle(DS.Color.accentInk)
            }
            .font(.subheadline)
            .padding(DS.Spacing.regular)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.bottom, DS.Spacing.small)
        .sheet(item: $answering) { clash in
            if let sync = model.iCloud { ClashSheet(clash: clash, sync: sync).pageMessages(.quietSheet) }
        }
    }

    private func recompute() {
        let held = Set(model.libraryEntries.map(\.category))
        kinds = EntryCategory.allCases.filter(held.contains)
        if let category, kinds.count < 2 || !held.contains(category) { self.category = nil }
        let searching = model.searchResults != nil
        let earliest = span?.start()
        let filtered = (model.searchResults ?? model.libraryEntries).filter { entry in
            (category.map { entry.category == $0 } ?? true)
                && (earliest.map { entry.createdAt >= $0 } ?? true)
                && (model.labels.filter.map { LibraryLabel.contains($0, in: entry.labels) } ?? true)
                && (model.people.filter.map { model.people.isHeard($0, in: entry.id) } ?? true)
        }
        let ordered = searching ? filtered : sort.sorted(filtered, name: model.openings.name)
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
        if model.libraryRevision == 0 {
            Color.clear
        } else if model.libraryEntries.isEmpty {
            EmptyLibraryView(isSidebar: isSidebar, canRecord: !model.coordinator.takePhase.isBusy, actions: actions)
        } else {
            list.overlay { if groups.isEmpty { nothingFound } }
        }
    }

    @ViewBuilder
    private var nothingFound: some View {
        if let category, !isNarrowed, model.searchResults?.isEmpty == false {
            ContentUnavailableView {
                Label("Nothing in \(String(localized: Self.label(for: category)))", systemImage: "magnifyingglass")
            } description: {
                Text("“\(model.currentQuery)” is in other recordings.")
            } actions: {
                Button("Search Everywhere", action: showAll).quietButton()
            }
        } else if isNarrowed {
            ContentUnavailableView {
                Label("Nothing Found", systemImage: isSearching ? "magnifyingglass" : "line.3.horizontal.decrease")
            } description: {
                Text("No recording matches everything chosen here.")
            } actions: {
                Button("Show All", action: showAll).quietButton()
            }
        } else if isSearching {
            ContentUnavailableView.search
        }
    }

    private var list: some View {
        List(selection: chosen) {
            if kinds.count > 1 || isNarrowed { head }
            ForEach(groups) { group in
                if isSidebar {
                    // A row and not the section's header: pinned, it would need a ground that a sidebar's glass doesn't have.
                    if group.title != nil || isSearching {
                        groupHeader(group)
                            .padding(.top, DS.Spacing.regular)
                            .selectionDisabled()
                            .listRowInsets(EdgeInsets(top: 6, leading: DS.Layout.screenMargin, bottom: 6, trailing: DS.Layout.screenMargin))
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .accessibilityAddTraits(.isHeader)
                    }
                    rows(of: group)
                } else {
                    Section {
                        rows(of: group)
                    } header: {
                        groupHeader(group)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            // A pinned heading has no ground of its own on iOS 26, and the rows run through it.
                            .background {
                                VStack(spacing: 0) {
                                    Color(.systemBackground)
                                    // Softly, as at the foot. It ends where the first row begins.
                                    LinearGradient(colors: [Color(.systemBackground), Color(.systemBackground).opacity(0)], startPoint: .top, endPoint: .bottom)
                                        .frame(height: Self.fade)
                                }
                                .padding(.horizontal, -DS.Layout.screenMargin)
                                .padding(.bottom, -Self.fade)
                                .padding(.top, -DS.Spacing.medium)
                                .allowsHitTesting(false)
                            }
                    }
                    .listSectionSeparator(.hidden, edges: .bottom)
                }
            }
        }
        .listStyle(.plain)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 1 } action: { _, isUnder in rowsAreUnderBar = isUnder }
        // The system's fade lets the rows show between the title, the clock and the pinned heading. A ground at rest would hide the large title.
        .toolbarBackground(Color(.systemBackground), for: .navigationBar)
        .toolbarBackgroundVisibility(rowsAreUnderBar && !isSidebar ? .visible : .automatic, for: .navigationBar)
        // The open recording's row is marked already, and the keyboard's own frame is square.
        .focusEffectDisabled(isSidebar)
        .environment(\.editMode, Bindable(picking).mode)
        .animation(DS.Motion.listRows, value: groups.map(\.id))
    }

    private static let fade = DS.Spacing.small

    private func open(_ id: LibraryEntry.ID) {
        if isSearching { model.searchHits.open(id) }
        selection = id
    }

    private func rows(of group: LibraryDateGroups.Group) -> some View {
        let last = group.rows.last?.id
        return ForEach(group.rows) { display in
            row(display, endsGroup: display.id == last)
                .tag(display.id)
                .selectionDisabled(isLeftOut(display.id))
        }
    }

    /// One set for both: the open recording's row, and the rows picked for an action. Two at once, as with a keyboard's Shift key, are picked.
    private var chosen: Binding<Set<LibraryEntry.ID>> {
        Binding(
            get: { picking.isOn ? picking.chosen : Set(selection.map { [$0] } ?? []) },
            set: { ids in
                if ids.count > 1, !picking.isOn { picking.mode = .active }
                if picking.isOn { picking.chosen = ids } else if let id = ids.first { open(id) }
            }
        )
    }

    @ViewBuilder
    private func groupHeader(_ group: LibraryDateGroups.Group) -> some View {
        if let title = group.title {
            Text(title).modifier(ListHeading())
        } else if isSearching {
            (model.searchHits.isPartial ? Text("Some of your words") : Text("\(resultCount) results")).modifier(ListHeading())
        }
    }

    /// What the library can be narrowed to, and what it is narrowed to: it scrolls away with the recordings.
    private var head: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sync = model.iCloud, let clash = sync.clashes.first { clashRow(sync.clashes.count, first: clash) }
            if kinds.count > 1 {
                FilterChipRow(
                    items: kinds.map { .init(value: $0, title: String(localized: Self.label(for: $0))) },
                    menuTitle: "Show",
                    clearHint: "Shows all transcripts",
                    menuInset: DS.Spacing.regular,
                    selection: $category
                )
            }
            if isNarrowed { filterTags }
        }
        .selectionDisabled()
        // The first heading brings the gap of a section with it.
        .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: isSidebar ? 0 : -DS.Spacing.small, trailing: 0))
        .listRowSeparator(.hidden)
        .listRowBackground(Color.clear)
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

    /// What a recording can be moved to: without the keyboard no dictation can be made.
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

    private func row(_ display: LibraryRowDisplay, endsGroup: Bool) -> some View {
        let entry = display.entry
        let work = model.textWork(on: entry.id)
        let isMarked = isSidebar && !picking.isOn && selection == entry.id
        return EntryRow(kind: display.sourceKind) {
            titleLine(display)
            let facts = Self.facts(for: display, isRunning: work == .writing, isWaiting: work == .waiting, isDetecting: model.coordinator.speakers.runningID == entry.id)
            if !facts.isEmpty {
                factLines(facts, of: display, work: work)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            // The recording's own page says it too, where that is open beside the list.
            if work == .writing, !isMarked, let note = model.backgroundRuns.foregroundOnlyNote {
                Text(verbatim: note).font(.footnote).foregroundStyle(.secondary)
            }
            if !display.labels.isEmpty { LabelNames(names: display.labels) }
            if isSearching, let snippet = display.excerpt {
                Text(FindHighlight.attributed(snippet, query: model.currentQuery))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        // A selected row turns its text white, for a fill this list doesn't draw.
        .foregroundStyle(Color.primary, Color.secondary)
        .padding(.vertical, DS.Spacing.tight)
        .contentShape(Rectangle())
        .opacity(isLeftOut(entry.id) ? DS.Opacity.disabled : 1)
        // Without a circle of its own the row would stand out to the left of the others.
        .listRowInsets(EdgeInsets(top: 6, leading: DS.Layout.screenMargin + (isLeftOut(entry.id) ? 40 : 0), bottom: 6, trailing: DS.Layout.screenMargin))
        .alignmentGuide(.listRowSeparatorLeading) { _ in EntryTile.indent }
        .listRowSeparator(isMarked ? .hidden : .automatic, edges: .top)
        .listRowSeparator(isMarked || endsGroup ? .hidden : .automatic, edges: .bottom)
        .listRowBackground(rowBackground(for: entry.id))
        .accessibilityElement(children: .combine)
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            Button(role: .destructive) { model.deleteEntry(entry.id) } label: {
                Label("Delete", systemImage: "trash")
            }
            Button { labeling = entry } label: { Label("Labels", systemImage: "tag") }
            if let format = shareFormats(of: entry).first {
                Button { share(entry, as: format) } label: { Label("Share", systemImage: "square.and.arrow.up") }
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
        .draggedOut { TranscriptSharing.dragged(entry, named: model.openings.name(of: entry), from: model.library) }
    }

    /// On one line, or in the largest text each on its own, with the sound beside how long it is.
    @ViewBuilder
    private func factLines(_ facts: [String], of display: LibraryRowDisplay, work: TextStage?) -> some View {
        if typeSize.isAccessibilitySize {
            let besideSound = facts.firstIndex { $0 == display.duration } ?? facts.count - 1
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                    if index == besideSound {
                        FactsWithSound(entry: display.entry, kind: display.sourceKind, work: work) { Text(verbatim: fact) }
                    } else {
                        Text(verbatim: fact)
                    }
                }
            }
        } else {
            FactsWithSound(entry: display.entry, kind: display.sourceKind, work: work) { Text(verbatim: facts.joined(separator: Self.dot)).lineLimit(1) }
        }
    }

    private func titleLine(_ display: LibraryRowDisplay) -> some View {
        let isNamed = Openings.ownName(of: display.entry) != nil
        let title = isNamed ? display.displayTitle : model.openings.name(of: display.entry)
        let isLarge = typeSize.isAccessibilitySize
        // Monochrome by name: inside a text the pin would be drawn in its own orange.
        let pin = Text(Image(systemName: "pin.fill").symbolRenderingMode(.monochrome)).foregroundStyle(DS.Color.accentInk).accessibilityLabel(Text("Pinned"))
        return HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.snug) {
            // In the largest text the pin is a letter of the title, so the lines under it keep their edge.
            (display.pinned && isLarge ? Text("\(pin.font(.body)) \(title)") : Text(verbatim: title))
                .font(.body.weight(.semibold))
                .lineLimit(isLarge ? 4 : isNamed ? 2 : 1)
            if display.pinned, !isLarge { pin.font(.system(size: 11)) }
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

    private static let dot = " · "

    /// Without its words a recording says so: its row is otherwise like any that has been transcribed.
    static func facts(for display: LibraryRowDisplay, isRunning: Bool = false, isWaiting: Bool = false, isDetecting: Bool = false) -> [String] {
        let manifest = display.entry.manifest
        let waitsForWords = manifest.modelName.isEmpty && !manifest.originalAudioName.isEmpty
            && manifest.audioDeletedAt == nil && (manifest.wordCount ?? 0) == 0
        let isSilent = !manifest.modelName.isEmpty && manifest.wordCount == 0 && !manifest.originalAudioName.isEmpty && manifest.audioDeletedAt == nil
        let text = isRunning ? String(localized: "Transcribing…") : isDetecting ? String(localized: "Detecting speakers…")
            : !waitsForWords ? isSilent ? String(localized: "No speech") : nil : isWaiting ? String(localized: "Waiting for its text") : String(localized: "Not transcribed")
        return [display.when, display.duration, text].compactMap(\.self).filter { !$0.isEmpty }
    }

    private func shareFormats(of entry: LibraryEntry) -> [ShareFormat] {
        ShareFormat.offered(for: entry, hasWords: !AppModel.hasNoWords(entry))
    }

    private func share(_ entry: LibraryEntry, as format: ShareFormat) {
        sharing.share(format, of: entry.id, from: model.library) { model.lastError = FailureText.message(for: $0) }
    }

    @ViewBuilder
    private func contextActions(for entry: LibraryEntry) -> some View {
        Button { open(entry.id) } label: { Label("Open", systemImage: "arrow.up.forward.app") }
        let formats = shareFormats(of: entry)
        if !formats.isEmpty {
            ShareMenu(formats: formats) { share(entry, as: $0) } label: {
                Label("Share", systemImage: "square.and.arrow.up")
            }
        }
        Button { labeling = entry } label: { Label("Labels…", systemImage: "tag") }
        Button { model.setPinned(!entry.pinned, for: entry.id) } label: {
            entry.pinned ? Label("Unpin", systemImage: "pin.slash") : Label("Pin", systemImage: "pin")
        }
        Divider()
        Button {
            renameText = Openings.ownName(of: entry) ?? ""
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
            Text(Openings.ownName(of: display.entry) == nil ? model.openings.name(of: display.entry) : display.displayTitle)
                .font(.headline)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
            let facts = Self.facts(for: display, isWaiting: model.settings.takesWaitingForText[display.entry.id] != nil)
            if !facts.isEmpty {
                Text(verbatim: facts.joined(separator: Self.dot)).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
            }
            if let key = SoundPictures.Key(display.entry, bars: SoundPictures.cardBars) {
                RowSound(entry: display.entry, key: key, kind: display.sourceKind, barWidth: 3)
                    .frame(height: 40)
                    .padding(.vertical, DS.Spacing.tight)
                    .environment(model)
            }
            if let summary = display.entry.shortSummary ?? display.excerpt {
                Text(summary).font(.body).lineLimit(6)
            }
        }
        .padding(DS.Spacing.medium)
        .frame(width: 320, alignment: .leading)
    }
}

/// The line over a list, quieter than the titles under it.
struct ListHeading: ViewModifier {
    func body(content: Content) -> some View {
        content
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Color.secondary)
            .textCase(nil)
    }
}
