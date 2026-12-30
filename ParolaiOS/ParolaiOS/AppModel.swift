import Foundation
import ParolaCore
import ParolaDictation
import UIKit

@MainActor
@Observable
final class AppModel {
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored let library: LibraryStore
    @ObservationIgnored let exportsURL: URL
    let settings: UserSettings
    @ObservationIgnored let coordinator: TranscriptionCoordinator
    let labels: LibraryLabels
    let people: LibraryPeople
    let deletions = LibraryDeletions()
    let openings: Openings
    /// Nil in a build that isn't signed for iCloud.
    var iCloud: ICloudSync?
    let takeCompression: TakeCompression
    let storage: RecordingStorage
    let summaries: SummaryRuns
    let askLibrary: AskLibrary
    let searchHits = SearchHits()
    let catchUp = CatchUp()
    let intelligence: AppleIntelligence
    let chats: Chats
    let translations: Translations
    let trims: AudioTrims
    @ObservationIgnored let sounds = SoundPictures()
    let playback = PlaybackController()
    @ObservationIgnored let places: PlaybackPlaces
    let dictation = DictationSession()
    @ObservationIgnored let recordingActivity = RecordingActivityOwner()
    let recordingPage = RecordingPage()
    let menu = MenuTargets()
    let pad: PadLayout
    let downloadGate: CellularDownloadGate
    @ObservationIgnored let crashReports: CrashReportStore
    @ObservationIgnored var crashCollector: CrashReportCollector?
    @ObservationIgnored var cardModelIsAvailable: () async -> Bool = {
        guard !LibraryStore.isTestProcess else { return false }
        return await LanguageModelFactory.onDeviceAvailability().isAvailable
    }
    @ObservationIgnored var generateCardMetadata: @Sendable (Transcript) async throws -> CardMetadata = { try await CardMetadataService.generate(for: $0) }
    @ObservationIgnored var cardMetadataTail: Task<Void, Never>?
    @ObservationIgnored var cardsSettled: Set<LibraryEntry.ID> = []
    @ObservationIgnored var liveCaptionsTeardown: (@MainActor () async -> Void)?

    var availableModels: [ModelInfo] = []
    var modelsBeingDeleted: Set<String> = []
    /// What is coming down, one after the other, whichever page asked for it.
    let downloadLane: DownloadLane
    @ObservationIgnored let modelPreparation: ModelPreparation
    let speakerModels: SpeakerModelDownloads
    /// Why a download ended without its model, until it is tried again or dismissed.
    var modelFailures: [String: String] = [:]
    /// The models with files here that can't run as they are, as the last scan found them.
    var incompleteModels: [String: IncompleteModel] = [:]
    var modelDiskBytes: [String: Int] = [:]
    var freeDiskBytes: Int64?
    @ObservationIgnored var modelDownloadTasks: [String: Task<Void, Never>] = [:]
    var libraryEntries: [LibraryEntry] = []
    var deletedEntries: [LibraryEntry] = []
    /// Entries compare by id, so a rename, a save or an open shows only here.
    var libraryRevision = 0
    /// Entries compare by id, so a list refresh alone doesn't tell a view that an entry lost its audio.
    var audioDeletions: [LibraryEntry.ID: Date] = [:]
    var searchScores: [LibraryEntry.ID: Int]?
    var searchSnippets: [LibraryEntry.ID: String] = [:]
    var currentQuery = ""
    var searchResults: [LibraryEntry]? {
        searchScores.map { scores in
            libraryEntries
                .filter { scores[$0.id] != nil }
                .sorted { (scores[$0.id] ?? 0) > (scores[$1.id] ?? 0) }
        }
    }
    var autoExportRules: [AutoExportRule] = [] {
        didSet { saveAutoExportRules() }
    }
    var ignoredSegmentRules: [IgnoredSegmentRule] = [] {
        didSet { saveIgnoredSegmentRules() }
    }
    /// The word list: corrections for dictation and find and replace rules for transcripts, in the order they run.
    var wordRules: [FindReplaceRule] = [] {
        didSet { saveWordRules() }
    }
    @ObservationIgnored lazy var wordRuleHits = WordRuleHits { [weak self] in
        Task { @MainActor in self?.scheduleWordRuleHitsSave() }
    }
    @ObservationIgnored var wordRuleHitsSave: Task<Void, Never>?
    var snippets: [Snippet] = [] {
        didSet { saveSnippets() }
    }
    var lastError: String?
    /// The open pages that can show `lastError`, the front one last.
    var messagePages: [UUID] = []
    var pendingOpenEntryID: LibraryEntry.ID?
    let widgets = WidgetPublisher()
    let backgroundRuns = BackgroundRunController()
    @ObservationIgnored let runNotifier = SystemRunNotifier()
    @ObservationIgnored let shareInboxImporter: ShareInboxImporter
    var crashReportOffer: CrashReport?
    var crashReportOfferFile: URL?
    /// The prompts' results nobody has seen yet, the last one a transcript got.
    var promptOutputs: [LibraryEntry.ID: PromptOutput] = [:]
    var runningPrompt: RunningPrompt?

    @ObservationIgnored let promptLibrary = PromptLibrary()
    @ObservationIgnored let peopleStore = PeopleStore()

    @ObservationIgnored var searchTask: Task<Void, Never>?
    @ObservationIgnored var refreshTask: Task<Void, Never>?
    @ObservationIgnored var restoringAll: Task<Void, Never>?
    @ObservationIgnored var modelListTask: Task<Void, Never>?
    @ObservationIgnored var storageTask: Task<Void, Never>?

    static let trashRetentionDays = 30

    /// Documents is what Files lists under On My iPhone › Parola; the library stays in Application Support.
    static var defaultExportsURL: URL {
        URL.documentsDirectory.appending(path: "Exports", directoryHint: .isDirectory)
    }

    nonisolated static func modelLabel(_ id: String) -> String {
        ModelCatalog.variant(id: id)?.displayName ?? id
    }

    struct PromptOutput: Identifiable {
        let id = UUID()
        let entryID: LibraryEntry.ID
        let promptName: String
        let text: String
        let writtenAt = Date()
        /// What the text states and the transcript doesn't, for a prompt that should add nothing.
        var unsaid: [String] = []
        /// Stretches of the recording the model gave no answer about.
        var leftOut: [Range<Double>] = []
    }

    init(
        libraryURL: URL = LibraryStore.defaultLibraryURL,
        defaults: UserDefaults = .standard,
        crashReportsDirectory: URL = CrashReportStore.defaultDirectory,
        exportsURL: URL = AppModel.defaultExportsURL,
        intelligence: AppleIntelligence = AppleIntelligence(),
        downloadGate: CellularDownloadGate = CellularDownloadGate(),
        connection: @escaping DownloadLane.Lines = DownloadLane.networkLines
    ) {
        self.intelligence = intelligence
        self.downloadGate = downloadGate
        self.defaults = defaults
        self.exportsURL = exportsURL
        let downloadLane = DownloadLane(defaults: defaults, lines: connection)
        self.downloadLane = downloadLane
        modelPreparation = ModelPreparation(defaults: defaults)
        speakerModels = SpeakerModelDownloads(lane: downloadLane)
        crashReports = CrashReportStore(directory: crashReportsDirectory)
        let store = LibraryStore(libraryURL: libraryURL, mirrorsToSpotlight: !LibraryStore.isTestProcess)
        self.library = store
        labels = LibraryLabels(library: store)
        people = LibraryPeople(libraryURL: libraryURL)
        openings = Openings(library: store)
        iCloud = LibraryStore.isTestProcess ? nil : ICloudSync.container.map { container in
            ICloudSync(
                library: store, defaults: defaults,
                ledgerURL: URL.applicationSupportDirectory.appending(path: "Parola/Sync/ledger.json"),
                device: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone", soundsHere: .onRequest,
                connect: ICloudSync.connecting(to: container)
            )
        }
        let takeCompression = TakeCompression(library: store, defaults: defaults)
        self.takeCompression = takeCompression
        storage = RecordingStorage(library: store, compression: takeCompression)
        let summaries = SummaryRuns(library: store)
        self.summaries = summaries
        chats = Chats(library: store) { [summaries] id, transcript, history in
            let session = try await TranscriptChat.makeSession(
                transcript: transcript, history: history, provider: .onDevice, digest: { [summaries] in try await summaries.digest(for: id) }
            )
            await session.understand(.app)
            return session
        }
        askLibrary = AskLibrary(library: store)
        translations = Translations(library: store, defaults: defaults)
        trims = AudioTrims(library: store)
        places = PlaybackPlaces(defaults: defaults)
        pad = PadLayout(defaults: defaults)
        let userSettings = UserSettings(defaults: defaults)
        self.settings = userSettings
        let coordinator = TranscriptionCoordinator(library: store, settings: userSettings)
        self.coordinator = coordinator
        self.shareInboxImporter = ShareInboxImporter(library: store, coordinator: coordinator, background: backgroundRuns)
        coordinator.onComplete = { [weak self] entry in
            self?.refreshLibrary()
            // The run may have downloaded its model first.
            self?.refreshModelList()
            self?.runAutoExports(for: entry)
            self?.queueCardMetadata(for: entry.id)
            self?.takeCompression.run()
        }
        coordinator.speakers.onLabelled = { [weak self] entry, isAsked in
            self?.refreshLibrary()
            // The files that went out with the text are written again, now with its speakers.
            if !isAsked { self?.runAutoExports(for: entry) }
        }
        coordinator.speakers.onRunEnded = { [weak self] in self?.takeCompression.run() }
        coordinator.speakers.tell = { [weak self] message, id in
            guard let self, menuPage?.entryID == id else { return false }
            lastError = message
            return true
        }
        backgroundRuns.speakersFollow = { [weak coordinator] in coordinator?.speakers.isAboutToRun ?? false }
        coordinator.onTakeAudioSaved = { [takeCompression] in takeCompression.add($0) }
        takeCompression.isBusy = { [weak coordinator] in coordinator.map { $0.isOccupied || $0.speakers.isWorking } ?? true }
        takeCompression.isOpen = { [weak self] id in self?.playback.entryID == id || self?.coordinator.transcribingEntryID == id || self?.trims.isBusy(id) == true }
        takeCompression.compressed = { [weak self] in self?.refreshLibrary() }
        modelPreparation.isBusy = { [weak coordinator] in coordinator.map { $0.isOccupied || $0.speakers.isWorking } ?? true }
        modelPreparation.load = { [weak coordinator] in await coordinator?.warm($0) }
        modelPreparation.unload = { [weak coordinator] in await coordinator?.modelResidency.free($0) }
        chats.failed = { [weak self] in self?.lastError = $0 }
        iCloud?.libraryArrived = { [weak self] in self?.refreshLibrary() }
        translations.failed = { [weak self] in self?.lastError = $0 }
        coordinator.downloadGate = downloadGate
        downloadGate.isInLine = { [downloadLane] in downloadLane.download($0) != nil }
        downloadGate.fetchOnWiFi = { [weak self] in self?.downloadModel($0, asks: false) }
        coordinator.fetchSpeakerModels(through: speakerModels)
        coordinator.runObserver = backgroundRuns
        coordinator.onSalvage = { [weak self] in self?.refreshLibrary() }
        coordinator.onFileFailure = { [weak self] in self?.tellOfFile($0) }
        coordinator.onNotesSaved = { [weak self] in self?.entryEditEnded($0) }
        labels.saved = { [weak self] in self?.entryEditEnded($0) }
        coordinator.endLiveCaptions = { [weak self] in
            // Left playing, it would be heard in the recording.
            self?.playback.stepAside()
            self?.trims.preview.stop()
            await self?.dictation.endAndWait()
            await self?.endLiveCaptions()
        }
        shareInboxImporter.whenFilesArrive { [weak self] in Task { await self?.importShareInbox() } }
        shareInboxImporter.onExistingEntry = { [weak self] id in self?.pendingOpenEntryID = id }
        shareInboxImporter.onGaveUp = { [weak self] name in
            self?.lastError = String(localized: "Couldn't transcribe \(name). It's in your library: open it and tap Transcribe.")
        }
        shareInboxImporter.onRefused = { [weak self] in self?.tellOfFile($0) }
        connectPlayback()
        connectTrims()
        connectStorage()
        coordinator.isPlaybackRunning = { [weak self] in self?.playback.isOutputActive ?? false }
        configureDictation()
        loadAutoExportRules()
        loadIgnoredSegmentRules()
        loadWordRules()
        loadSnippets()
        coordinator.postProcessor = { [weak self] in
            TranscriptPostProcessor(
                ignoredRules: self?.ignoredSegmentRules ?? [],
                findReplaceRules: self?.transcriptWordRules ?? [],
                hits: self?.wordRuleHits
            )
        }
        refreshModelList()
        // Before anything goes through the library: a trim the app was closed in leaves two copies of a recording.
        let settled = trims.settle()
        Task {
            await settled.value
            await store.warmSearchIndex()
            await store.catchUpExtraIndexer()
        }
        refreshLibrary()
        let trusted = ClockTrust.date(in: defaults)
        Task { [weak self] in
            await settled.value
            let purge = await store.purgeDeletedOlderThan(days: AppModel.trashRetentionDays, now: trusted)
            guard purge.purged > 0 || purge.failed > 0 else { return }
            self?.refreshLibrary()
        }
    }
}
