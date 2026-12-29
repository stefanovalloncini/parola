import Foundation
import os
import Testing
@testable import Parola
import ParolaCore

@Suite("Speakers after the text")
@MainActor
struct SpeakerRunsTests {
    @MainActor private struct Rig {
        let folder: URL
        let library: LibraryStore
        let settings: UserSettings
        let coordinator: TranscriptionCoordinator
        let audio: URL

        var speakers: SpeakerRuns { coordinator.speakers }
        func stored(_ id: LibraryEntry.ID) async throws -> Transcript { try await library.load(id).document.transcript }
    }

    private struct Failure: Error {}

    private nonisolated static let lines = ["Are we ready?", "Yes, we are.", "Good."]

    private nonisolated static func transcript(_ speakers: [String?] = [nil, nil, nil]) -> Transcript {
        Transcript(
            segments: zip(lines, speakers).enumerated().map { index, line in
                TranscriptSegment(id: index, start: Double(index), end: Double(index + 1), text: line.0, speaker: line.1)
            },
            language: "en", modelName: "test", durationSeconds: 3
        )
    }

    private nonisolated static func labelled(_ transcript: Transcript, _ speakers: [String]) -> Transcript {
        var labelled = transcript
        for index in labelled.segments.indices { labelled.segments[index].speaker = speakers[index % speakers.count] }
        return labelled
    }

    private func makeRig(detects: Bool = true) throws -> Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-speakers-\(UUID().uuidString)", isDirectory: true)
        let library = LibraryStore(libraryURL: folder.appendingPathComponent("Library", isDirectory: true))
        let settings = UserSettings(defaults: temporaryDefaults())
        settings.detectsSpeakers = detects
        let coordinator = TranscriptionCoordinator(library: library, settings: settings)
        coordinator.isModelInstalled = { _ in true }
        coordinator.transcribeFile = { _, _, _ in Self.transcript() }
        coordinator.speakers.freeMemory = {}
        coordinator.speakers.hasModels = { true }
        return Rig(folder: folder, library: library, settings: settings, coordinator: coordinator, audio: try TestAudio.writeWav(samples: 48_000, named: "talk.wav", in: folder))
    }

    private func recording(_ speakers: [String?], in rig: Rig) async throws -> LibraryEntry.ID {
        try await rig.library.add(transcript: Self.transcript(speakers), audioSource: rig.audio).id
    }

    @Test("the text is in the library before anyone looks for the speakers, and the labels follow", .timeLimit(.minutes(1)))
    func textFirst() async throws {
        let rig = try makeRig()
        let library = rig.library
        let read = OSAllocatedUnfairLock<[String]>(initialState: [])
        rig.speakers.find = { transcript, _, _ in
            let stored = await library.list()
            let words = try await library.load(stored[0].id).document.transcript.segments.map(\.text)
            read.withLock { $0 = words }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }

        guard case .saved(let entry) = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        await rig.speakers.start()?.value

        #expect(read.withLock(\.self) == Self.lines)
        let stored = try await rig.stored(entry.id)
        #expect(stored.segments.map(\.text) == Self.lines)
        #expect(stored.segments.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 1"])
        #expect(rig.settings.recordingsWaitingForSpeakers.isEmpty)
    }

    @Test("with the setting off nobody looks for speakers", .timeLimit(.minutes(1)))
    func staysOff() async throws {
        let rig = try makeRig(detects: false)
        guard case .saved = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        #expect(rig.speakers.start() == nil && rig.settings.recordingsWaitingForSpeakers.isEmpty)
    }

    @Test("a line edited, one deleted and a name given while the voices are told apart all stay", .timeLimit(.minutes(1)))
    func editsWin() async throws {
        let rig = try makeRig()
        let library = rig.library
        let id = try await recording(["Speaker 1", "Speaker 2", "Speaker 1"], in: rig)
        rig.speakers.find = { transcript, _, _ in
            try await library.mutateTranscript(for: id) { stored in
                stored.segments[0].text = "Is everyone ready?"
                stored.segments[1].speaker = "Anna"
                stored.segments.remove(at: 2)
            }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.ask(for: id, people: nil)
        await rig.speakers.start()?.value

        let stored = try await rig.stored(id)
        #expect(stored.segments.map(\.text) == ["Is everyone ready?", "Yes, we are."])
        #expect(stored.segments.map(\.speaker) == ["Speaker 1", "Anna"])
    }

    @Test("labels wait while a line is open for editing", .timeLimit(.minutes(1)))
    func openLineHoldsLabels() async throws {
        let rig = try makeRig()
        let id = try await recording([nil, nil, nil], in: rig)
        let isFound = OSAllocatedUnfairLock(initialState: false)
        rig.speakers.find = { transcript, _, _ in
            isFound.withLock { $0 = true }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.openLine = id
        rig.speakers.ask(for: id, people: nil)
        try await pollUntil { isFound.withLock(\.self) }
        try await Task.sleep(for: .milliseconds(400))
        #expect(try await rig.stored(id).uniqueSpeakers.isEmpty)

        rig.speakers.openLine = nil
        await rig.speakers.start()?.value
        #expect(try await rig.stored(id).uniqueSpeakers == ["Speaker 1", "Speaker 2"])
    }

    @Test("a recording that is being trimmed is passed over, and gets its speakers after the trim", .timeLimit(.minutes(1)))
    func trimGoesFirst() async throws {
        let rig = try makeRig()
        let id = try await recording([nil, nil, nil], in: rig)
        var isTrimmed = true, looked = 0
        rig.speakers.isBeingTrimmed = { _ in isTrimmed }
        rig.speakers.find = { transcript, _, _ in
            await MainActor.run { looked += 1 }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.ask(for: id, people: nil)
        await rig.speakers.start()?.value
        #expect(looked == 0)
        #expect(rig.speakers.isWaiting(id))

        isTrimmed = false
        rig.speakers.lookAgain()
        await rig.speakers.start()?.value
        #expect(try await rig.stored(id).uniqueSpeakers == ["Speaker 1", "Speaker 2"])
    }

    @Test("a failure leaves the text as it is and says so on its page", .timeLimit(.minutes(1)))
    func failureKeepsText() async throws {
        let rig = try makeRig()
        rig.speakers.find = { _, _, _ in throw Failure() }
        var told: [String] = []
        rig.speakers.tell = { message, _ in told.append(message); return true }

        guard case .saved(let entry) = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        await rig.speakers.start()?.value
        let stored = try await rig.stored(entry.id)
        #expect(stored.segments == Self.transcript().segments)
        #expect(stored.speakersSkipped == .failed)
        #expect(told.isEmpty && rig.settings.recordingsWaitingForSpeakers.isEmpty)

        rig.speakers.ask(for: entry.id, people: 2)
        await rig.speakers.start()?.value
        #expect(told.count == 1, "somebody who asked is told")
        #expect(try await rig.stored(entry.id).segments == Self.transcript().segments)
    }

    @Test("one voice gets no label", .timeLimit(.minutes(1)))
    func oneVoice() async throws {
        let rig = try makeRig()
        rig.speakers.find = { transcript, _, _ in Self.labelled(transcript, ["Speaker 1"]) }
        guard case .saved(let entry) = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        await rig.speakers.start()?.value
        #expect(try await rig.stored(entry.id).segments == Self.transcript().segments)
        #expect(rig.settings.recordingsWaitingForSpeakers.isEmpty)
    }

    @Test("a file that comes in ends the run, gets its text at once, and both get their speakers after it", .timeLimit(.minutes(1)))
    func textGoesFirst() async throws {
        let rig = try makeRig()
        let runs = OSAllocatedUnfairLock(initialState: 0)
        rig.speakers.find = { transcript, _, _ in
            if runs.withLock({ $0 += 1; return $0 }) == 1 { try await Task.sleep(for: .seconds(600)) }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        guard case .saved(let first) = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        try await pollUntil { runs.withLock(\.self) == 1 }
        #expect(rig.settings.recordingsWaitingForSpeakers[first.id]?.tries == 1)

        guard case .saved(let second) = await rig.coordinator.transcribeImportedFile(at: rig.audio) else { throw Failure() }
        #expect(try await rig.stored(second.id).segments.map(\.text) == Self.lines)
        await rig.speakers.start()?.value
        for id in [first.id, second.id] { #expect(try await rig.stored(id).uniqueSpeakers.count == 2) }
        #expect(rig.settings.recordingsWaitingForSpeakers.isEmpty)
    }

    @Test("Record ends the run at once and nothing goes on beside the recording", .timeLimit(.minutes(1)))
    func recordingGoesFirst() async throws {
        let rig = try makeRig()
        let id = try await recording([nil, nil, nil], in: rig)
        rig.coordinator.requestMicrophonePermission = {
            try? await Task.sleep(for: .milliseconds(500))
            return false
        }
        let runs = OSAllocatedUnfairLock(initialState: 0)
        rig.speakers.find = { transcript, _, _ in
            if runs.withLock({ $0 += 1; return $0 }) == 1 { try await Task.sleep(for: .seconds(600)) }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.textIsSaved(id)
        try await pollUntil { runs.withLock(\.self) == 1 }

        rig.coordinator.startRecording()
        #expect(rig.speakers.runningID == nil)
        try await pollUntil { !rig.speakers.isWorking }
        #expect(rig.coordinator.phase == .recording && runs.withLock(\.self) == 1)
        #expect(rig.settings.recordingsWaitingForSpeakers[id] == SpeakerRequest())
        await rig.speakers.start()?.value
        #expect(!rig.coordinator.phase.isBusy)
        #expect(try await rig.stored(id).uniqueSpeakers.count == 2)
    }

    @Test("a recording deleted meanwhile stays deleted, without labels, and gets them once it is put back", .timeLimit(.minutes(1)))
    func deletedMeanwhile() async throws {
        let rig = try makeRig()
        let library = rig.library
        let id = try await recording([nil, nil, nil], in: rig)
        rig.speakers.find = { transcript, _, _ in
            if try await library.load(id).entry.deletedAt == nil, transcript.uniqueSpeakers.isEmpty { try await library.delete(id) }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.textIsSaved(id)
        await rig.speakers.start()?.value
        #expect(try await rig.library.load(id).entry.deletedAt != nil)
        #expect(try await rig.stored(id).uniqueSpeakers.isEmpty)

        try await library.restore(id)
        rig.speakers.find = { transcript, _, _ in Self.labelled(transcript, ["Speaker 1", "Speaker 2"]) }
        await rig.coordinator.transcribeReturnedTakes().value
        await rig.speakers.start()?.value
        #expect(try await rig.stored(id).uniqueSpeakers.count == 2)
    }

    @Test("a run that ended the app twice isn't tried a third time, and one off the screen doesn't count", .timeLimit(.minutes(1)))
    func countsTries() async throws {
        let rig = try makeRig()
        let id = try await recording([nil, nil, nil], in: rig)
        let (gate, open) = AsyncStream<Void>.makeStream()
        rig.speakers.find = { transcript, _, _ in
            for await _ in gate { break }
            return Self.labelled(transcript, ["Speaker 1", "Speaker 2"])
        }
        rig.speakers.textIsSaved(id)
        try await pollUntil { rig.speakers.runningID == id }
        #expect(rig.settings.recordingsWaitingForSpeakers[id]?.tries == 1)
        rig.coordinator.leftScreen()
        #expect(rig.settings.recordingsWaitingForSpeakers[id]?.tries == 0)
        rig.coordinator.cameBack()
        #expect(rig.settings.recordingsWaitingForSpeakers[id]?.tries == 1)
        open.yield()
        await rig.speakers.start()?.value

        let other = try await recording([nil, nil, nil], in: rig)
        rig.settings.recordingsWaitingForSpeakers = [other: SpeakerRequest(tries: 2)]
        await rig.speakers.start()?.value
        #expect(try await rig.stored(other).segments == Self.transcript().segments)
        #expect(rig.settings.recordingsWaitingForSpeakers.isEmpty)
    }

    @Test("a recording that is too long is left alone, and whoever asked hears why", .timeLimit(.minutes(1)))
    func tooLong() async throws {
        let rig = try makeRig()
        let id = try await recording([nil, nil, nil], in: rig)
        rig.speakers.longestSeconds = 2
        var told: [String] = []
        rig.speakers.tell = { message, _ in told.append(message); return true }
        rig.speakers.find = { _, _, _ in
            Issue.record("nothing may be read")
            throw Failure()
        }
        rig.speakers.ask(for: id, people: nil)
        await rig.speakers.start()?.value
        #expect(told == [SpeakerRuns.tooLong(2)])
        #expect(rig.settings.recordingsWaitingForSpeakers.isEmpty)

        #expect(SpeakerRuns.longestSeconds(memory: 3_100_000_000) == 2 * 3600, "about what a phone with 6 GB gives an app")
        #expect(SpeakerRuns.longestSeconds(memory: 1_000_000_000) == 1800)
        #expect(SpeakerRuns.longestSeconds(memory: 16_000_000_000) == 4 * 3600)
    }
}

@Suite("Fitting the voices to a transcript")
struct SpeakerLabelsTests {
    private func line(_ id: Int, _ start: Double, _ end: Double, _ text: String, _ speaker: String? = nil) -> TranscriptSegment {
        TranscriptSegment(id: id, start: start, end: end, text: text, speaker: speaker)
    }

    private func transcript(_ lines: [TranscriptSegment]) -> Transcript { Transcript(segments: lines, language: "en", modelName: "test") }

    private func summary(_ transcript: Transcript) -> [String] { transcript.segments.map { "\($0.speaker ?? "-"): \($0.text)" } }

    @Test("a line two people share is cut, but not one whose translation would be torn")
    func cutsLines() {
        let asked = transcript([line(0, 0, 4, "Ready? Yes."), line(1, 4, 8, "Good. Thanks.")])
        let heard = transcript([
            line(0, 0, 2, "Ready?", "Speaker 1"), line(2, 2, 4, "Yes.", "Speaker 2"),
            line(1, 4, 7, "Good.", "Speaker 1"), line(3, 7, 8, "Thanks.", "Speaker 2"),
        ])
        var stored = asked
        stored.translation = TranscriptTranslation(targetLanguage: "it", segments: [1: "Bene. Grazie."], createdAt: .now, provider: "test")
        let fitted = SpeakerLabels(asked: asked, heard: heard).fitted(to: stored)
        #expect(summary(fitted) == ["Speaker 1: Ready?", "Speaker 2: Yes.", "Speaker 1: Good. Thanks."])
        #expect(fitted.segments.map(\.id) == [0, 2, 1])
        #expect(fitted.translation == stored.translation)
    }

    @Test("lines split or joined meanwhile keep their words and go to the voice heard in their time")
    func linesMovedMeanwhile() {
        let asked = transcript([line(0, 0, 4, "Ready? Yes."), line(1, 4, 6, "Good."), line(2, 6, 8, "Bye.")])
        let heard = transcript([
            line(0, 0, 2, "Ready?", "Speaker 1"), line(3, 2, 4, "Yes.", "Speaker 2"), line(1, 4, 6, "Good.", "Speaker 1"), line(2, 6, 8, "Bye.", "Speaker 2"),
        ])
        // The new line has the number the diarizer gave to its own cut.
        let stored = transcript([line(3, 0, 2, "Ready?"), line(4, 2, 4, "Yes!"), line(1, 4, 8, "Good. Bye now.")])
        let fitted = SpeakerLabels(asked: asked, heard: heard).fitted(to: stored)
        #expect(fitted.segments.map(\.text) == ["Ready?", "Yes!", "Good. Bye now."])
        #expect(fitted.segments.prefix(2).map(\.speaker) == ["Speaker 1", "Speaker 2"])
    }

    @Test("names go with the voices that speak most of their lines")
    func namesStay() {
        let asked = transcript([line(0, 0, 10, "One.", "Anna"), line(1, 10, 20, "Two.", "Ben"), line(2, 20, 26, "Three.", "Anna"), line(3, 26, 30, "Four.", "Anna")])
        let heard = transcript([line(0, 0, 10, "One.", "Speaker 1"), line(1, 10, 20, "Two.", "Speaker 2"), line(2, 20, 26, "Three.", "Speaker 1"), line(3, 26, 30, "Four.", "Speaker 3")])
        #expect(SpeakerLabels(asked: asked, heard: heard).fitted(to: asked).segments.map(\.speaker) == ["Anna", "Ben", "Anna", "Speaker 3"])

        var silent = heard
        silent.segments[1].speaker = nil
        #expect(SpeakerLabels(asked: asked, heard: silent).fitted(to: asked).segments.map(\.speaker) == ["Anna", "Ben", "Anna", "Speaker 3"])
    }

    @Test("a single voice takes numbers away and leaves names alone")
    func singleVoice() {
        let numbered = transcript([line(0, 0, 1, "One.", "Speaker 1"), line(1, 1, 2, "Two.", "Speaker 2")])
        let heard = transcript([line(0, 0, 1, "One.", "Speaker 1"), line(1, 1, 2, "Two.", "Speaker 1")])
        #expect(SpeakerLabels(asked: numbered, heard: heard).fitted(to: numbered).uniqueSpeakers.isEmpty)
        let named = transcript([line(0, 0, 1, "One.", "Anna"), line(1, 1, 2, "Two.", "Speaker 2")])
        #expect(SpeakerLabels(asked: named, heard: heard).fitted(to: named) == named)

        let long = transcript([line(0, 0, 1600, "A talk."), line(1, 1600, 1606, "A cough.")])
        let stray = transcript([line(0, 0, 1600, "A talk.", "Speaker 1"), line(1, 1600, 1606, "A cough.", "Speaker 2")])
        #expect(SpeakerLabels(asked: long, heard: stray).fitted(to: long) == long)
        #expect(SpeakerLabels(asked: long, heard: stray, isCountGiven: true).fitted(to: long).uniqueSpeakers.count == 2)
    }
}
