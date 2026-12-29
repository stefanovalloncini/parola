import Foundation
import os
import Synchronization
import Testing
@testable import Parola
import ParolaCore

private actor LoadingSession: StreamingTranscriber {
    enum Load: Sendable {
        case fails(String)
        case cancelsOnItsOwn
        case finishes(Transcript)
    }

    nonisolated let backlog = LiveBacklog()
    private let load: Load
    private let audio: URL?
    private var gate: CheckedContinuation<Void, Never>?
    private var released = false
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private(set) var loading = false
    private(set) var cancelCalls = 0
    private var mayFetch: (@Sendable () async -> Bool)?

    private let stopWaitsForLoad: Bool

    init(load: Load, audio: URL? = nil, stopWaitsForLoad: Bool = true) {
        self.load = load
        self.audio = audio
        self.stopWaitsForLoad = stopWaitsForLoad
    }

    func start(
        options: TranscriptionOptions,
        speakerLabeler: (any StreamingSpeakerLabeler)?,
        downloadProgress: (@Sendable (Double) -> Void)?
    ) async throws -> AsyncStream<StreamingEvent> {
        loading = true
        if let mayFetch { _ = await mayFetch() }
        if !released { await withCheckedContinuation { gate = $0 } }
        if cancelCalls > 0 { throw CancellationError() }
        switch load {
        case .fails(let message):
            throw ParolaError.engineLoadFailed(message)
        case .cancelsOnItsOwn:
            throw CancellationError()
        case .finishes(let transcript):
            return AsyncStream { continuation in
                continuation.yield(.finished(transcript))
                continuation.finish()
            }
        }
    }

    func stop() async {
        guard stopWaitsForLoad, loading, !released else { return }
        await withCheckedContinuation { stopWaiters.append($0) }
    }

    func cancel() async {
        cancelCalls += 1
        if let audio { try? FileManager.default.removeItem(at: audio) }
        release()
    }

    func recordingAudioURL() async -> URL? { audio }

    func askBeforeModel(_ mayFetch: @escaping @Sendable () async -> Bool) async { self.mayFetch = mayFetch }

    func release() {
        released = true
        gate?.resume()
        gate = nil
        for waiter in stopWaiters { waiter.resume() }
        stopWaiters = []
    }
}

private func makeAudio(bytes: Int) throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("parola-recording-\(UUID().uuidString).wav")
    try Data(count: bytes).write(to: url)
    return url
}

/// Audio that comes on when the test lets it.
private struct SlowAudioSession: RecordingAudioSessioning {
    let state = OSAllocatedUnfairLock(initialState: (isComingOn: false, isOff: false))
    let gate = DispatchSemaphore(value: 0)

    func activate() throws {
        state.withLock { $0.isComingOn = true }
        _ = gate.wait(timeout: .now() + 20)
    }

    func deactivate(keepingPlayback: Bool) { state.withLock { $0.isOff = true } }
}

@Suite("Recording while the model loads")
@MainActor
struct RecordingModelLoadTests {
    private func makeCoordinator(session: any StreamingTranscriber, readsTakesAgain: Bool = false, transcribes: Bool = true, showsLiveText: Bool = true, defaults: UserDefaults? = nil, model: String = "openai_whisper-small") throws -> (TranscriptionCoordinator, LibraryStore) {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("parola-load-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let library = LibraryStore(libraryURL: tmp)
        let settings = UserSettings(defaults: defaults ?? temporaryDefaults())
        settings.readsTakesAgain = readsTakesAgain
        settings.showsLiveText = showsLiveText
        settings.transcribesRecordings = transcribes
        settings.modelName = model
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.audioSession = NoAudioSession()
        coord.makeStreamingSession = { session }
        coord.requestMicrophonePermission = { true }
        return (coord, library)
    }

    @Test("Finish during the model load shows the finishing state and ignores a second Finish", .timeLimit(.minutes(1)))
    func finishDuringLoadShowsFinishing() async throws {
        let session = LoadingSession(load: .finishes(Transcript(segments: [], language: "en", modelName: "")))
        let (coord, _) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        coord.stopRecording()

        #expect(coord.phase == .finishing)
        coord.stopRecording()
        #expect(coord.phase == .finishing)
        await session.release()
        try await pollUntil { coord.phase == .idle }
    }

    @Test("a stop while iOS still switches the audio on leaves no take, and switches it off again", .timeLimit(.minutes(1)))
    func stopWhileAudioComesOn() async throws {
        let audio = SlowAudioSession()
        let (coord, library) = try makeCoordinator(session: LoadingSession(load: .cancelsOnItsOwn))
        coord.audioSession = audio
        coord.startRecording()
        // Reached only because the switch isn't on the main thread, which this test runs on.
        try await pollUntil { audio.state.withLock { $0.isComingOn } }
        coord.stopRecording()
        audio.gate.signal()
        try await pollUntil { coord.phase == .idle && audio.state.withLock { $0.isOff } }
        #expect(!coord.hasTake)
        #expect(await library.list().isEmpty)
    }

    @Test("Not Now to the download, or a stop before the answer, leaves the take recording and its audio saved", .timeLimit(.minutes(1)), arguments: [true, false])
    func putOffDownloadRecordsOn(answers: Bool) async throws {
        let audio = try TestAudio.writeWav(
            samples: 16_000, named: "parola-recording-\(UUID().uuidString).wav", in: FileManager.default.temporaryDirectory
        )
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(
            load: .finishes(Transcript(segments: [], language: "auto", modelName: "", sourceURL: audio)), audio: audio
        )
        let (coord, library) = try makeCoordinator(session: session)
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in false })
        coord.downloadGate = gate

        coord.startRecording()
        try await pollUntil { gate.pending != nil }
        #expect(await session.loading, "the take records while the question stands")
        if answers {
            gate.reply(.no)
            try await pollUntil { coord.modelIsMissing }
            #expect(coord.downloadIsPutOff)
            #expect(coord.phase == .recording)
        }
        coord.stopRecording()
        try await pollUntil { gate.pending == nil }
        await session.release()

        try await pollUntil { !coord.hasTake && coord.phase == .idle }
        let entry = try #require(await library.list().first)
        #expect(entry.modelName.isEmpty)
        #expect(entry.manifest.audioFilename != nil)
    }

    @Test("With transcribing off a take saves its sound, asks for no download, and stays without words when a model arrives", .timeLimit(.minutes(1)))
    func audioOnly() async throws {
        let audio = try TestAudio.writeWav(
            samples: 16_000, named: "parola-recording-\(UUID().uuidString).wav", in: FileManager.default.temporaryDirectory
        )
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(
            load: .finishes(Transcript(segments: [], language: "auto", modelName: "", sourceURL: audio)), audio: audio
        )
        let (coord, library) = try makeCoordinator(session: session, transcribes: false)
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in false })
        coord.downloadGate = gate
        coord.isModelInstalled = { _ in false }

        coord.startRecording()
        #expect(coord.savesAudioOnly && coord.modelIsMissing && coord.phase == .recording)
        while await !session.loading { await Task.yield() }
        #expect(gate.pending == nil)
        coord.stopRecording()
        await session.release()
        try await pollUntil { !coord.hasTake && coord.phase == .idle }

        let entry = try #require(await library.list().first)
        #expect(entry.modelName.isEmpty)
        #expect(entry.manifest.audioFilename != nil)
        coord.isModelInstalled = { _ in true }
        #expect(coord.transcribeWaitingTakes() == nil)
    }

    private static func words(_ text: String, model: String?, from url: URL) -> Transcript {
        Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: text)], language: "en", modelName: model ?? "", sourceURL: url)
    }

    private func soundOnly(_ audio: URL) -> LoadingSession {
        LoadingSession(load: .finishes(Transcript(segments: [], language: "auto", modelName: "", sourceURL: audio)), audio: audio)
    }

    @Test("Without live text a take asks for no model while it records; its text is written from the whole recording after Stop", .timeLimit(.minutes(1)))
    func textAfterStop() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = soundOnly(audio)
        let (coord, library) = try makeCoordinator(session: session, showsLiveText: false)
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in false })
        coord.downloadGate = gate
        coord.isModelInstalled = { _ in true }
        coord.transcribeFile = { url, options, _ in Self.words("All of it.", model: options.model, from: url) }
        var completed = 0
        coord.onComplete = { _ in completed += 1 }

        coord.startRecording()
        #expect(coord.writesAfterStop && coord.modelIsMissing && !coord.savesAudioOnly)
        while await !session.loading { await Task.yield() }
        #expect(gate.pending == nil)
        coord.downloadGate = nil
        async let text = coord.stopAndWaitForText()
        await session.release()

        #expect(await text == "All of it.")
        let entry = try #require(await library.list().first)
        #expect(try await library.load(entry.id).document.transcript.text == "All of it.")
        #expect(completed == 1)
        #expect(coord.transcribeWaitingTakes() == nil)
    }

    @Test("a take whose app was closed before its text was written gets it at the next start; one that failed three times waits for the person", .timeLimit(.minutes(1)))
    func textAfterRestart() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        var ids: [LibraryEntry.ID] = []
        for tries in [0, 3] {
            let empty = Transcript(segments: [], language: "auto", modelName: "")
            ids.append(try await library.add(transcript: empty, audioSource: audio, title: "Take \(tries)", source: .microphone).id)
        }
        defaults.set([ids[0]: 0, ids[1]: 3], forKey: "takesWaitingForText")

        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        coord.transcribeFile = { url, options, _ in Self.words("Written later.", model: options.model, from: url) }
        await coord.transcribeWaitingTakes()?.value

        #expect(try await library.load(ids[0]).document.transcript.text == "Written later.")
        #expect(try await library.load(ids[1]).document.transcript.segments.isEmpty)
        #expect(UserSettings(defaults: defaults).takesWaitingForText.isEmpty)
    }

    private func waitingTakes(_ count: Int, in library: LibraryStore, audio: URL, defaults: UserDefaults) async throws -> [LibraryEntry.ID] {
        var ids: [LibraryEntry.ID] = []
        for number in 0..<count {
            let empty = Transcript(segments: [], language: "auto", modelName: "")
            ids.append(try await library.add(transcript: empty, audioSource: audio, title: "Take \(number)", source: .microphone).id)
        }
        defaults.set(Dictionary(uniqueKeysWithValues: ids.map { ($0, 0) }), forKey: "takesWaitingForText")
        return ids
    }

    @Test("a try counts once the model runs, and not while the app is off the screen, where iOS may end it for reasons of its own", .timeLimit(.minutes(1)))
    func triesCountTheRunOnly() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let id = try await waitingTakes(1, in: library, audio: audio, defaults: defaults)[0]
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        let (started, start) = AsyncStream<Void>.makeStream()
        let (released, release) = AsyncStream<Void>.makeStream()
        coord.transcribeFile = { url, options, _ in
            start.yield()
            for await _ in released { break }
            return Self.words("Written.", model: options.model, from: url)
        }
        let run = coord.transcribeWaitingTakes()
        #expect(settings.takesWaitingForText[id] == 0, "it only waits for its turn")
        for await _ in started { break }
        #expect(settings.takesWaitingForText[id] == 1)
        coord.leftScreen()
        coord.leftScreen()
        #expect(settings.takesWaitingForText[id] == 0)
        coord.cameBack()
        #expect(settings.takesWaitingForText[id] == 1)
        release.yield()
        await run?.value
        #expect(settings.takesWaitingForText.isEmpty)
    }

    @Test("a recording deleted while its text is written is not announced, and keeps its place in line until it is put back", .timeLimit(.minutes(1)))
    func deletedWhileWritten() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let ids = try await waitingTakes(2, in: library, audio: audio, defaults: defaults)
        try await library.delete(ids[1])
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        coord.transcribeFile = { [first = ids[0]] url, options, _ in
            try await library.delete(first)
            return Self.words("Too late.", model: options.model, from: url)
        }
        var announced = 0
        coord.onComplete = { _ in announced += 1 }
        await coord.transcribeWaitingTakes()?.value
        #expect(announced == 0)
        #expect(settings.takesWaitingForText[ids[1]] == 0)
    }

    @Test("a recording deleted while its text is written gets the text once it is put back", .timeLimit(.minutes(1)))
    func deletedAndPutBack() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let id = try await waitingTakes(1, in: library, audio: audio, defaults: defaults)[0]
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        coord.transcribeFile = { _, _, _ in
            try await library.delete(id)
            throw CancellationError()
        }
        await coord.transcribeWaitingTakes()?.value
        #expect(settings.takesWaitingForText[id] == 0)

        try await library.restore(id)
        coord.transcribeFile = { url, options, _ in Self.words("After all.", model: options.model, from: url) }
        await coord.transcribeWaitingTakes()?.value
        #expect(try await library.load(id).document.transcript.text == "After all.")
        #expect(settings.takesWaitingForText.isEmpty)
    }

    @Test("a recording put back while another is being written gets its text after that one", .timeLimit(.minutes(1)))
    func putBackDuringAnotherRun() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let ids = try await waitingTakes(2, in: library, audio: audio, defaults: defaults).sorted()
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        try await library.delete(ids[0])
        let returned = OSAllocatedUnfairLock<Task<Void, Never>?>(initialState: nil)
        coord.transcribeFile = { [weak coord] url, options, _ in
            if try await library.load(ids[0]).entry.deletedAt != nil {
                try await library.restore(ids[0])
                let after = coord?.transcribeReturnedTakes()
                returned.withLock { $0 = after }
            }
            return Self.words("Here.", model: options.model, from: url)
        }
        await coord.transcribeWaitingTakes()?.value
        await returned.withLock(\.self)?.value
        for id in ids { #expect(try await library.load(id).document.transcript.text == "Here.") }
        #expect(settings.takesWaitingForText.isEmpty)
    }

    @Test("without a model a deleted take doesn't hold up the ones after it", .timeLimit(.minutes(1)))
    func deletedTakeHoldsUpNobody() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let ids = try await waitingTakes(2, in: library, audio: audio, defaults: defaults).sorted()
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        let isHere = OSAllocatedUnfairLock(initialState: false)
        coord.isModelInstalled = { _ in isHere.withLock(\.self) }
        coord.transcribeFile = { url, options, _ in
            isHere.withLock { $0 = true }
            return Self.words("The real one.", model: options.model, from: url)
        }
        try await library.delete(ids[0])
        await coord.transcribeWaitingTakes(mayDownload: true)?.value
        #expect(try await library.load(ids[1]).document.transcript.text == "The real one.")
        #expect(settings.takesWaitingForText == [ids[0]: 0])
    }

    @Test("an Undo that comes before the stopped run has ended still brings the text", .timeLimit(.minutes(1)))
    func undoBeforeTheRunEnds() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        let id = try await waitingTakes(1, in: library, audio: audio, defaults: defaults)[0]
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in true }
        let runs = OSAllocatedUnfairLock(initialState: 0)
        coord.transcribeFile = { [weak coord] url, options, _ in
            guard runs.withLock({ $0 += 1; return $0 }) == 1 else { return Self.words("After all.", model: options.model, from: url) }
            try await library.delete(id)
            coord?.entryWasDeleted(id)
            try await library.restore(id)
            throw CancellationError()
        }
        let round = coord.transcribeWaitingTakes()
        await round?.value
        await coord.transcribeReturnedTakes().value
        #expect(try await library.load(id).document.transcript.text == "After all.")
        #expect(settings.takesWaitingForText.isEmpty)
    }

    @Test("without a model several waiting takes ask for one once, not once each", .timeLimit(.minutes(1)))
    func oneQuestionForAll() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let defaults = temporaryDefaults()
        let (_, library) = try makeCoordinator(session: soundOnly(audio), showsLiveText: false, defaults: defaults)
        _ = try await waitingTakes(3, in: library, audio: audio, defaults: defaults)
        let settings = UserSettings(defaults: defaults)
        let coord = TranscriptionCoordinator(library: library, settings: settings)
        coord.isModelInstalled = { _ in false }
        let runs = OSAllocatedUnfairLock(initialState: 0)
        coord.transcribeFile = { _, _, _ in
            runs.withLock { $0 += 1 }
            throw CancellationError()
        }
        await coord.transcribeWaitingTakes(mayDownload: true)?.value
        #expect(runs.withLock { $0 } == 1)
        #expect(settings.takesWaitingForText.count == 3)
    }

    @Test("told to wait for Wi-Fi, a take keeps its audio and gets its text once the model has come", .timeLimit(.minutes(1)))
    func textAfterWiFi() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = soundOnly(audio)
        let (coord, library) = try makeCoordinator(session: session, showsLiveText: false)
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in false })
        var line: [String] = []
        gate.fetchOnWiFi = { line.append($0) }
        gate.isInLine = { line.contains($0) }
        coord.downloadGate = gate
        var isHere = false
        coord.isModelInstalled = { _ in isHere }
        coord.transcribeFile = { url, options, _ in Self.words("After Wi-Fi.", model: options.model, from: url) }

        coord.startRecording()
        while await !session.loading { await Task.yield() }
        coord.stopRecording()
        await session.release()
        try await pollUntil { gate.pending != nil }
        gate.reply(.onWiFi)
        try await pollUntil { !coord.isOccupied && coord.transcribingEntryID == nil }
        let entry = try #require(await library.list().first)
        #expect(entry.manifest.audioFilename != nil && entry.modelName.isEmpty)
        #expect(line.count == 1)

        isHere = true
        coord.downloadGate = nil
        try await pollUntil { coord.transcribeWaitingTakes() != nil }
        await coord.transcribeWaitingTakes()?.value
        #expect(try await library.load(entry.id).document.transcript.text == "After Wi-Fi.")
    }

    /// A line that has a model only a moment after it was asked for, as the app's has.
    private func waitingGate(_ here: @escaping () -> Bool) -> CellularDownloadGate {
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in here() })
        var line: [String] = []
        gate.fetchOnWiFi = { name in Task { line.append(name) } }
        gate.isInLine = { line.contains($0) }
        return gate
    }

    @Test("Transcribe on an old recording, told to wait for Wi-Fi, brings its text once the model has come", .timeLimit(.minutes(1)))
    func transcribeAfterWiFi() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: soundOnly(audio))
        var isHere = false
        let gate = waitingGate { isHere }
        coord.downloadGate = gate
        coord.isModelInstalled = { _ in isHere }
        coord.transcribeFile = { url, options, _ in Self.words("After Wi-Fi.", model: options.model, from: url) }
        let empty = Transcript(segments: [], language: "auto", modelName: "")
        let id = try await library.add(transcript: empty, audioSource: audio, title: "Old one", source: .microphone).id

        async let written = coord.transcribeEntry(id, audio: audio, replacing: library.edits(of: id))
        try await pollUntil { gate.pending != nil }
        #expect(gate.pending?.purpose == .savedRecording)
        gate.reply(.onWiFi)
        #expect(try await !written)
        #expect(coord.transcribeWaitingTakes() == nil, "the model isn't here yet")

        isHere = true
        await coord.transcribeWaitingTakes()?.value
        #expect(try await library.load(id).document.transcript.text == "After Wi-Fi.")
    }

    @Test("a picked file told to wait for Wi-Fi gets its text once the model has come", .timeLimit(.minutes(1)))
    func fileAfterWiFi() async throws {
        let audio = try makeAudio(bytes: 20_000)
        let (coord, library) = try makeCoordinator(session: soundOnly(audio))
        var isHere = false
        let gate = waitingGate { isHere }
        coord.downloadGate = gate
        coord.isModelInstalled = { _ in isHere }
        coord.transcribeFile = { url, options, _ in Self.words("After Wi-Fi.", model: options.model, from: url) }
        let copy = TranscriptionCoordinator.importCopyURL(for: audio)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: audio, to: copy)

        async let run = coord.transcribeImportedFile(at: copy)
        try await pollUntil { gate.pending != nil }
        gate.reply(.onWiFi)
        _ = await run
        let id = try #require(await library.list().first).id

        isHere = true
        await coord.transcribeWaitingTakes()?.value
        #expect(try await library.load(id).document.transcript.text == "After Wi-Fi.")
    }

    @Test("Transcribe Again told to wait for Wi-Fi keeps the text there is, and replaces it only when asked again", .timeLimit(.minutes(1)))
    func againAfterWiFi() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: soundOnly(audio))
        var isHere = false
        let gate = waitingGate { isHere }
        coord.downloadGate = gate
        coord.isModelInstalled = { _ in isHere }
        coord.transcribeFile = { url, options, _ in Self.words("Another text.", model: options.model, from: url) }
        let id = try await library.add(transcript: Self.words("The first text.", model: "openai_whisper-tiny", from: audio), audioSource: audio, source: .microphone).id

        async let written = coord.transcribeEntry(id, audio: audio, replacing: library.edits(of: id))
        try await pollUntil { gate.pending != nil }
        #expect(gate.pending?.purpose == .transcribingAgain)
        gate.reply(.onWiFi)
        #expect(try await !written)

        isHere = true
        #expect(coord.transcribeWaitingTakes() == nil)
        #expect(try await library.load(id).document.transcript.text == "The first text.")
    }

    @Test("a name given while the text is written stays, and so does the text", .timeLimit(.minutes(1)))
    func namedWhileWritten() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: soundOnly(audio))
        let empty = Transcript(segments: [], language: "auto", modelName: "")
        let id = try await library.add(transcript: empty, audioSource: audio, title: "Recording", source: .microphone).id
        coord.transcribeFile = { url, options, _ in
            try await library.renameEntry(id, to: "Plans for the garden")
            return Self.words("Roses first.", model: options.model, from: url)
        }
        #expect(await coord.transcribeEntry(id, audio: audio, replacing: try library.edits(of: id)))
        let written = try await library.load(id)
        #expect(written.entry.title == "Plans for the garden")
        #expect(written.document.transcript.text == "Roses first.")
        #expect(coord.finishedRuns.last?.hadRow == true)
    }

    @Test("a take says where it went once it is saved, and a discarded one went nowhere", .timeLimit(.minutes(1)))
    func landsSomewhere() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = soundOnly(audio)
        let (coord, library) = try makeCoordinator(session: session, transcribes: false)
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        coord.stopRecording()
        #expect(coord.landed == nil)
        await session.release()
        try await pollUntil { coord.phase == .idle }
        #expect(coord.landed == (await library.list().first?.id) && coord.landed != nil)

        coord.makeStreamingSession = { LoadingSession(load: .cancelsOnItsOwn) }
        coord.startRecording()
        #expect(coord.landed == nil)
        coord.cancelRecording()
        coord.reset()
        #expect(coord.phase == .idle && coord.landed == nil)
    }

    @Test("a new recording stops the run for the last one, which goes on once it is over", .timeLimit(.minutes(1)))
    func runMakesWay() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = soundOnly(audio)
        let (coord, library) = try makeCoordinator(session: session, showsLiveText: false)
        coord.isModelInstalled = { _ in true }
        let runs = Mutex(0)
        coord.transcribeFile = { url, options, _ in
            if runs.withLock({ $0 += 1; return $0 }) == 1 { try await Task.sleep(for: .seconds(600)) }
            return Self.words("After all.", model: options.model, from: url)
        }
        let empty = Transcript(segments: [], language: "auto", modelName: "")
        let earlier = try await library.add(transcript: empty, audioSource: audio, title: "Earlier", source: .microphone)
        coord.waitsForText(earlier.id)
        let waiting = coord.transcribeWaitingTakes()
        try await pollUntil { runs.withLock { $0 } == 1 }

        coord.startRecording()
        try await pollUntil { coord.transcribingEntryID == nil }
        #expect(coord.phase == .recording)
        while await !session.loading { await Task.yield() }
        coord.cancelRecording()
        coord.reset()
        await waiting?.value
        #expect(try await library.load(earlier.id).document.transcript.text == "After all.")
        #expect(runs.withLock { $0 } == 2)
    }

    @Test("Cancel after Finish during the load cancels the waiting session and leaves nothing behind", .timeLimit(.minutes(1)))
    func cancelAfterFinishDuringLoad() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(load: .finishes(Transcript(
            segments: [], language: "en", modelName: "", sourceURL: audio
        )), audio: audio)
        let (coord, library) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        coord.stopRecording()

        coord.cancel()
        coord.reset()

        try await pollUntil { !FileManager.default.fileExists(atPath: audio.path) }
        #expect(await session.cancelCalls == 1)
        #expect(coord.phase == .idle)
        #expect(await library.list().isEmpty)
    }

    @Test("a finished take that was cancelled removes its working file")
    func cancelledFinishedTakeRemovesItsFile() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: LoadingSession(load: .fails("unused")))
        coord.cancelRecording()

        coord.handleStreamingEvent(.finished(Transcript(segments: [], language: "en", modelName: "", sourceURL: audio)), generation: 0)

        try await pollUntil { !FileManager.default.fileExists(atPath: audio.path) }
        #expect(await library.list().isEmpty)
    }

    @Test("a saved take removes its working file once the library holds the audio", .timeLimit(.minutes(1)))
    func savedTakeRemovesItsFile() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: LoadingSession(load: .fails("unused")))
        let segment = TranscriptSegment(id: 0, start: 0, end: 1, text: "Hello there")

        coord.handleStreamingEvent(.finished(Transcript(segments: [segment], language: "en", modelName: "", sourceURL: audio)), generation: 0)

        try await pollUntil { !FileManager.default.fileExists(atPath: audio.path) }
        #expect(await library.list().count == 1)
    }

    @Test("a take discarded while it is being saved leaves no entry", .timeLimit(.minutes(1)))
    func discardWhileSavingLeavesNoEntry() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, library) = try makeCoordinator(session: LoadingSession(load: .fails("unused")))
        var refreshed = 0
        coord.onSalvage = { refreshed += 1 }
        let segment = TranscriptSegment(id: 0, start: 0, end: 1, text: "Hello there")

        coord.handleStreamingEvent(.finished(Transcript(segments: [segment], language: "en", modelName: "", sourceURL: audio)), generation: 0)
        coord.cancelRecording()

        try await pollUntil { refreshed == 1 }
        #expect(await library.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: audio.path))
    }

    @Test("a take whose first words were dropped while the model loaded is transcribed again from its audio", .timeLimit(.minutes(1)))
    func droppedWordsComeFromTheFile() async throws {
        let audio = try TestAudio.writeWav(
            samples: 16_000, named: "parola-recording-\(UUID().uuidString).wav", in: FileManager.default.temporaryDirectory
        )
        defer { try? FileManager.default.removeItem(at: audio) }
        let early = TranscriptSegment(id: 0, start: 0, end: 0.5, text: "Early words.")
        let late = TranscriptSegment(id: 1, start: 0.5, end: 1, text: "Late words.")
        let model = "openai_whisper-tiny"
        let session = LoadingSession(
            load: .finishes(Transcript(segments: [late], language: "en", modelName: model, sourceURL: audio)), audio: audio
        )
        session.backlog.markDropped()
        let (coord, library) = try makeCoordinator(session: session)
        let markedMeanwhile = Mutex(false)
        coord.transcribeFile = { _, _, _ in
            let marked = await library.list().first?.holdsLiveText == true
            markedMeanwhile.withLock { $0 = marked }
            return Transcript(segments: [early, late], language: "en", modelName: model)
        }
        var completed: [LibraryEntry] = []
        coord.onComplete = { completed.append($0) }
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        coord.stopRecording()
        await session.release()

        try await pollUntil { !completed.isEmpty }
        let id = try #require(completed.first?.id)
        #expect(markedMeanwhile.withLock { $0 }, "an app killed before the run ends leaves an entry that says words are missing")
        let landed = try await library.load(id)
        #expect(landed.document.transcript.segments.map(\.text) == ["Early words.", "Late words."])
        #expect(!landed.entry.holdsLiveText)
        #expect(completed.count == 1)
        #expect(await library.list().count == 1)
    }

    @Test("a full disk stops the take, saves what there is and says why", .timeLimit(.minutes(1)))
    func fullDiskStopsTheTake() async throws {
        let audio = try TestAudio.writeWav(
            samples: 16_000, named: "parola-recording-\(UUID().uuidString).wav", in: FileManager.default.temporaryDirectory
        )
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = MockStreamingTranscriber(
            response: MockTranscriberResponse(
                segments: [.init(start: 0, end: 1, text: "Kept.")], recordedAudio: audio, writeFailure: FixedFailureText.recordingDiskFull
            ),
            clock: ContinuousClock()
        )
        let (coord, library) = try makeCoordinator(session: session)
        var notices: [String] = []
        coord.postTakeNotice = { notices.append($0) }
        let full = FailureText.message(for: CaptureInterrupted(url: audio, reason: FixedFailureText.recordingDiskFull))

        coord.startRecording()

        try await pollUntil { coord.phase == .failed(message: full) }
        #expect(notices == [full])
        #expect(!coord.hasTake)
        let entry = try #require(await library.list().first)
        let saved = try await library.load(entry.id).document
        #expect(saved.transcript.segments.map(\.text) == ["Kept."])
        #expect(saved.audioURL != nil)
    }

    @Test("a take that breaks off keeps the lines already heard with its audio", .timeLimit(.minutes(1)))
    func brokenTakeKeepsItsLines() async throws {
        let audio = try TestAudio.writeWav(
            samples: 16_000, named: "parola-recording-\(UUID().uuidString).wav", in: FileManager.default.temporaryDirectory
        )
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = MockStreamingTranscriber(
            response: MockTranscriberResponse(
                segments: [.init(start: 0, end: 1, text: "Heard before.")],
                failure: MockTranscriberFailure(code: .transcriptionFailed, message: "it broke"), recordedAudio: audio
            ),
            clock: ContinuousClock()
        )
        let (coord, library) = try makeCoordinator(session: session)
        var notices: [String] = []
        coord.postTakeNotice = { notices.append($0) }

        coord.startRecording()

        try await pollUntil { !notices.isEmpty }
        let entry = try #require(await library.list().first)
        #expect(try await library.load(entry.id).document.transcript.segments.map(\.text) == ["Heard before."])
        #expect(notices.first?.contains("saved to your library") == true)
    }

    @Test("a model that fails to load after capture lands the audio as an entry and says so", .timeLimit(.minutes(1)))
    func loadFailureKeepsTheAudio() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(load: .fails("the model would not load"), audio: audio)
        let (coord, library) = try makeCoordinator(session: session)
        var salvaged = 0
        coord.onSalvage = { salvaged += 1 }
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        await session.release()

        try await pollUntil { if case .failed = coord.phase { return true } else { return false } }
        let entries = await library.list()
        #expect(entries.count == 1)
        #expect(salvaged == 1)
        if case .failed(let message) = coord.phase { #expect(message.contains("saved to your library")) }
        #expect(!FileManager.default.fileExists(atPath: audio.path), "the working copy goes once the entry holds the audio")
        #expect(!coord.isRecordingSessionActive)
    }

    @Test("a finished take is read once more as a whole, unless the person says no, or a spared battery with a model slower than Parakeet", .timeLimit(.minutes(1)), arguments: [
        (true, false, "openai_whisper-small", true), (false, false, "openai_whisper-small", false), (true, true, "openai_whisper-small", false),
        (true, true, ModelCatalog.ultraID, true), (false, false, ModelCatalog.ultraID, false),
    ])
    func finishedTakeIsReadAgain(isOn: Bool, sparesPower: Bool, model: String, isReadAgain: Bool) async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        func words(_ text: String) -> Transcript {
            Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: text)], language: "en", modelName: "openai_whisper-small", sourceURL: audio)
        }
        let session = LoadingSession(load: .finishes(words("The live words.")), audio: audio)
        let (coord, library) = try makeCoordinator(session: session, readsTakesAgain: isOn, model: model)
        coord.isSparingPower = { sparesPower }
        coord.transcribeFile = { _, _, _ in words("The words read again.") }
        var completed = 0
        coord.onComplete = { _ in completed += 1 }

        coord.startRecording()
        while await !session.loading { await Task.yield() }
        await session.release()
        try await pollUntil { completed > 0 }

        let entry = try #require(await library.list().first)
        let kept = try await library.load(entry.id).document.transcript.segments.map(\.text)
        #expect(kept == [isReadAgain ? "The words read again." : "The live words."])
        #expect(completed == 1, "the steps after a take run once")
    }

    @Test("a take saved before its model was here is transcribed once it is, and only once", .timeLimit(.minutes(1)))
    func waitingTakeGetsItsWords() async throws {
        let audio = try makeAudio(bytes: 20_000)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(load: .fails("the model would not load"), audio: audio)
        let (coord, library) = try makeCoordinator(session: session)
        var isHere = false
        coord.isModelInstalled = { _ in isHere }
        let runs = Mutex(0)
        coord.transcribeFile = { url, options, _ in
            runs.withLock { $0 += 1 }
            return Transcript(
                segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: "First note.")], language: "en", modelName: options.model ?? "", sourceURL: url
            )
        }
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        await session.release()
        try await pollUntil { if case .failed = coord.phase { return true } else { return false } }
        #expect(coord.transcribeWaitingTakes() == nil, "its model isn't here yet")

        isHere = true
        coord.reset()
        await coord.transcribeWaitingTakes()?.value

        let entry = try #require(await library.list().first)
        #expect(try await library.load(entry.id).document.transcript.segments.map(\.text) == ["First note."])
        #expect(coord.transcribeWaitingTakes() == nil)
        #expect(runs.withLock { $0 } == 1)
    }

    @Test("a model that fails to load before any audio leaves no file and no entry", .timeLimit(.minutes(1)))
    func loadFailureWithoutAudioKeepsNothing() async throws {
        let audio = try makeAudio(bytes: 44)
        defer { try? FileManager.default.removeItem(at: audio) }
        let session = LoadingSession(load: .fails("the model would not load"), audio: audio)
        let (coord, library) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        await session.release()

        try await pollUntil { if case .failed = coord.phase { return true } else { return false } }
        #expect(await library.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: audio.path))
    }

    @Test("Cancel during the load does not turn into a failure once the load unwinds", .timeLimit(.minutes(1)))
    func cancelDuringLoadStaysIdle() async throws {
        let session = LoadingSession(load: .fails("unused"))
        let (coord, _) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        let recording = coord.streamingTask
        coord.cancel()
        coord.reset()

        await recording?.value
        #expect(coord.phase == .idle)
        #expect(!coord.isRecordingSessionActive)
    }

    @Test("a second Record while the first take is finishing is ignored", .timeLimit(.minutes(1)))
    func recordDuringFinishingIsIgnored() async throws {
        let session = LoadingSession(load: .finishes(Transcript(segments: [], language: "en", modelName: "")))
        let (coord, _) = try makeCoordinator(session: session)
        let made = Counter()
        coord.makeStreamingSession = { made.count += 1; return session }
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        coord.stopRecording()

        coord.startRecording()

        #expect(made.count == 1)
        #expect(coord.phase == .finishing)
        let endedAtOnce = await coord.finishingTakeEnded(within: .milliseconds(150))
        #expect(!endedAtOnce)
        await session.release()
        let ended = await coord.finishingTakeEnded(within: .seconds(10))
        #expect(ended)
        try await pollUntil { coord.phase == .idle }
    }

    @Test("a file run that fails during a take leaves the take's page alone, and is told once the take is over", .timeLimit(.minutes(1)))
    func failedFileRunLeavesTheTakeAlone() async throws {
        let audio = try makeAudio(bytes: 44)
        defer { try? FileManager.default.removeItem(at: audio) }
        let (coord, _) = try makeCoordinator(session: LoadingSession(load: .fails("unused")))
        let (held, release) = AsyncStream.makeStream(of: Void.self)
        coord.transcribeFile = { _, _, _ in
            for await _ in held {}
            throw ParolaError.captureUnavailable("boom")
        }
        let run = Task { await coord.transcribeImportedFile(at: audio) }
        try await pollUntil { if case .transcribing = coord.phase { return true } else { return false } }

        coord.startRecording()
        release.finish()
        _ = await run.value

        #expect(coord.takePhase == .recording)
        #expect(coord.phase == .recording)
        #expect(coord.hasTake)
        coord.cancel()
        coord.reset()
        #expect(coord.takePhase == .idle)
        if case .failed = coord.phase {} else { Issue.record("the file's failure was lost") }
    }

    @Test("a cancellation nobody asked for is a failure, not a quiet exit", .timeLimit(.minutes(1)))
    func unaskedCancellationFails() async throws {
        let session = LoadingSession(load: .cancelsOnItsOwn)
        let (coord, _) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }

        await session.release()

        try await pollUntil { if case .failed = coord.phase { return true } else { return false } }
    }

    @Test("finishing keeps the words on screen and a download tick does not leave the finishing phase", .timeLimit(.minutes(1)))
    func finishingKeepsTheTranscriptAndPhase() async throws {
        let session = LoadingSession(load: .finishes(Transcript(segments: [], language: "en", modelName: "")))
        let (coord, _) = try makeCoordinator(session: session)
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        coord.handleStreamingEvent(.confirmed(TranscriptSegment(id: 0, start: 0, end: 1, text: "so far")))
        let progress = coord.makeDownloadProgressHandler(resumingTo: { .recording })

        coord.stopRecording()
        progress(0.4)
        await Task.yield()
        await Task.yield()

        #expect(coord.phase == .finishing)
        #expect(coord.liveSegments.map(\.text) == ["so far"])
        await session.release()
        try await pollUntil { coord.phase == .idle }
    }

    @Test("a stop that returns at once during a download keeps the take finishing until its stream ends", .timeLimit(.minutes(1)))
    func stopDuringADownloadKeepsFinishing() async throws {
        let session = LoadingSession(
            load: .finishes(Transcript(segments: [], language: "en", modelName: "")), stopWaitsForLoad: false
        )
        let (coord, _) = try makeCoordinator(session: session)
        let made = Counter()
        coord.makeStreamingSession = { made.count += 1; return session }
        coord.startRecording()
        while await !session.loading { await Task.yield() }
        let progress = coord.makeDownloadProgressHandler(resumingTo: { .recording })

        coord.stopRecording()
        progress(0.4)
        await Task.yield()
        await Task.yield()
        coord.startRecording()

        #expect(coord.phase == .finishing)
        #expect(made.count == 1, "a second Record is ignored until the first take's stream ends")
        progress(1)
        await Task.yield()
        await Task.yield()
        #expect(coord.phase == .finishing, "the end of a download hands the phase back to finishing, not recording")
        await session.release()
        try await pollUntil { coord.phase == .idle }
    }
}

@MainActor
private final class Counter {
    var count = 0
}
