import Foundation
import os
import Testing
@testable import Parola
import ParolaCore

private final class ProbeSession: StreamingTranscriber {
    struct Calls: Sendable {
        var started = false
        var pauses: [Bool] = []
        var stops = 0
        var cancels = 0
    }

    let calls = OSAllocatedUnfairLock(initialState: Calls())
    private let continuation = OSAllocatedUnfairLock<AsyncStream<StreamingEvent>.Continuation?>(initialState: nil)
    private let transcript: Transcript

    init(transcript: Transcript) {
        self.transcript = transcript
    }

    func start(
        options: TranscriptionOptions,
        speakerLabeler: (any StreamingSpeakerLabeler)?,
        downloadProgress: (@Sendable (Double) -> Void)?
    ) async throws -> AsyncStream<StreamingEvent> {
        let (stream, continuation) = AsyncStream.makeStream(of: StreamingEvent.self)
        self.continuation.withLock { $0 = continuation }
        calls.withLock { $0.started = true }
        return stream
    }

    func setPaused(_ paused: Bool) async {
        calls.withLock { $0.pauses.append(paused) }
    }

    func stop() async {
        calls.withLock { $0.stops += 1 }
        continuation.withLock { continuation in
            continuation?.yield(.finished(transcript))
            continuation?.finish()
        }
    }

    func cancel() async {
        calls.withLock { $0.cancels += 1 }
        continuation.withLock { $0?.finish() }
    }

}

@Suite("Recording screen")
@MainActor
struct RecordingScreenTests {
    @Test("Discard asks first and only a confirmation discards")
    func discardAsksFirst() {
        var gate = RecordingDiscardGate()
        var discarded = 0

        gate.confirm { discarded += 1 }
        #expect(discarded == 0)

        gate.requestDiscard()
        #expect(gate.isConfirming)
        #expect(discarded == 0)

        gate.keep()
        gate.confirm { discarded += 1 }
        #expect(discarded == 0)
        #expect(!gate.isConfirming)

        gate.requestDiscard()
        gate.confirm { discarded += 1 }
        #expect(discarded == 1)
        #expect(!gate.isConfirming)
    }

    @Test("A take whose page is put aside goes on untouched, nothing plays into it, and asking for its page starts no other", .timeLimit(.minutes(1)))
    func putAside() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("parola-put-aside-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let model = AppModel(libraryURL: tmp, defaults: temporaryDefaults())
        let link = try #require(URL(string: "parola://recording"))
        await model.handleIncoming(url: link)
        #expect(!model.coordinator.hasTake)

        let session = ProbeSession(transcript: Transcript(segments: [], language: "en", modelName: ""))
        var sessions = 0
        model.coordinator.audioSession = NoAudioSession()
        model.coordinator.requestMicrophonePermission = { true }
        model.coordinator.makeStreamingSession = {
            sessions += 1
            return session
        }
        model.recordingPage.isOpen = true
        model.coordinator.startRecording()
        try await pollUntil { session.calls.withLock(\.started) }

        model.recordingPage.isOpen = false
        await model.handleIncoming(url: link)
        #expect(model.recordingPage.requests == 2)
        // The Action Button, pressed again.
        model.coordinator.startRecording()

        let sound = try TestAudio.writeWav(samples: 16_000, named: "\(UUID().uuidString).wav")
        model.playback.load(audioURL: sound, transcript: Transcript(segments: [], language: "en", modelName: ""))
        model.playback.play()
        #expect(!model.playback.isPlaying && !model.playback.isOutputActive)
        #expect(model.lastError != nil, "it says why")

        let calls = session.calls.withLock { $0 }
        #expect(calls.pauses.isEmpty && calls.stops == 0 && calls.cancels == 0 && sessions == 1)
        #expect(model.coordinator.takePhase == .recording)
        model.coordinator.cancelRecording()
        model.coordinator.reset()
        model.lastError = nil
        model.playback.play()
        #expect(model.playback.isPlaying && model.lastError == nil)
        model.playback.stepAside()
    }

    @Test("Stop while paused saves the take and never cancels it", .timeLimit(.minutes(1)))
    func stopWhilePausedSaves() async throws {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("parola-recording-screen-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let library = LibraryStore(libraryURL: tmp)
        let settings = UserSettings(defaults: temporaryDefaults())
        settings.showsLiveText = true
        settings.readsTakesAgain = false
        let coordinator = TranscriptionCoordinator(library: library, settings: settings)
        coordinator.audioSession = NoAudioSession()
        let transcript = Transcript(
            segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: "Kept.")],
            language: "en",
            modelName: "openai_whisper-tiny"
        )
        let session = ProbeSession(transcript: transcript)
        coordinator.makeStreamingSession = { session }
        coordinator.requestMicrophonePermission = { true }
        var saved: LibraryEntry?
        coordinator.onComplete = { saved = $0 }

        coordinator.startRecording()
        try await pollUntil { session.calls.withLock(\.started) }

        coordinator.setPaused(true)
        #expect(coordinator.isPaused)
        try await pollUntil { session.calls.withLock(\.pauses) == [true] }

        coordinator.stopRecording()
        #expect(!coordinator.isPaused)
        try await pollUntil { saved != nil }

        let calls = session.calls.withLock { $0 }
        #expect(calls.pauses == [true, false])
        #expect(calls.stops == 1)
        #expect(calls.cancels == 0)
        #expect(await library.list().count == 1)
    }
}
