import Foundation
import SwiftUI
import AVFoundation
import ParolaCore

@MainActor
@Observable
final class TranscriptionCoordinator {
    enum Phase: Equatable {
        case idle
        case downloadingModel(name: String, progress: Double)
        case loadingModel(name: String)
        case transcribing(file: URL)
        case recording
        case finishing
        case failed(message: String)

        var isBusy: Bool {
            switch self {
            case .idle, .failed: false
            default: true
            }
        }
    }

    /// The take's own phase, which its page shows; no file run changes it.
    private(set) var takePhase: Phase = .idle
    private(set) var filePhase: Phase = .idle
    /// What Parola is busy with, a take before a file run. Setting it sets the take's phase; a file run sets `filePhase`.
    private(set) var phase: Phase {
        get { takePhase == .idle || (filePhase.isBusy && !takePhase.isBusy) ? filePhase : takePhase }
        set { takePhase = newValue }
    }
    private(set) var liveSegments: [TranscriptSegment] = []
    private(set) var livePartialText: String = ""
    private(set) var isPaused = false
    private(set) var takeMarkers: [TimeInterval] = []
    private(set) var notes: NotesDraft
    private(set) var captureIsUp = false
    /// The take's model could not be downloaded, or the person put the download off, so it records on without words.
    private(set) var modelIsMissing = false
    /// The take records without a model, and its text is written after Stop.
    private(set) var writesAfterStop = false
    @ObservationIgnored private var entryRunStop: FileRunStop?
    @ObservationIgnored private var waitingTakesTask: Task<Void, Never>?
    /// The rounds of texts under way, their pauses between two runs included.
    private var textRounds = 0
    let speakers: SpeakerRuns
    /// A new take needs the phone to itself, so the run for an earlier one ended and is taken up again after it.
    @ObservationIgnored private var runMadeWay = false
    @ObservationIgnored private var runStoppedByDelete: LibraryEntry.ID?
    @ObservationIgnored var runGoesOnOutOfSight: () -> Bool = { false } {
        didSet { speakers.goesOnOutOfSight = runGoesOnOutOfSight }
    }
    /// iOS gives an intent half a minute.
    @ObservationIgnored var textWaitLimit = Duration.seconds(25)
    private static let mostTriesForText = 3
    /// The take whose run goes on, or waits, while the app is off the screen.
    @ObservationIgnored private var uncountedTry: LibraryEntry.ID?
    @ObservationIgnored var isSparingPower: () -> Bool = { ProcessInfo.processInfo.isLowPowerModeEnabled }
    @ObservationIgnored var isModelInstalled: (String) -> Bool = { ModelStore.shared.isInstalled($0) }
    private(set) var downloadIsPutOff = false
    /// Fixed when Record is pressed: the take saves its sound without a transcript, as the setting asks.
    private(set) var savesAudioOnly = false
    @ObservationIgnored private var downloadQuestion: Task<Bool, Never>?
    private(set) var savedTakes = 0
    /// Where the last take went; nil from the start of a new one until it is saved.
    private(set) var landed: LibraryEntry.ID?
    /// What a take failed of, as far as something can be done about it.
    enum TakeFailure { case diskIsFull, model, other }
    private(set) var takeFailure = TakeFailure.other
    private(set) var interruptionNote: String?
    private(set) var transcribingEntryID: LibraryEntry.ID?
    private(set) var entryTranscriptionFailure: String?
    private(set) var failedEntryID: LibraryEntry.ID?
    /// Takes with words whose audio is still to be read once more from start to end.
    private(set) var waitingToBeReadWhole: Set<LibraryEntry.ID> = []
    /// Where the file that failed last lies in the library, if it does.
    private(set) var failedFileEntryID: LibraryEntry.ID?
    /// The last entry run's result was dropped, since the entry was edited while it ran.
    @ObservationIgnored private var entryChangedMeanwhile = false
    @ObservationIgnored private var captureNeedsRestart = false
    @ObservationIgnored private var pausedByInterruption = false
    @ObservationIgnored private var captureRestart: Task<Void, Never>?
    @ObservationIgnored private var captureRestartToken = UUID()
    @ObservationIgnored private var captureRestartAgain = false
    /// How long a refused microphone gets before the next try: headphones take a moment to come or go.
    @ObservationIgnored var captureRestartWait = Duration.milliseconds(500)
    private static let captureRestartAttempts = 5
    @ObservationIgnored private var pauseEpoch = 0
    @ObservationIgnored private var checkpointTask: Task<Void, Never>?
    @ObservationIgnored private var takeCheckpoint: TakeCheckpoint?
    @ObservationIgnored private var takeModel = ""
    /// Why the take's file stopped taking writes, worded for the person.
    @ObservationIgnored private var takeFileFailure: String?
    /// How long the take ran, from the moment its capture ended.
    @ObservationIgnored private var endedSeconds: Double?
    /// The time iOS gives to save a stopped take once the microphone no longer keeps the app running.
    @ObservationIgnored private var savingTime: [Int: BackgroundTime] = [:]
    @ObservationIgnored private var activityTake: Int?
    @ObservationIgnored private var activityStage = RecordingActivityPlan.Stage.starting
    @ObservationIgnored private var lastActivityElapsed = 0.0
    @ObservationIgnored private var activityLevels: [Float] = []
    @ObservationIgnored private var activityLevelTask: Task<Void, Never>?
    @ObservationIgnored private var textWaiters: [(take: Int, continuation: CheckedContinuation<String?, Never>)] = []
    @ObservationIgnored var activityChanged: (@MainActor (RecordingActivityEvent) -> Void)?
    @ObservationIgnored var endLiveCaptions: (@MainActor () async -> Void)?
    @ObservationIgnored private var routeObservers: [any NSObjectProtocol] = []
    @ObservationIgnored private var liveLineTidier = LiveLineTidier(language: nil)

    @ObservationIgnored var onComplete: (@MainActor (LibraryEntry) -> Void)?
    @ObservationIgnored weak var runObserver: (any FileRunObserving)? {
        didSet { speakers.runObserver = runObserver }
    }
    @ObservationIgnored private var activeRun: ActiveRun?
    private(set) var runName: String?
    let progress = FileRunProgress()
    /// The file being copied in, once that takes longer than a moment.
    private(set) var copyingName: String?
    private var filesInLine = 0
    /// Shared files the Inbox still holds behind the one that runs.
    var sharedFilesInLine = 0
    var waitingFiles: Int { filesInLine + sharedFilesInLine }
    private(set) var finishedRuns: [FinishedRun] = []

    /// A file or a recording that got its text while nobody was on its page.
    struct FinishedRun: Identifiable, Equatable {
        let id: LibraryEntry.ID
        let name: String
        /// It was in the library already, and its row showed how far its text was.
        var hadRow = false
    }

    @TaskLocal nonisolated static var runToken = -1

    private struct ActiveRun {
        let token: Int
        /// The decode stops short of the top for a run that can check for other languages after it.
        let mayCheckLanguages: Bool
        var duration: Double?
        var stop: FileRunStop?
        var checking: TranscribeStage?
    }
    /// Read when a result lands, so rules edited mid-run still apply; the pass itself runs off the main actor.
    @ObservationIgnored var postProcessor: (@MainActor () -> TranscriptPostProcessor)?

    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let settings: UserSettings
    @ObservationIgnored var makeStreamingSession: () -> any StreamingTranscriber = {
        StreamingTranscriptionSession(persistAudio: true)
    }
    static var microphoneIsOff: String { String(localized: "Microphone access is off. Turn it on in Settings to record.") }

    @ObservationIgnored var requestMicrophonePermission: () async -> Bool = {
        await AVAudioApplication.requestRecordPermission()
    }
    @ObservationIgnored var downloadGate: CellularDownloadGate?
    @ObservationIgnored var onSalvage: (@MainActor () -> Void)?
    @ObservationIgnored var onTakeSaved: (@MainActor () -> Void)?
    @ObservationIgnored var onTakeAudioSaved: (@MainActor (LibraryEntry.ID) -> Void)?
    /// A file's failure that another file run keeps off the banner.
    @ObservationIgnored var onFileFailure: (@MainActor (String) -> Void)?
    /// Notes written after their take was saved reached its entry, or could not.
    @ObservationIgnored var onNotesSaved: (@MainActor ((any Error)?) -> Void)?
    /// Told what became of a take, for a notification when Parola isn't on screen to show it.
    @ObservationIgnored var postTakeNotice: (@MainActor (String) -> Void)?
    /// Sets the notice that a take is still paused, to be shown in a minute even while iOS holds the app, or takes it back with nil.
    @ObservationIgnored var setPauseNotice: (@MainActor (String?) -> Void)?
    @ObservationIgnored private var pauseNoticeIsSet = false
    @ObservationIgnored var audioSession: any RecordingAudioSessioning = RecordingAudioSession()
    @ObservationIgnored var isPlaybackRunning: @MainActor () -> Bool = { false }
    @ObservationIgnored var notificationCenter: NotificationCenter = .default
    @ObservationIgnored var transcribeFile: (URL, TranscriptionOptions, @escaping @Sendable (Double) -> Void) async throws -> Transcript = { _, _, _ in
        throw CancellationError()
    }
    @ObservationIgnored private let session = TranscriptionSession(idleTimeout: ModelResidencyPolicy.idleTimeoutSeconds)
    @ObservationIgnored var modelResidency = ModelResidencyCoordinator(streaming: LiveStreamingModelResidency())
    @ObservationIgnored private var streamingSession: (any StreamingTranscriber)?
    @ObservationIgnored private var finishingSession: (any StreamingTranscriber)?
    @ObservationIgnored private(set) var streamingTask: Task<Void, Never>?
    @ObservationIgnored private var sessionStarted = false
    @ObservationIgnored private var transcribeTask: Task<Void, Never>?
    @ObservationIgnored private var transcribeGeneration = 0
    @ObservationIgnored private var recordingGeneration: Int = 0
    @ObservationIgnored private var cancelledGeneration: Int = -1

    init(library: LibraryStore, settings: UserSettings) {
        self.library = library
        self.settings = settings
        notes = NotesDraft(library: library)
        speakers = SpeakerRuns(library: library, settings: settings)
        modelResidency.attach(fileSession: session, dictationSession: { nil })
        transcribeFile = { [session, weak self] audio, options, progress in
            let token = TranscriptionCoordinator.runToken
            return try await session.transcribe(
                source: FileAudioSource(url: audio),
                options: options,
                downloadProgress: progress,
                progressHandler: { position in Task { @MainActor in self?.runPositionReported(position, token: token) } },
                stageHandler: { stage in Task { @MainActor in self?.runStageReported(stage, token: token) } },
                preparingHandler: { part in Task { @MainActor in self?.runPreparingReported(part, token: token) } },
                linesHandler: { lines in Task { @MainActor in self?.runLinesReported(lines, token: token) } }
            )
        }
        speakers.texts = self
        speakers.find = { [session] transcript, audio, people in
            try await session.relabelSpeakers(transcript: transcript, audioURL: audio, numberOfSpeakers: people)
        }
        // The whole sound comes into memory for this, which leaves no room for a speech model on a phone with 6 GB.
        speakers.freeMemory = { [session] in
            await session.unloadModel()
            await StreamingTranscriberFactory.releaseIdleModels()
        }
        Task { await StreamingTranscriberFactory.setIdleTimeout(ModelResidencyPolicy.idleTimeout) }
    }

    func warm(_ model: String) async {
        if ModelCatalog.readsFilesOnly(id: model) {
            await session.prewarm(modelName: model)
        } else {
            await StreamingTranscriberFactory.prewarm(modelName: model)
        }
    }

    func releaseModelsInBackground() async {
        guard ModelResidencyPolicy.releasesOnBackground(phase: phase) else { return }
        await session.unloadModel()
        await StreamingTranscriberFactory.releaseIdleModels()
    }

    func reset() {
        guard !hasTake else { return }
        checkpointTask?.cancel()
        checkpointTask = nil
        if takePhase == .idle, !filePhase.isBusy { filePhase = .idle }
        phase = .idle
        liveSegments = []
        livePartialText = ""
        resetPause()
    }

    var levelMeter: LevelMeter? { (streamingSession ?? finishingSession)?.levelMeter }

    @discardableResult
    func setPaused(_ paused: Bool) -> Task<Void, Never>? {
        guard paused != isPaused, let session = streamingSession else { return nil }
        pauseEpoch &+= 1
        isPaused = paused
        guard !paused else {
            publishActivity()
            return Task { await session.setPaused(true) }
        }
        withdrawPauseNotice()
        pausedByInterruption = false
        interruptionNote = nil
        let restarts = captureNeedsRestart
        let generation = recordingGeneration
        let epoch = pauseEpoch
        return Task {
            if restarts {
                let time = BackgroundTime(named: "Resume the recording")
                defer { time.end() }
                let isWanted = { [self] in epoch == pauseEpoch && generation == recordingGeneration && streamingSession != nil }
                var reopened = await reopenCapture(of: session)
                var tries = 1
                while !reopened, tries < Self.captureRestartAttempts, isWanted() {
                    try? await Task.sleep(for: captureRestartWait)
                    guard isWanted() else { return }
                    reopened = await reopenCapture(of: session)
                    tries += 1
                }
                guard isWanted() else { return }
                guard reopened else {
                    let note = String(localized: "Couldn’t turn the microphone back on. Tap play to try again.")
                    isPaused = true
                    interruptionNote = note
                    publishActivity()
                    postTakeNotice?(note)
                    return
                }
                captureNeedsRestart = false
            }
            await session.setPaused(false)
            guard generation == recordingGeneration else { return }
            publishActivity()
        }
    }

    private func reopenCapture(of session: any StreamingTranscriber) async -> Bool {
        do {
            try audioSession.activate()
            try await session.restartCapture()
            return true
        } catch {
            ParolaLog.error(.audioCapture, "could not reopen the microphone", [.error: .error(error)])
            return false
        }
    }

    private static let bufferLength = Duration.milliseconds(100)

    /// Seconds of audio in the take's file, so a mark or a note stays on its words however long the microphone was away; nil before capture is up.
    func elapsedSeconds(at now: ContinuousClock.Instant = .now) -> Double? {
        guard let session = streamingSession ?? finishingSession, session.backlog.heardSeconds > 0 else { return nil }
        let sinceBuffer = session.levelMeter.lastReadingAt.map { min(max($0.duration(to: now), .zero), Self.bufferLength) } ?? .zero
        return session.backlog.heardSeconds + sinceBuffer / Duration.seconds(1)
    }

    /// The take's clock: it skips the pauses and stops where the capture did.
    func takeSeconds() -> Double { endedSeconds ?? elapsedSeconds() ?? 0 }

    private static let markerDedupeWindow: TimeInterval = 1

    /// Marks the take's current time, which leaves out its paused stretches. False before capture is up, outside a take, or a second after the last mark.
    @discardableResult
    func markMoment(at now: ContinuousClock.Instant = .now) -> Bool {
        guard streamingSession != nil, let mark = elapsedSeconds(at: now) else { return false }
        if let last = takeMarkers.last, abs(mark - last) < Self.markerDedupeWindow { return false }
        takeMarkers.append(mark)
        scheduleCheckpoint(generation: recordingGeneration)
        return true
    }

    private func withdrawPauseNotice() {
        guard pauseNoticeIsSet else { return }
        pauseNoticeIsSet = false
        setPauseNotice?(nil)
    }

    private func resetPause() {
        withdrawPauseNotice()
        pausedByInterruption = false
        captureNeedsRestart = false
        interruptionNote = nil
        isPaused = false
    }

    func startFileTranscription(at sourceURL: URL) {
        Task {
            let scoped = sourceURL.startAccessingSecurityScopedResource()
            defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }
            do {
                runTranscription(audio: try await copyIn(sourceURL))
            } catch {
                reportFileImportFailure(error)
            }
        }
    }

    /// A file on its way in: its name, and what brings it to the place it is given and says where it is. For one still in iCloud that takes a while.
    struct ArrivingFile {
        let name: String
        let bring: @MainActor (URL) async throws -> URL
    }

    /// Files chosen or dropped together come in one after the other. One that can't be read holds up none of the others.
    func startFileTranscriptions(_ files: [ArrivingFile]) {
        Task {
            for file in files {
                do {
                    runTranscription(audio: try await bringIn(file))
                } catch where files.count > 1 {
                    // As a phase, the next file's run would take its place at once.
                    onFileFailure?(FailureText.message(for: error))
                } catch {
                    reportFileImportFailure(error)
                }
            }
        }
    }

    func startFileTranscriptions(at sourceURLs: [URL]) {
        startFileTranscriptions(sourceURLs.map { source in
            let scoped = source.startAccessingSecurityScopedResource()
            return ArrivingFile(name: source.lastPathComponent) { copy in
                defer { if scoped { source.stopAccessingSecurityScopedResource() } }
                try await FileCopier.copy(from: source, to: copy)
                return copy
            }
        })
    }

    /// `copy` comes from `copyIn`; the run removes it once the entry holds its own.
    func startFileTranscriptionFromTrustedCopy(at copy: URL) {
        runTranscription(audio: copy)
    }

    /// Copies a file into a folder of its own, and says so when that takes a while: a long film, or one still in iCloud.
    func copyIn(_ source: URL) async throws -> URL {
        try await bringIn(ArrivingFile(name: source.lastPathComponent) { copy in
            try await FileCopier.copy(from: source, to: copy)
            return copy
        })
    }

    private func bringIn(_ file: ArrivingFile) async throws -> URL {
        let copy = Self.importCopyURL(for: URL(filePath: file.name))
        let notice = Task {
            guard (try? await Task.sleep(for: .milliseconds(400))) != nil, !Task.isCancelled else { return }
            copyingName = Self.runName(for: copy)
        }
        defer {
            notice.cancel()
            copyingName = nil
        }
        do {
            return try await file.bring(copy)
        } catch {
            Self.removeImportCopy(copy)
            throw error
        }
    }

    private nonisolated static let importFolderPrefix = "parola-import-"

    /// A folder of its own per import, so the copy keeps the file's name: the entry is titled with it.
    nonisolated static func importCopyURL(for source: URL) -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("\(importFolderPrefix)\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(source.lastPathComponent)
    }

    nonisolated static func removeImportCopy(_ copy: URL) {
        guard isImportCopy(copy) else { return }
        try? FileManager.default.removeItem(at: copy.deletingLastPathComponent())
    }

    private nonisolated static func isImportCopy(_ file: URL) -> Bool {
        file.deletingLastPathComponent().lastPathComponent.hasPrefix(importFolderPrefix)
    }

    /// The copies whose runs ended with the app go to the Inbox, which tries each again and counts the tries. Only before the first import of a launch.
    static func requeueImportCopies(from temporary: URL = FileManager.default.temporaryDirectory, into inbox: URL) {
        let manager = FileManager.default
        let left = (try? manager.contentsOfDirectory(at: temporary, includingPropertiesForKeys: nil)) ?? []
        for folder in left where folder.lastPathComponent.hasPrefix(importFolderPrefix) {
            let files = (try? manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            do {
                for file in files where file.pathExtension != FileCopier.partialExtension { _ = try ShareInbox.add(copying: file, root: inbox) }
                try manager.removeItem(at: folder)
            } catch {
                ParolaLog.error(.appRecovery, "an interrupted import could not be queued again", [.error: .error(error)])
            }
        }
    }

    func reportFileImportFailure(_ error: Error) {
        let message = FailureText.message(for: error)
        guard !filePhase.isBusy else {
            onFileFailure?(message)
            return
        }
        failedFileEntryID = nil
        filePhase = .failed(message: message)
    }

    private func runTranscription(audio: URL) {
        Task { _ = await transcribeImportedFile(at: audio) }
    }

    /// Runs one file to the end, after the takes and runs already under way; `audio` is left in place unless it is an import copy.
    func transcribeImportedFile(at audio: URL, digest: String? = nil) async -> FileRunResult {
        if isOccupied {
            filesInLine += 1
            await waitUntilIdle()
            filesInLine -= 1
        }
        // Claimed before the next await, so of two files that waited only one goes on.
        filePhase = .loadingModel(name: settings.modelName)
        failedFileEntryID = nil
        transcribeGeneration += 1
        let generation = transcribeGeneration
        let task = Task { await performFileRun(audio: audio, digest: digest, generation: generation) }
        transcribeTask = Task { await withTaskCancellationHandler { _ = await task.value } onCancel: { task.cancel() } }
        return await task.value
    }

    func waitUntilIdle() async {
        guard isOccupied else { return }
        while isOccupied {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = isOccupied } onChange: { continuation.resume() }
            }
        }
        if case .failed(let message) = filePhase { onFileFailure?(message) }
    }

    /// An entry with the audio and no words, which the Transcribe action can fill later.
    func landUntranscribed(audio: URL, digest: String? = nil) async -> LibraryEntry? {
        let entry = await Task {
            try? await library.add(
                transcript: Transcript(segments: [], language: "auto", modelName: ""),
                audioSource: audio, sourceDigest: digest, source: .file
            )
        }.value
        if entry != nil { onSalvage?() }
        return entry
    }

    private func performFileRun(audio: URL, digest: String?, generation: Int) async -> FileRunResult {
        var keepCopy = false
        var ended = Phase.idle
        defer {
            if !keepCopy { Self.removeImportCopy(audio) }
            transcribeTask = nil
            filePhase = ended
        }
        await speakers.makeWay()
        await beginRun(token: generation, name: Self.runName(for: audio), audio: audio)
        if !RecordingScratch.isTake(audio), await FileSound.isMissing(in: audio) {
            let message = String(localized: "“\(Self.runName(for: audio))” has no sound that Parola can read, so it wasn't added to your library.")
            if Self.isImportCopy(audio) { ended = .failed(message: message) }
            finishRun(token: generation, .failed)
            return .refused(message: message)
        }
        do {
            let answer = await downloadGate?.settledAnswer(of: settings.modelName, for: .file) ?? .now
            if answer != .now {
                if Self.isImportCopy(audio) {
                    let entry = await landUntranscribed(audio: audio, digest: digest)
                    keepCopy = entry == nil
                    if let entry, answer == .onWiFi { waitsForText(entry.id) }
                }
                finishRun(token: generation, .cancelled)
                return .blocked
            }
            try Task.checkCancellation()
            runObserver?.fileRunReady(runID: generation, duration: activeRun?.token == generation ? activeRun?.duration : nil)
            if !ModelStore.shared.isInstalled(settings.modelName) {
                filePhase = .downloadingModel(name: settings.modelName, progress: 0)
            }
            filePhase = .transcribing(file: audio)
            modelResidency.sessionRunBegan()
            defer { modelResidency.sessionRunEnded() }
            let result = try await Self.$runToken.withValue(generation) {
                try await transcribeFile(audio, currentOptions, fileDownloadHandler(token: generation, audio: audio))
            }
            try Task.checkCancellation()
            let entry = try await saveFileResult(result, audio: audio, digest: digest)
            speakers.textIsSaved(entry.id)
            finishRun(token: generation, .saved(entryID: entry.id))
            onComplete?(entry)
            return .saved(entry)
        } catch is CancellationError {
            guard let stop = stopReason(token: generation) else {
                finishRun(token: generation, .cancelled)
                return .cancelled
            }
            if let entry = await landUntranscribed(audio: audio, digest: digest) {
                finishRun(token: generation, .landed(entryID: entry.id, stop))
                return .landed(entry)
            }
            keepCopy = true
            finishRun(token: generation, .stopped(stop))
            return .stopped
        } catch {
            let reason = FailureText.message(for: error)
            ended = .failed(message: reason)
            var end = FileRunEnd.failed
            // The Inbox tries a shared file again itself; a picked one has nobody else to keep it.
            if Self.isImportCopy(audio) {
                if let entry = await landUntranscribed(audio: audio, digest: digest) {
                    let title = LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .never)
                    ended = .failed(message: reason + " " + String(localized: "“\(title)” is in your library: open it and tap Transcribe."))
                    entryTranscriptionFailure = reason
                    failedEntryID = entry.id
                    failedFileEntryID = entry.id
                    end = .landed(entryID: entry.id, .failed)
                } else {
                    keepCopy = true
                }
            }
            finishRun(token: generation, end)
            return .failed(transient: Self.isTransient(error))
        }
    }

    /// A download or a full disk says nothing about the file, so it doesn't count against it.
    static func isTransient(_ error: Error) -> Bool {
        if error is URLError { return true }
        if let parola = error as? ParolaError {
            switch parola {
            case .modelDownloadFailed, .notEnoughDiskSpace: return true
            default: return false
            }
        }
        let nsError = error as NSError
        return nsError.domain == NSCocoaErrorDomain && nsError.code == NSFileWriteOutOfSpaceError
    }

    static func runName(for audio: URL) -> String {
        if RecordingScratch.isTake(audio) { return InflightRecovery.takeName(for: audio) }
        return audio.deletingPathExtension().lastPathComponent
    }

    private func beginRun(token: Int, name: String, audio: URL) async {
        runName = name
        progress.clear()
        activeRun = ActiveRun(token: token, mayCheckLanguages: currentOptions.mayCheckLanguages(model: settings.modelName))
        speakers.textIsComing()
        runObserver?.fileRunBegan(runID: token, name: name) { [weak self] reason in self?.stopFileRun(reason, token: token) }
        let duration = await Self.mediaDuration(of: audio)
        if activeRun?.token == token { activeRun?.duration = duration }
    }

    private func stopReason(token: Int) -> FileRunStop? {
        activeRun?.token == token ? activeRun?.stop : nil
    }

    private func finishRun(token: Int, _ end: FileRunEnd) {
        if activeRun?.token == token { activeRun = nil }
        if case .saved(let id) = end {
            forgetFinishedRuns([id])
            finishedRuns.append(FinishedRun(id: id, name: runName ?? "", hadRow: transcribingEntryID == id))
        }
        runObserver?.fileRunEnded(runID: token, end: end)
        downloadGate?.forgetAnswer(for: settings.modelName)
    }

    func forgetFinishedRuns(_ ids: [LibraryEntry.ID]) {
        guard finishedRuns.contains(where: { ids.contains($0.id) }) else { return }
        finishedRuns.removeAll { ids.contains($0.id) }
    }

    private func stopFileRun(_ reason: FileRunStop, token: Int) {
        guard activeRun?.token == token else { return }
        activeRun?.stop = reason
        transcribeTask?.cancel()
    }

    private func reportProgress(_ fraction: Double, token: Int) {
        guard activeRun?.token == token else { return }
        runObserver?.fileRunProgress(runID: token, fraction: fraction)
    }

    func runLinesReported(_ lines: [LiveLine], token: Int) {
        guard activeRun?.token == token else { return }
        progress.add(lines)
    }

    func runPositionReported(_ seconds: Double, token: Int) {
        guard let run = activeRun, run.token == token else { return }
        if let duration = run.duration, duration > 0 { progress.read(seconds / duration) }
        let read = run.duration.map { $0 > 0 ? seconds / $0 : 0 } ?? 1 - 1 / (1 + seconds / 300)
        let checkStart = run.mayCheckLanguages ? Self.checkStart : 0.99
        let signOffStart = checkStart - Self.signOffShare
        let band = switch run.checking {
        case .checkingLanguages: Self.checkStart...0.99
        case .checkingSignOffs: signOffStart...checkStart
        default: Self.decodeStart...signOffStart
        }
        reportProgress(band.lowerBound + (band.upperBound - band.lowerBound) * min(max(read, 0), 1), token: token)
    }

    func fetchSpeakerModels(through downloads: SpeakerModelDownloads) {
        speakers.hasModels = { [store = downloads.store] in await Task.detached { store.isInstalled(.file) }.value }
        speakers.fetchModels = { try await downloads.fetch(.file) }
        Task { [session] in
            await session.useSpeakerModelFetch(ahead: true) { onActivity in try await downloads.fetch(.file, onActivity: onActivity) }
        }
    }

    func runStageReported(_ stage: TranscribeStage, token: Int) {
        guard activeRun?.token == token else { return }
        progress.enter(stage)
        switch stage {
        case .preparingAudio: reportProgress(Self.loadedStep, token: token)
        case .transcribing: reportProgress(Self.decodeStart, token: token)
        case .checkingSignOffs:
            activeRun?.checking = .checkingSignOffs
            reportProgress((activeRun?.mayCheckLanguages == true ? Self.checkStart : 0.99) - Self.signOffShare, token: token)
        case .checkingLanguages:
            activeRun?.checking = .checkingLanguages
            reportProgress(Self.checkStart, token: token)
        case .detectingSpeakers, .mixingTracks: break
        }
    }

    /// iOS ends a background task that seems to stand still before others, and reading in hours of sound takes minutes.
    func runPreparingReported(_ part: Double, token: Int) {
        reportProgress(Self.loadedStep + (Self.decodeStart - Self.loadedStep) * min(max(part, 0), 1), token: token)
    }

    private static let downloadShare = 0.15
    private static let loadedStep = 0.2
    private static let decodeStart = 0.25
    /// The language check reads the file again after the decode.
    private static let checkStart = 0.9
    /// The slice before the check that goes to decoding closing lines once more.
    private static let signOffShare = 0.05

    /// The model download takes the first slice of the bar, so a first run never looks stuck.
    private func fileDownloadHandler(token: Int, audio: URL) -> @Sendable (Double) -> Void {
        let modelName = settings.modelName
        return { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, self.activeRun?.token == token else { return }
                self.filePhase = fraction < 1 ? .downloadingModel(name: modelName, progress: fraction) : .transcribing(file: audio)
                self.reportProgress(Self.downloadShare * fraction, token: token)
            }
        }
    }

    private static func mediaDuration(of url: URL) async -> Double? {
        guard let time = try? await AVURLAsset(url: url).load(.duration), time.isNumeric else { return nil }
        let seconds = time.seconds
        return seconds > 0 ? seconds : nil
    }

    func saveFileResult(_ result: Transcript, audio: URL, digest: String? = nil) async throws -> LibraryEntry {
        let processed = await postProcessed(result)
        // The rules pass runs off the main actor, so a Cancel can land in it; past here the entry is written.
        try Task.checkCancellation()
        return try await library.add(transcript: processed, audioSource: audio, sourceDigest: digest, source: .file)
    }

    func postProcessed(_ transcript: Transcript) async -> Transcript {
        guard let postProcessor else { return transcript }
        return await postProcessor().applyOffActor(transcript)
    }

    /// Any run that holds the model or the microphone; a finished failure doesn't count.
    var isOccupied: Bool { takePhase.isBusy || filePhase.isBusy }

    /// Writes a transcript into an entry, keeping its title, date and audio. False when it was cancelled, refused or failed; a failure is left in `entryTranscriptionFailure`.
    func transcribeEntry(_ id: LibraryEntry.ID, audio: URL, replacing expected: EntryEdits) async -> Bool {
        guard transcribeTask == nil, !isOccupied else { return false }
        entryTranscriptionFailure = nil
        entryChangedMeanwhile = false
        transcribingEntryID = id
        filePhase = .loadingModel(name: settings.modelName)
        transcribeGeneration += 1
        let generation = transcribeGeneration
        let task = Task { () -> Bool in
            defer {
                transcribingEntryID = nil
                filePhase = .idle
            }
            await speakers.makeWay()
            let entry = try? await library.load(id).entry
            let title = entry.map { LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) } ?? Self.runName(for: audio)
            await beginRun(token: generation, name: title, audio: audio)
            do {
                let hasText = entry?.modelName.isEmpty == false
                let answer = await downloadGate?.settledAnswer(of: settings.modelName, for: hasText ? .transcribingAgain : .savedRecording) ?? .now
                if answer != .now {
                    if answer == .onWiFi, !hasText, settings.takesWaitingForText[id] == nil { waitsForText(id) }
                    throw CancellationError()
                }
                try Task.checkCancellation()
                runObserver?.fileRunReady(runID: generation, duration: activeRun?.token == generation ? activeRun?.duration : nil)
                if !ModelStore.shared.isInstalled(settings.modelName) {
                    filePhase = .downloadingModel(name: settings.modelName, progress: 0)
                }
                filePhase = .transcribing(file: audio)
                modelResidency.sessionRunBegan()
                defer { modelResidency.sessionRunEnded() }
                let result = try await Self.$runToken.withValue(generation) {
                    try await transcribeFile(audio, currentOptions, fileDownloadHandler(token: generation, audio: audio))
                }
                try Task.checkCancellation()
                let processed = await postProcessed(result)
                try Task.checkCancellation()
                let replaced = try await library.replaceTranscript(of: id, with: processed, ifStill: expected, carryingWork: true)
                entryChangedMeanwhile = !replaced
                if replaced {
                    try await library.setTranscriptionDetails(modelName: processed.modelName, language: processed.language, for: id)
                    speakers.textIsSaved(id)
                    if let entry = try? await library.load(id).entry, entry.deletedAt == nil { onComplete?(entry) }
                }
                finishRun(token: generation, replaced ? .saved(entryID: id) : .cancelled)
                return replaced
            } catch is CancellationError {
                entryRunStop = stopReason(token: generation)
                if entryRunStop?.comesBack == true, settings.takesWaitingForText[id] != nil {
                    finishRun(token: generation, .putOff(entryID: id))
                } else {
                    finishRun(token: generation, entryRunStop.map { .landed(entryID: id, $0) } ?? .cancelled)
                }
                return false
            } catch LibraryStore.LibraryError.notFound(_) {
                finishRun(token: generation, .cancelled)
                return false
            } catch {
                entryTranscriptionFailure = FailureText.message(for: error)
                failedEntryID = id
                finishRun(token: generation, .failed)
                return false
            }
        }
        transcribeTask = Task { await withTaskCancellationHandler { _ = await task.value } onCancel: { task.cancel() } }
        let replaced = await task.value
        if generation == transcribeGeneration { transcribeTask = nil }
        return replaced
    }

    func transcriptionFailure(of id: LibraryEntry.ID) -> String? { failedEntryID == id ? entryTranscriptionFailure : nil }

    func isWritingTake(_ url: URL) async -> Bool {
        guard let session = streamingSession ?? finishingSession else { return false }
        return await session.recordingAudioURL()?.standardizedFileURL == url.standardizedFileURL
    }

    /// Ends the file run the way the person asked: a file that has no entry yet lands as one without words, and an entry stays as it was.
    func entryWasDeleted(_ id: LibraryEntry.ID) {
        guard transcribingEntryID == id else { return }
        runStoppedByDelete = id
        cancelFileTranscription()
    }

    func cancelFileTranscription() {
        if transcribingEntryID == nil { activeRun?.stop = .byPerson }
        transcribeTask?.cancel()
        transcribeTask = nil
    }

    func startRecording() {
        guard streamingSession == nil, finishingSession == nil else { return }
        speakers.standDown()
        notes.leave()
        resetPause()
        takeMarkers = []
        landed = nil
        takeFailure = .other
        endedSeconds = nil
        takeFileFailure = nil
        captureIsUp = false
        savesAudioOnly = !settings.transcribesRecordings
        writesAfterStop = settings.transcribesRecordings && !settings.showsLiveText
        modelIsMissing = !settings.recordsWithModel
        if !settings.recordsWithModel { makeWayForTake() }
        downloadIsPutOff = false
        sessionStarted = false
        liveSegments = []
        liveLineTidier = makeLiveLineTidier()
        livePartialText = ""
        recordingGeneration &+= 1
        let generation = recordingGeneration
        wakeTextWaiters(otherThan: generation)
        let session = makeStreamingSession()
        streamingSession = session
        let model = settings.takeModel()
        takeModel = model
        let checkpoint = TakeCheckpoint(session: session, language: settings.runLanguage, modelName: model)
        takeCheckpoint = checkpoint
        notes = NotesDraft(
            library: library, checkpoint: checkpoint,
            now: { [weak self] in self?.takeSeconds() ?? 0 }, saved: { [weak self] in self?.onNotesSaved?($0) }
        )
        phase = .recording
        observeAudioSession()
        activityTake = generation
        activityStage = .starting
        lastActivityElapsed = 0
        publishActivity()

        let modelFailed: @Sendable () -> Void = { [weak self] in
            Task { @MainActor in self?.recordOnWithoutModel(generation) }
        }
        let writeFailed: @Sendable (String) -> Void = { [weak self] reason in
            Task { @MainActor in self?.takeFileFailed(reason, generation: generation) }
        }
        let mayFetch: @Sendable () async -> Bool = { [weak self] in
            await self?.mayFetchModel(model, generation: generation) ?? false
        }
        streamingTask = Task {
            await session.whenModelFails(modelFailed)
            await endLiveCaptions?()
            guard takeIsStillStarting(generation) else { return }
            await session.whenWriteFails(writeFailed)
            await session.askBeforeModel(mayFetch)
            guard await requestMicrophonePermission() else {
                streamingSession = nil
                stopObservingAudioSession()
                phase = .failed(message: Self.microphoneIsOff)
                endTake(generation, outcome: .discarded)
                return
            }
            guard takeIsStillStarting(generation) else { return }
            do {
                try await audioSession.activateInBackground()
                guard takeIsStillStarting(generation) else {
                    deactivateAudioSessionIfIdle()
                    return
                }
                Task {
                    await session.levelMeter.waitForAudio(seconds: 0, noAudioLimit: .seconds(5))
                    guard generation == recordingGeneration, streamingSession != nil else { return }
                    captureIsUp = true
                    guard session.levelMeter.firstReadingAt != nil else { return }
                    showRecordingCard(generation: generation, meter: session.levelMeter)
                    guard await session.recordingAudioURL() == nil, streamingSession != nil else { return }
                    takeFileFailed(FixedFailureText.recordingNotWritten, generation: generation)
                }
                var options = currentOptions
                options.model = model
                sessionStarted = true
                let events = try await session.start(
                    options: options,
                    speakerLabeler: nil,
                    downloadProgress: makeDownloadProgressHandler(of: model, resumingTo: {
                        self.finishingSession == nil ? .recording : .finishing
                    })
                )
                if generation == recordingGeneration, streamingSession != nil {
                    showRecordingCard(generation: generation, meter: session.levelMeter)
                }
                for await event in events {
                    handleStreamingEvent(event, generation: generation)
                }
                if generation == recordingGeneration {
                    finishingSession = nil
                    deactivateAudioSessionIfIdle()
                }
            } catch {
                guard generation == recordingGeneration else { return }
                let elapsed = elapsedSeconds()
                endedSeconds = endedSeconds ?? elapsed
                streamingSession = nil
                finishingSession = nil
                if generation == cancelledGeneration {
                    if let audio = await session.recordingAudioURL() { InflightRecovery.discard(audio) }
                    deactivateAudioSessionIfIdle()
                    return
                }
                activityStage = .saving
                publishActivity(elapsed: elapsed)
                let reason = takeFileFailure ?? FailureText.message(for: error)
                if takeFileFailure == nil, writesLiveText, Self.isAboutModel(error) { takeFailure = .model }
                let landing = await landInterruptedTake(from: session, reason: reason, extras: takeExtras)
                endTake(generation, outcome: landing.entryID == nil ? .stopped : .saved)
                transcribeWaitingTakes()
                if takeFileFailure == nil { postTakeNotice?(landing.message) }
                guard generation == recordingGeneration else { return }
                deactivateAudioSessionIfIdle()
                landed = landing.entryID
                phase = .failed(message: landing.message)
            }
        }
    }

    /// The take ends at once and keeps what its file holds. A file that could not even be made ends it the same way.
    private func takeFileFailed(_ reason: String, generation: Int) {
        guard generation == recordingGeneration, hasTake, takeFileFailure == nil else { return }
        ParolaLog.error(.audioRecording, "a take's file stopped taking writes; stopping the take")
        let message = FailureText.message(for: CaptureInterrupted(url: RecordingScratch.directory, reason: reason))
        takeFileFailure = message
        if reason == FixedFailureText.recordingDiskFull { takeFailure = .diskIsFull }
        postTakeNotice?(message)
        stopRecording()
    }

    /// False once the take was cancelled, replaced, or stopped before its capture came up; a stop in that window ends it here, since nothing will.
    private func takeIsStillStarting(_ generation: Int) -> Bool {
        guard generation == recordingGeneration, generation != cancelledGeneration, !Task.isCancelled else { return false }
        guard streamingSession == nil else { return true }
        finishingSession = nil
        stopObservingAudioSession()
        phase = .idle
        endTake(generation, outcome: .discarded)
        return false
    }

    private func recordOnWithoutModel(_ generation: Int, downloadIsPutOff isPutOff: Bool = false) {
        guard takeIsLive(generation) else { return }
        modelIsMissing = true
        downloadIsPutOff = isPutOff
        phase = .recording
    }

    /// Asked while the take records, so nothing said meanwhile is lost. A stop takes the question back, and the take has no words.
    private func mayFetchModel(_ model: String, generation: Int) async -> Bool {
        guard !savesAudioOnly, !writesAfterStop else { return false }
        guard let downloadGate, await downloadGate.asksFirst(for: model) else { return true }
        guard takeIsLive(generation) else { return false }
        let question = Task { await downloadGate.allowsDownload(of: model, for: .runningRecording) }
        downloadQuestion = question
        let answer = await withTaskCancellationHandler { await question.value } onCancel: { question.cancel() }
        let mayFetch = answer && !question.isCancelled
        if !mayFetch { recordOnWithoutModel(generation, downloadIsPutOff: true) }
        return mayFetch
    }

    private func publishActivity(elapsed: Double? = nil) {
        guard let take = activityTake else { return }
        let shown = elapsed ?? elapsedSeconds() ?? lastActivityElapsed
        lastActivityElapsed = shown
        var state = RecordingActivityPlan.state(
            stage: activityStage, isPaused: isPaused, elapsed: shown, note: interruptionNote, now: .now
        )
        state.line = RecordingActivityPayload.line(liveSegments.last?.text)
        if activityStage == .recording { state.levels = RecordingActivityPayload.levels(activityLevels) }
        activityChanged?(.state(take: take, state))
    }

    /// The microphone can be up long before the model is in, so whichever comes first starts the card's clock.
    private func showRecordingCard(generation: Int, meter: LevelMeter) {
        guard activityTake == generation, activityStage == .starting else { return }
        activityStage = .recording
        publishActivity()
        sampleActivityLevels(generation: generation, meter: meter)
    }

    /// ActivityKit throttles frequent updates, so the levels go out every two seconds, carried by whatever update comes first.
    private func sampleActivityLevels(generation: Int, meter: LevelMeter) {
        activityLevelTask?.cancel()
        activityLevels = []
        let perPublish = 8
        activityLevelTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1 / RecordingActivityPayload.samplesPerSecond))
                guard let self, !Task.isCancelled, self.activityTake == generation, self.activityStage == .recording else { return }
                guard !self.isPaused else { continue }
                self.activityLevels.append(meter.level)
                if self.activityLevels.count > RecordingActivityPayload.levelCount { self.activityLevels.removeFirst() }
                tick += 1
                if tick % perPublish == 0 { self.publishActivity() }
            }
        }
    }

    /// Ends a take's Lock Screen card and wakes whoever waits for its text. A take that isn't the latest one leaves the card alone.
    private func endTake(_ take: Int, outcome: RecordingActivityPlan.Outcome, elapsed: Double? = nil, text: String? = "") {
        if let text { wakeTextWaiters(of: take, with: text) }
        savingTime.removeValue(forKey: take)?.end()
        guard activityTake == take else { return }
        withdrawPauseNotice()
        activityTake = nil
        activityLevelTask?.cancel()
        activityLevelTask = nil
        let final = RecordingActivityPlan.final(outcome: outcome, elapsed: elapsed ?? lastActivityElapsed, now: .now)
        activityChanged?(.end(take: take, final.state, immediately: final.immediately))
    }

    private func wakeTextWaiters(of take: Int, with text: String?) {
        let waiting = textWaiters.filter { $0.take == take }
        textWaiters.removeAll { $0.take == take }
        for waiter in waiting { waiter.continuation.resume(returning: text) }
    }

    /// A new take only starts once the last one is gone, so anyone still waiting on an older take would wait forever.
    private func wakeTextWaiters(otherThan take: Int) {
        let stale = textWaiters.filter { $0.take != take }
        textWaiters.removeAll { $0.take != take }
        for waiter in stale { waiter.continuation.resume(returning: "") }
    }

    var hasTake: Bool { streamingSession != nil || finishingSession != nil }

    /// Waits for the last take to let go of the recorder; false when it still holds it after `limit`.
    func finishingTakeEnded(within limit: Duration) async -> Bool {
        let deadline = ContinuousClock.now + limit
        while finishingSession != nil {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    /// Stops the take the way the sheet's Stop does and waits for its text; empty when nothing was heard, nil when the text takes longer than a shortcut may.
    func stopAndWaitForText() async -> String? {
        guard hasTake else { return "" }
        guard sessionStarted else {
            // Nothing is recorded yet, and the start may be waiting for an answer nobody is there to give.
            cancelRecording()
            phase = .idle
            return ""
        }
        let take = recordingGeneration
        stopRecording()
        if writesAfterStop {
            Task {
                try? await Task.sleep(for: textWaitLimit)
                wakeTextWaiters(of: take, with: nil)
            }
        }
        return await withCheckedContinuation { textWaiters.append((take, $0)) }
    }

    private func scheduleCheckpoint(generation: Int) {
        guard checkpointTask == nil, streamingSession != nil, let checkpoint = takeCheckpoint else { return }
        checkpointTask = Task {
            // Each write holds every line so far, so a long take writes less often.
            try? await Task.sleep(for: .seconds(min(8, 3 + Double(liveSegments.count) / 1000)))
            checkpointTask = nil
            guard !Task.isCancelled, generation == recordingGeneration || generation == 0 else { return }
            checkpoint.save(segments: liveSegments, markers: takeMarkers)
        }
    }

    private func takeIsLive(_ generation: Int) -> Bool {
        generation == recordingGeneration && generation != cancelledGeneration && streamingSession != nil
    }

    // MARK: - Audio session events

    private func observeAudioSession() {
        stopObservingAudioSession()
        let center = notificationCenter
        func observe(
            _ name: Notification.Name, _ keys: [String] = [],
            handle: @escaping @MainActor ([UInt]) -> Void
        ) -> any NSObjectProtocol {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let values = keys.map { note.userInfo?[$0] as? UInt ?? 0 }
                MainActor.assumeIsolated { handle(values) }
            }
        }
        routeObservers = [
            observe(
                AVAudioSession.interruptionNotification,
                [AVAudioSessionInterruptionTypeKey, AVAudioSessionInterruptionOptionKey]
            ) { [weak self] in self?.audioSessionInterrupted(type: $0[0], options: $0[1]) },
            observe(
                AVAudioSession.routeChangeNotification, [AVAudioSessionRouteChangeReasonKey]
            ) { [weak self] in self?.audioRouteChanged(reason: $0[0]) },
            observe(.AVAudioEngineConfigurationChange) { [weak self] _ in self?.restartCaptureOnNewRoute() },
            observe(AVAudioSession.mediaServicesWereResetNotification) { [weak self] _ in self?.audioServicesWereReset() }
        ]
    }

    private func stopObservingAudioSession() {
        for observer in routeObservers { notificationCenter.removeObserver(observer) }
        routeObservers = []
    }

    private func audioSessionInterrupted(type raw: UInt, options rawOptions: UInt) {
        guard streamingSession != nil, let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            ParolaLog.notice(.audioCapture, "audio session interrupted")
            captureNeedsRestart = true
            guard !isPaused else { return }
            pausedByInterruption = true
            let note = String(localized: "Paused by a call or another app. Tap play to go on.")
            interruptionNote = note
            setPaused(true)
            // Not every interruption is said to end, and iOS holds the app meanwhile.
            pauseNoticeIsSet = true
            setPauseNotice?(note)
        case .ended:
            let options = AVAudioSession.InterruptionOptions(rawValue: rawOptions)
            ParolaLog.notice(.audioCapture, "audio session interruption ended")
            guard pausedByInterruption else { return }
            // Without its word iOS leaves the microphone off, and nobody whose phone is in a pocket would know.
            if options.contains(.shouldResume) {
                setPaused(false)
            } else if let interruptionNote {
                withdrawPauseNotice()
                postTakeNotice?(interruptionNote)
            }
        @unknown default:
            break
        }
    }

    private func audioRouteChanged(reason raw: UInt) {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: raw) else { return }
        switch reason {
        case .newDeviceAvailable, .oldDeviceUnavailable:
            ParolaLog.notice(.audioCapture, "audio route changed")
            restartCaptureOnNewRoute()
        default:
            break
        }
    }

    private func restartCaptureOnNewRoute() {
        guard streamingSession != nil, !captureNeedsRestart else { return }
        guard captureRestart == nil else {
            captureRestartAgain = true
            return
        }
        runCaptureRestart { session in try await session.restartCapture() }
    }

    private func audioServicesWereReset() {
        guard streamingSession != nil, !captureNeedsRestart else { return }
        ParolaLog.notice(.audioCapture, "audio services were reset")
        captureRestart?.cancel()
        captureRestart = nil
        runCaptureRestart { [audioSession] session in
            try audioSession.activate()
            try await session.restartCapture()
        }
    }

    /// One restart at a time; a change that lands mid-restart runs another when it ends. A microphone that refuses every try pauses the take, unless an interruption or a newer restart has taken over.
    private func runCaptureRestart(_ restart: @escaping (any StreamingTranscriber) async throws -> Void) {
        let token = UUID()
        captureRestartToken = token
        captureRestartAgain = false
        let generation = recordingGeneration
        captureRestart = Task {
            var refusals = 0
            repeat {
                captureRestartAgain = false
                guard let session = streamingSession, generation == recordingGeneration else { break }
                do {
                    try await restart(session)
                } catch {
                    guard !Task.isCancelled, !captureNeedsRestart, token == captureRestartToken,
                          generation == recordingGeneration else { break }
                    ParolaLog.error(.audioCapture, "capture did not come back", [.error: .error(error)])
                    refusals += 1
                    guard refusals < Self.captureRestartAttempts else {
                        pauseWithoutMicrophone()
                        break
                    }
                    try? await Task.sleep(for: captureRestartWait)
                    captureRestartAgain = true
                }
            } while captureRestartAgain && !Task.isCancelled && token == captureRestartToken
            if token == captureRestartToken { captureRestart = nil }
        }
    }

    /// The take waits for a tap on play, which tries the microphone again; iOS suspends the app meanwhile, so it says so first.
    private func pauseWithoutMicrophone() {
        let note = String(localized: "Couldn’t turn the microphone back on. Tap play to try again.")
        captureNeedsRestart = true
        interruptionNote = note
        if isPaused { publishActivity() } else { setPaused(true) }
        postTakeNotice?(note)
    }

    /// False once the take's file stopped taking writes, so that nothing says its audio is whole.
    var keepsAudio: Bool { takeFileFailure == nil }

    var isRecordingSessionActive: Bool { streamingSession != nil }

    func stopRecording() {
        guard let session = streamingSession else { return }
        savingTime[recordingGeneration] = BackgroundTime(named: "Save the recording")
        downloadQuestion?.cancel()
        checkpointTask?.cancel()
        checkpointTask = nil
        if !liveSegments.isEmpty || !takeMarkers.isEmpty { takeCheckpoint?.save(segments: liveSegments, markers: takeMarkers) }
        streamingSession = nil
        finishingSession = session
        let wasPaused = isPaused
        let elapsed = elapsedSeconds()
        endedSeconds = elapsed
        notes.save()
        resetPause()
        phase = .finishing
        activityStage = .saving
        publishActivity(elapsed: elapsed)
        Task {
            if wasPaused { await session.setPaused(false) }
            await session.stop()
        }
    }

    func cancelRecording() {
        endTake(recordingGeneration, outcome: .discarded)
        cancelledGeneration = recordingGeneration
        downloadQuestion?.cancel()
        checkpointTask?.cancel()
        checkpointTask = nil
        resetPause()
        takeMarkers = []
        guard let session = streamingSession ?? finishingSession else { return }
        let checkpoint = takeCheckpoint
        takeCheckpoint = nil
        notes = NotesDraft(library: library)
        streamingSession = nil
        finishingSession = nil
        streamingTask?.cancel()
        streamingTask = nil
        let generation = recordingGeneration
        Task {
            await checkpoint?.close()
            let take = await session.recordingAudioURL() ?? checkpoint?.file
            if let take { InflightRecovery.discardCheckpoint(of: take) }
            await session.cancel()
            if let take { InflightRecovery.discard(take) }
            if generation == recordingGeneration { deactivateAudioSessionIfIdle() }
        }
    }

    /// Cancels whatever is in flight — recording or file transcription. Safe to call when idle.
    func cancel() {
        cancelRecording()
        cancelFileTranscription()
    }

    /// The live view drops lines by the ignore rules as they stand when a take starts. Find and Replace waits for the finished take.
    private func makeLiveLineTidier() -> LiveLineTidier {
        let rules = postProcessor?().ignoredRules ?? []
        return LiveLineTidier(language: settings.runLanguage, postProcessor: TranscriptPostProcessor(ignoredRules: rules))
    }

    func handleStreamingEvent(_ event: StreamingEvent, generation: Int = 0) {
        switch event {
        case .partial(let text):
            restoreRecordingPhaseIfDownloadStuck()
            // The engine's English stand-in for silence is no line of the recording.
            let shown = text == LiveCaptionsState.waitingPlaceholder || liveLineTidier.dropsWholeLine(text) ? "" : text
            if livePartialText != shown { livePartialText = shown }
        case .confirmed(let segment):
            restoreRecordingPhaseIfDownloadStuck()
            // The tidier only decides which lines show; the live view keeps the engine's words.
            if liveLineTidier.tidy(segment) != nil {
                liveSegments.append(segment)
                scheduleCheckpoint(generation: generation)
                publishActivity()
            }
            if !livePartialText.isEmpty { livePartialText = "" }
        case .voiceActivity:
            restoreRecordingPhaseIfDownloadStuck()
        case .warning:
            break
        case .failed(let msg):
            if generation != 0, generation != recordingGeneration { return }
            let take = generation == 0 ? recordingGeneration : generation
            let elapsed = elapsedSeconds()
            endedSeconds = endedSeconds ?? elapsed
            // The session tore itself down before .failed; keeping it would leave the Record button dead.
            let failed = streamingSession ?? finishingSession
            checkpointTask?.cancel()
            checkpointTask = nil
            streamingSession = nil
            finishingSession = nil
            streamingTask = nil
            deactivateAudioSessionIfIdle()
            if writesLiveText, [FixedFailureText.engineOutOfMemory, FixedFailureText.engineStopped].contains(msg) { takeFailure = .model }
            phase = .failed(message: msg)
            if let failed {
                activityStage = .saving
                publishActivity(elapsed: elapsed)
                salvageFailedTake(from: failed, reason: msg, take: take)
            } else {
                endTake(take, outcome: .stopped, elapsed: elapsed)
            }
        case .finished(let final):
            livePartialText = ""
            let extras = takeExtras
            let missedWords = (streamingSession ?? finishingSession)?.backlog.droppedAudio == true
            let fileFailure = takeFileFailure
            let take = generation == 0 ? recordingGeneration : generation
            if generation == cancelledGeneration {
                if let audio = final.sourceURL { InflightRecovery.discard(audio) }
                if generation == recordingGeneration { phase = .idle }
                endTake(take, outcome: .discarded)
                return
            }
            Task { [generation] in
                let ended = fileFailure.map { Phase.failed(message: $0) } ?? .idle
                let processed = await postProcessed(final)
                // A take stopped before capture came up (say, during the first model download) has nothing to keep.
                guard !processed.segments.isEmpty || final.sourceURL != nil || !extras.notes.isEmpty else {
                    if generation == recordingGeneration { phase = ended }
                    endTake(take, outcome: .discarded)
                    return
                }
                if fileFailure != nil, let audio = final.sourceURL {
                    _ = await Task.detached { WAVHeaderRepair.makeReadable(audio) }.value
                }
                do {
                    let entry = try await land(
                        processed, audio: final.sourceURL, extras: extras, isLiveText: missedWords && !final.modelName.isEmpty
                    )
                    guard generation != cancelledGeneration else {
                        try? await library.purge(entry.id)
                        await removeFiles(audio: final.sourceURL, extras: extras)
                        onSalvage?()
                        if generation == recordingGeneration { phase = .idle }
                        endTake(take, outcome: .discarded)
                        return
                    }
                    if generation == recordingGeneration {
                        landed = entry.id
                        phase = ended
                    }
                    let textFollows = extras.writesAfterStop && final.sourceURL != nil
                    endTake(take, outcome: fileFailure == nil ? .saved : .stopped, text: textFollows ? nil : processed.text)
                    savedTakes += 1
                    onTakeSaved?()
                    if textFollows {
                        onSalvage?()
                        // Stopped from the Lock Screen, the app has half a minute.
                        let time = BackgroundTime(named: "Write the text") {
                            guard !self.runGoesOnOutOfSight() else { return }
                            self.leftScreen()
                            self.postTakeNotice?(String(localized: "The recording is in your library. Parola writes its text the next time you open the app."))
                        }
                        await transcribeWaitingTakes(mayDownload: true)?.value
                        time.end()
                        wakeTextWaiters(of: take, with: (try? await library.load(entry.id).document.transcript.text) ?? "")
                        return
                    }
                    if missedWords || readsAgain(final), fileFailure == nil, !final.modelName.isEmpty {
                        if await transcribeWhole(entry, missesWords: missedWords) { return }
                        guard let kept = try? await library.load(entry.id).entry, kept.deletedAt == nil else { return }
                    }
                    if !processed.segments.isEmpty { speakers.textIsSaved(entry.id) }
                    onComplete?(entry)
                } catch {
                    endTake(take, outcome: .stopped)
                    guard generation != cancelledGeneration else {
                        await removeFiles(audio: final.sourceURL, extras: extras)
                        if generation == recordingGeneration { phase = .idle }
                        return
                    }
                    let kept = final.sourceURL == nil ? nil : Self.comesBack
                    let message = [fileFailure, FailureText.message(for: error), kept].compactMap(\.self).joined(separator: " ")
                    if generation == recordingGeneration { phase = .failed(message: message) }
                    postTakeNotice?(message)
                }
            }
        }
    }

    /// Whether a take whose words are all there is still read once more as a whole, which gets fewer of them wrong. Not on a battery that is being spared, unless it takes a Parakeet model a few seconds.
    private func readsAgain(_ take: Transcript) -> Bool {
        settings.readsTakesAgain && (!isSparingPower() || ModelCatalog.variant(id: settings.modelName)?.engineID == .parakeet) && take.sourceURL != nil && !take.segments.isEmpty
    }

    /// Runs the saved audio of a take as a whole, as soon as nothing else runs; a star or a note added meanwhile only makes it run again. False when the entry stays as it is, which it says unless the person stopped the run or deleted the take.
    private func transcribeWhole(_ entry: LibraryEntry, missesWords: Bool = true, starts: () -> Void = {}) async -> Bool {
        textRounds += 1
        waitingToBeReadWhole.insert(entry.id)
        defer {
            textRounds -= 1
            waitingToBeReadWhole.remove(entry.id)
        }
        let landed = try? await library.edits(of: entry.id)
        onSalvage?()
        while true {
            // The recording page closes when the phase is idle, so the run leaves it there for a moment.
            try? await Task.sleep(for: .seconds(1))
            await waitUntilIdle()
            guard let saved = try? await library.load(entry.id), saved.entry.deletedAt == nil, let audio = saved.document.audioURL else { return false }
            let edits = EntryEdits(saved.document)
            guard landed?.segments == edits.segments, landed?.speakerAssignments == edits.speakerAssignments else {
                if missesWords { sayWordsAreMissing(in: saved.entry) }
                return false
            }
            guard transcribeTask == nil, !isOccupied else { continue }
            starts()
            if await transcribeEntry(entry.id, audio: audio, replacing: edits) { return true }
            if entryChangedMeanwhile { continue }
            if missesWords, transcriptionFailure(of: entry.id) != nil { sayWordsAreMissing(in: saved.entry) }
            return false
        }
    }

    private func sayWordsAreMissing(in entry: LibraryEntry) {
        let title = LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed)
        let message = String(localized: "Part of “\(title)” was recorded before the model was ready, so its words are missing. Transcribe Again adds them and replaces your edits.")
        onFileFailure?(message)
        postTakeNotice?(message)
    }

    private func salvageFailedTake(from session: any StreamingTranscriber, reason: String, take: Int) {
        let generation = recordingGeneration
        let extras = takeExtras
        Task {
            let landing = await landInterruptedTake(from: session, reason: reason, extras: extras)
            endTake(take, outcome: landing.entryID == nil ? .stopped : .saved)
            transcribeWaitingTakes()
            postTakeNotice?(landing.message)
            if generation == recordingGeneration { landed = landing.entryID }
            guard landing.message != reason, generation == recordingGeneration, takePhase == .failed(message: reason) else { return }
            phase = .failed(message: landing.message)
        }
    }

    /// What a take's entry gets besides its words, held by whoever saves the take: the next one may have started by then.
    private struct TakeExtras {
        let markers: [TimeInterval]
        let notes: NotesDraft
        let checkpoint: TakeCheckpoint?
        /// The lines on screen, all there is of a take that breaks off.
        let lines: [TranscriptSegment]
        let model: String
        let savesAudioOnly: Bool
        let writesAfterStop: Bool
    }

    private var takeExtras: TakeExtras {
        TakeExtras(markers: takeMarkers, notes: notes, checkpoint: takeCheckpoint, lines: liveSegments, model: takeModel, savesAudioOnly: savesAudioOnly, writesAfterStop: writesAfterStop)
    }

    /// Saves a take, then what was written while it was being saved. Until both are done the audio and its checkpoint stay for a launch after a crash.
    /// `isLiveText` marks words that miss part of the audio, until a run over all of it replaces them.
    private func land(_ transcript: Transcript, audio: URL?, extras: TakeExtras, isLiveText: Bool = false) async throws -> LibraryEntry {
        let written = extras.notes.handOver()
        extras.checkpoint?.saveNotes(written)
        if !written.isEmpty { await extras.checkpoint?.settle(beside: audio) }
        let entry = try await library.add(
            transcript: transcript, audioSource: audio,
            title: audio.map { InflightRecovery.takeName(for: $0) } ?? InflightRecovery.takeName(startedAt: Date()),
            source: .microphone, takeMarkers: extras.markers.isEmpty ? nil : extras.markers, takeNotes: written,
            startedAt: audio.flatMap(InflightRecovery.creationDate), isLiveText: isLiveText
        )
        if audio != nil { onTakeAudioSaved?(entry.id) }
        if await extras.notes.landed(in: entry.id) { await removeFiles(audio: audio, extras: extras) }
        if audio != nil, !extras.savesAudioOnly, transcript.modelName.isEmpty, extras.writesAfterStop || !isModelInstalled(extras.model) { waitsForText(entry.id) }
        return entry
    }

    /// Has the take's text written as soon as nothing else runs, also after a restart.
    func waitsForText(_ id: LibraryEntry.ID) { settings.takesWaitingForText[id] = 0 }

    func tookBack(_ id: LibraryEntry.ID) {
        if settings.transcribesRecordings { waitsForText(id) }
    }

    /// Writes the words of the takes that have none: recorded without a model, or before theirs was here. Oldest first.
    @discardableResult
    func transcribeWaitingTakes(mayDownload: Bool = false) -> Task<Void, Never>? {
        defer { speakers.start() }
        if let waitingTakesTask { return waitingTakesTask }
        guard !settings.takesWaitingForText.isEmpty, mayDownload || isModelInstalled(settings.modelName) else { return nil }
        textRounds += 1
        let task = Task {
            defer { textRounds -= 1 }
            var tried: Set<LibraryEntry.ID> = []
            while let id = settings.takesWaitingForText.keys.sorted().first(where: { !tried.contains($0) }) {
                let turn = await transcribeWaitingTake(id)
                if turn != .madeWay { tried.insert(id) }
                // Without a model the next take would only ask the same question again.
                if turn != .isDeleted, settings.takesWaitingForText[id] != nil, !isModelInstalled(settings.modelName) { break }
            }
            waitingTakesTask = nil
        }
        waitingTakesTask = task
        return task
    }

    /// For takes put back from Recently Deleted: the round that is going may have passed them over already.
    @discardableResult
    func transcribeReturnedTakes() -> Task<Void, Never> {
        let round = waitingTakesTask
        return Task {
            await round?.value
            await transcribeWaitingTakes()?.value
            speakers.lookAgain()
        }
    }

    private enum WaitingTurn {
        case done
        /// For a new take; the run goes on after it.
        case madeWay
        /// In Recently Deleted, or on its way there. It keeps its place for when it is put back, and holds up no other.
        case isDeleted
    }

    private func transcribeWaitingTake(_ id: LibraryEntry.ID) async -> WaitingTurn {
        // What was tried this often may be what ends the app. The entry still offers Transcribe.
        guard let tries = settings.takesWaitingForText[id], tries < Self.mostTriesForText,
              let entry = try? await library.load(id).entry, entry.modelName.isEmpty
        else {
            settings.takesWaitingForText[id] = nil
            return .done
        }
        guard entry.deletedAt == nil else { return .isDeleted }
        runMadeWay = false
        runStoppedByDelete = nil
        entryRunStop = nil
        // Counted as the model starts, not while the take waits for its turn: only a run can be what ends the app.
        let isWritten = await transcribeWhole(entry, missesWords: false) { settings.takesWaitingForText[id] = tries + 1 }
        let madeWay = !isWritten && runMadeWay
        let isPutOff = !isWritten && (entryRunStop?.comesBack == true || !isModelInstalled(settings.modelName))
        // An Undo may have put it back before the run came to its end.
        let left = isWritten ? nil : try? await library.load(id).entry
        let isDeleted = !isWritten && (runStoppedByDelete == id || left?.deletedAt != nil)
        settings.takesWaitingForText[id] = madeWay || isPutOff || isDeleted ? tries : nil
        return isDeleted ? .isDeleted : madeWay ? .madeWay : .done
    }

    /// iOS may now end the app for reasons of its own, which says nothing about the run: its try doesn't count until the app is back.
    func leftScreen() {
        speakers.leftScreen()
        guard let id = transcribingEntryID, let tries = settings.takesWaitingForText[id], tries > 0, uncountedTry == nil, !runGoesOnOutOfSight() else { return }
        uncountedTry = id
        settings.takesWaitingForText[id] = tries - 1
    }

    func cameBack() {
        speakers.cameBack()
        guard let id = uncountedTry else { return }
        uncountedTry = nil
        if transcribingEntryID == id, let tries = settings.takesWaitingForText[id] { settings.takesWaitingForText[id] = tries + 1 }
    }

    /// Only a take's own run ends for a new take: it can be done again from the audio. No model stays in memory beside the recording.
    private func makeWayForTake() {
        if let transcribingEntryID, settings.takesWaitingForText[transcribingEntryID] != nil {
            runMadeWay = true
            transcribeTask?.cancel()
        }
        Task {
            await transcribeTask?.value
            guard hasTake, !filePhase.isBusy else { return }
            await session.unloadModel()
            await StreamingTranscriberFactory.releaseIdleModels()
        }
    }

    private func removeFiles(audio: URL?, extras: TakeExtras) async {
        await extras.checkpoint?.close()
        if let audio = audio ?? extras.checkpoint?.file { InflightRecovery.discard(audio) }
    }

    /// What became of a take that broke off, worded for the person after the reason it did.
    private struct InterruptedLanding {
        var message: String
        var entryID: LibraryEntry.ID?
    }

    private var writesLiveText: Bool { !savesAudioOnly && !writesAfterStop }

    private static func isAboutModel(_ error: any Error) -> Bool {
        switch error as? ParolaError {
        case .modelNotFound, .unknownModel, .modelDownloadFailed, .modelChecksumMismatch, .engineFailed, .engineLoadFailed, .modelLoadFailed,
             .engineNotRegistered, .unsupportedForEngine, .languageNotKnown: true
        default: false
        }
    }

    private static var comesBack: String {
        String(localized: "The audio is kept, and Parola brings the recording back the next time it starts.")
    }

    /// What a take that broke off keeps: an entry with the audio and the lines it had, or with the notes alone.
    private func landInterruptedTake(from session: any StreamingTranscriber, reason: String, extras: TakeExtras) async -> InterruptedLanding {
        let audio = await session.recordingAudioURL()
        let bytes = audio.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize } ?? 0
        guard let audio, bytes > RecordingScratch.emptyTakeBytes else {
            return await landNotesAlone(beside: audio, reason: reason, extras: extras)
        }
        let transcript = await StreamingTranscriptionSession.finishedTake(
            segments: extras.lines, options: currentOptions, modelName: extras.lines.isEmpty ? "" : extras.model, audioURL: audio
        )
        let entry: LibraryEntry
        do {
            entry = try await land(await postProcessed(transcript), audio: audio, extras: extras, isLiveText: !extras.lines.isEmpty)
        } catch {
            return InterruptedLanding(message: reason + " " + Self.comesBack)
        }
        onSalvage?()
        return InterruptedLanding(message: reason + " " + String(localized: "The recording was saved to your library."), entryID: entry.id)
    }

    private func landNotesAlone(beside audio: URL?, reason: String, extras: TakeExtras) async -> InterruptedLanding {
        guard !extras.notes.isEmpty else {
            await extras.checkpoint?.close()
            if let audio { InflightRecovery.discard(audio) }
            return InterruptedLanding(message: reason)
        }
        let nothingHeard = Transcript(segments: [], language: settings.runLanguage ?? "auto", modelName: "")
        guard let entry = try? await land(nothingHeard, audio: nil, extras: extras) else { return InterruptedLanding(message: reason) }
        if let audio { InflightRecovery.discard(audio) }
        onSalvage?()
        return InterruptedLanding(message: reason + " " + String(localized: "Your notes were saved to your library."), entryID: entry.id)
    }

    /// A take started since owns the audio session; only an idle coordinator lets it go.
    private func deactivateAudioSessionIfIdle() {
        guard streamingSession == nil, finishingSession == nil else { return }
        deactivateAudioSession()
    }

    private func deactivateAudioSession() {
        stopObservingAudioSession()
        audioSession.deactivate(keepingPlayback: isPlaybackRunning())
    }

    private var currentOptions: TranscriptionOptions {
        TranscriptionOptions(
            model: settings.modelName,
            language: settings.runLanguage,
            task: settings.translate ? .translate : .transcribe,
            // A line two people share is cut between two words.
            wordTimestamps: settings.wordTimestamps || settings.detectsSpeakers,
            initialPrompt: settings.initialPrompt.isEmpty ? nil : settings.initialPrompt
        )
    }

    // A live streaming event means the mic is up even if the download never reported 1.0.
    private func restoreRecordingPhaseIfDownloadStuck() {
        if case .downloadingModel = takePhase { phase = finishingSession == nil ? .recording : .finishing }
    }

    /// `ModelStore.download` calls the handler once per whole percent, never going backwards.
    func makeDownloadProgressHandler(
        of model: String? = nil, resumingTo resume: @escaping @MainActor () -> Phase
    ) -> @Sendable (Double) -> Void {
        let modelName = model ?? settings.modelName
        let generation = recordingGeneration
        return { [weak self] fraction in
            Task { @MainActor [weak self] in
                guard let self, generation == self.recordingGeneration, generation != self.cancelledGeneration else { return }
                if fraction >= 1 {
                    if case .downloadingModel = self.takePhase { self.phase = resume() }
                    return
                }
                guard self.finishingSession == nil, !self.modelIsMissing else { return }
                self.phase = .downloadingModel(name: modelName, progress: fraction)
            }
        }
    }
}

extension TranscriptionCoordinator: TextWork {
    var textComesFirst: Bool { isOccupied || waitingFiles > 0 || textRounds > 0 }

    func waitForTexts() async {
        while textComesFirst {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = textComesFirst } onChange: { continuation.resume() }
            }
        }
    }
}
