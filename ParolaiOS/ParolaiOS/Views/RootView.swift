import SwiftUI
import ParolaCore

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedEntry: LibraryEntry.ID?
    /// What a narrow iPad window shows of the two columns.
    @State private var narrowColumn = NavigationSplitViewColumn.sidebar
    /// While a page is over the library, and a moment before it comes.
    @State private var isFootAway = false
    @State private var category: EntryCategory?
    @State private var span: LibrarySpan?
    @State private var sort: LibrarySort = .newestFirst
    @State private var picking = LibrarySelection()
    @State private var showingSettings = false
    @State private var showingImporter = false
    /// The page of the file being written, which has no recording yet.
    @State private var showingFileRun = false
    @State private var showingTrash = false
    @State private var showingLiveCaptions = false
    @State private var showingAskLibrary = false
    @State private var searchText = ""
    @FocusState private var isTyping: Bool

    /// One layout for each device, whatever the size of its window: another one would be other views, which close their sheets and lose what was typed. A large iPhone on its side is wide enough for two columns and too low to read in either.
    private static let hasColumns = UIDevice.current.userInterfaceIdiom == .pad

    private var isBesideList: Bool { Self.hasColumns && hSize == .regular }

    var body: some View {
        ZStack {
            if Self.hasColumns { splitView } else { stackView }
        }
        .onChange(of: selectedEntry) { _, id in
            isFootAway = id != nil
            narrowColumn = id == nil ? .sidebar : .detail
            forgetOpenedRun()
            model.recordingPage.opensWhenSaved = false
        }
        .onChange(of: model.menu.request) { _, request in if let request { act(request.action) } }
        .onChange(of: FileRuns(model.coordinator)) { before, now in
            if showingFileRun, now.finished.count > before.finished.count || !now.isRunning {
                showingFileRun = false
                if now.finished.count > before.finished.count, let run = now.finished.last { show(run.id) }
            }
            forgetOpenedRun()
        }
        .sheet(isPresented: $showingSettings) {
            SettingsSheet()
                .presentationDetents([.large])
                .pageMessages()
        }
        .modifier(RecordingPagePresenting(closeOthers: closePages, chooseModel: { showingSettings = true }, openRecording: show))
        .sheet(isPresented: $showingTrash) {
            RecentlyDeletedView()
                .presentationDetents([.large])
                .pageMessages()
        }
        .sheet(isPresented: $showingAskLibrary) {
            AskLibrarySheet { cited in
                model.askLibrary.cited = cited
                model.pendingOpenEntryID = cited.entryID
            }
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
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { model.coordinator.startFileTranscription(at: url) }
            case .failure(let error):
                model.coordinator.reportFileImportFailure(error)
            }
        }
        .pageMessages(.root)
        .keepsScreenAwake(model.backgroundRuns.foregroundOnlyNote != nil)
        .onAppear {
            showingLiveCaptions = model.widgets.liveCaptionsOpen
            openPendingEntry()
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
            if let id = selectedEntry, model.deletedEntries.contains(where: { $0.id == id }) { selectedEntry = nil }
            if model.libraryEntries.isEmpty {
                searchText = ""
                category = nil
                span = nil
                picking.mode = .inactive
            }
        }
    }

    private var isRecording: Bool { model.coordinator.takePhase.isBusy }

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

    /// The pages that would hide a transcript or a take asked for from outside the app.
    private func closePages() {
        showingSettings = false
        showingTrash = false
        showingAskLibrary = false
        showingFileRun = false
        picking.mode = .inactive
    }

    private func act(_ action: MenuTargets.Action) {
        switch action {
        case .importFiles: showingImporter = true
        case .settings: showingSettings = true
        case .recentlyDeleted: showingTrash = true
        case .askLibrary: showingAskLibrary = true
        case .searchLibrary:
            // A narrow window shows the library or a recording.
            if !isBesideList { selectedEntry = nil }
            picking.mode = .inactive
            isTyping = true
        default: break
        }
    }

    private func startRecording() { NotificationCenter.default.post(name: .parolaStartRecording, object: nil) }

    private var libraryColumn: some View {
        let isSidebar = isBesideList
        return LibraryListView(
            selection: Binding(get: { selectedEntry }, set: { if let id = $0 { show(id) } else { selectedEntry = nil } }),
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
        .navigationTitle(!picking.isOn ? Text("Library") : isSidebar ? Text(verbatim: "") : picking.title)
        .toolbar { if !picking.isOn { toolbarItems(isSidebar: isSidebar) } }
        .searchable(
            when: !model.libraryEntries.isEmpty,
            text: $searchText,
            // The library loads after the first draw, and an iPad shows a field that comes late only in its bar's drawer. While recordings are picked, the foot of an iPhone belongs to them.
            placement: Self.hasColumns ? .navigationBarDrawer(displayMode: .always) : picking.isOn || isRecording ? .navigationBarDrawer(displayMode: .automatic) : .automatic,
            prompt: "Search transcripts"
        )
        .searchFocused($isTyping)
        .searchPresentationToolbarBehavior(.avoidHidingContent)
        .onChange(of: searchText) { _, newValue in model.search(newValue) }
        .onChange(of: picking.isOn) { _, isOn in if isOn { isTyping = false } }
        .modifier(LibrarySelecting(selection: picking, isSidebar: isSidebar))
        .modifier(LibraryFoot(isAway: isFootAway && !isSidebar, hasGround: !isSidebar && !model.libraryEntries.isEmpty))
        .safeAreaBar(edge: .bottom) {
            if isRecording { TakeBar().transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
    }

    private var banner: some View {
        let fileName = model.coordinator.runName ?? ""
        return VStack(spacing: DS.Spacing.small) {
            if let offer = model.deletions.offer {
                DeletedBanner(offer: offer, undo: { model.undoDeletion() }, dismiss: { model.deletions.dismiss(offer.id) })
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
        NavigationSplitView(preferredCompactColumn: $narrowColumn) {
            libraryColumn
                // At the system's own width the title is cut in German and French.
                .navigationSplitViewColumnWidth(min: 360, ideal: 380, max: 420)
        } detail: {
            if let id = selectedEntry {
                TranscriptDetailView(entryID: id, onClosed: { selectedEntry = nil })
                    .id(id)
                    .toolbarVisibility(.hidden, for: .bottomBar)
            } else {
                StartPage(
                    canRecord: model.coordinator.takePhase != .finishing, isRecording: isRecording,
                    record: isRecording ? { model.recordingPage.isOpen = true } : startRecording, importFile: { showingImporter = true },
                    askLibrary: model.intelligence.isOffered && !model.libraryEntries.isEmpty ? { showingAskLibrary = true } : nil
                )
            }
        }
        .onChange(of: narrowColumn) { _, column in
            if column == .sidebar, hSize == .compact { selectedEntry = nil }
        }
    }

    /// When a page has gone, iOS 26 brings an item without the bar's glass back long after the others. iOS 27 doesn't, and would show both glasses.
    private static let needsBarGlass: Bool = if #available(iOS 27, *) { false } else { true }

    @ToolbarContentBuilder
    private func toolbarItems(isSidebar: Bool) -> some ToolbarContent {
        let hasBarGlass = Self.needsBarGlass && !isSidebar
        ToolbarItem(placement: .topBarLeading) {
            Button("Settings", systemImage: "gearshape") { showingSettings = true }
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            if model.intelligence.isOffered, !model.libraryEntries.isEmpty {
                Button { showingAskLibrary = true } label: { Image(systemName: "sparkles") }
                    .accessibilityLabel(Text("Ask Library"))
            }
            Button { openLiveCaptions() } label: { Image(systemName: "captions.bubble") }
                .accessibilityLabel(Text("Live Captions"))
            if !model.libraryEntries.isEmpty || !model.deletedEntries.isEmpty {
                moreMenu
            }
        }
        // An iPhone's empty library has both buttons on its page.
        if !isRecording, isSidebar || !model.libraryEntries.isEmpty {
            if !Self.hasColumns { DefaultToolbarItem(kind: .search, placement: .bottomBar) }
            ToolbarSpacer(.flexible, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button("Import File…", systemImage: "plus") { showingImporter = true }
            }
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                recordButton(side: isSidebar ? 36 : 56)
                    // A bar's item brings five points of its own on each side. Without them the bar's glass is as large as the button and lies hidden behind it.
                    .padding(.horizontal, isSidebar ? 0 : -5)
                    .padding(.vertical, hasBarGlass ? -5 : 0)
            }
            .sharedBackgroundVisibility(hasBarGlass ? .automatic : .hidden)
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
                    Text("\(model.deletedEntries.count) items")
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
    /// What the bar takes while it is there, and what it takes now.
    @State private var room: CGFloat = 0
    @State private var taken: CGFloat = 0
    /// From when the bar goes until it has taken its room again.
    @State private var isKept = false

    private static let fade: CGFloat = 14

    private var kept: CGFloat { isAway ? room : isKept ? max(0, room - taken) : 0 }

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                if hasGround {
                    Color.clear.frame(height: 0).overlay(alignment: .top) { ground }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { Color.clear.frame(height: kept).allowsHitTesting(false) }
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
