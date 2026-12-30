import Foundation
import Observation
import ParolaCore
import os

/// A recording that waits for its speakers.
struct SpeakerRequest: Codable, Equatable, Sendable {
    /// How many runs began and never came to an end.
    var tries = 0
    /// How many people speak, when somebody said so.
    var people: Int?
    /// Somebody chose it for this recording; the others come from the setting.
    var isAsked = false
}

/// What goes before the speakers: every recording, and every text.
@MainActor
protocol TextWork: AnyObject {
    /// Something records, or a text is being written or waits for its turn.
    var textComesFirst: Bool { get }
    func waitForTexts() async
}

/// Finds out who speaks in a recording once its text is in the library and nothing else needs the phone. A recording or a text that
/// starts meanwhile ends the run, which begins again after it; all a run can lose is its labels.
@MainActor
@Observable
final class SpeakerRuns {
    struct Landing: Equatable {
        let id = UUID()
        let entryID: LibraryEntry.ID
    }

    typealias Find = @Sendable (_ transcript: Transcript, _ audio: URL, _ people: Int?) async throws -> Transcript

    /// The recording whose speakers are being looked for, until the run is done or told to end.
    private(set) var runningID: LibraryEntry.ID?
    /// Also while a run that was told to end lets go of the sound and the models.
    private(set) var isWorking = false
    /// The recording whose speakers changed last, for its open page.
    private(set) var landing: Landing?
    /// The recording that has a line open for editing: labels may cut the line, so they wait until it is saved.
    @ObservationIgnored var openLine: LibraryEntry.ID?
    /// Whether a recording's sound is being cut: names found in the sound of before would stand at the wrong times.
    @ObservationIgnored var isBeingTrimmed: (LibraryEntry.ID) -> Bool = { _ in false }

    @ObservationIgnored weak var texts: (any TextWork)?
    @ObservationIgnored weak var runObserver: (any FileRunObserving)?
    @ObservationIgnored var goesOnOutOfSight: () -> Bool = { false }
    @ObservationIgnored var find: Find = { _, _, _ in throw CancellationError() }
    @ObservationIgnored var freeMemory: @Sendable () async -> Void = {}
    @ObservationIgnored var hasModels: @Sendable () async -> Bool = { true }
    @ObservationIgnored var fetchModels: () async throws -> Void = {}
    /// Hears that a recording has its speakers, and whether somebody asked for them.
    @ObservationIgnored var onLabelled: (LibraryEntry, _ isAsked: Bool) -> Void = { _, _ in }
    @ObservationIgnored var onRunEnded: () -> Void = {}
    /// Says something on the page of the recording it is about, or false where that isn't in front.
    @ObservationIgnored var tell: (String, LibraryEntry.ID) -> Bool = { _, _ in false }
    @ObservationIgnored var longestSeconds = SpeakerRuns.longestSeconds()

    private static let mostTries = 2
    /// How long a text waits for a run to let go of its memory.
    private static let longestGoodbye = Duration.seconds(10)

    @ObservationIgnored private let library: LibraryStore
    private let settings: UserSettings
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var fetching: Task<Void, Never>?
    @ObservationIgnored private var attempt: Attempt?
    @ObservationIgnored private var lastRunID = 0
    /// Not to be tried again in this round.
    @ObservationIgnored private var passedOver: Set<LibraryEntry.ID> = []
    /// iOS took the time back, or the phone is too hot: the rest waits as well.
    @ObservationIgnored private var isPutOff = false
    @ObservationIgnored private var uncountedTry: LibraryEntry.ID?
    @ObservationIgnored private var time: BackgroundTime?

    @MainActor private final class Attempt {
        enum End { case makesWay, putOff, deleted, stopped }

        let entryID: LibraryEntry.ID
        let request: SpeakerRequest
        var task: Task<Transcript, any Error>?
        var end: End?

        init(entryID: LibraryEntry.ID, request: SpeakerRequest) {
            self.entryID = entryID
            self.request = request
        }
    }

    init(library: LibraryStore, settings: UserSettings) {
        self.library = library
        self.settings = settings
    }

    private var waiting: [LibraryEntry.ID: SpeakerRequest] {
        get { settings.recordingsWaitingForSpeakers }
        set { settings.recordingsWaitingForSpeakers = newValue }
    }

    /// Whether a run follows without anyone doing something.
    var isAboutToRun: Bool { work != nil && fetching == nil && next != nil }

    func isAsked(for id: LibraryEntry.ID) -> Bool { waiting[id]?.isAsked == true }

    func isWaiting(_ id: LibraryEntry.ID) -> Bool { waiting[id] != nil }

    /// Said under the recording's title once it is open.
    func message(about id: LibraryEntry.ID) -> String? { settings.speakerMessages[id] }

    func messageWasSeen(about id: LibraryEntry.ID) {
        if settings.speakerMessages[id] != nil { settings.speakerMessages[id] = nil }
    }

    private func say(_ message: String, about id: LibraryEntry.ID) {
        if !tell(message, id) { settings.speakerMessages[id] = message }
    }

    // MARK: - What asks for speakers

    /// Called with the text in the library, never before.
    func textIsSaved(_ id: LibraryEntry.ID) {
        guard settings.detectsSpeakers, waiting[id] == nil else { return }
        waiting[id] = SpeakerRequest()
        start()
    }

    func ask(for id: LibraryEntry.ID, people: Int?) {
        messageWasSeen(about: id)
        settings.knowsOfSpeakers = true
        waiting[id] = SpeakerRequest(people: people, isAsked: true)
        passedOver.remove(id)
        if let attempt, attempt.entryID == id || !attempt.request.isAsked { end(attempt, as: .makesWay) }
        start()
    }

    func settingChanged() {
        if settings.detectsSpeakers {
            settings.knowsOfSpeakers = true
            return fetchAhead()
        }
        waiting = waiting.filter(\.value.isAsked)
        if let attempt, !attempt.request.isAsked { end(attempt, as: .stopped) }
    }

    /// Brings the models down while the text is being written, which takes longer.
    func textIsComing() {
        if settings.detectsSpeakers { fetchAhead() }
    }

    // MARK: - What ends a run

    /// For whoever needs the phone at once.
    func standDown() {
        if let attempt { end(attempt, as: .makesWay) }
    }

    /// Returns once the memory is free, or after a moment.
    func makeWay() async {
        guard let attempt else { return }
        end(attempt, as: .makesWay)
        _ = await AsyncTimeout.run(Self.longestGoodbye) { [weak self] in await self?.waitForEnd(of: attempt) }
    }

    func stop(_ id: LibraryEntry.ID) {
        waiting[id] = nil
        if let attempt, attempt.entryID == id { end(attempt, as: .stopped) }
    }

    /// In Recently Deleted it keeps its place, for when it is put back.
    func deleted(_ id: LibraryEntry.ID) {
        if let attempt, attempt.entryID == id { end(attempt, as: .deleted) }
    }

    /// For recordings that were passed over: put back from Recently Deleted, or done with their trim.
    func lookAgain() {
        passedOver = []
        start()
    }

    private func end(_ attempt: Attempt, as end: Attempt.End) {
        guard attempt.end == nil || end == .stopped else { return }
        attempt.end = end
        runningID = nil
        if end == .putOff { isPutOff = true }
        attempt.task?.cancel()
    }

    private func waitForEnd(of attempt: Attempt) async {
        while self.attempt === attempt {
            await withCheckedContinuation { continuation in
                withObservationTracking { _ = isWorking } onChange: { continuation.resume() }
            }
        }
    }

    // MARK: - Off the screen

    /// iOS may now end the app for reasons of its own, which say nothing about the run: its try doesn't count until the app is back.
    func leftScreen() {
        guard let id = attempt?.entryID, let tries = waiting[id]?.tries, tries > 0, uncountedTry == nil, !goesOnOutOfSight() else { return }
        uncountedTry = id
        waiting[id]?.tries = tries - 1
    }

    func cameBack() {
        isPutOff = false
        passedOver = []
        guard let id = uncountedTry else { return }
        uncountedTry = nil
        if attempt?.entryID == id, attempt?.end == nil { waiting[id]?.tries += 1 }
    }

    // MARK: - The round

    private var next: LibraryEntry.ID? {
        let left = waiting.filter { !passedOver.contains($0.key) }
        return left.filter(\.value.isAsked).keys.min() ?? left.keys.min()
    }

    /// Goes through what waits, what somebody asked for first and then the oldest.
    @discardableResult
    func start() -> Task<Void, Never>? {
        if let work { return work }
        passedOver = []
        isPutOff = false
        guard next != nil else { return nil }
        holdTime()
        let task = Task {
            while next != nil, !isPutOff {
                await texts?.waitForTexts()
                guard let id = next, let request = waiting[id] else { continue }
                guard await hasModels() else {
                    fetch()
                    break
                }
                await look(for: id, request)
            }
            work = nil
            runObserver?.speakerRunsEnded()
            time?.end()
            time = nil
        }
        work = task
        return task
    }

    private func holdTime() {
        guard time == nil else { return }
        time = BackgroundTime(named: "Detect speakers") { [weak self] in self?.time = nil }
    }

    private func fetchAhead() {
        Task { if await !hasModels() { fetch() } }
    }

    private func fetch() {
        guard fetching == nil else { return }
        fetching = Task {
            var failure: (any Error)?
            do { try await fetchModels() } catch { failure = error }
            fetching = nil
            if let failure { modelsDidNotCome(failure) } else { start() }
        }
    }

    /// Without an answer to give, what the setting asked for waits for the next time the app is opened.
    private func modelsDidNotCome(_ error: any Error) {
        let asked = waiting.filter(\.value.isAsked).keys
        if case ParolaError.modelDownloadFailed(_, FixedFailureText.downloadCancelled) = error {
            waiting = [:]
        } else {
            waiting = waiting.filter { !$0.value.isAsked }
            for id in asked { say(FailureText.message(for: error), about: id) }
        }
    }

    private func look(for id: LibraryEntry.ID, _ request: SpeakerRequest) async {
        // What was tried this often may be what ends the app.
        guard request.tries < Self.mostTries else { return await giveUp(id, isAsked: request.isAsked) }
        let loaded: LoadedEntry
        do {
            loaded = try await library.load(id)
        } catch LibraryStore.LibraryError.notFound(_) {
            waiting[id] = nil
            return
        } catch {
            passedOver.insert(id)
            return
        }
        guard loaded.entry.deletedAt == nil else {
            passedOver.insert(id)
            return
        }
        let transcript = loaded.document.transcript
        guard let audio = loaded.document.audioURL, !transcript.segments.isEmpty else {
            waiting[id] = nil
            return
        }
        let seconds = loaded.entry.durationSeconds ?? transcript.durationSeconds
        guard !isTooLong(seconds) else {
            waiting[id] = nil
            if request.isAsked { say(Self.tooLong(longestSeconds), about: id) }
            return
        }
        guard !isBeingTrimmed(id) else {
            passedOver.insert(id)
            return
        }
        // A text that started during these reads found no run to end.
        guard texts?.textComesFirst != true, waiting[id] == request else { return }

        let attempt = Attempt(entryID: id, request: request)
        self.attempt = attempt
        isWorking = true
        runningID = id
        waiting[id]?.tries += 1
        holdTime()
        lastRunID -= 1
        let runID = lastRunID
        runObserver?.speakerRunBegan(runID: runID, name: LibraryEntryDisplay.listTitle(for: loaded.entry, showsAITitle: .unlessNamed)) { [weak self] _ in
            self?.end(attempt, as: .putOff)
        }
        runObserver?.fileRunReady(runID: runID, duration: seconds)
        let start = ContinuousClock.now
        let task = Task { [find, freeMemory] in
            await freeMemory()
            try Task.checkCancellation()
            return try await find(transcript, audio, request.people)
        }
        attempt.task = task
        let signs = giveSigns(of: runID, seconds: seconds)
        let found = await task.result
        signs.cancel()
        let isLabelled = await finish(attempt, asked: transcript, found: found, elapsed: start.duration(to: .now))
        if uncountedTry == id { uncountedTry = nil }
        self.attempt = nil
        runningID = nil
        isWorking = false
        runObserver?.fileRunEnded(runID: runID, end: isLabelled ? .saved(entryID: id) : .cancelled)
        onRunEnded()
    }

    /// SpeakerKit can't say how far it is, and iOS ends a background task that seems to stand still: a guess from the clock, which slows down
    /// as it nears the end. Nobody is shown it in the app.
    private func giveSigns(of runID: Int, seconds: Double?) -> Task<Void, Never> {
        let usual = max(seconds ?? 0, 60) / 30
        return Task {
            var elapsed = 0.0
            while (try? await Task.sleep(for: .seconds(2))) != nil {
                elapsed += 2
                runObserver?.fileRunProgress(runID: runID, fraction: elapsed / (elapsed + usual))
            }
        }
    }

    /// Whether the labels are in the library.
    private func finish(_ attempt: Attempt, asked: Transcript, found: Result<Transcript, any Error>, elapsed: Duration) async -> Bool {
        let id = attempt.entryID
        do {
            let heard = try found.get()
            while openLine == id, attempt.end == nil { try? await Task.sleep(for: .milliseconds(300)) }
            guard attempt.end == nil else { throw CancellationError() }
            guard try await library.load(id).entry.deletedAt == nil else {
                attempt.end = .deleted
                throw CancellationError()
            }
            let labels = SpeakerLabels(asked: asked, heard: heard, isCountGiven: attempt.request.people != nil)
            try await write(labels, on: id, isAsked: attempt.request.isAsked)
            ParolaLog.info(.models, "speakers detected", [.elapsed: .duration(elapsed), .count: .int(labels.voices)])
            waiting[id] = nil
            if labels.isOneVoice, attempt.request.isAsked {
                say(labels.voices == 0 ? Self.couldNot : String(localized: "Parola heard only one person in this recording."), about: id)
            }
            return true
        } catch LibraryStore.LibraryError.notFound(_) {
            waiting[id] = nil
        } catch {
            guard attempt.end != nil || error is CancellationError else {
                ParolaLog.error(.models, "speaker detection failed", [.error: .error(error)])
                await giveUp(id, isAsked: attempt.request.isAsked, because: error)
                return false
            }
            // Asked for anew meanwhile, it has a request of its own.
            if waiting[id]?.isAsked == attempt.request.isAsked { waiting[id]?.tries = attempt.request.tries }
            if attempt.end != .makesWay { passedOver.insert(id) }
        }
        return false
    }

    private func write(_ labels: SpeakerLabels, on id: LibraryEntry.ID, isAsked: Bool) async throws {
        let before = OSAllocatedUnfairLock<Transcript?>(initialState: nil)
        let stored = try await library.mutateTranscript(for: id) { stored in
            before.withLock { [stored] in $0 = stored }
            stored = labels.fitted(to: stored)
        }
        guard stored != before.withLock(\.self) else { return }
        let entry = try await library.load(id).entry
        let left = Set(stored.uniqueSpeakers)
        if entry.manifest.speakerAssignments.keys.contains(where: { !left.contains($0) }) {
            try await library.mutateSpeakerAssignments(for: id) { $0 = $0.filter { left.contains($0.key) } }
        }
        landing = Landing(entryID: id)
        onLabelled(entry, isAsked)
    }

    /// The transcript stays as it is. Somebody who asked is told now, anyone else by a line on its page.
    private func giveUp(_ id: LibraryEntry.ID, isAsked: Bool, because error: (any Error)? = nil) async {
        waiting[id] = nil
        guard !isAsked else {
            say(error.map { FailureText.message(for: $0) } ?? Self.couldNot, about: id)
            return
        }
        let marked = try? await library.mutateTranscript(for: id, reindex: false) { stored in
            if stored.uniqueSpeakers.isEmpty { stored.speakersSkipped = .failed }
        }
        if marked != nil { landing = Landing(entryID: id) }
    }
}

extension SpeakerRuns {
    func isTooLong(_ seconds: Double?) -> Bool { (seconds ?? 0) > longestSeconds }

    private static var couldNot: String { String(localized: "Parola couldn't detect the speakers. Try again.") }

    static func tooLong(_ longest: Double) -> String {
        String(localized: "This recording is too long to detect its speakers on this device. The longest it can do is \(hours(longest)).")
    }

    static func hours(_ seconds: Double) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .wide))
    }

    /// What SpeakerKit held at its peak over meetings of one, two and four hours: the sound three times over and what the models make of it.
    private nonisolated static let bytesPerSecond = 290_000.0
    private nonisolated static let bytesOfTheApp = 300_000_000.0
    private nonisolated static let longestMeasured = 4 * 3600.0

    /// The longest recording that stays well below what iOS lets the app hold, in half hours.
    nonisolated static func longestSeconds(memory: Int = SpeakerRuns.memoryForTheApp()) -> Double {
        let left = Double(memory) * 0.8 - bytesOfTheApp
        return min(longestMeasured, max(1, (left / bytesPerSecond / 1800).rounded(.down)) * 1800)
    }

    /// iOS closes an app that holds more. A Simulator has no such limit and counts as a phone, which gives an app about half of its memory.
    nonisolated static func memoryForTheApp() -> Int {
        let left = os_proc_available_memory()
        return left > 0 ? left + ModelPreparation.footprint() : Int(clamping: ProcessInfo.processInfo.physicalMemory / 2)
    }
}
