import SwiftUI
import ParolaCore

struct TranscriptDetailView: View {
    let entryID: LibraryEntry.ID
    /// Closes the page. Its own `dismiss` is a new one after every redraw, so a page this large that read it would redraw without end.
    let onClosed: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: LoadedEntry?
    /// Kept apart from `loaded`: after a rename the reloaded entry compares equal to the old one (LibraryEntry compares by id).
    @State private var readTitle: String?
    @State private var loadError: String?
    @State private var showingChat: Bool = false
    @State private var showingSpeakers: Bool = false
    @State private var speakerDrafts = SpeakerNameDrafts()
    /// What stands beside the text; nil while that is closed or has no room.
    @State private var panel: PagePanel?
    @State private var panelFits = false
    /// What stood there when the window was made too narrow for it.
    @State private var panelBefore: PagePanel?
    /// The recording holds nothing but its notes, which are then the page itself.
    @State private var hasOnlyNotes = false
    /// The line whose speaker is being named.
    @State private var namingLine: TranscriptSegment?
    /// It is only the first line of the speaker whose chip was held.
    @State private var namesEveryTurn = false
    @State private var editingLine: TranscriptSegment?
    /// The line that is corrected where it stands, in a window with room for that.
    @State private var lineDraft: LineDraft?
    /// What the sheet begins with, when it goes on with a line corrected on the page.
    @State private var sheetStart: (words: String, cut: LineCut?)?
    @State private var lineEdits: LineEdits?
    /// While an edit made on the page itself is on its way to the library.
    @State private var isEditing = false
    @State private var showingLabels = false
    @State private var showingLanguages = false
    @State private var isFinding = false
    /// Find was opened by the library's search, so the player goes along with it.
    @State private var isFromSearch = false
    @State private var query: String = ""
    @State private var find = TranscriptFindState()
    @State private var selectedSpeaker: String?
    @State private var speakers: [String] = []
    @State private var speakerSpans: [SpeakerSpan] = []
    @State private var chapters: [Chapter] = []
    @State private var silences: [Range<Double>] = []
    @State private var showingChapters = false
    @State private var trimming = false
    @State private var filtered: [TranscriptSegment] = []
    @State private var heads: [TranscriptSegment.ID: LineHead] = [:]
    @State private var following = PageFollowing()
    @State private var transcriptIsEmpty = false
    @State private var shareText = ""
    @State private var shareTextTask: Task<Void, Never>?
    @State private var sharing = TranscriptSharing()
    /// The first line of a part to share.
    @State private var sharingFrom: TranscriptSegment?
    @State private var favorites: Set<Int> = []
    @State private var titleVisible = false
    @State private var renaming = false
    @State private var renameText = ""
    /// Nobody has named this recording and its text is still to come: its title is a field.
    @State private var takesName = false
    @State private var confirmingDelete = false
    @State private var confirmingAudioDelete = false
    @State private var confirmingTranscribeAgain = false
    /// The run has ended and its text is being read from the library.
    @State private var awaitsText = false
    @State private var ignoringPhrase: String?
    @State private var speakerQuestion: SpeakerQuestion?
    @State private var notes: NotesDraft?
    @State private var part = TranscriptPart.transcript
    /// The line Ask Library opened this page for.
    @State private var citedLine: TranscriptSegment.ID?
    /// Goes up with each Add Note, which puts the keyboard in a new line.
    @State private var writeRequest = 0
    @FocusState private var focusedNote: TakeNote.ID?
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.isBesideList) private var isBesideList
    /// What the bars and the keyboard leave of the window.
    @State private var room = CGSize.zero
    /// How often the player had been used when the library's search opened Find.
    @State private var callsAtSearch = 0

    var body: some View {
        Group {
            if let loaded = loaded ?? opening {
                content(loaded)
                    // A trimmed recording is another one, often under the same file name.
                    .id(loaded.entry.manifest.contentID)
                    .toolbar { toolbarContent(loaded) }
                    .background {
                        KeyFocus(isActive: lineEdits?.hasHistory == true && !hasFieldOpen && !model.menu.isPicking, undoManager: lineEdits?.undoManager)
                    }
                    .shareSheet(sharing)
                    .task(id: TranscriptFind.Search(query: query, rule: find.rule)) {
                        await find.searchChanged(query)
                    }
                    .onChange(of: selectedSpeaker) { _, _ in
                        recomputeFiltered(resetsPosition: true)
                    }
                    .modifier(BesidePanel(isShown: panel != nil && panelFits, tellsFit: { panelFits = $0 }) { panelContent(loaded) })
                    .onChange(of: panelFits) { _, fits in movePanel(isBeside: fits) }
                    .sheet(isPresented: $showingChat) {
                        ChatSheet(entry: loaded.entry, transcript: loaded.document.transcript, mentions: mentions) { showingChat = false }
                            .environment(model)
                            .presentationDetents([.large])
                            .pageMessages()
                    }
                    .sheet(item: promptOutput) { output in
                        PromptOutputSheet(output: output, transcriptTitle: title, mentions: mentions)
                            .halfHeightSheet()
                            .pageMessages()
                    }
                    .sheet(isPresented: $showingSpeakers, onDismiss: namesClosed) {
                        SpeakersSheet(
                            entryID: loaded.entry.id,
                            transcript: loaded.document.transcript,
                            drafts: $speakerDrafts,
                            edits: lineEdits,
                            close: { showingSpeakers = false }
                        ) { named($0) }
                        .environment(model)
                        .halfHeightForm()
                        .pageMessages(.quietSheet)
                    }
                    .sheet(item: $namingLine) { line in
                        if let speaker = line.speaker {
                            NameSpeakerSheet(entryID: loaded.entry.id, transcript: loaded.document.transcript, line: line, speaker: speaker, everyTurn: namesEveryTurn, edits: lineEdits) { named($0) }
                                .environment(model)
                                .halfHeightForm()
                                .pageMessages(.quietSheet)
                        }
                    }
                    .sheet(item: $editingLine, onDismiss: { sheetStart = nil }) { line in
                        let speaker = Self.showsSpeakerLabels(speakerCount: speakers.count) ? Self.speakerLabel(for: line.speaker) : nil
                        EditLineSheet(
                            line: line, words: sheetStart?.words, cut: sheetStart?.cut, speaker: speaker,
                            color: speaker.map { DS.speakerColor(for: $0, slots: DS.speakerSlots(labels: speakers)) } ?? .primary,
                            save: { words in await editInSheet { try await $0.reword(line, to: words) } },
                            remove: { await editInSheet { try await $0.remove(line) } },
                            speakers: speakers,
                            split: { cut, name in
                                let name = if let name { await model.spelling(of: name, among: speakers) } else { String?.none }
                                return await editInSheet { try await $0.split(line, head: cut.head, tail: cut.tail, speaker: name) }
                            }
                        )
                        .environment(model)
                        .pageMessages()
                    }
                    .sheet(item: $sharingFrom) { first in
                        ShareLinesSheet(
                            entryID: loaded.entry.id, lines: filtered, first: first.id,
                            showsSpeakers: Self.showsSpeakerLabels(speakerCount: speakers.count), slots: DS.speakerSlots(labels: speakers),
                            media: ShareFormat.offered(for: listedEntry ?? loaded.entry, hasWords: false).first
                        )
                        .environment(model)
                        .halfHeightSheet()
                        .pageMessages()
                    }
                    .sheet(isPresented: $showingLabels) {
                        LabelsSheet(entry: loaded.entry)
                            .environment(model)
                            .halfHeightForm()
                            .pageMessages()
                    }
                    .sheet(isPresented: $showingLanguages) {
                        TranslateSheet(entryID: entryID, transcript: loaded.document.transcript)
                            .environment(model)
                            .halfHeightForm()
                            .pageMessages()
                    }
                    .sheet(isPresented: $showingChapters) {
                        ChaptersSheet(chapters: chapters, mentions: mentions, jump: jump).halfHeightSheet()
                    }
                    .sheet(isPresented: $trimming) {
                        TrimSheet(entryID: entryID)
                            .environment(model)
                            .pageMessages()
                    }
                    .onChange(of: model.trims.swapped) { _, swap in
                        if let swap, swap.entryID == entryID { Task { await reopen(after: swap.plan) } }
                    }
                    .alert("Rename", isPresented: $renaming) {
                        TextField(text: $renameText, prompt: Text(verbatim: title)) { Text("Title") }
                        Button("Rename") { rename(to: renameText) }
                        Button("Cancel", role: .cancel) {}
                    }
                    .alert("Transcribe this recording again?", isPresented: $confirmingTranscribeAgain) {
                        Button("Transcribe Again") { transcribe(loaded) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        if loaded.document.transcript.translation != nil {
                            Text("The new text replaces this one, your edits, the speaker names and the translation included. Line notes, stars, the summary and the chat stay.")
                        } else if Self.summary(of: loaded) == nil, !hasChat {
                            Text("The new text replaces this one, your edits and speaker names included. Line notes and stars stay.")
                        } else {
                            Text("The new text replaces this one, your edits and speaker names included. Line notes, stars, the summary and the chat stay.")
                        }
                    }
                    .alert(AudioDeletionCopy.title(for: title), isPresented: $confirmingAudioDelete) {
                        Button("Delete Audio", role: .destructive) { deleteAudio() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(AudioDeletionCopy.message)
                    }
                    .alert(Self.deleteQuestion(about: loaded.entry), isPresented: $confirmingDelete) {
                        Button("Delete", role: .destructive) {
                            model.deleteEntry(entryID)
                            onClosed()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("It stays in Recently Deleted for \(AppModel.trashRetentionDays) days.")
                    }
                    .alert("Ignore this phrase?", isPresented: Binding(get: { ignoringPhrase != nil }, set: { if !$0 { ignoringPhrase = nil } })) {
                        TextField("Phrase", text: Binding(get: { ignoringPhrase ?? "" }, set: { ignoringPhrase = $0 }))
                        Button("Cancel", role: .cancel) { ignoringPhrase = nil }
                        Button("Ignore Phrase") {
                            if let phrase = ignoringPhrase { model.ignorePhrase(phrase) }
                            ignoringPhrase = nil
                        }
                    } message: {
                        Text("New transcripts will leave out any line that says only this. This transcript stays as it is.")
                    }
                    .speakerDetection(of: entryID, isEditing: editingLine != nil || lineDraft != nil || isNaming, question: $speakerQuestion) {
                        speakerDrafts = SpeakerNameDrafts()
                        await reload()
                    }
                    .onChange(of: model.libraryRevision) { _, _ in
                        guard let listedEntry, let read = self.loaded else { return }
                        readTitle = Openings.name(of: listedEntry, saying: read.document.transcript)
                        if focusedNote == nil { notes?.adopt(listedEntry.takeNotes) }
                        // Another device's version came in under the open page.
                        if model.iCloud?.isOn == true, listedEntry.updatedAt != loaded.entry.updatedAt { Task { await reload() } }
                    }
                    .onChange(of: part) { _, shown in
                        if shown != .transcript { endFinding() }
                        if shown != .notes, panel != .notes { writeRequest = 0 }
                    }
                    .onChange(of: lineEdits?.reverts ?? 0) { _, reverts in
                        find.replaced = nil
                        if reverts > 0 { Task { await linesChanged(lineEdits?.failure) } }
                    }
                    .onChange(of: model.chats.saved) { _, saved in
                        if let saved, saved.entryID == entryID { show(saved.transcript) }
                    }
                    .onChange(of: model.translations.saved) { _, saved in
                        if let saved, saved.entryID == entryID { show(saved.transcript) }
                    }
                    .onChange(of: model.summaries.isWriting(entryID)) { _, writing in
                        if !writing { Task { await reload() } }
                    }
                    .onChange(of: listedAudioDeletedAt) { _, deleted in
                        guard deleted != nil, loaded.entry.audioDeletedAt == nil else { return }
                        Task { await reload() }
                    }
            } else if let loadError {
                ContentUnavailableView(
                    "Couldn’t Open Transcript",
                    systemImage: "exclamationmark.triangle",
                    description: Text(loadError)
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LateSpinner().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        // From the first moment: a page that begins with a large title makes the library's travel to its edge, and its own header jump when the text is there.
        .navigationBarTitleDisplayMode(.inline)
        .task(id: entryID) { await open() }
        .modifier(MenuPage(page: menuPage, act: act))
        .onChange(of: model.coordinator.transcribingEntryID) { previous, current in
            // An undo during the run would have its text refused at the end.
            if current == entryID { lineEdits?.textChanged() }
            guard previous == entryID, current != entryID else { return }
            awaitsText = true
            Task {
                let before = loaded?.document.transcript.segments
                await reload()
                if loaded?.document.transcript.segments != before { lineEdits?.textChanged() }
                awaitsText = false
            }
        }
        .onDisappear {
            guard playback.entryID == entryID else { return }
            playback.pageClosed()
            model.takeCompression.run()
        }
        .onChange(of: model.askLibrary.cited) { _, _ in showCitedLine() }
        .onChange(of: model.searchHits.opened) { _, _ in showFoundWords() }
        .onDisappear {
            model.summaries.forgetFailure(of: entryID)
            keepDraft()
            lineEdits?.close()
            sharing.stop()
        }
    }

    private var menuPage: MenuTargets.Page? {
        guard let loaded else { return nil }
        let hasWords = !transcriptIsEmpty
        return MenuTargets.Page(
            entryID: entryID, hasWords: hasWords, hasSound: playback.hasAudio, hasSpeakers: !speakers.isEmpty && canEdit, canEdit: canEdit, isCorrecting: lineDraft != nil,
            hasLine: hasWords && playback.hasPlace,
            offersSummary: hasWords && (model.intelligence.isOffered || Self.summary(of: loaded) != nil), offersChat: hasWords && (model.intelligence.isOffered || hasChat),
            showsPanel: hasPanel ? panel != nil : nil, isFinding: isFinding, hasMatches: isFinding && !find.matches.isEmpty,
            undoTitle: canUndo ? lineEdits?.undoTitle : nil, redoTitle: canUndo ? lineEdits?.redoTitle : nil, isCovered: isCovered
        )
    }

    private var isCovered: Bool {
        editingLine != nil || namingLine != nil || sharingFrom != nil || ignoringPhrase != nil || speakerQuestion != nil
            || showingSpeakers || showingLabels || showingLanguages || showingChapters || trimming || renaming
            || confirmingDelete || confirmingAudioDelete || confirmingTranscribeAgain
    }

    private func act(_ action: MenuTargets.Action) {
        guard let loaded, !isCovered else { return }
        switch action {
        case .undo: lineEdits?.undo()
        case .redo: lineEdits?.redo()
        case .find:
            part = .transcript
            if isFinding { find.typeRequests += 1 } else { isFinding = true }
        case .nextMatch: find.advance()
        case .previousMatch: find.retreat()
        case .show(let shown):
            show(part: shown)
            if shown == .notes { writeRequest += 1 }
        case .chat: showChat()
        case .panel: if panel == nil { openPanel(lastPanel(of: loaded)) } else { closePanel() }
        case .nextLine: step(by: 1)
        case .previousLine: step(by: -1)
        case .editLine: if canEdit, let line = markedLine { correct(line) }
        case .favorite: markedLine.map { toggleFavorite($0.id) }
        case .rename: startRenaming()
        case .labels: showingLabels = true
        case .speakers: nameSpeakers()
        case .trim: startTrimming()
        case .copy: if !shareText.isEmpty { UIPasteboard.general.string = shareText }
        case .copyStamped: UIPasteboard.general.string = TranscriptTimestampedText.render(loaded.document.transcript, speakerWords: .app)
        case .delete: confirmingDelete = true
        case .importFiles, .settings, .recentlyDeleted, .searchLibrary, .askLibrary: break
        }
    }

    /// The player's line, if it can be seen. If not, the page goes to it, and nothing is done to it yet.
    private var markedLine: TranscriptSegment? {
        guard playback.hasPlace, let id = following.line, let line = filtered.first(where: { $0.id == id }) else { return nil }
        guard part == .transcript, following.isOnScreen(id) else {
            point(to: id)
            return nil
        }
        return line
    }

    /// The player goes to the line after or before its own, and the page with it.
    private func step(by step: Int) {
        part = .transcript
        if let draft = lineDraft {
            guard let index = filtered.firstIndex(where: { $0.id == draft.line.id }) else { return }
            let next = filtered.indices.contains(index + step) ? filtered[index + step].id : nil
            return saveDraft { [filtered] in
                guard let next, let line = self.filtered.first(where: { $0.id == next }) ?? filtered.first(where: { $0.id == next }) else { return }
                playback.stand(at: line.start)
                correct(line)
                point(to: line.id)
            }
        }
        guard playback.hasPlace, let index = filtered.firstIndex(where: { $0.id == following.line }) else {
            if let first = following.firstSeen ?? filtered.first { playback.seek(to: first.start) }
            return
        }
        if filtered.indices.contains(index + step) { playback.seek(to: filtered[index + step].start) }
    }

    /// The page as the library's list knows it, until the file has been read: everything about the recording but its text.
    private var opening: LoadedEntry? {
        guard loadError == nil, let entry = listedEntry else { return nil }
        let audio = entry.audioDeletedAt == nil && AppModel.hasStoredAudio(entry) ? entry.manifest.audioFilename.map(entry.bundleURL.appendingPathComponent) : nil
        let transcript = Transcript(segments: [], language: entry.language, modelName: entry.modelName)
        return LoadedEntry(entry: entry, document: ParolaDocument(transcript: transcript, audioURL: audio, manifest: entry.manifest))
    }

    private var isRead: Bool { loaded != nil }

    private var title: String { readTitle ?? listedEntry.map(model.openings.name) ?? "" }

    private func hasWords(_ page: LoadedEntry) -> Bool { isRead ? !transcriptIsEmpty : !AppModel.hasNoWords(page.entry) }

    /// Whether the library's search found words in this recording and the page has still to go to them.
    private var searchLeadsHere: Bool { isRead ? isFromSearch : model.searchHits.opened?.entryID == entryID }

    private func open() async {
        do {
            let result = try await model.library.load(entryID)
            guard !Task.isCancelled else { return }
            model.markOpened(entryID)
            favorites = Set(result.entry.manifest.favoriteSegments)
            openNotes(of: result)
            lineEdits?.close()
            lineEdits = LineEdits(library: model.library, entryID: entryID)
            install(result)
            takesName = asksForName(result)
            recomputeFiltered()
            playback.load(
                audioURL: result.document.audioURL,
                transcript: result.document.transcript,
                of: entryID
            )
            if !playback.hasPlace, let left = model.places[entryID] {
                following.follows = false
                playback.stand(at: left)
            }
            showCitedLine()
            showFoundWords()
            offerPanel()
        } catch {
            loadError = FailureText.message(for: error)
        }
    }

    private func asksForName(_ page: LoadedEntry) -> Bool {
        Openings.ownName(of: page.entry) == nil && (Self.isUntranscribed(page.document) || model.coordinator.landed == entryID)
    }

    /// The recording was trimmed, or its original came back: every line, note and time on the page is another one.
    private func reopen(after plan: TrimPlan?) async {
        let place = playback.entryID == entryID ? playback.currentTime : 0
        endFinding()
        lineEdits?.forget()
        await open()
        if place > 0, let plan, playback.entryID == entryID { playback.seek(to: plan.time(of: place)) }
    }

    /// Notes just typed are cut with the rest, so they have to be in the library first.
    private func startTrimming() {
        if let reason = model.trimBlocker(for: entryID) {
            model.lastError = reason
            return
        }
        saveDraft {
            playback.pause()
            focusedNote = nil
            Task {
                await notes?.settled()
                trimming = true
            }
        }
    }

    /// A line still being corrected goes first: saved during the run, it would throw the new text away.
    private func askToTranscribeAgain() { saveDraft { confirmingTranscribeAgain = isRead } }

    private func jump(to chapter: Chapter) {
        playback.play(from: chapter.start)
        guard let segments = loaded?.document.transcript.segments,
              let line = ChapterPlacement.openings(chapters: [chapter], segments: segments).keys.first else { return }
        point(to: line)
    }

    private func showCitedLine() {
        guard let loaded, let cited = model.askLibrary.cited, cited.entryID == entryID else { return }
        model.askLibrary.cited = nil
        guard let line = cited.line(in: loaded.document.transcript.segments) else { return }
        stand(at: line)
        point(to: line.id)
    }

    private func showFoundWords() {
        guard let lines = loaded?.document.transcript.segments, let hit = model.searchHits.take(for: entryID), let line = hit.line(in: lines) else { return }
        guard let search = hit.search(in: lines) else {
            stand(at: line)
            return point(to: line.id)
        }
        if let line = lines.first(where: { $0.id == search.line }) { stand(at: line) }
        part = .transcript
        selectedSpeaker = nil
        isFromSearch = true
        callsAtSearch = playback.calls
        isFinding = true
        find.open(at: search.line)
        query = search.words
    }

    /// The player waits at the line, and where the recording was left is still where it was left.
    private func stand(at line: TranscriptSegment) {
        following.follows = false
        playback.stand(at: line.start)
    }

    /// Scrolls to the line and marks it for a moment.
    private func point(to line: TranscriptSegment.ID) {
        part = .transcript
        selectedSpeaker = nil
        citedLine = nil
        Task {
            // The lines are drawn first: a list can't scroll to one it doesn't have yet.
            try? await Task.sleep(for: .milliseconds(100))
            citedLine = line
            try? await Task.sleep(for: .seconds(3))
            if citedLine == line { citedLine = nil }
        }
    }

    private func content(_ loaded: LoadedEntry) -> some View {
        // The row's sound knows who speaks in it.
        let labels = isRead ? speakers : SoundPictures.Key(loaded.entry).flatMap(model.sounds.shown)?.labels
        let speakerCount = labels?.count
        let showSpeaker = Self.showsSpeakerLabels(speakerCount: speakerCount ?? 0)
        let hasPlayer = isRead ? playback.hasAudio : loaded.document.audioURL != nil
        let measure = hSize == .regular ? DS.Layout.readingMeasure(typeSize) : nil
        var header = TranscriptHeader(
            entry: loaded.entry,
            title: title,
            onTitle: startRenaming,
            nameField: (isRead ? takesName : asksForName(loaded)) ? nameField(for: listedEntry ?? loaded.entry) : nil,
            summary: part == .summary ? nil : (listedEntry ?? loaded.entry).shortSummary.map(SpeakerMentions(of: labels ?? []).drawn),
            labels: (listedEntry ?? loaded.entry).labels,
            onLabels: { showingLabels = true },
            missesWords: (loaded.entry.holdsLiveText || loaded.document.transcript.skippedAudio != nil) && model.coordinator.transcribingEntryID != entryID && !awaitsText,
            onTranscribe: loaded.document.audioURL == nil || model.coordinator.isOccupied ? nil : { askToTranscribeAgain() },
            transcript: loaded.document.transcript,
            speakerCount: speakerCount,
            speakers: speakers,
            onNameSpeaker: canEdit ? { speaker in
                namesEveryTurn = true
                namingLine = loaded.document.transcript.segments.first { $0.speaker == speaker }
            } : nil,
            selectedSpeaker: $selectedSpeaker,
            part: $part,
            openAside: { show(part: $0) }
        )
        // What is known before the text is read. The rest comes with the text, in its place under this.
        let standIn = header
        if isRead {
            header.showsSpeakerChips = showSpeaker && part == .transcript
            if !hasPanel {
                header.parts = parts(of: loaded)
            } else if panel == nil {
                header.asideParts = parts(of: loaded).filter { $0 != .transcript }
            }
        }
        return Group {
            if part == .summary {
                summaryPane(loaded, header: header, measure: measure, titleVisible: $titleVisible) { part = .transcript }
            } else if part == .notes, let notes {
                NotesPane(
                    header: header, draft: notes, focused: $focusedNote, writeRequest: writeRequest,
                    measure: measure, titleVisible: $titleVisible, delete: deleteNote
                )
            } else {
                transcript(loaded, header: header, standIn: standIn, showSpeaker: showSpeaker, measure: measure)
            }
        }
        .environment(\.speakerSlots, DS.speakerSlots(labels: speakers))
        .environment(\.shownTranslation, model.translations.shown(in: loaded.document.transcript, of: entryID))
        // Over the title it would hide what recording this is.
        .overlay(alignment: .bottom) {
            ZStack {
                if let note = lineEdits?.deletedNote {
                    DeletedBanner(id: note.id, text: String(localized: "Note deleted"), undo: { lineEdits?.undo() }, dismiss: { lineEdits?.dismissDeletedNote() })
                        .padding(.bottom, DS.Spacing.small)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DS.Motion.crossfade, value: lineEdits?.deletedNote)
        }
        .safeAreaInset(edge: .top) {
            if let running = model.runningPrompt, running.entryID == entryID {
                WorkCapsule(stop: { model.stopPrompt() }) { Text("Working on “\(running.name)”…") }
            } else if let run = model.translations.run, run.entryID == entryID {
                WorkCapsule(stop: { model.translations.stop() }) { TranslationProgress(run: run) }
            } else if model.writingEntryID == loaded.entry.id, !Self.isUntranscribed(loaded.document) {
                VStack(spacing: DS.Spacing.small) {
                    WorkCapsule(stop: { model.coordinator.cancelFileTranscription() }) {
                        RunWords(phase: model.coordinator.phase, progress: model.coordinator.progress)
                    }
                    if let note = model.backgroundRuns.foregroundOnlyNote ?? model.backgroundRuns.timeNote {
                        Text(verbatim: note)
                            .font(.footnote)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, DS.Spacing.medium)
                            .padding(.vertical, DS.Spacing.small)
                            .glassEffect(.regular, in: .rect(cornerRadius: DS.Radius.card))
                            .padding(.horizontal, DS.Layout.screenMargin)
                    }
                }
            } else if let step = model.speakerStep(for: entryID) {
                WorkCapsule(stop: { model.coordinator.speakers.stop(entryID) }) { SpeakerStepWords(step: step) }
            }
        }
        .safeAreaBar(edge: .bottom) {
            let finds = isFinding || !isRead && searchLeadsHere
            VStack(spacing: 0) {
                if finds {
                    FindBar(
                        query: isRead ? $query : .constant(model.searchHits.opened?.query ?? ""), find: find,
                        replace: canEdit ? { replaceFound(all: $0) } : nil, opensKeyboard: !searchLeadsHere,
                        undo: { lineEdits?.undo() }, close: endFinding
                    )
                        .transition(listensWhileFinding ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                }
                if finds, !listensWhileFinding {
                    EmptyView()
                } else if model.coordinator.takePhase.isBusy, !writingNeedsTheRoom {
                    TakeBar(replacesPlayer: hasPlayer, isBesideAnother: isBesideList, takesNotes: PadLayout.isPad && hSize == .regular).barBackdrop()
                } else if hasPlayer, !writingNeedsTheRoom {
                    PlayerBar(
                        audioURL: loaded.document.audioURL,
                        kind: EntrySourceKind(entry: loaded.entry),
                        favoriteTimes: loaded.document.transcript.segments.filter { favorites.contains($0.id) }.map(\.start),
                        speakerSpans: speakerSpans,
                        speakerSlots: DS.speakerSlots(labels: speakers),
                        chapters: chapters,
                        silences: silences,
                        onHold: { [following] in following.isPlayerHeld = $0 },
                        // The page of a recording without text draws its sound large.
                        showsSound: hasWords(loaded) || part != .transcript || vSize == .compact,
                        isReady: isRead,
                        expected: .init(time: model.places[entryID] ?? 0, duration: loaded.entry.durationSeconds ?? 0),
                        isLow: isLow
                    )
                    .barBackdrop()
                } else if let sync = model.iCloud, let sound = sync.soundsElsewhere[entryID], loaded.document.audioURL == nil, !writingNeedsTheRoom {
                    SoundInICloudBar(sound: sound, isOnTheWay: sync.soundsOnTheWay.contains(entryID)) { fetchSound(through: sync) }
                        .barBackdrop()
                }
            }
        }
        // Soft, the lines run behind the clock and through the bars.
        .scrollEdgeEffectStyle(.hard, for: [.top, .bottom])
        .animation(.easeInOut(duration: 0.25), value: isFinding)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { room = $0 }
        .onChange(of: find.targetMatchID) { _, _ in
            if listensWhileFinding { standAtMatch() }
        }
    }

    /// The on-screen keyboard leaves an iPad on its side no more height than a phone on its side has.
    private var isLow: Bool { PadLayout.isPad && room.height > 0 && room.height < 420 }

    /// Where there is room for both, what is found can be heard.
    private var listensWhileFinding: Bool { PadLayout.isPad && hSize == .regular && !isLow }

    /// The player goes along to what the library's search found, until somebody takes it elsewhere.
    private func standAtMatch() {
        guard isFromSearch, !playback.isPlaying, !listensWhileFinding || playback.calls == callsAtSearch,
              let line = filtered.first(where: { $0.id == find.targetMatchID }) else { return }
        stand(at: line)
    }

    /// A run in progress replaces every line, and one edited meanwhile would throw all of its work away.
    private var canEdit: Bool { !isBeingWritten }

    /// Not under a line that is being corrected: it could be the one an undo changes, and would take the typed words no more.
    private var canUndo: Bool { canEdit && lineDraft == nil }

    /// Whether something with a text field is open over the page or on it.
    private var hasFieldOpen: Bool {
        editingLine != nil || lineDraft != nil || namingLine != nil || focusedNote != nil || isFinding || renaming || ignoringPhrase != nil
            || showingChat || showingSpeakers || showingLabels || trimming || panel == .chat || panel == .speakers
    }

    // MARK: - Beside the text

    /// Notes and the summary are tabs on a phone, also on a wide one that lies on its side: it is too low for two columns of text.
    private var hasPanel: Bool { PadLayout.isPad && panelFits && !hasOnlyNotes }

    /// Draws this recording's voices in what a model wrote about it.
    private var mentions: SpeakerMentions { SpeakerMentions(of: speakers) }

    private func summaryPane(
        _ loaded: LoadedEntry, header: some View, measure: CGFloat?, titleVisible: Binding<Bool>, leave: @escaping () -> Void
    ) -> some View {
        SummaryPane(
            header: header, summary: Self.summary(of: loaded),
            isBeforeTrim: loaded.document.transcript.isStaleAfterTrim(.summary), title: title, mentions: mentions,
            isWriting: model.summaries.isWriting(entryID), failure: model.summaries.failures[entryID],
            measure: measure, titleVisible: titleVisible,
            write: model.intelligence.isOffered ? { model.summaries.start(for: entryID) } : nil,
            stop: {
                model.summaries.stop(entryID)
                if Self.summary(of: loaded) == nil { leave() }
            }
        )
    }

    private func panelContent(_ loaded: LoadedEntry) -> some View {
        VStack(spacing: 0) {
            PanelHead(close: panel == .speakers ? stopNaming : closePanel) {
                let offered = panels(of: loaded)
                if let shown = panel, shown != .speakers, offered.count > 1 {
                    SegmentSwitch(items: offered, title: \.title, selection: Binding(get: { shown }, set: openPanel))
                        .layoutPriority(1)
                } else if let panel {
                    Text(panel.title).accessibilityAddTraits(.isHeader)
                }
            } tools: {}
                .background(panel == .speakers ? Color(.systemGroupedBackground) : Color.clear, ignoresSafeAreaEdges: .top)
            Group {
                switch panel {
                case .summary: summaryPane(loaded, header: EmptyView(), measure: nil, titleVisible: .constant(false), leave: closePanel)
                case .chat: ChatSheet(entry: loaded.entry, transcript: loaded.document.transcript, mentions: mentions, close: closePanel).environment(model)
                case .notes:
                    if let notes {
                        NotesPane(header: EmptyView(), draft: notes, focused: $focusedNote, writeRequest: writeRequest, measure: nil, titleVisible: .constant(false), delete: deleteNote)
                    }
                case .speakers:
                    SpeakersSheet(
                        entryID: loaded.entry.id, transcript: loaded.document.transcript, drafts: $speakerDrafts, heard: $selectedSpeaker, edits: lineEdits, close: stopNaming
                    ) { named($0) }
                        .environment(model)
                case nil: EmptyView()
                }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func panels(of loaded: LoadedEntry) -> [PagePanel] {
        PagePanel.allCases.filter {
            switch $0 {
            case .summary: PadLayout.isPad && (panel == .summary || Self.summary(of: loaded) != nil || model.intelligence.isOffered && !transcriptIsEmpty)
            case .chat: panel == .chat || (model.intelligence.isOffered || hasChat) && !transcriptIsEmpty
            case .notes: PadLayout.isPad
            case .speakers: false
            }
        }
    }

    private func openPanel(_ shown: PagePanel) {
        if shown != .notes {
            focusedNote = nil
            // Asked for once: the notes would take the keyboard again when somebody comes back to read them.
            writeRequest = 0
        }
        withAnimation(DS.Motion.crossfade) { panel = shown }
        if PadLayout.isPad, shown != .speakers { model.pad.showsPanel = true }
    }

    private func closePanel() {
        focusedNote = nil
        writeRequest = 0
        withAnimation(DS.Motion.crossfade) { panel = nil }
        if PadLayout.isPad { model.pad.showsPanel = false }
    }

    /// What there is to read, and to write in where there is nothing.
    private func lastPanel(of loaded: LoadedEntry) -> PagePanel {
        notes?.isEmpty != false && Self.summary(of: loaded) != nil ? .summary : .notes
    }

    /// A recording with notes or a summary opens with them beside its text, unless somebody closed that panel.
    private func offerPanel() {
        guard hasPanel, panel == nil, part == .transcript, model.pad.showsPanel else { return }
        guard let loaded else {
            // Known before the text is read, so the title doesn't move when that comes.
            if listedEntry?.takeNotes.isEmpty == false { panel = .notes }
            return
        }
        if parts(of: loaded).count > 1 { panel = lastPanel(of: loaded) }
    }

    private func show(part shown: TranscriptPart) {
        guard hasPanel, let aside = shown.panel else { return part = shown }
        openPanel(aside)
    }

    private func showChat() {
        if panelFits { openPanel(.chat) } else { showingChat = true }
    }

    private func nameSpeakers() {
        if hasPanel { openPanel(.speakers) } else { showingSpeakers = true }
    }

    /// New labels would put a name on another voice than the one it was meant for, so they wait until the names are given.
    private var isNaming: Bool { namingLine != nil || showingSpeakers || panel == .speakers }

    /// As a window folds, the sheet goes and comes back under someone who types.
    private func namesClosed() { if !showingSpeakers, panel != .speakers { speakerDrafts = SpeakerNameDrafts() } }

    private func stopNaming() {
        speakerDrafts = SpeakerNameDrafts()
        selectedSpeaker = nil
        withAnimation(DS.Motion.crossfade) { panel = nil }
        offerPanel()
    }

    /// The window was made wider or narrower: what was beside the text goes where it is in a window of this width. One who reads goes on reading, one who types goes on typing.
    private func movePanel(isBeside: Bool) {
        // Asked for once, a new line would take the keyboard again in each place the notes come to.
        writeRequest = 0
        if isBeside {
            if showingChat {
                showingChat = false
                panel = .chat
            } else if PadLayout.isPad, showingSpeakers {
                showingSpeakers = false
                panel = .speakers
            } else if hasPanel, let aside = part.panel {
                let note = focusedNote
                part = .transcript
                panel = aside
                keepWriting(note)
            } else if part == .transcript, let before = panelBefore {
                panel = before
            } else {
                offerPanel()
            }
            panelBefore = nil
        } else if let open = panel {
            let note = focusedNote, isAsking = model.menu.isTyping || !model.chats[entryID].draft.isEmpty
            panel = nil
            panelBefore = open
            switch open {
            case .notes where note != nil:
                part = .notes
                keepWriting(note)
            case .chat: showingChat = isAsking || !PadLayout.isPad
            case .speakers: showingSpeakers = true
            case .notes, .summary: break
            }
            // Open in a sheet, it goes back beside the text from there, unless somebody closes it first.
            if showingChat || showingSpeakers { panelBefore = nil }
        }
    }

    /// The same line in another place on the screen is another field.
    private func keepWriting(_ note: TakeNote.ID?) {
        guard let note else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(100))
            focusedNote = note
        }
    }

    /// The keyboard leaves too little height for the player and a line of notes both.
    private var writingNeedsTheRoom: Bool {
        focusedNote != nil && (vSize == .compact || typeSize.isAccessibilitySize || isLow && room.width < 440)
    }

    private func transcript(
        _ loaded: LoadedEntry, header: TranscriptHeader, standIn: TranscriptHeader, showSpeaker: Bool, measure: CGFloat?
    ) -> some View {
        TranscriptScrollView(
            header: header,
            standIn: standIn,
            segments: filtered,
            heads: heads,
            isRead: isRead,
            isEmpty: transcriptIsEmpty,
            withoutText: withoutText(loaded),
            showSpeaker: showSpeaker,
            search: find.applied,
            matchingSet: find.matchSet,
            placeInTarget: isFinding ? find.currentPlaceInLine : nil,
            targetMatchID: isFinding ? find.targetMatchID : citedLine,
            citedLine: citedLine,
            opensAtTarget: isFinding && find.isOpening,
            waitsForTarget: searchLeadsHere,
            following: following,
            showsWayBack: isRead && playback.hasAudio && !isFinding && lineDraft == nil,
            favorites: favorites,
            notes: loaded.entry.segmentNotes,
            measure: measure,
            titleVisible: $titleVisible,
            draft: lineDraft,
            draftActions: LineFieldActions(save: { saveDraft() }, leave: { lineDraft = nil }, split: splitDraft),
            onEdit: canEdit ? { correct($0) } : nil,
            // With one speaker's lines on the page, the one above may not be the one before it.
            onJoin: canEdit && selectedSpeaker == nil ? { join($0) } : nil,
            onPlay: playback.hasAudio && !model.coordinator.hasTake ? { playback.play(from: $0.start) } : nil,
            onShare: { sharingFrom = $0 },
            onToggleFavorite: toggleFavorite,
            onRenameSpeaker: canEdit ? { line in
                guard line.speaker != nil else { return nameSpeakers() }
                namesEveryTurn = false
                namingLine = line
            } : nil,
            onIgnorePhrase: { ignoringPhrase = $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        )
    }

    private func withoutText(_ loaded: LoadedEntry) -> RecordingWithoutText? {
        guard transcriptIsEmpty, let media = loaded.document.audioURL else { return nil }
        let coordinator = model.coordinator
        let text: RecordingWithoutText.TextState = !Self.isUntranscribed(loaded.document) ? .nothingHeard
            : model.writingEntryID == entryID || awaitsText ? .written
            : model.textIsComing(for: entryID) ? .waiting : .missing
        return RecordingWithoutText(
            media: media, kind: EntrySourceKind(entry: loaded.entry), text: text, language: toldLanguage(of: loaded.document.transcript), failure: coordinator.transcriptionFailure(of: entryID),
            canTranscribe: !coordinator.isOccupied || coordinator.isModelInstalled(model.settings.modelName),
            onTranscribe: { transcribe(loaded) }
        )
    }

    /// Chosen by hand, where it may be the wrong one.
    private func toldLanguage(of transcript: Transcript) -> String? {
        transcript.isLanguageConfirmed != nil || model.settings.runLanguage == transcript.language ? transcript.language : nil
    }

    private func nameField(for entry: LibraryEntry) -> NameField {
        let isUnnamed = Openings.ownName(of: entry) == nil
        return NameField(goesBy: model.openings.name(of: entry), name: isUnnamed ? nil : title) { rename(to: $0) }
    }

    @ToolbarContentBuilder
    private func toolbarContent(_ loaded: LoadedEntry) -> some ToolbarContent {
        ToolbarItem(placement: .principal) {
            // Beside four buttons only a short title has room, and one cut to a word or two says nothing.
            ViewThatFits(in: .horizontal) {
                Text(title).font(.headline).lineLimit(1).fixedSize()
                Color.clear.frame(width: 1, height: 1)
            }
                .opacity(titleVisible ? 1 : 0)
                // Until then the header has it.
                .accessibilityHidden(!titleVisible)
                .animation(.easeOut(duration: 0.2), value: titleVisible)
        }
        if hasWords(loaded) {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if model.intelligence.isOffered { promptMenu(loaded) }
                if model.intelligence.isOffered || hasChat {
                    Button { if panel == .chat { closePanel() } else { showChat() } } label: {
                        Image(systemName: "bubble.left.and.text.bubble.right")
                    }
                    .disabled(!isRead)
                    .accessibilityLabel(Text("Chat"))
                }
            }
        }
        let formats = ShareFormat.offered(for: listedEntry ?? loaded.entry, hasWords: hasWords(loaded))
        if !formats.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                ShareMenu(formats: formats, share: { format in
                    sharing.share(format, of: entryID, from: model.library) { model.lastError = FailureText.message(for: $0) }
                }, sharePart: !isRead || transcriptIsEmpty ? nil : { sharingFrom = following.firstSeen ?? filtered.first }) {
                    ShareSymbol(isSlow: sharing.isSlow)
                }
                .accessibilityLabel(Text("Share"))
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            moreMenu(loaded).disabled(!isRead)
        }
    }

    private var isBeingWritten: Bool { model.coordinator.transcribingEntryID == entryID || awaitsText }

    private func promptMenu(_ loaded: LoadedEntry) -> some View {
        Menu {
            Button("Summarize", systemImage: "text.quote") { summarize(loaded) }
            Divider()
            prompts(.often, on: loaded)
            Button("YouTube Chapters", systemImage: "list.number") {
                model.generateYouTubeChapters(for: loaded.document.transcript, of: entryID)
            }
            Divider()
            Menu("Rewrite", systemImage: "pencil.line") { prompts(.rewrite, on: loaded) }
            Menu("Translate", systemImage: "translate") {
                Button("Line by Line…", systemImage: "text.line.first.and.arrowtriangle.forward", action: chooseLanguage)
                    .disabled(isBeingWritten)
                Divider()
                prompts(.translate, on: loaded)
            }
            Menu("More", systemImage: "ellipsis") { prompts(.more, on: loaded) }
        } label: {
            if let running = model.runningPrompt, running.entryID != entryID {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: "sparkles")
            }
        }
        .disabled(model.isRunningPrompt || !isRead)
        .accessibilityLabel(Text("Prompts"))
    }

    private func prompts(_ group: PromptGroup, on loaded: LoadedEntry) -> some View {
        ForEach(group.prompts) { prompt in
            Button(prompt.displayName(), systemImage: prompt.symbol) {
                model.runPrompt(prompt, on: loaded.document.transcript, of: entryID)
            }
        }
    }

    /// What is done most, side by side at the head of the menu.
    @ViewBuilder
    private var quickActions: some View {
        let note = Button {
            show(part: .notes)
            writeRequest += 1
        } label: { Label("Note", systemImage: "note.text.badge.plus") }
            .accessibilityLabel(Text("Add Note"))
        if transcriptIsEmpty {
            note
        } else {
            ControlGroup {
                Button {
                    part = .transcript
                    isFinding = true
                } label: { Label("Find", systemImage: "magnifyingglass") }
                    .accessibilityLabel(Text("Find in Transcript"))
                Button { UIPasteboard.general.string = shareText } label: { Label("Copy", systemImage: "doc.on.doc") }
                    .accessibilityLabel(Text("Copy Transcript"))
                    .disabled(shareText.isEmpty)
                note
            }
        }
    }

    @ViewBuilder
    private func speakersMenu(_ loaded: LoadedEntry) -> some View {
        let canDetect = loaded.document.audioURL != nil && !transcriptIsEmpty
        if !speakers.isEmpty, canDetect {
            Menu {
                Button(action: nameSpeakers) { Label("Names…", systemImage: "person.text.rectangle") }.disabled(!canEdit)
                DetectSpeakersMenu(isAgain: true, detect: detectSpeakers).disabled(detectingIsHeld)
            } label: {
                Label("Speakers", systemImage: "person.2")
            }
        } else if !speakers.isEmpty {
            Button(action: nameSpeakers) { Label("Speakers…", systemImage: "person.2") }.disabled(!canEdit)
        } else if canDetect {
            DetectSpeakersMenu(isAgain: false, detect: detectSpeakers).disabled(detectingIsHeld)
        }
    }

    private var detectingIsHeld: Bool {
        model.coordinator.transcribingEntryID == entryID || model.speakerStep(for: entryID) != nil || model.trims.isBusy(entryID)
    }

    /// What is done to the sound, and to the words made from it.
    @ViewBuilder
    private func audioMenu(_ loaded: LoadedEntry) -> some View {
        if loaded.document.audioURL != nil {
            Menu {
                Button(action: startTrimming) { Label("Trim Audio…", systemImage: "scissors") }
                if !Self.isUntranscribed(loaded.document) {
                    Button(action: askToTranscribeAgain) { Label("Transcribe Again", systemImage: "waveform") }
                        .disabled(model.coordinator.isOccupied || model.translations.run?.entryID == entryID)
                }
                if model.canDeleteAudio(of: listedEntry ?? loaded.entry) {
                    Divider()
                    Button(role: .destructive) { confirmingAudioDelete = true } label: {
                        Label("Delete Audio…", systemImage: "speaker.slash")
                    }
                }
            } label: {
                Label("Audio", systemImage: "waveform")
            }
        }
    }

    private func moreMenu(_ loaded: LoadedEntry) -> some View {
        Menu {
            quickActions
            if let lineEdits, lineEdits.canUndo, lineDraft == nil {
                Button { lineEdits.undo() } label: { Label("Undo Edit", systemImage: "arrow.uturn.backward") }
            }
            if !transcriptIsEmpty {
                TranslationMenu(entryID: entryID, transcript: loaded.document.transcript, choose: chooseLanguage)
                    .disabled(isBeingWritten)
            }
            ListeningMenu(hasLines: !transcriptIsEmpty, chapters: chapters) { showingChapters = true }
            Divider()
            Button(action: startRenaming) { Label("Rename…", systemImage: "pencil") }
            Button { showingLabels = true } label: { Label("Labels…", systemImage: "tag") }
            speakersMenu(loaded)
            Divider()
            audioMenu(loaded)
            Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(Text("More"))
    }

    private static func deleteQuestion(about entry: LibraryEntry) -> Text {
        LibraryRowFormat.spokenDuration(entry.durationSeconds).map { Text("Delete this recording of \($0)?") } ?? Text("Delete this recording?")
    }

    static let playbackRates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    static func rateLabel(_ rate: Float) -> String {
        "\(rate.formatted(.number.precision(.fractionLength(0...2))))×"
    }

    static func isUntranscribed(_ document: ParolaDocument) -> Bool {
        let transcript = document.transcript
        return transcript.segments.isEmpty && transcript.modelName.isEmpty && document.audioURL != nil
    }

    private func transcribe(_ loaded: LoadedEntry) {
        guard let audio = loaded.document.audioURL else { return }
        if model.coordinator.isOccupied, Self.isUntranscribed(loaded.document) {
            model.coordinator.waitsForText(entryID)
            // The round under way may have passed it already.
            _ = model.coordinator.transcribeReturnedTakes()
            return
        }
        Task {
            // Labels that land after this would count as an edit, and the new text would be thrown away for them.
            await model.coordinator.speakers.makeWay()
            do {
                let edits = try await model.library.edits(of: entryID)
                let replaced = await model.coordinator.transcribeEntry(entryID, audio: audio, replacing: edits)
                guard !replaced, !Self.isUntranscribed(loaded.document) else { return }
                if let failure = model.coordinator.transcriptionFailure(of: entryID) {
                    model.lastError = failure
                } else if try await model.library.edits(of: entryID) != edits {
                    throw LibraryStore.LibraryError.staleContent(entryID)
                }
            } catch {
                model.lastError = FailureText.message(for: error)
            }
        }
    }

    private func detectSpeakers(_ people: Int?) {
        // Its labels would wait for an open panel, and nobody would know why.
        if panel == .speakers, speakerDrafts.renames.isEmpty { stopNaming() }
        if speakers.contains(where: LibraryPeople.isGiven) {
            speakerQuestion = SpeakerQuestion(people: people)
        } else {
            model.coordinator.speakers.ask(for: entryID, people: people)
        }
    }

    private var listedEntry: LibraryEntry? {
        model.libraryEntries.first { $0.id == entryID }
    }

    /// Another transcript's result waits for that transcript's own page.
    private var promptOutput: Binding<AppModel.PromptOutput?> {
        Binding(
            get: { model.promptOutputs[entryID] },
            set: { if $0 == nil { model.promptOutputs[entryID] = nil } }
        )
    }

    private var listedAudioDeletedAt: Date? { model.audioDeletions[entryID] ?? listedEntry?.audioDeletedAt }

    private func deleteAudio() {
        playback.pause()
        Task {
            guard await model.deleteAudio(of: entryID) != nil else { return }
            await reload()
        }
    }

    private func fetchSound(through sync: ICloudSync) {
        Task {
            do {
                try await sync.fetchSound(of: entryID)
                await reload()
            } catch {
                model.lastError = FailureText.message(for: error)
            }
        }
    }

    private func reload() async {
        guard let reloaded = try? await model.library.load(entryID), let before = loaded?.document else { return }
        favorites = Set(reloaded.entry.manifest.favoriteSegments)
        install(reloaded)
        recomputeFiltered()
        let after = reloaded.document
        guard playback.entryID == entryID else { return }
        if after.audioURL != before.audioURL {
            playback.keepPlace()
            playback.load(audioURL: after.audioURL, transcript: after.transcript, of: entryID)
        } else if after.transcript.segments != before.transcript.segments {
            playback.reindex(after.transcript)
        }
    }

    // MARK: - Correcting on the page

    /// Where the line stands, with the ones around it in view, or in a sheet where the window is narrow.
    private func correct(_ line: TranscriptSegment) {
        guard lineDraft?.line.id != line.id else { return }
        saveDraft {
            guard PadLayout.isPad, hSize == .regular else { return editingLine = line }
            playback.pause()
            find.replaced = nil
            lineDraft = LineDraft(line: self.filtered.first { $0.id == line.id } ?? line)
        }
    }

    /// The words go into the library, and then `next`. Until they are there, they stay in the field.
    private func saveDraft(then next: @escaping () -> Void = {}) {
        guard let draft = lineDraft, draft.hasChanges else {
            lineDraft = nil
            return next()
        }
        // An empty line asks before it leaves the transcript.
        guard !draft.words.isEmpty else { return goOnInSheet(draft) }
        guard !draft.isSaving else { return }
        draft.isSaving = true
        let words = draft.words
        Task {
            let isSaved = await editInSheet { try await $0.reword(draft.line, to: words) }
            draft.isSaving = false
            guard isSaved, lineDraft === draft, draft.isDone(with: words, as: filtered.first { $0.id == draft.line.id }) else { return }
            lineDraft = nil
            next()
        }
    }

    private func splitDraft(_ cut: LineCut) {
        guard let draft = lineDraft, !draft.isSaving else { return }
        guard speakers.isEmpty else { return goOnInSheet(draft, cut: cut) }
        draft.isSaving = true
        Task {
            let isSaved = await editInSheet { try await $0.split(draft.line, head: cut.head, tail: cut.tail, speaker: nil) }
            draft.isSaving = false
            if isSaved, lineDraft === draft { lineDraft = nil }
        }
    }

    private func goOnInSheet(_ draft: LineDraft, cut: LineCut? = nil) {
        sheetStart = (draft.text, cut)
        lineDraft = nil
        editingLine = draft.line
    }

    /// The page closes over a line that is being corrected: what was typed counts.
    private func keepDraft() {
        guard let draft = lineDraft, draft.hasChanges, !draft.words.isEmpty, !draft.isSaving, let lineEdits else { return }
        lineDraft = nil
        Task { [model] in
            if let failure = await draft.keep(in: lineEdits) { model.lastError = failure } else { model.entryEditEnded(nil) }
        }
    }

    /// An edit made in the sheet: if it isn't in the library, the message comes up over the sheet, which keeps the words.
    private func editInSheet(_ change: (LineEdits) async throws -> Void) async -> Bool {
        await edit(whenChanged: String(localized: "This line has changed since you opened it. Copy your words before you close the sheet."), change)
    }

    /// Whether the edit is in the library.
    private func edit(whenChanged warning: String, _ change: (LineEdits) async throws -> Void) async -> Bool {
        guard let lineEdits else { return false }
        find.replaced = nil
        do {
            try await change(lineEdits)
        } catch LibraryStore.LibraryError.staleContent(_) {
            model.lastError = warning
            return false
        } catch {
            model.lastError = FailureText.message(for: error)
            return false
        }
        await linesChanged(nil)
        return true
    }

    private func linesChanged(_ failure: (any Error)?) async {
        await reload()
        model.entryEditEnded(failure)
    }

    private func deleteNote(_ id: TakeNote.ID) {
        find.replaced = nil
        if let notes { lineEdits?.deleteNote(id, from: notes) }
    }

    /// The Undo in the find bar would take back this name now, and not the words it stands beside.
    private func named(_ transcript: Transcript) {
        find.replaced = nil
        show(transcript)
    }

    private func startRenaming() {
        guard let entry = listedEntry ?? loaded?.entry else { return }
        renameText = Openings.ownName(of: entry) ?? ""
        renaming = true
    }

    private func rename(to name: String) {
        Task {
            await model.renameEntry(entryID, to: name)
            guard let reloaded = try? await model.library.load(entryID), reloaded.entry.id == loaded?.entry.id else { return }
            install(reloaded)
        }
    }

    /// An entry that holds nothing else opens on its notes.
    private func openNotes(of opened: LoadedEntry) {
        notes?.leave()
        notes = NotesDraft(
            library: model.library, entry: opened.entry, now: { [playback] in playback.currentTime },
            saved: { [weak model] in model?.entryEditEnded($0) }
        )
        writeRequest = 0
        let notesAlone = !opened.entry.takeNotes.isEmpty && opened.document.audioURL == nil && AppModel.hasNoWords(opened.entry)
        hasOnlyNotes = notesAlone
        if notesAlone { panel = nil }
        panelBefore = nil
        part = notesAlone ? .notes : .transcript
    }

    /// The one there is, or a new one.
    private func summarize(_ loaded: LoadedEntry) {
        if Self.summary(of: loaded) == nil { model.summaries.start(for: entryID) }
        show(part: .summary)
    }

    private static func summary(of loaded: LoadedEntry) -> Summary? {
        loaded.document.transcript.summary.flatMap { $0.isBlank ? nil : $0 }
    }

    private var hasChat: Bool { loaded?.document.transcript.chatHistory?.isEmpty == false }

    /// A part stays while it is on screen, even with nothing in it yet.
    private func parts(of loaded: LoadedEntry) -> [TranscriptPart] {
        let summarized = Self.summary(of: loaded) != nil || model.summaries.isWriting(entryID) || model.summaries.failures[entryID] != nil
        return TranscriptPart.allCases.filter {
            switch $0 {
            case .transcript: true
            case .summary: summarized || part == .summary
            case .notes: notes?.isEmpty == false || part == .notes
            }
        }
    }

    private func chooseLanguage() {
        part = .transcript
        showingLanguages = true
    }

    private func endFinding() {
        // The text isn't here yet: forgetting the words keeps it from opening at them.
        guard isRead else { return _ = model.searchHits.take(for: entryID) }
        standAtMatch()
        isFromSearch = false
        query = ""
        isFinding = false
        find.replaced = nil
    }

    /// What is typed in a line on the page is saved before the page changes it, here and in a join: afterwards the line would be another one, and refuse the words.
    private func replaceFound(all: Bool) {
        saveDraft {
            guard !isEditing, let step = find.replacing(all: all) else { return }
            Task {
                if !step.lines.isEmpty {
                    guard await change({ try await $0.replace(step.lines, all: all) }) else { return }
                }
                find.replaced(step)
            }
        }
    }

    private func join(_ line: TranscriptSegment) {
        saveDraft {
            guard !isEditing, let lines = loaded?.document.transcript.segments,
                  let index = lines.firstIndex(where: { $0.id == line.id }), index > 0 else { return }
            Task { await change { try await $0.join(line, to: lines[index - 1]) } }
        }
    }

    /// An edit made on the page itself: where the text is another by now, the page shows it and says that nothing was changed.
    @discardableResult
    private func change(_ make: (LineEdits) async throws -> Void) async -> Bool {
        isEditing = true
        defer { isEditing = false }
        let isMade = await edit(whenChanged: String(localized: "This transcript has changed, so your edit wasn't made. Look at the text and try again."), make)
        if !isMade { await reload() }
        return isMade
    }

    private func toggleFavorite(_ segmentID: Int) {
        let makeFavorite = !favorites.contains(segmentID)
        if makeFavorite { favorites.insert(segmentID) } else { favorites.remove(segmentID) }
        Task {
            do {
                try await model.library.setSegmentFavorite(makeFavorite, segmentID: segmentID, for: entryID)
            } catch {
                if makeFavorite { favorites.remove(segmentID) } else { favorites.insert(segmentID) }
                model.lastError = FailureText.message(for: error)
            }
        }
    }

    /// The transcript as the library holds it after a chat or a rename of its speakers.
    private func show(_ transcript: Transcript) {
        guard let entry = loaded else { return }
        let document = ParolaDocument(transcript: transcript, audioURL: entry.document.audioURL, manifest: entry.document.manifest)
        loaded = LoadedEntry(entry: entry.entry, document: document)
        transcriptChanged(to: transcript)
        recomputeFiltered()
    }

    private func install(_ entry: LoadedEntry) {
        loaded = entry
        readTitle = Openings.name(of: entry.entry, saying: entry.document.transcript)
        transcriptChanged(to: entry.document.transcript)
    }

    private func transcriptChanged(to transcript: Transcript) {
        let spans = SpeakerTimeline.spans(of: transcript.segments)
        if spans != speakerSpans { speakerSpans = spans }
        chapters = transcript.chapterList
        silences = SilenceSkip.gaps(in: transcript.segments, duration: transcript.durationSeconds ?? 0)
        shareTextTask?.cancel()
        shareTextTask = Task {
            let text = await Task.detached(priority: .userInitiated) { TranscriptParagraphRule.plainText(of: transcript, speakerWords: .app) }.value
            guard !Task.isCancelled else { return }
            shareText = text
        }
    }

    private func recomputeFiltered(resetsPosition: Bool = false) {
        guard let transcript = loaded?.document.transcript else {
            speakers = []
            filtered = []
            transcriptIsEmpty = false
            find.linesChanged([], resetsPosition: resetsPosition)
            return
        }
        speakers = transcript.uniqueSpeakers
        let speaker = Self.speakerFilter(selectedSpeaker, among: speakers)
        if speaker != selectedSpeaker { selectedSpeaker = speaker }
        transcriptIsEmpty = !transcript.segments.contains { !Self.displayText($0.text).isEmpty }
        filtered = Self.visibleSegments(transcript.segments, speaker: speaker)
        heads = LineHead.heads(
            of: speaker == nil ? filtered : Self.visibleSegments(transcript.segments, speaker: nil),
            showsSpeakers: Self.showsSpeakerLabels(speakerCount: speakers.count), chapters: transcript.chapterList
        )
        following.show(filtered)
        find.linesChanged(filtered, resetsPosition: resetsPosition)
        // Its line is not on the page any more, and the words would be nowhere to be seen.
        if let draft = lineDraft, !draft.isSaving, !filtered.contains(where: { $0.id == draft.line.id }) {
            if draft.hasChanges { goOnInSheet(draft) } else { lineDraft = nil }
        }
    }

    static func visibleSegments(_ segments: [TranscriptSegment], speaker: String?) -> [TranscriptSegment] {
        segments.filter { segment in
            guard !segment.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            guard let speaker else { return true }
            return segment.speaker == speaker
        }
    }

    static func showsSpeakerLabels(speakerCount: Int) -> Bool { speakerCount >= 2 }

    /// The filter goes with its speaker, and with the chips that would clear it.
    static func speakerFilter(_ speaker: String?, among speakers: [String]) -> String? {
        showsSpeakerLabels(speakerCount: speakers.count) ? speaker.flatMap { speakers.contains($0) ? $0 : nil } : nil
    }

    static func displayText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func segmentTimecode(_ start: Double) -> String {
        ClockTime.string(start)
    }

    static func speakerLabel(for speaker: String?) -> String? {
        TranscriptParagraphRule.speakerLabel(for: speaker)
    }
}

/// The built-in prompts by what they do to a transcript. The two made for dictating code and requests are of no use on one.
private enum PromptGroup: CaseIterable {
    case often, rewrite, translate, more

    private var names: [String] {
        switch self {
        case .often: ["Action items", "Follow-up email", "Highlight key points", "Bullet points"]
        case .rewrite: ["Cleanup", "Split into paragraphs", "Concise", "Paraphrase", "Professional tone", "Casual", "Note"]
        case .translate: ["Translate to English", "Translate to Italian"]
        case .more: []
        }
    }

    var prompts: [Prompt] {
        guard self == .more else { return names.compactMap { name in Prompt.builtIns.first { $0.name == name } } }
        let placed = Set(Self.allCases.flatMap(\.names) + ["Code comment", "Assistant"])
        return Prompt.builtIns.filter { !placed.contains($0.name) }
    }
}

enum TranscriptPart: CaseIterable {
    case transcript, summary, notes

    var title: LocalizedStringResource {
        switch self {
        case .transcript: "Transcript"
        case .summary: "Summary"
        case .notes: "Notes"
        }
    }

    /// Where it stands with the text in view.
    var panel: PagePanel? {
        switch self {
        case .transcript: nil
        case .summary: .summary
        case .notes: .notes
        }
    }
}

/// What can stand beside a recording's text.
enum PagePanel: CaseIterable {
    case summary, chat, notes, speakers

    var title: LocalizedStringResource {
        switch self {
        case .summary: "Summary"
        case .chat: "Chat"
        case .notes: "Notes"
        case .speakers: "Speakers"
        }
    }
}

private struct TranscriptHeader: View {
    let entry: LibraryEntry
    let title: String
    let onTitle: () -> Void
    let nameField: NameField?
    /// The line Apple Intelligence wrote with the title.
    let summary: String?
    let labels: [String]
    let onLabels: () -> Void
    /// A take whose run over the whole audio never came to an end.
    let missesWords: Bool
    let onTranscribe: (() -> Void)?
    let transcript: Transcript
    /// Nil until it is known; what stands beside it in the facts waits for it.
    let speakerCount: Int?
    let speakers: [String]
    /// Nil while the text is written again.
    let onNameSpeaker: ((String) -> Void)?
    @Binding var selectedSpeaker: String?
    @Binding var part: TranscriptPart
    let openAside: (TranscriptPart) -> Void
    var showsSpeakerChips = false
    var parts: [TranscriptPart] = []
    /// What there is besides the text while it isn't on screen, and opens beside it.
    var asideParts: [TranscriptPart] = []
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            if let nameField {
                nameField
            } else {
                Button(action: onTitle) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .tracking(-0.3)
                        .lineLimit(typeSize.isAccessibilitySize ? 6 : 3)
                        .multilineTextAlignment(.leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint(Text("Rename"))
            }
            facts
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let summary, !summary.isEmpty {
                Text(verbatim: summary)
                    .font(.subheadline)
                    .padding(.top, DS.Spacing.tight)
            }
            if !labels.isEmpty {
                Button(action: onLabels) {
                    LabelNames(names: labels)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // A finger's height to tap, a line's height to look at.
                .padding(.vertical, -DS.Spacing.regular)
                .padding(.top, DS.Spacing.tight)
            }
            if let deleted = entry.audioDeletedAt {
                Label(AppModel.audioDeletedNote(on: deleted), systemImage: "speaker.slash")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.top, DS.Spacing.tight)
            }
            TrimmedNote(entry: entry)
            if missesWords {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.small) { missingWordsLine }
                    VStack(alignment: .leading, spacing: 0) { missingWordsLine }
                }
                .font(.footnote)
            }
            SpeakersNote(entry: entry, transcript: transcript)
            if part == .transcript { TranslationNote(entryID: entry.id, translation: transcript.translation) }
            if parts.count > 1 {
                SegmentSwitch(items: parts, title: \.title, selection: $part)
                    .padding(.top, DS.Spacing.small)
            }
            if !asideParts.isEmpty {
                HStack(spacing: DS.Spacing.small) {
                    ForEach(asideParts, id: \.self) { aside in
                        Button { openAside(aside) } label: { Text(aside.title) }.quietButton()
                    }
                }
                .padding(.top, DS.Spacing.small)
            }
            if showsSpeakerChips {
                SpeakerChipRow(speakers: speakers, selection: $selectedSpeaker, name: onNameSpeaker)
                    .padding(.top, DS.Spacing.small)
                    .padding(.horizontal, -DS.Layout.screenMargin)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, DS.Spacing.small)
    }

    @ViewBuilder
    private var missingWordsLine: some View {
        Text("Part of this recording isn't transcribed.")
            .foregroundStyle(.secondary)
        if let onTranscribe {
            Button(action: onTranscribe) {
                Text("Transcribe Again")
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }

    /// In one line where it fits, else when and how long over who and in what language. In the largest sizes a phone gives each fact its own line.
    @ViewBuilder
    private var facts: some View {
        let when = [AppFormat.longDateAndTime(entry.createdAt), LibraryRowFormat.duration(entry.durationSeconds)].compactMap(\.self)
        let who = speakerCount.map { count in
            [count >= 2 ? String(localized: "\(count) speakers") : nil, LanguageDisplay.name(for: entry.language)].compactMap(\.self)
        } ?? []
        let inOne = (when + who).joined(separator: " · "), inTwo = [when, who].filter { !$0.isEmpty }.map { $0.joined(separator: " · ") }.joined(separator: "\n")
        let apart = Text(verbatim: (when + who).joined(separator: "\n"))
        if !typeSize.isAccessibilitySize {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: inOne).lineLimit(1)
                Text(verbatim: inTwo)
            }
        } else if PadLayout.isPad {
            ViewThatFits(in: .horizontal) {
                Text(verbatim: inOne).lineLimit(1)
                Text(verbatim: inTwo).fixedSize()
                apart
            }
        } else {
            apart
        }
    }
}

extension EnvironmentValues {
    @Entry var speakerSlots: [String: Int] = [:]
}

private struct SpeakerChipRow: View {
    let speakers: [String]
    @Binding var selection: String?
    let name: ((String) -> Void)?
    @Environment(\.speakerSlots) private var slots

    var body: some View {
        FilterChipRow(
            items: speakers.map { .init(value: $0, title: SpeakerWords.app.drawn($0), tint: DS.speakerColor(for: $0, slots: slots)) },
            menuTitle: "Speaker",
            clearHint: "Shows what everyone says",
            margin: DS.Layout.screenMargin,
            naming: { speaker in LibraryPeople.isGiven(speaker) ? nil : name.map { name in { name(speaker) } } },
            selection: $selection
        )
    }
}

/// Work on the page under it, with a way to end it.
private struct WorkCapsule<Words: View>: View {
    let stop: () -> Void
    @ViewBuilder let words: Words

    var body: some View {
        HStack(spacing: DS.Spacing.regular) {
            ProgressView().controlSize(.small)
            words.font(.subheadline).monospacedDigit()
            Button("Stop", action: stop).quietButton()
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.leading, DS.Spacing.medium)
        .padding(.trailing, DS.Spacing.snug)
        .padding(.vertical, DS.Spacing.snug)
        .glassEffect(.regular, in: .capsule)
    }
}

private struct TranscriptScrollView<Header: View>: View {
    let header: Header
    /// Stands in for a page that opens at a target, until that is found.
    let standIn: Header
    let segments: [TranscriptSegment]
    let heads: [TranscriptSegment.ID: LineHead]
    /// False until the recording's file has been read: the header then stands alone.
    let isRead: Bool
    let isEmpty: Bool
    let withoutText: RecordingWithoutText?
    let showSpeaker: Bool
    let search: TranscriptFind.Search
    let matchingSet: Set<TranscriptSegment.ID>
    /// Which of the matches in the target's line is the current one.
    let placeInTarget: Int?
    let targetMatchID: TranscriptSegment.ID?
    let citedLine: TranscriptSegment.ID?
    /// The page opened at the target, and is there without a ride.
    let opensAtTarget: Bool
    /// The page is about to open at a target.
    let waitsForTarget: Bool
    let following: PageFollowing
    /// Whether the player is there to go on with.
    let showsWayBack: Bool
    let favorites: Set<Int>
    let notes: [String: String]
    let measure: CGFloat?
    @Binding var titleVisible: Bool
    let draft: LineDraft?
    let draftActions: LineFieldActions
    /// Nil while the lines can't be edited.
    let onEdit: ((TranscriptSegment) -> Void)?
    let onJoin: ((TranscriptSegment) -> Void)?
    /// Nil where nothing can be heard: without the sound, or while Parola records.
    let onPlay: ((TranscriptSegment) -> Void)?
    let onShare: (TranscriptSegment) -> Void
    let onToggleFavorite: (Int) -> Void
    let onRenameSpeaker: ((TranscriptSegment) -> Void)?
    let onIgnorePhrase: (String) -> Void
    @Environment(PlaybackController.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasArrived = false
    @State private var height: CGFloat = 0

    private var isOnItsWay: Bool { waitsForTarget && !hasArrived }

    private func column(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, DS.Layout.screenMargin)
            .padding(.bottom, DS.Spacing.large)
            .frame(maxWidth: measure ?? .infinity, alignment: .leading)
            .frame(maxWidth: .infinity)
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                column {
                    header
                        .padding(.bottom, DS.Spacing.large)
                    if !isRead {
                        LateSpinner().frame(maxWidth: .infinity, minHeight: 280)
                    } else if isEmpty, let withoutText {
                        withoutText
                    } else if isEmpty {
                        ContentUnavailableView(
                            "No Speech Detected",
                            systemImage: "waveform.slash",
                            description: Text("Parola didn’t find any speech in this audio.")
                        )
                        .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(segments) { segment in
                                if let draft, draft.line.id == segment.id {
                                    LineField(draft: draft, speaker: showSpeaker ? TranscriptDetailView.speakerLabel(for: segment.speaker) : nil, actions: draftActions)
                                        .id(segment.id)
                                } else {
                                    SegmentView(
                                        segment: segment,
                                        head: heads[segment.id] ?? .line,
                                        isFirst: segment.id == segments.first?.id,
                                        showSpeaker: showSpeaker,
                                        search: search,
                                        isDimmed: !search.query.isEmpty && !matchingSet.contains(segment.id),
                                        currentMatch: segment.id == targetMatchID ? placeInTarget : nil,
                                        isCited: segment.id == citedLine,
                                        isFavorite: favorites.contains(segment.id),
                                        note: notes[String(segment.id)],
                                        onEdit: onEdit.map { edit in { edit(segment) } },
                                        onJoin: segment.id == segments.first?.id ? nil : onJoin.map { join in { join(segment) } },
                                        onPlay: onPlay.map { play in { play(segment) } },
                                        onShare: { onShare(segment) },
                                        onToggleFavorite: { onToggleFavorite(segment.id) },
                                        onRenameSpeaker: onRenameSpeaker.map { rename in { rename(segment) } },
                                        onIgnorePhrase: { onIgnorePhrase(segment.text) }
                                    )
                                    .id(segment.id)
                                }
                            }
                        }
                        .scrollTargetLayout()
                    }
                }
                .animation(reduceMotion ? nil : DS.Motion.crossfade, value: isEmpty)
                .animation(reduceMotion || isOnItsWay ? nil : DS.Motion.crossfade, value: isRead)
                .opacity(isOnItsWay ? 0 : 1)
                .animation(DS.Motion.crossfade, value: isOnItsWay)
            }
            .overlay(alignment: .top) {
                ZStack {
                    if isOnItsWay {
                        column {
                            standIn
                            if !isRead { LateSpinner().frame(maxWidth: .infinity, minHeight: 280) }
                        }
                        .allowsHitTesting(false)
                    }
                }
                .animation(DS.Motion.crossfade, value: isOnItsWay)
            }
            // The player doesn't take the page away from a line that is being corrected.
            .background { PlaybackScrollFollower(following: following) { if draft == nil { show(id: $0, by: proxy) } } }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { now in
                height = now
                // The on-screen keyboard has come up over the field.
                if let draft, isLow { show(id: draft.line.id, by: proxy) }
            }
            .onScrollTargetVisibilityChange(idType: TranscriptSegment.ID.self, threshold: 0.2) { following.saw($0) }
            .onScrollPhaseChange { _, phase in following.scrolled(phase) }
            .keepsPlace(as: showSpeaker, in: segments.lazy.map(\.id), proxy: proxy)
            .keepsPlaceAcrossWidths(firstSeen: { titleVisible ? following.firstSeen?.id : nil }, proxy: proxy)
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 56
            } action: { _, visible in
                titleVisible = visible
            }
            .onChange(of: targetMatchID) { _, id in
                if let id, !opensAtTarget { show(id: id, by: proxy) }
            }
            .task(id: opensAtTarget ? targetMatchID : nil) {
                guard opensAtTarget, let id = targetMatchID else { return }
                for attempt in 0..<10 {
                    // The lines are drawn first: a list can't scroll to one it doesn't have yet. It guesses the height of those above, and can miss.
                    guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return }
                    if attempt > 0, following.isOnScreen(id) { break }
                    proxy.scrollTo(id, anchor: Self.eyeLine)
                }
                hasArrived = true
            }
            .task(id: isRead && waitsForTarget) {
                // Where the words are found late or not at all, the page isn't kept back for them.
                guard isRead, waitsForTarget, (try? await Task.sleep(for: .seconds(1))) != nil else { return }
                hasArrived = true
            }
            .overlay(alignment: .bottom) {
                if showsWayBack {
                    GoOnCapsule(following: following) {
                        if let left = following.left { return playback.seek(to: left) }
                        following.follows = true
                        if let line = following.line { show(id: line, by: proxy) }
                    }
                    .padding(.bottom, DS.Spacing.small)
                }
            }
        }
    }

    private var isLow: Bool { height > 0 && height < 420 }

    /// In the upper half, with more of what comes than of what was.
    private static var eyeLine: UnitPoint { UnitPoint(x: 0.5, y: 0.35) }

    private func show(id: TranscriptSegment.ID, by proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            // A field fills a low page, and its buttons are at its foot.
            proxy.scrollTo(id, anchor: isLow && id == draft?.line.id ? .bottom : Self.eyeLine)
        }
    }
}

/// For what is there at once nearly always: only a wait that can be felt shows a spinner.
private struct LateSpinner: View {
    @State private var isLate = false

    var body: some View {
        ProgressView()
            .opacity(isLate ? 1 : 0)
            .task { isLate = (try? await Task.sleep(for: .milliseconds(500))) != nil }
    }
}

private struct PlaybackScrollFollower: View {
    let following: PageFollowing
    let show: (TranscriptSegment.ID) -> Void
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        Color.clear
            .onChange(of: playback.follow, initial: true) { old, new in
                following.moved(to: new.hasPlace ? playback.currentTime : nil)
                if new.calls != old.calls { following.follows = true }
                guard following.follows, !following.isTouched, PlaybackFollow.scrolls(from: old, to: new), let line = following.line else { return }
                show(line)
            }
            .onChange(of: playback.left, initial: true) { _, left in following.leaves(left) }
    }
}

private struct SegmentView: View {
    let segment: TranscriptSegment
    let head: LineHead
    let isFirst: Bool
    let showSpeaker: Bool
    let search: TranscriptFind.Search
    let isDimmed: Bool
    /// Which of its matches the find bar stands on.
    let currentMatch: Int?
    let isCited: Bool
    let isFavorite: Bool
    let note: String?
    let onEdit: (() -> Void)?
    let onJoin: (() -> Void)?
    let onPlay: (() -> Void)?
    let onShare: () -> Void
    let onToggleFavorite: () -> Void
    let onRenameSpeaker: (() -> Void)?
    let onIgnorePhrase: () -> Void
    @Environment(PlaybackController.self) private var playback
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.speakerSlots) private var slots
    @Environment(\.shownTranslation) private var translation
    @ScaledMetric(relativeTo: .subheadline) private var headLine: CGFloat = 20

    var body: some View {
        let isActive = playback.isActive(segment: segment.id)
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            header(isActive: isActive)
            text
            if let note, !note.isEmpty {
                Label { Text(verbatim: note) } icon: { Image(systemName: "note.text") }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .fill(isActive || isCited ? DS.Color.selectionWash : .clear)
                .padding(.horizontal, -DS.Spacing.small)
                .padding(.vertical, -DS.Spacing.tight)
                .animation(reduceMotion ? nil : DS.Motion.rowState, value: isActive || isCited)
        }
        .opacity(isDimmed ? 0.55 : 1)
        .contentShape(Rectangle())
        .contextMenu {
            LineMenu(
                text: TranscriptDetailView.displayText(segment.text), stampedText: { stampedText }, translated: translation?.words(for: segment.id),
                isFavorite: isFavorite,
                play: onPlay,
                edit: onEdit, join: onJoin, share: onShare, toggleFavorite: onToggleFavorite,
                renameSpeaker: showSpeaker ? onRenameSpeaker : nil,
                ignorePhrase: IgnoredSegments.offersAsPhrase(segment.text) ? onIgnorePhrase : nil
            )
        } preview: {
            lifted
        }
        .draggedOut { NSItemProvider(object: stampedText as NSString) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(spokenLabel))
        .accessibilityValue(isFavorite ? Text("Starred") : Text(verbatim: ""))
        .accessibilityAddTraits(onPlay == nil ? [] : .isButton)
        .accessibilityAction { onPlay?() }
        .accessibilityActions {
            if let onPlay { Button("Play from Here", action: onPlay) }
            if let onEdit { Button("Edit Text…", action: onEdit) }
            Button("Copy") { UIPasteboard.general.string = TranscriptDetailView.displayText(segment.text) }
            Button("Copy with Time") { UIPasteboard.general.string = stampedText }
            if let onJoin { Button("Join with Line Above", action: onJoin) }
            Button("Share from Here…", action: onShare)
            Button(isFavorite ? "Remove Star" : "Star", action: onToggleFavorite)
            if showSpeaker, let onRenameSpeaker { Button("Rename Speaker…", action: onRenameSpeaker) }
        }
        .padding(.top, isFirst ? 0 : gap)
    }

    private var gap: CGFloat {
        switch head {
        case .turn, .time: DS.Spacing.large
        case .paragraph: DS.Spacing.medium
        // Under a line stands its translation, and the next line keeps off it.
        case .line: isFavorite || translation?.isInPlace == false ? DS.Spacing.medium : DS.Spacing.small
        }
    }

    /// The line with its time, and with its speaker where the page names them.
    private var stampedText: String {
        var line = segment
        if !showSpeaker { line.speaker = nil }
        return TranscriptTimestampedText.render(Transcript(segments: [line], language: "", modelName: ""), speakerWords: .app)
    }

    private var spokenLabel: String {
        let words = TranscriptDetailView.displayText(segment.text), translated = translation?.words(for: segment.id)
        let body = translated.map { translation?.isInPlace == true ? $0 : "\(words) \($0)" } ?? words
        let spoken = note.map { $0.isEmpty ? body : "\(body) \(String(localized: "Note: \($0)"))" } ?? body
        let time = TranscriptDetailView.segmentTimecode(segment.start)
        guard showSpeaker, let speaker = TranscriptDetailView.speakerLabel(for: segment.speaker) else { return showsHeader ? "\(time). \(spoken)" : spoken }
        return "\(SpeakerWords.app.drawn(speaker)), \(time). \(spoken)"
    }

    /// The line on a card of its own: lifted as it is, the system's rounded corners cut its first letters.
    private var lifted: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            if showSpeaker, let speaker = TranscriptDetailView.speakerLabel(for: segment.speaker) {
                Text(verbatim: SpeakerWords.app.drawn(speaker))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(DS.speakerColor(for: speaker, slots: slots))
            }
            Text(TranscriptDetailView.displayText(segment.text))
                .font(.body)
                .lineLimit(8)
        }
        .padding(DS.Spacing.medium)
        .frame(width: 320, alignment: .leading)
    }

    private var showsHeader: Bool { head != .line && head != .paragraph || isFavorite }

    /// A star stands beside the time, so a starred line shows its own wherever it is.
    @ViewBuilder
    private func header(isActive: Bool) -> some View {
        let speaker: String? = if case .turn(let speaker) = head { speaker } else { nil }
        if showsHeader {
            HStack(spacing: 0) {
                if let speaker {
                    Text(verbatim: SpeakerWords.app.drawn(speaker))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(DS.speakerColor(for: speaker, slots: slots))
                        .lineLimit(1)
                        .padding(.trailing, DS.Spacing.regular)
                }
                if let onPlay {
                    Button(action: onPlay) { timecode(isActive: isActive) }
                        .buttonStyle(.plain)
                        .layoutPriority(1)
                } else {
                    timecode(isActive: isActive)
                        .layoutPriority(1)
                }
            }
            // A finger's height to tap, a line's height to look at.
            .padding(.vertical, -max(0, 46 - headLine) / 2 - 1)
        }
    }

    private func timecode(isActive: Bool) -> some View {
        HStack(spacing: DS.Spacing.snug) {
            Text(TranscriptDetailView.segmentTimecode(segment.start))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(isActive ? DS.Color.accentInk : Color.secondary)
            if isFavorite {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .foregroundStyle(DS.Color.accentInk)
            }
        }
        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var text: some View {
        TranslatedLine(segment: segment, isFinding: !search.query.isEmpty) {
            if let words = segment.words, !words.isEmpty {
                ActiveWordsView(segmentID: segment.id, words: words, search: search, currentMatch: currentMatch)
            } else {
                SegmentTextView(segment: segment, search: search, currentMatch: currentMatch)
            }
        }
    }
}

private struct ActiveWordsView: View {
    let segmentID: TranscriptSegment.ID
    let words: [WordTiming]
    let search: TranscriptFind.Search
    let currentMatch: Int?
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        Text(KaraokeText.attributed(
            words: words,
            activeWordID: playback.activeWordID(inSegment: segmentID),
            search: search,
            currentMatch: currentMatch
        ))
        .font(.body)
        .lineSpacing(DS.Spacing.transcriptLeading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == KaraokeText.seekScheme, let host = url.host(), let seconds = Double(host) else { return .discarded }
            playback.seek(to: seconds)
            return .handled
        })
    }
}

private struct SegmentTextView: View {
    let segment: TranscriptSegment
    let search: TranscriptFind.Search
    let currentMatch: Int?
    @Environment(PlaybackController.self) private var playback

    private var marked: AttributedString {
        let text = TranscriptDetailView.displayText(segment.text)
        var attributed = AttributedString(text)
        FindHighlight.mark(search, in: text, of: &attributed, current: currentMatch)
        return attributed
    }

    var body: some View {
        let label = Text(marked)
            .font(.body)
            .lineSpacing(DS.Spacing.transcriptLeading)
            .frame(maxWidth: .infinity, alignment: .leading)
        if playback.hasAudio {
            label.onTapGesture { playback.seek(to: segment.start) }
        } else {
            label
        }
    }
}

enum KaraokeText {
    static let seekScheme = "parola-seek-time"

    struct MergedWord: Identifiable, Equatable {
        let id: WordTiming.ID
        let text: String
        let start: Double
        let wordIDs: Set<WordTiming.ID>
    }

    static func attributed(
        words: [WordTiming], activeWordID: WordTiming.ID?, search: TranscriptFind.Search, currentMatch: Int?
    ) -> AttributedString {
        var result = AttributedString()
        let merged = mergeElidedWords(words)
        for (index, word) in merged.enumerated() {
            if index > 0 { result.append(AttributedString(" ")) }
            var piece = AttributedString(word.text)
            piece.link = URL(string: "\(seekScheme)://\(word.start)")
            piece.underlineStyle = nil
            piece.foregroundColor = Color.primary
            if let activeWordID, word.wordIDs.contains(activeWordID) { piece.backgroundColor = DS.Color.nowWordWash }
            result.append(piece)
        }
        if !search.query.isEmpty {
            FindHighlight.mark(search, in: merged.map(\.text).joined(separator: " "), of: &result, current: currentMatch)
        }
        return result
    }

    /// WhisperKit word timings split an elision into an apostrophe-leading tail ("l'altro" → ["l", "'altro"]); fold that tail back so the text reads as one word.
    nonisolated static func mergeElidedWords(_ words: [WordTiming]) -> [MergedWord] {
        var merged: [MergedWord] = []
        for word in words {
            if let last = merged.last, word.word.first == "'" || word.word.first == "\u{2019}" {
                merged[merged.count - 1] = MergedWord(
                    id: last.id,
                    text: last.text + word.word,
                    start: last.start,
                    wordIDs: last.wordIDs.union([word.id])
                )
            } else {
                merged.append(MergedWord(id: word.id, text: word.word, start: word.start, wordIDs: [word.id]))
            }
        }
        return merged
    }
}
