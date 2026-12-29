import SwiftUI
import ParolaCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedEntry: LibraryEntry.ID?
    /// What a narrow iPad window shows of the two columns.
    @State private var narrowColumn = NavigationSplitViewColumn.sidebar
    @State private var columns = NavigationSplitViewVisibility.automatic
    @State private var width: CGFloat = 0
    /// Whether the recording open when the app was left is open again.
    @State private var hasReturned = false
    @State private var isKeyboardOnScreen = false
    /// While a page is over the library, and a moment before it comes.
    @State private var isFootAway = false
    @State private var category: EntryCategory?
    @State private var span: LibrarySpan?
    /// The last recording made that the list has made room for.
    @State private var shownTake: LibraryEntry.ID?
    @State private var sort: LibrarySort = .newestFirst
    @State private var picking = LibrarySelection()
    @State private var showingSettings = false
    /// Settings opens at the page that frees some room.
    @State private var showsStorageFirst = false
    @State private var showingImporter = false
    /// The page of the file being written, which has no recording yet.
    @State private var showingFileRun = false
    @State private var showingTrash = false
    @State private var showingLiveCaptions = false
    @State private var showingAskLibrary = false
    /// Whether the library's question has room beside a recording.
    @State private var askFitsBeside = false
    @State private var searchText = ""
    @FocusState private var isTyping: Bool

    /// One layout for each device, whatever the size of its window: another one would be other views, which close their sheets and lose what was typed. A large iPhone on its side is wide enough for two columns and too low to read in either.
    private static let hasColumns = PadLayout.isPad

    private var isBesideList: Bool { Self.hasColumns && hSize == .regular }

    private var window: some View {
        pages
            .onChange(of: selectedEntry) { _, id in
                isFootAway = id != nil
                narrowColumn = id == nil ? .sidebar : .detail
                    arrangeColumns()
                forgetOpenedRun()
                model.recordingPage.opensWhenSaved = false
                showNewTake()
            }
            .onChange(of: model.recordingPage.isOpen) { _, _ in showNewTake() }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { now in
                let isFirst = width == 0
                width = now
                if isFirst { arrangeColumns() }
            }
            .onChange(of: [isBesideList, isRoomy]) { _, _ in arrangeColumns() }
            .modifier(ScreenKeyboard(isUp: $isKeyboardOnScreen))
            .onChange(of: model.menu.request) { _, request in if let request { act(request.action) } }
            .task(id: selectedEntry) { await rememberOpenRecording() }
    }

    var body: some View {
        window
            .onChange(of: FileRuns(model.coordinator)) { before, now in
                if showingFileRun, now.finished.count > before.finished.count || !now.isRunning {
                    showingFileRun = false
                    if now.finished.count > before.finished.count, let run = now.finished.last { show(run.id) }
                }
                forgetOpenedRun()
            }
            .onAppear {
                showingLiveCaptions = model.widgets.liveCaptionsOpen
                openPendingEntry()
                goBackToOpenRecording()
            }
            .sensoryFeedback(.success, trigger: model.coordinator.savedTakes) { _, saved in saved > 0 }
            .sensoryFeedback(.success, trigger: writtenElsewhere?.id) { before, id in id != nil && id != before }
            .sensoryFeedback(.success, trigger: finishedElsewhere.count) { before, now in now > before }
            .onChange(of: model.widgets.liveCaptionsOpen) { _, open in
                if open { closePages() }
                showingLiveCaptions = open
            }
            .onChange(of: showingLiveCaptions) { _, open in model.widgets.liveCaptionsOpen = open }
            .onChange(of: model.pendingOpenEntryID) { _, _ in openPendingEntry() }
            .onChange(of: model.libraryRevision) { _, _ in
                goBackToOpenRecording()
                showNewTake()
                if let id = selectedEntry, model.deletedEntries.contains(where: { $0.id == id }) { selectedEntry = nil }
                if model.libraryEntries.isEmpty {
                    searchText = ""
                    category = nil
                    span = nil
                    picking.mode = .inactive
                }
            }
    }

    /// Whoever comes back from a recording just made finds it in the list, whatever that was narrowed to before.
    private func showNewTake() {
        guard isBesideList || selectedEntry == nil && !model.recordingPage.isOpen, let id = model.coordinator.landed, id != shownTake,
              let take = model.libraryEntries.first(where: { $0.id == id }) else { return }
        shownTake = id
        if let category, take.category != category { self.category = nil }
        if let start = span?.start(), take.createdAt < start { span = nil }
        if let label = model.labels.filter, !LibraryLabel.contains(label, in: take.labels) { model.labels.filter = nil }
        if let person = model.people.filter, !model.people.isHeard(person, in: id) { model.people.filter = nil }
    }

    private var pages: some View {
        ZStack {
            if Self.hasColumns { splitView.takesDroppedFiles() } else { stackView }
        }
        .sheet(isPresented: $showingSettings, onDismiss: { showsStorageFirst = false }) {
            SettingsSheet(showsStorage: $showsStorageFirst)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .pageMessages()
        }
        .modifier(RecordingPagePresenting(closeOthers: closePages, chooseModel: { showingSettings = true }, showStorage: {
            showsStorageFirst = true
            showingSettings = true
        }, openRecording: show))
        .sheet(isPresented: $showingTrash) {
            RecentlyDeletedView()
                .presentationDetents([.large])
                .pageMessages()
        }
        .sheet(isPresented: Binding(get: { showingAskLibrary && !askFitsBeside }, set: { showingAskLibrary = $0 })) {
            askLibraryPage
                .presentationDetents([.large])
                .pageMessages()
        }
        .sheet(isPresented: $showingLiveCaptions) {
            LiveCaptionsSheet().environment(model)
                .pageMessages(.quietSheet)
        }
        .fileImporter(
            isPresented: $showingImporter,
            allowedContentTypes: [.audio, .movie],
            allowsMultipleSelection: Self.hasColumns
        ) { result in
            switch result {
            case .success(let urls): model.coordinator.startFileTranscriptions(at: urls)
            case .failure(let error):
                model.coordinator.reportFileImportFailure(error)
            }
        }
        .pageMessages(.root)
        .keepsScreenAwake(model.backgroundRuns.foregroundOnlyNote != nil)
    }

    private var isRecording: Bool { model.coordinator.takePhase.isBusy }

    /// Whether a text beside the list still has the width it is best read at.
    private var isRoomy: Bool { width - Self.listWidth >= DS.Layout.readingMeasure(.large) }

    private static let listWidth: CGFloat = 400

    private func arrangeColumns() {
        guard isBesideList, width > 0 else { return }
        let shows = model.pad.showsList(isRoomy: isRoomy, isReading: selectedEntry != nil)
        // Left to the system, an upright iPad starts without the list.
        let isFirst = columns == .automatic && !isRoomy
        guard isFirst || shows != (columns != .detailOnly) else { return }
        withAnimation(isFirst || reduceMotion ? nil : .default) { columns = shows ? .all : .detailOnly }
    }

    /// Hidden or brought back by hand, the list stays so where there is room for it.
    private var chosenColumns: Binding<NavigationSplitViewVisibility> {
        Binding(get: { columns }, set: { chosen in
            guard chosen != columns else { return }
            let isShown = chosen != .detailOnly, wasShown = columns != .detailOnly
            columns = chosen
            guard isShown != wasShown, isBesideList, selectedEntry != nil else { return }
            let before = width
            Task {
                // As the iPad turns the system moves the list itself, and before the window has its new width.
                try? await Task.sleep(for: .seconds(1))
                if width == before, isShown == (columns != .detailOnly) { model.pad.chooseList(isShown, isRoomy: isRoomy) }
            }
        })
    }

    /// An iPad opens on the recording it was left on.
    private func goBackToOpenRecording() {
        guard Self.hasColumns, !hasReturned, model.libraryRevision > 0 else { return }
        hasReturned = true
        if let id = model.pad.openRecording, selectedEntry == nil, model.pendingOpenEntryID == nil, model.libraryEntries.contains(where: { $0.id == id }) { selectedEntry = id }
    }

    /// Only once it has been on screen for a moment: a recording that Parola can't open would otherwise come back at every start.
    private func rememberOpenRecording() async {
        guard Self.hasColumns, hasReturned else { return }
        model.pad.openRecording = nil
        guard let id = selectedEntry, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
        model.pad.openRecording = id
    }

    private var lastRead: StartPage.Last? {
        let opened = model.libraryEntries.filter { $0.lastOpenedAt != nil && model.places[$0.id] != nil }
        guard let entry = opened.max(by: { ($0.lastOpenedAt ?? .distantPast) < ($1.lastOpenedAt ?? .distantPast) }), let place = model.places[entry.id] else { return nil }
        return .init(title: model.openings.name(of: entry), kind: EntrySourceKind(entry: entry), place: place) { show(entry.id) }
    }

    private func openPendingEntry() {
        guard let id = model.pendingOpenEntryID else { return }
        model.pendingOpenEntryID = nil
        Task {
            guard let loaded = try? await model.library.load(id), loaded.entry.deletedAt == nil else { return }
            closePages()
            // A recording that runs goes on behind what was asked for.
            if isRecording { model.recordingPage.isOpen = false }
            show(id)
        }
    }

    /// Opens a recording over the library. The bar at the foot belongs to the whole stack and would lie over the page, the player's buttons under it, until it has come in: so it goes first.
    private func show(_ id: LibraryEntry.ID) {
        // Under the recording page nobody sees it, and a search takes its field away with the keyboard.
        guard !isBesideList, selectedEntry == nil, !isTyping, !model.recordingPage.isOpen else { return selectedEntry = id }
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { isFootAway = true }
        Task { selectedEntry = id }
    }

    private var askLibraryPage: some View {
        AskLibrarySheet(close: { withAnimation(DS.Motion.crossfade) { showingAskLibrary = false } }) { cited in
            model.askLibrary.cited = cited
            model.pendingOpenEntryID = cited.entryID
        }
    }

    /// The pages that would hide a transcript or a take asked for from outside the app.
    private func closePages() {
        showingSettings = false
        showingTrash = false
        if !askFitsBeside { showingAskLibrary = false }
        showingFileRun = false
        picking.mode = .inactive
    }

    private func act(_ action: MenuTargets.Action) {
        switch action {
        case .importFiles: showingImporter = true
        case .settings: showingSettings = true
        case .recentlyDeleted: showingTrash = true
        case .askLibrary: askLibrary()
        case .searchLibrary:
            // A narrow window shows the library or a recording.
            if !isBesideList { selectedEntry = nil }
            picking.mode = .inactive
            isTyping = true
        default: break
        }
    }

    private func askLibrary() { withAnimation(askFitsBeside ? DS.Motion.crossfade : nil) { showingAskLibrary = true } }

    private func startRecording() { NotificationCenter.default.post(name: .parolaStartRecording, object: nil) }

    /// Beside the text, larger letters leave four buttons and a title no room: it would read "Li…".
    private func libraryTitle(isSidebar: Bool) -> Text {
        if isSidebar, picking.isOn || typeSize > .large { return Text(verbatim: "") }
        return picking.isOn ? picking.title : Text("Library")
    }

    private var libraryColumn: some View {
        let isSidebar = isBesideList
        return LibraryListView(
            selection: Binding(get: { selectedEntry }, set: { id in
                guard let id else { return selectedEntry = nil }
                // Beside the list the field stays, and its keyboard would cover what was found. Someone at a real keyboard goes on typing.
                if isBesideList, isKeyboardOnScreen { isTyping = false }
                show(id)
            }),
            category: $category,
            span: $span,
            sort: sort,
            picking: picking,
            isSidebar: isSidebar,
            actions: .init(
                record: startRecording,
                importFile: { showingImporter = true }
            )
        )
        // Beside the list rather than above it: the title shrinks only for a list it can see scroll. Not a bar: its fade would reach up over the large title.
        .safeAreaInset(edge: .top, spacing: 0) {
            VStack(spacing: 0) {
                #if PAROLA_KEYBOARD
                DictationSessionBanner(dictation: model.dictation)
                    .animation(reduceMotion ? DS.Motion.crossfade : DS.Motion.takeEntry, value: model.dictation.isActive)
                #endif
                banner
                    .animation(reduceMotion ? DS.Motion.crossfade : DS.Motion.takeEntry, value: model.coordinator.phase)
                    .animation(reduceMotion ? DS.Motion.crossfade : DS.Motion.takeEntry, value: finishedElsewhere)
                    .animation(reduceMotion ? DS.Motion.crossfade : DS.Motion.takeEntry, value: model.deletions.offer)
            }
            // Not up into the bar, where it would cover the large title.
            .background(isSidebar ? Color.clear : Color(.systemBackground), ignoresSafeAreaEdges: [])
        }
        .navigationTitle(libraryTitle(isSidebar: isSidebar))
        .toolbar { if !picking.isOn { toolbarItems(isSidebar: isSidebar) } }
        .searchable(
            when: !model.libraryEntries.isEmpty,
            text: $searchText,
            // The library loads after the first draw, and an iPad shows a field that comes late only in its bar's drawer. While recordings are picked, the foot of an iPhone belongs to them.
            placement: Self.hasColumns ? .navigationBarDrawer(displayMode: .always) : picking.isOn ? .navigationBarDrawer(displayMode: .automatic) : .automatic,
            prompt: "Search transcripts"
        )
        .searchFocused($isTyping)
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .onChange(of: searchText) { _, newValue in model.search(newValue) }
        .onChange(of: picking.isOn) { _, isOn in if isOn { isTyping = false } }
        .modifier(LibrarySelecting(selection: picking, isSidebar: isSidebar))
        .modifier(LibraryFoot(isAway: isFootAway && !isSidebar, hasGround: !isSidebar && !model.libraryEntries.isEmpty, hasSearch: !Self.hasColumns && !picking.isOn))
        .safeAreaBar(edge: .bottom) {
            if isRecording {
                // Beside the recording's own page on an iPad there would be two clocks. It keeps its place, or the rows would jump.
                let isDouble = Self.hasColumns && model.recordingPage.isOpen
                TakeBar()
                    .opacity(isDouble ? 0 : 1)
                    .accessibilityHidden(isDouble)
                    .animation(DS.Motion.crossfade, value: isDouble)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
    }

    private var banner: some View {
        let fileName = model.coordinator.runName ?? ""
        return VStack(spacing: DS.Spacing.small) {
            if let offer = model.deletions.offer {
                DeletedBanner(id: offer.id, text: DeletedBanner.text(of: offer), undo: { model.undoDeletion() }, dismiss: { model.deletions.dismiss(offer.id) })
            }
            runBanner
        }
        .sheet(isPresented: $showingFileRun) { FileRunSheet(name: fileName) }
    }

    /// For files that have no row yet, and for a model on its way. A recording's row shows how far its text is.
    @ViewBuilder
    private var runBanner: some View {
        let coordinator = model.coordinator
        let hasRow = coordinator.transcribingEntryID != nil
        let phase = bannerPhase(hasRow: hasRow)
        if phase == .idle, coordinator.copyingName == nil, coordinator.waitingFiles == 0 {
            finished
        } else {
            StatusBanner(
                phase: phase, progress: coordinator.progress,
                name: hasRow ? nil : coordinator.runName,
                copying: coordinator.copyingName, waiting: coordinator.waitingFiles,
                note: hasRow ? nil : model.backgroundRuns.foregroundOnlyNote ?? model.backgroundRuns.timeNote,
                open: bannerTarget(phase, hasRow: hasRow),
                stop: { coordinator.cancelFileTranscription() },
                dismiss: { coordinator.reset() }
            )
        }
    }

    private func bannerPhase(hasRow: Bool) -> TranscriptionCoordinator.Phase {
        let coordinator = model.coordinator
        // The bar at the foot speaks for a recording that runs, and what failed beside it is told when it is over.
        let phase = !isRecording ? coordinator.phase : coordinator.filePhase.isBusy ? coordinator.filePhase : .idle
        guard phase.isBusy else { return phase }
        if case .downloadingModel = phase { return phase }
        return hasRow || model.asksAboutRun ? .idle : phase
    }

    private func bannerTarget(_ phase: TranscriptionCoordinator.Phase, hasRow: Bool) -> (() -> Void)? {
        if case .failed = phase {
            let isTake = model.coordinator.takePhase != .idle
            guard let id = isTake ? model.coordinator.landed : model.coordinator.failedFileEntryID, model.libraryEntries.contains(where: { $0.id == id }) else { return nil }
            return { show(id) }
        }
        if hasRow { return { model.coordinator.transcribingEntryID.map(show) } }
        return phase.isBusy ? { showingFileRun = true } : nil
    }

    private var finishedElsewhere: [TranscriptionCoordinator.FinishedRun] {
        model.coordinator.finishedRuns.filter { run in run.id != selectedEntry && !model.deletedEntries.contains { $0.id == run.id } }
    }

    private var writtenElsewhere: AppModel.PromptOutput? {
        model.promptOutputs.values.filter { $0.entryID != selectedEntry }.max { $0.writtenAt < $1.writtenAt }
    }

    @ViewBuilder
    private var finished: some View {
        let runs = finishedElsewhere.filter { !$0.hadRow }
        if let run = runs.first {
            ReadyBanner(
                text: runs.count > 1 ? String(localized: "\(runs.count) recordings are ready")
                    : plainTitle(of: run.id) == nil ? String(localized: "\(run.name) is ready") : String(localized: "Your recording is ready"),
                open: runs.count == 1 ? { show(run.id) } : nil,
                dismiss: { model.coordinator.forgetFinishedRuns(runs.map(\.id)) }
            )
        } else if let written = writtenElsewhere {
            ReadyBanner(
                text: String(localized: "“\(written.promptName)” is ready"),
                open: { show(written.entryID) }, dismiss: { model.promptOutputs[written.entryID] = nil }
            )
        } else if let download = model.speechModelOnItsWay {
            DownloadBanner(download: download, open: { showingSettings = true }) { model.downloadAnyway(download.id) }
        }
    }

    /// A recording nobody named would go by its date, which says less than "your recording".
    private func plainTitle(of id: LibraryEntry.ID) -> String? {
        model.libraryEntries.first { $0.id == id }.flatMap { Openings.ownName(of: $0) == nil ? model.openings.name(of: $0) : nil }
    }

    private func forgetOpenedRun() {
        if let selectedEntry { model.coordinator.forgetFinishedRuns([selectedEntry]) }
    }

    private var stackView: some View {
        NavigationStack {
            libraryColumn
                .navigationDestination(item: $selectedEntry) { id in
                    TranscriptDetailView(entryID: id, onClosed: { selectedEntry = nil })
                        .id(id)
                        .toolbarVisibility(.hidden, for: .bottomBar)
                }
        }
    }

    private var splitView: some View {
        NavigationSplitView(columnVisibility: chosenColumns, preferredCompactColumn: $narrowColumn) {
            libraryColumn
                // At the system's own width the title is cut in German and French.
                .navigationSplitViewColumnWidth(min: Self.listWidth, ideal: Self.listWidth, max: 440)
        } detail: {
            Group { detail }
                .modifier(BesidePanel(isShown: showingAskLibrary && askFitsBeside, tellsFit: { askFitsBeside = $0 }) { askLibraryPage })
        }
        .onChange(of: narrowColumn) { _, column in
            if column == .sidebar, hSize == .compact { selectedEntry = nil }
        }
    }

    @ViewBuilder
    private var detail: some View {
        if let id = selectedEntry {
            TranscriptDetailView(entryID: id, onClosed: { selectedEntry = nil })
                .id(id)
                .toolbarVisibility(.hidden, for: .bottomBar)
                .environment(\.isBesideList, isBesideList && columns != .detailOnly)
        } else if picking.isOn, isBesideList {
            PickedPage(selection: picking)
        } else {
            StartPage(
                canRecord: model.coordinator.takePhase != .finishing, isRecording: isRecording, last: lastRead,
                record: isRecording ? { model.recordingPage.isOpen = true } : startRecording, importFile: { showingImporter = true },
                askLibrary: model.intelligence.isOffered && !model.libraryEntries.isEmpty ? { askLibrary() } : nil
            )
        }
    }

    /// When a page has gone, iOS 26 brings an item without the bar's glass back long after the others. iOS 27 doesn't, and would show both glasses.
    private static let needsBarGlass: Bool = if #available(iOS 27, *) { false } else { true }

    @ToolbarContentBuilder
    private func toolbarItems(isSidebar: Bool) -> some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.intelligence.isOffered, !model.libraryEntries.isEmpty {
                Button { askLibrary() } label: { Image(systemName: "sparkles") }
                    .accessibilityLabel(Text("Ask Library"))
            }
            Button { openLiveCaptions() } label: { Image(systemName: "captions.bubble") }
                .accessibilityLabel(Text("Live Captions"))
            if !model.libraryEntries.isEmpty || !model.deletedEntries.isEmpty {
                moreMenu
            }
        }
        // An iPhone's empty library has both buttons on its page.
        // Under the bar of a recording that runs, a field that moved to the top would not be shown.
        if !Self.hasColumns, !model.libraryEntries.isEmpty { DefaultToolbarItem(kind: .search, placement: .bottomBar) }
        if !isRecording, isSidebar || !model.libraryEntries.isEmpty {
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Import File…", systemImage: "plus") { showingImporter = true }
            }
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                recordButton(side: isSidebar ? 36 : 56)
                    // A bar's item brings five points of its own on each side. Without them the bar's glass is as large as the button and lies hidden behind it.
                    .padding(.horizontal, isSidebar ? 0 : -5)
                    .padding(.vertical, Self.needsBarGlass && !isSidebar ? -5 : 0)
            }
            // The same at every width: an item that changes this is gone from the bar.
            .sharedBackgroundVisibility(Self.needsBarGlass ? .automatic : .hidden)
            // In the middle: a window is made larger and smaller by its corner.
            if Self.hasColumns, !isSidebar { ToolbarSpacer(.flexible, placement: .bottomBar) }
        }
    }

    private func openLiveCaptions() {
        if isRecording {
            model.lastError = String(localized: "Live captions can't run while you're recording.")
        } else {
            showingLiveCaptions = true
        }
    }

    private var moreMenu: some View {
        Menu {
            if !model.libraryEntries.isEmpty {
                Button("Select", systemImage: "checkmark.circle") { withAnimation { picking.mode = .active } }
                Divider()
            }
            Picker(selection: $sort) {
                ForEach(LibrarySort.allCases) { order in
                    Text(order.label).tag(order)
                }
            } label: {
                Label("Sort", systemImage: "arrow.up.arrow.down")
            }
            .pickerStyle(.menu)
            if !model.labels.known.isEmpty {
                Picker(selection: Bindable(model.labels).filter) {
                    Text("All Labels").tag(String?.none)
                    ForEach(model.labels.known, id: \.self) { name in
                        TintMenuLabel(title: Text(verbatim: name), tint: model.labels.tint(of: name)).tag(String?.some(name))
                    }
                } label: {
                    Label("Labels", systemImage: "tag")
                }
                .pickerStyle(.menu)
            }
            if !model.people.known.isEmpty {
                Picker(selection: Bindable(model.people).filter) {
                    Text("All People").tag(String?.none)
                    ForEach(model.people.known, id: \.self) { name in
                        Text(verbatim: name).tag(String?.some(name))
                    }
                } label: {
                    Label("People", systemImage: "person.2")
                }
                .pickerStyle(.menu)
            }
            if !model.libraryEntries.isEmpty {
                Picker(selection: $span) {
                    Text("Any Time").tag(LibrarySpan?.none)
                    ForEach(LibrarySpan.allCases) { span in
                        Text(span.label).tag(LibrarySpan?.some(span))
                    }
                } label: {
                    Label("Date", systemImage: "calendar")
                }
                .pickerStyle(.menu)
            }
            Divider()
            Button { showingTrash = true } label: {
                Label("Recently Deleted", systemImage: "trash")
                if !model.deletedEntries.isEmpty {
                    Text("\(model.deletedEntries.count) recordings")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More"))
    }

    private func recordButton(side: CGFloat) -> some View {
        Button(action: startRecording) {
            Image(systemName: "mic.fill")
                .font(.system(size: side > 44 ? 23 : 19, weight: .semibold))
                .foregroundStyle(DS.Color.onAccent)
                .frame(width: side, height: side)
                .glassEffect(.regular.tint(DS.Color.recordingFill).interactive(), in: .circle)
                .frame(width: max(side, 44), height: max(side, 44))
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text("Record"))
    }
}

/// Whether the on-screen keyboard is up. One that is attached leaves only its row of shortcuts there.
private struct ScreenKeyboard: ViewModifier {
    @Binding var isUp: Bool

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in isUp = false }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { note in
                let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect ?? .zero
                isUp = frame.height > 160
            }
    }
}

extension EnvironmentValues {
    /// Whether the library stands beside the page, with a bar of its own for a recording that runs.
    @Entry var isBesideList = false
}

/// Watched as one: a run that ends and the recording it leaves come in the same moment, and the page of the first turns into the second.
private struct FileRuns: Equatable {
    let isRunning: Bool
    let finished: [TranscriptionCoordinator.FinishedRun]

    @MainActor
    init(_ coordinator: TranscriptionCoordinator) {
        isRunning = coordinator.filePhase.isBusy
        finished = coordinator.finishedRuns
    }
}

/// The bar at the foot of an iPhone's library, as the list sees it: the ground its rows end on, and the room it takes. That stays while the bar is away, or the last rows would jump as a page comes and stand elsewhere when it has gone.
private struct LibraryFoot: ViewModifier {
    let isAway: Bool
    let hasGround: Bool
    /// The search field grows with the text, out of the bar that holds it.
    let hasSearch: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var line: CGFloat = 22
    /// What the bar takes while it is there, and what it takes now.
    @State private var room: CGFloat = 0
    @State private var taken: CGFloat = 0
    /// From when the bar goes until it has taken its room again.
    @State private var isKept = false

    private static let fade: CGFloat = 14

    private var taller: CGFloat { hasGround && hasSearch && typeSize.isAccessibilitySize ? max(0, (line - 27) / 2) : 0 }
    private var kept: CGFloat { isAway ? room : isKept ? max(0, room - taken) : 0 }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if hasGround {
                    Color.clear.frame(height: 0).overlay(alignment: .top) { ground }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: kept + taller).allowsHitTesting(false) }
            .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { inset in
                taken = max(0, inset - Self.windowInset)
                guard !isAway else { return }
                if isKept { isKept = taken < room } else { room = taken }
            }
            .toolbarVisibility(isAway ? .hidden : .automatic, for: .bottomBar)
            .task(id: isAway) {
                if isAway {
                    isKept = true
                } else if (try? await Task.sleep(for: .seconds(1))) != nil {
                    isKept = false
                    room = taken
                }
            }
    }

    /// Between the round buttons the rows would show.
    private var ground: some View {
        let page = Color(.systemBackground)
        return VStack(spacing: 0) {
            LinearGradient(colors: [page.opacity(0), page], startPoint: .top, endPoint: .bottom).frame(height: Self.fade)
            page.frame(height: 200)
        }
        .allowsHitTesting(false)
    }

    private static var windowInset: CGFloat {
        UIApplication.shared.connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
    }
}
