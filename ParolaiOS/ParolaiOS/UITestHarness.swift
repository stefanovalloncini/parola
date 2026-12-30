#if DEBUG
import AVFoundation
import os
import ParolaCore
import Translation

/// What ParolaiOSUITests launch: a throwaway library and defaults with a few entries, and takes that never open the microphone.
enum UITestHarness {
    static let environmentKey = "PAROLA_UITEST"

    static var isActive: Bool { ProcessInfo.processInfo.environment[environmentKey] == "1" }

    @MainActor
    static func makeModel() -> AppModel {
        let root = FileManager.default.temporaryDirectory.appending(path: "uitest", directoryHint: .isDirectory)
        try? FileManager.default.removeItem(at: root)
        let libraryURL = root.appending(path: "Library", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: libraryURL, withIntermediateDirectories: true)
        let suite = "app.parola.ParolaiOS.uitest"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        defaults.set(ProcessInfo.processInfo.environment["PAROLA_UITEST_ONBOARDING"] == nil, forKey: "onboardingComplete")
        defaults.set(false, forKey: "offerCrashReports")
        defaults.set(ProcessInfo.processInfo.environment["PAROLA_UITEST_TEXT_AFTER_STOP"] == nil, forKey: "showsLiveText")
        defaults.set(false, forKey: "generateCardMetadata")
        if ProcessInfo.processInfo.environment["PAROLA_UITEST_NO_SPEECH"] != nil { defaults.set("it", forKey: "selectedLanguageRaw") }
        if let modelID = ProcessInfo.processInfo.environment["PAROLA_UITEST_MODEL"] {
            defaults.set(modelID, forKey: "selectedModel")
        }

        let isOnMobileData = ProcessInfo.processInfo.environment["PAROLA_UITEST_MOBILE_DATA"] != nil
        let mobileData: DownloadLane.Lines = { AsyncStream<DownloadLane.Line> { $0.yield(.metered) } }
        let connection = isOnMobileData ? mobileData : DownloadLane.networkLines
        let model = AppModel(
            libraryURL: libraryURL, defaults: defaults,
            crashReportsDirectory: root.appending(path: "Crashes"), exportsURL: root.appending(path: "Exports"),
            downloadGate: CellularDownloadGate(path: MobileData(), isInstalled: { _ in !isOnMobileData }),
            connection: connection
        )
        let audio = root.appending(path: "audio", directoryHint: .isDirectory)
        model.coordinator.isModelInstalled = { _ in !isOnMobileData }
        model.coordinator.makeStreamingSession = { ScriptedTake(audioFolder: audio) }
        model.coordinator.requestMicrophonePermission = { true }
        model.coordinator.transcribeFile = { [weak coordinator = model.coordinator] url, _, _ in
            let token = TranscriptionCoordinator.runToken
            let seconds = (try? AVAudioFile(forReading: url)).map { Double($0.length) / $0.fileFormat.sampleRate } ?? 1
            try await Task.sleep(for: .seconds(1))
            coordinator?.runStageReported(.transcribing, token: token)
            for step in 1...10 {
                try await Task.sleep(for: .milliseconds(400))
                coordinator?.runPositionReported(seconds * Double(step) / 10, token: token)
                if step == 6 { coordinator?.runLinesReported([LiveLine(start: 0, text: ScriptedTake.line)], token: token) }
            }
            if ProcessInfo.processInfo.environment["PAROLA_UITEST_NO_SPEECH"] != nil { return Transcript(segments: [], language: "it", modelName: "uitest", sourceURL: url) }
            return Transcript(segments: [segment(id: 0, start: 0, text: ScriptedTake.line, speaker: nil)], language: "en", modelName: "uitest", sourceURL: url)
        }
        model.coordinator.audioSession = SilentAudioSession()
        model.dictation.makeStreamingSession = { ScriptedTake(audioFolder: audio) }
        model.dictation.requestMicrophonePermission = { true }
        model.dictation.audioSession = SilentAudioSession()
        model.dictation.keepAlive = IdleKeepAlive()
        model.dictation.prewarm = { _ in }
        if ProcessInfo.processInfo.environment["PAROLA_UITEST_ICLOUD"] == "1" { model.iCloud = syncedLibrary(model, root: root, defaults: defaults) }
        model.translations.system = scriptedTranslator
        if ProcessInfo.processInfo.environment["PAROLA_UITEST_AI_FAILS"] != nil { failAnswers(of: model) }
        if ProcessInfo.processInfo.environment["PAROLA_UITEST_NOTICES"] != nil { Task { await model.runNotifier.requestAuthorizationIfNeeded() } }
        Task {
            await seed(model.library, audioFolder: audio)
            model.refreshLibrary()
            if ProcessInfo.processInfo.environment["PAROLA_UITEST_FILE"] != nil, let file = try? soundWAV(seconds: 40, named: "Interview.wav", in: audio) {
                model.coordinator.startFileTranscription(at: file)
            }
        }
        return model
    }

    /// Sync against nothing: up to date, the meeting changed on a Mac too, and the dictation's sound still in iCloud.
    @MainActor
    private static func syncedLibrary(_ model: AppModel, root: URL, defaults: UserDefaults) -> ICloudSync {
        ICloudSync(
            library: model.library, defaults: defaults, ledgerURL: root.appending(path: "Sync/ledger.json"), device: "iPhone", soundsHere: .onRequest
        ) { [library = model.library] sync, changed in
            let cloud = ScriptedCloud(library: library, sync: sync, changed: changed)
            return cloud
        }
    }

    /// Knows the meeting's lines in Italian and answers after a moment. French fails, and German is still to be downloaded.
    private static let scriptedTranslator = TranslationSystem(
        targets: { _ in [.init(code: "it", isInstalled: true), .init(code: "fr", isInstalled: true), .init(code: "de", isInstalled: false)] },
        open: { _, target in ScriptedTranslator(target: target) }
    )

    @MainActor
    private static func failAnswers(of model: AppModel) {
        let library = model.library
        model.summaries.write = { _, _ in throw SummaryService.FailureReason.modelError(try await FailingModel.failure()) }
        model.chats.makeSession = { _, transcript, history in TranscriptChatSession(transcript: transcript, history: history, model: FailingModel()) }
        model.askLibrary.makeSession = { AskLibrary.session(over: library) { _ in FailingModel() } }
    }

    static let meetingTitle = "Weekly sync"
    static let dictationTitle = "Grocery list"
    static let memoTitle = "Voice memo"

    private static func seed(_ library: LibraryStore, audioFolder: URL) async {
        for number in 0..<(ProcessInfo.processInfo.environment["PAROLA_UITEST_MORE"].flatMap(Int.init) ?? 0) {
            _ = try? await library.add(
                transcript: Transcript(segments: [segment(id: 0, start: 0, text: "An older note, number \(number + 1).", speaker: nil)], language: "en", modelName: "uitest"),
                audioSource: nil, title: "Older note \(number + 1)", titleSource: .user
            )
        }
        guard let meetingAudio = try? soundWAV(seconds: 30, named: "meeting.wav", in: audioFolder),
              let memoAudio = try? soundWAV(seconds: 5, named: "memo.wav", in: audioFolder) else { return }
        let lines: [(String, String)] = [
            ("Anna", "Good morning, let's look at the budget for the spring launch."),
            ("Marco", "The budget is fine but the printer quote came in high."),
            ("Anna", "Then we ask a second printer before Friday."),
            ("Marco", "I'll send the request today."),
        ]
        let segments = lines.enumerated().map { index, line in
            segment(id: index, start: Double(index) * 6, text: line.1, speaker: line.0)
        }
        _ = try? await library.add(
            transcript: Transcript(segments: segments, language: "en", modelName: "openai_whisper-tiny", durationSeconds: 30),
            audioSource: meetingAudio, category: .meeting, title: meetingTitle, titleSource: .user, source: .microphone
        )
        _ = try? await library.add(
            transcript: Transcript(
                segments: [segment(id: 0, start: 0, text: "Milk, eggs and coffee beans.", speaker: nil)],
                language: "en", modelName: "openai_whisper-tiny"
            ),
            audioSource: nil, category: .dictation, title: dictationTitle, titleSource: .user
        )
        _ = try? await library.add(
            transcript: Transcript(segments: [], language: "", modelName: ""),
            audioSource: memoAudio, title: memoTitle, titleSource: .user, source: .file
        )
    }

    static func segment(id: Int, start: Double, text: String, speaker: String?) -> TranscriptSegment {
        let tokens = text.split(separator: " ").map(String.init)
        let step = 4.0 / Double(max(tokens.count, 1))
        let words = tokens.enumerated().map { index, token in
            WordTiming(
                id: "\(id)_\(index)", word: token,
                start: start + Double(index) * step, end: start + Double(index + 1) * step,
                probability: 1, speaker: speaker
            )
        }
        return TranscriptSegment(id: id, start: start, end: start + 4, text: text, speaker: speaker, words: words)
    }

    /// How loud somebody speaking is, with a pause now and then.
    static func loudness(at time: Double) -> Float {
        let sentence = max(0, sin(time * 0.9) + 0.75) / 1.75
        return Float(sentence * (0.35 + 0.65 * abs(sin(time * 7.3) * cos(time * 2.9))))
    }

    static func soundWAV(seconds: Int, named name: String, in folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appending(path: name)
        let sampleRate: UInt32 = 16_000
        let bytes = UInt32(seconds) * sampleRate * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + bytes)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(sampleRate); append(sampleRate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(bytes)
        for index in 0..<Int(bytes / 2) {
            let time = Double(index) / Double(sampleRate)
            append(Int16(sin(time * 1_100) * Double(loudness(at: time)) * 12_000))
        }
        try data.write(to: url)
        return url
    }
}

private final class MobileData: DownloadPathMonitoring {
    var isExpensiveOrConstrained: Bool { get async { true } }
}

/// Thinks for a moment and fails the way Apple's model does.
private struct FailingModel: LanguageModel {
    func respond(history: [ChatTurn]) async throws -> String { throw try await Self.failure() }

    static func failure() async throws -> any Error {
        try await Task.sleep(for: .seconds(2))
        return NSError(domain: "FoundationModels.LanguageModelError", code: 0)
    }
}

private struct ScriptedTranslator: LineTranslating {
    let target: String

    func translate(_ lines: [(id: Int, text: String)]) async throws -> [Int: String] {
        try await Task.sleep(for: .seconds(4))
        guard target == "it" else { throw TranslationError.internalError }
        let words = [
            "Buongiorno, guardiamo il budget per il lancio di primavera.", "Il budget va bene ma il preventivo della tipografia è alto.",
            "Allora chiediamo a una seconda tipografia prima di venerdì.", "Mando la richiesta oggi.",
        ]
        return Dictionary(uniqueKeysWithValues: lines.compactMap { line in words.indices.contains(line.id) ? (line.id, words[line.id]) : nil })
    }
}

private struct SilentAudioSession: RecordingAudioSessioning {
    func activate() throws {}
    func deactivate(keepingPlayback: Bool) {}
}

@MainActor
private struct IdleKeepAlive: DictationKeepAlive {
    func start() throws {}
    func stop() {}
}

/// Hears one line a moment after it starts, if it may have a model, and saves it with made-up sound when stopped.
/// `PAROLA_UITEST_LINES` gives it others, one every four seconds; the last stays unfinished.
private final class ScriptedTake: StreamingTranscriber {
    static let line = "Testing the recorder from the smoke test."
    private static let lines = ProcessInfo.processInfo.environment["PAROLA_UITEST_LINES"].map { $0.components(separatedBy: "\n") } ?? [line]

    private static func say(at ticks: Int, to continuation: AsyncStream<StreamingEvent>.Continuation) {
        let (index, rest) = (ticks - 5).quotientAndRemainder(dividingBy: 40)
        guard rest == 0, lines.indices.contains(index) else { return }
        if lines.count > 1, index == lines.count - 1 {
            continuation.yield(.partial(text: lines[index]))
        } else {
            continuation.yield(.confirmed(UITestHarness.segment(id: index, start: Double(index) * 4, text: lines[index], speaker: nil)))
        }
    }

    private struct State {
        var continuation: AsyncStream<StreamingEvent>.Continuation?
        var feeder: Task<Void, Never>?
        var isPaused = false
        var hasModel = true
    }

    private let meter = LevelMeter()
    let backlog = LiveBacklog()
    private let audioFolder: URL
    private let state = OSAllocatedUnfairLock(initialState: State())
    private let writeFailed = OSAllocatedUnfairLock<(@Sendable (String) -> Void)?>(initialState: nil)
    private let mayFetchModel = OSAllocatedUnfairLock<(@Sendable () async -> Bool)?>(initialState: nil)

    init(audioFolder: URL) {
        self.audioFolder = audioFolder
    }

    var levelMeter: LevelMeter { meter }

    func start(
        options: TranscriptionOptions,
        speakerLabeler: (any StreamingSpeakerLabeler)?,
        downloadProgress: (@Sendable (Double) -> Void)?
    ) async throws -> AsyncStream<StreamingEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: StreamingEvent.self)
        let hasModel = await mayFetchModel.withLock { $0 }?() ?? true
        let feeder = Task { [meter, backlog, state, writeFailed] in
            var ticks = 0
            while !Task.isCancelled {
                if !state.withLock({ $0.isPaused }) {
                    meter.record(UITestHarness.loudness(at: Double(ticks) / 10) * 0.6)
                    backlog.heard(1_600)
                }
                let failure = ProcessInfo.processInfo.environment["PAROLA_UITEST_TAKE_FAILS"]
                if ticks == 100, failure == "disk" {
                    writeFailed.withLock { $0 }?(FixedFailureText.recordingDiskFull)
                } else if ticks == 100, failure != nil {
                    continuation.yield(.failed("The disk is full."))
                    return continuation.finish()
                }
                if hasModel { Self.say(at: ticks, to: continuation) }
                ticks += 1
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        state.withLock { $0 = State(continuation: continuation, feeder: feeder, hasModel: hasModel) }
        return stream
    }

    func askBeforeModel(_ mayFetch: @escaping @Sendable () async -> Bool) async { mayFetchModel.withLock { $0 = mayFetch } }

    func whenWriteFails(_ handler: @escaping @Sendable (String) -> Void) async { writeFailed.withLock { $0 = handler } }

    func setPaused(_ paused: Bool) async {
        state.withLock { $0.isPaused = paused }
    }

    func stop() async {
        let audio = try? UITestHarness.soundWAV(seconds: max(3, Int(backlog.heardSeconds)), named: "parola-recording-\(UUID().uuidString).wav", in: audioFolder)
        let hasModel = state.withLock { $0.hasModel }
        let transcript = Transcript(
            segments: hasModel ? [UITestHarness.segment(id: 0, start: 0, text: Self.line, speaker: nil)] : [],
            language: "en", modelName: hasModel ? "uitest" : "", sourceURL: audio, durationSeconds: max(3, backlog.heardSeconds)
        )
        end(with: transcript)
    }

    func cancel() async {
        end(with: nil)
    }

    func recordingAudioURL() async -> URL? { audioFolder.appendingPathComponent("parola-recording-uitest.wav") }

    private func end(with transcript: Transcript?) {
        let ended = state.withLock { current -> State in
            let ended = current
            current = State()
            return ended
        }
        ended.feeder?.cancel()
        if let transcript { ended.continuation?.yield(.finished(transcript)) }
        ended.continuation?.finish()
    }
}
/// iCloud for the harness: says what another device would have sent.
private actor ScriptedCloud: LibraryCloud {
    private let library: LibraryStore
    private let sync: LibrarySync
    private let changed: @Sendable () -> Void
    private(set) var pause: CloudSync.Pause?
    private(set) var lastExchange: Date?

    init(library: LibraryStore, sync: LibrarySync, changed: @escaping @Sendable () -> Void) {
        self.library = library
        self.sync = sync
        self.changed = changed
        pause = switch ProcessInfo.processInfo.environment["PAROLA_UITEST_ICLOUD_PAUSE"] {
        case "emptied": .emptied
        case "full": .full
        default: nil
        }
    }

    func start(automatically: Bool) async throws {
        for entry in await library.list() {
            guard let out = try? await sync.outgoing(entry.id) else { continue }
            try? await sync.sent(out.recording, id: entry.id, version: Data([1]))
            if entry.title == UITestHarness.dictationTitle {
                try? await sync.arrived(out.recording, sound: SyncedSound(contentID: nil, bytes: 4_300_000, fileExtension: "m4a"), id: entry.id, version: Data([2]))
            }
            guard entry.title == UITestHarness.meetingTitle else { continue }
            var (mine, theirs) = (out.recording.transcript, out.recording.transcript)
            mine.segments[1].text = "The budget is fine, but the printer's quote came in too high."
            theirs.segments[1].text = "The budget is fine but the printer quote came in at 4,200 euros."
            try? await library.updateTranscript(mine, for: entry.id)
            let there = SyncedRecording(manifest: out.recording.manifest, transcript: theirs, editedAt: Date().addingTimeInterval(-3000), editedOn: "Mac")
            try? await sync.arrived(there, id: entry.id, version: Data([2]))
        }
        lastExchange = Date()
        changed()
    }

    func stop() async {}
    func libraryChanged() async {}
    func look() async {}
    func startAgain() async throws { pause = nil }
    func deleteCopy() async throws {}
    func setSounds(_ sounds: CloudSync.Sounds) async {}
    func moveSounds() async {}
    func fetchSound(of id: LibraryEntry.ID) async throws -> Bool { false }
}
#endif
