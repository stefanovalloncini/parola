import AVFoundation
import Foundation
import Testing
@testable import Parola
@testable import ParolaCore

@Suite("Trimming a recording")
@MainActor
struct AudioTrimsTests {
    private struct Rig {
        let folder: URL
        let model: AppModel
        let id: LibraryEntry.ID

        var bundles: [String] { get throws { try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".parola") }.sorted() } }

        /// Every file of the recording as it lies on disk.
        func files() throws -> [String: Data] {
            let bundle = folder.appendingPathComponent("\(id).parola")
            return try Dictionary(uniqueKeysWithValues: FileManager.default.contentsOfDirectory(atPath: bundle.path).map {
                ($0, try Data(contentsOf: bundle.appendingPathComponent($0)))
            })
        }
    }

    private static let rate = 16_000

    /// Ten seconds: two lines, a middle of three that goes, and two more. Chapters, stars, notes and flags on both sides of it.
    private static let transcript = Transcript(
        segments: [
            TranscriptSegment(id: 0, start: 0.5, end: 1.5, text: "uno due", words: words(0, [("uno", 0.5, 0.9), ("due", 1.0, 1.4)])),
            TranscriptSegment(id: 1, start: 2.2, end: 3.8, text: "zebra", words: words(1, [("zebra", 2.4, 3.6)])),
            TranscriptSegment(id: 2, start: 6, end: 8, text: "tre quattro", words: words(2, [("tre", 6.2, 6.8), ("quattro", 7, 7.8)])),
        ],
        language: "it", modelName: "tiny", durationSeconds: 10,
        chapters: [Chapter(title: "Inizio", start: 0), Chapter(title: "Zebra", start: 2), Chapter(title: "Fine", start: 6)]
    )

    private static func words(_ segment: Int, _ tokens: [(String, Double, Double)]) -> [WordTiming] {
        tokens.enumerated().map { WordTiming(id: "\(segment)-\($0)", word: $1.0, start: $1.1, end: $1.2, probability: 1) }
    }

    private func makeRig() async throws -> Rig {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-trims-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sound = try TestAudio.writeWav(samples: 10 * Self.rate, named: "parola-trims-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: sound) }
        let store = LibraryStore(storeAt: folder, extraIndexer: nil, seams: LibraryStore.TestSeams())
        let id = try await store.add(transcript: Self.transcript, audioSource: sound, title: "Riunione").id
        try await store.setSegmentFavorite(true, segmentID: 1, for: id)
        try await store.setSegmentFavorite(true, segmentID: 2, for: id)
        try await store.setSegmentNote("via", segmentID: 1, for: id)
        try await store.setSegmentNote("resta", segmentID: 2, for: id)
        _ = try await store.setFlags([EntryFlag(time: 3), EntryFlag(time: 7.5)], for: id)
        return try await launched(folder, id)
    }

    /// The app started over the library as it lies there.
    private func launched(_ folder: URL, _ id: LibraryEntry.ID) async throws -> Rig {
        let rig = Rig(folder: folder, model: AppModel(libraryURL: folder, defaults: temporaryDefaults()), id: id)
        try await pollUntil { rig.model.libraryEntries.map(\.id) == [id] }
        return rig
    }

    private func isWhole(_ rig: Rig, seconds: Double) async throws -> Bool {
        let loaded = try await rig.model.library.load(rig.id)
        let audio = try AVAudioFile(forReading: try #require(loaded.document.audioURL))
        return abs(Double(audio.length) / Double(Self.rate) - seconds) < 0.001 && abs((loaded.entry.durationSeconds ?? 0) - seconds) < 0.001
    }

    @Test("the text, the stars, the notes and the chapters go with the sound, and Restore Original brings all of it back", .timeLimit(.minutes(1)))
    func trimsAndRestores() async throws {
        let rig = try await makeRig()
        let before = try await rig.model.library.load(rig.id)
        let sound = try rig.files()["audio.wav"]

        try await rig.model.trims.trim(rig.id, removing: [2..<4])

        let after = try await rig.model.library.load(rig.id)
        #expect(after.document.transcript.segments.map(\.text) == ["uno due", "tre quattro"])
        #expect(after.document.transcript.segments.last?.start == 4)
        #expect(after.document.transcript.segments.last?.words?.first?.start == 6.2 - 2)
        #expect(after.document.transcript.chapterList.map(\.title) == ["Inizio", "Zebra", "Fine"])
        #expect(after.document.transcript.chapterList.map(\.start) == [0, 2, 4])
        #expect(after.entry.manifest.favoriteSegments == [2] && after.entry.segmentNotes == ["2": "resta"])
        #expect(after.entry.flags.map(\.time) == [5.5])
        #expect(try await isWhole(rig, seconds: 8))
        #expect(rig.model.trims.swapped?.plan?.time(of: 7) == 5)
        try await pollUntil { rig.model.deletedEntries.count == 1 && rig.model.libraryEntries.first?.trimmed != nil }
        #expect(AudioTrims.note(for: after.entry, among: rig.model.deletedEntries) != nil)

        try await rig.model.trims.restoreOriginal(of: rig.id)

        let back = try await rig.model.library.load(rig.id)
        #expect(back.document.transcript == before.document.transcript)
        #expect(back.entry.manifest.favoriteSegments == [1, 2] && back.entry.segmentNotes == ["1": "via", "2": "resta"])
        #expect(back.entry.flags.map(\.time) == [3, 7.5])
        #expect(try rig.files()["audio.wav"] == sound)
        #expect(back.entry.trimmed == nil && rig.model.trims.swapped?.plan == nil)
        let kept = await rig.model.library.listDeleted()
        #expect(kept.map { $0.replacedBy?.kind } == [.afterTrim])
        await #expect(throws: TrimNotDone.self) { try await rig.model.trims.restoreOriginal(of: rig.id) }
    }

    @Test("closed at any step of a trim, the app starts with the whole recording, or with the trimmed one and its original", arguments: [
        TrimStep.rendering(1), .originalStaged, .originalListed, .newStaged, .swapped,
    ])
    func survivesAKill(at step: TrimStep) async throws {
        let rig = try await makeRig()
        let before = try rig.files()
        let dying = LibraryStore(storeAt: rig.folder, extraIndexer: nil, seams: LibraryStore.TestSeams(trimStep: {
            if $0 == step { throw TrimCrash() }
        }))
        await #expect(throws: TrimCrash.self) { _ = try await dying.trim(rig.id, removing: [2..<4]) }

        let next = try await launched(rig.folder, rig.id)
        await next.model.trims.settle().value

        if step == .swapped {
            #expect(try await isWhole(next, seconds: 8))
            let entry = try await next.model.library.load(rig.id).entry
            let original = try #require(AudioTrims.original(of: entry, among: await next.model.library.listDeleted()))
            #expect(try Data(contentsOf: original.bundleURL.appendingPathComponent("audio.wav")) == before["audio.wav"])
            try await next.model.trims.restoreOriginal(of: rig.id)
        } else {
            #expect(try next.bundles == ["\(rig.id).parola"])
            #expect(try next.files()["manifest.json"] == before["manifest.json"])
        }
        #expect(try await isWhole(next, seconds: 10))
        #expect(try next.files()["audio.wav"] == before["audio.wav"])
        #expect(try await next.model.library.load(rig.id).document.transcript.segments == Self.transcript.segments)
        let scratch = rig.folder.appendingPathComponent(LibraryStore.trimFolderName).path
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: scratch)) ?? []).isEmpty)
    }

    @Test("closed at any step of a restore, the app starts with one of the two whole, and the other in Recently Deleted", arguments: [
        TrimStep.originalStaged, .originalListed, .newStaged, .swapped,
    ])
    func survivesAKillInARestore(at step: TrimStep) async throws {
        let rig = try await makeRig()
        try await rig.model.trims.trim(rig.id, removing: [2..<4])
        let original = try #require(await rig.model.library.listDeleted().first)
        let dying = LibraryStore(storeAt: rig.folder, extraIndexer: nil, seams: LibraryStore.TestSeams(trimStep: {
            if $0 == step { throw TrimCrash() }
        }))
        await #expect(throws: TrimCrash.self) { _ = try await dying.restoreReplacedContent(of: rig.id, from: original.id) }

        let next = try await launched(rig.folder, rig.id)
        await next.model.trims.settle().value

        #expect(try await isWhole(next, seconds: step == .swapped ? 10 : 8))
        let kinds = await next.model.library.listDeleted().compactMap { $0.replacedBy?.kind }
        #expect(kinds.contains(step == .swapped ? .afterTrim : .beforeTrim))
    }

    @Test("without room for the new file nothing is written, and a disk that fills up meanwhile leaves the recording as it was")
    func diskFull() async throws {
        let rig = try await makeRig()
        let before = try rig.files()
        rig.model.trims.freeSpace = { _ in AudioTrims.spareBytes + 1_000 }
        await #expect(throws: TrimNotDone(reason: TrimFailure.message(for: TrimRefusal.notEnoughRoom))) {
            try await rig.model.trims.trim(rig.id, removing: [2..<4])
        }
        #expect(try rig.files() == before && rig.bundles.count == 1)

        for step in [TrimStep.originalStaged, .originalListed, .newStaged] {
            let filling = LibraryStore(storeAt: rig.folder, extraIndexer: nil, seams: LibraryStore.TestSeams(trimStep: {
                if $0 == step { throw CocoaError(.fileWriteOutOfSpace) }
            }))
            let trims = AudioTrims(library: filling)
            await #expect(throws: TrimNotDone.self) { try await trims.trim(rig.id, removing: [2..<4]) }
            #expect(try rig.files() == before && rig.bundles.count == 1)
        }
        #expect(rig.model.trims.running == nil && rig.model.trims.swapped == nil)
    }

    @Test("a trim waits for work on the recording's text, and Cancel leaves the recording as it was", .timeLimit(.minutes(1)))
    func waitsAndCancels() async throws {
        let rig = try await makeRig()
        let before = try rig.files()
        rig.model.summaries.write = { _, _ in
            try await Task.sleep(for: .seconds(30))
            return Summary(text: "")
        }
        rig.model.summaries.start(for: rig.id)
        await #expect(throws: TrimNotDone.self) { try await rig.model.trims.trim(rig.id, removing: [2..<4]) }
        rig.model.summaries.stop(rig.id)
        #expect(rig.model.trimBlocker(for: rig.id) == nil)

        let held = LibraryStore(storeAt: rig.folder, extraIndexer: nil, seams: LibraryStore.TestSeams(trimRendered: { try? await Task.sleep(for: .milliseconds(300)) }))
        let trims = AudioTrims(library: held)
        let run = Task { try await trims.trim(rig.id, removing: [2..<4]) }
        try await pollUntil { trims.running != nil }
        trims.cancel(rig.id)
        await #expect(throws: TrimNotDone(reason: TrimFailure.message(for: CancellationError()))) { try await run.value }
        #expect(try rig.files() == before && rig.bundles.count == 1)
    }

    @Test("Delete Audio takes the sound of the original too")
    func deletesEveryCopysSound() async throws {
        let rig = try await makeRig()
        try await rig.model.trims.trim(rig.id, removing: [2..<4])
        try await pollUntil { rig.model.deletedEntries.count == 1 }

        await rig.model.deleteAudio(of: rig.id)

        for bundle in try rig.bundles {
            let names = try FileManager.default.contentsOfDirectory(atPath: rig.folder.appendingPathComponent(bundle).path)
            #expect(!names.contains { $0.hasPrefix("audio.") }, "\(bundle) still holds \(names)")
        }
    }

    @Test("a note typed just before the trim is cut with the rest")
    func takesTheLastNotes() async throws {
        let rig = try await makeRig()
        let notes = NotesDraft(library: rig.model.library, entry: try await rig.model.library.load(rig.id).entry, now: { 7 })
        notes.write(UUID(), text: "Chiamare Anna")

        await notes.settled()
        try await rig.model.trims.trim(rig.id, removing: [2..<4])

        #expect(try await rig.model.library.load(rig.id).entry.takeNotes.map(\.time) == [5])
    }
}
