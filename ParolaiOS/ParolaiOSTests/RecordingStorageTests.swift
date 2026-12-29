import Foundation
import Testing
@testable import Parola
@testable import ParolaCore

@Suite("Making room on the device")
@MainActor
struct RecordingStorageTests {
    /// An app over a library of recordings with six seconds of sound and two lines each, unless a test says otherwise.
    @MainActor private struct Rig {
        let folder: URL
        let model: AppModel
        var storage: RecordingStorage { model.storage }

        static func make(_ fill: (LibraryStore, URL) async throws -> Void) async throws -> Rig {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-storage-\(UUID().uuidString)", isDirectory: true)
            let store = LibraryStore(storeAt: folder.appendingPathComponent("Library"), extraIndexer: nil, seams: LibraryStore.TestSeams())
            try await fill(store, folder)
            let count = await store.list().count
            let model = AppModel(libraryURL: folder.appendingPathComponent("Library"), defaults: temporaryDefaults())
            model.takeCompression.pause = .zero
            try await pollUntil { model.libraryEntries.count == count }
            await model.storage.measure().value
            return Rig(folder: folder, model: model)
        }

        /// Every file of every recording, those in Recently Deleted too.
        func files() throws -> [String: Data] {
            let root = model.library.libraryURL
            var files: [String: Data] = [:]
            for bundle in try FileManager.default.contentsOfDirectory(atPath: root.path) where bundle.hasSuffix(".parola") {
                for name in try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(bundle).path) {
                    files["\(bundle)/\(name)"] = try Data(contentsOf: root.appendingPathComponent(bundle).appendingPathComponent(name))
                }
            }
            return files
        }

        func sound(of id: LibraryEntry.ID) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: model.library.libraryURL.appendingPathComponent("\(id).parola").path).filter { $0.hasPrefix("audio.") }.sorted()
        }

        func entry(_ title: String) throws -> LibraryEntry { try #require(model.libraryEntries.first { $0.title == title }) }
    }

    private static let words = Transcript(
        segments: [TranscriptSegment(id: 0, start: 0, end: 2, text: "uno"), TranscriptSegment(id: 1, start: 3, end: 5, text: "due")],
        language: "it", modelName: "tiny", durationSeconds: 6
    )
    private static let noWords = Transcript(segments: [], language: "auto", modelName: "")

    private static func add(
        _ title: String, to store: LibraryStore, in folder: URL, seconds: Int = 6, _ transcript: Transcript = words, source: EntrySource = .microphone
    ) async throws -> LibraryEntry.ID {
        let sound = try TestAudio.writeWav(samples: 16_000 * seconds, named: "\(UUID().uuidString).wav", in: folder)
        return try await store.add(transcript: transcript, audioSource: sound, title: title, source: source).id
    }

    @Test("the largest recording comes first, and what lies in Recently Deleted is counted on its own", .timeLimit(.minutes(1)))
    func sizes() async throws {
        let rig = try await Rig.make { store, folder in
            _ = try await Self.add("short", to: store, in: folder)
            _ = try await Self.add("long", to: store, in: folder, seconds: 20)
            try await store.delete(try await Self.add("gone", to: store, in: folder, seconds: 10))
        }
        #expect(rig.storage.items.map(\.entry.title) == ["long", "short"])
        let totals = try #require(rig.storage.totals)
        #expect(totals.recordings == rig.storage.items.reduce(0) { $0 + $1.bytes } && totals.recordings >= 26 * 32_000)
        #expect((320_000..<340_000).contains(totals.recentlyDeleted))
        #expect(totals.free != nil)
    }

    @Test("Delete Audio takes the sound of the ticked ones and of a trim's original, and leaves every word, note, star, flag and label", .timeLimit(.minutes(1)))
    func deletesSeveral() async throws {
        let rig = try await Rig.make { store, folder in
            for title in ["one", "two", "three"] {
                let id = try await Self.add(title, to: store, in: folder)
                try await store.setSegmentNote("nota", segmentID: 1, for: id)
                try await store.setSegmentFavorite(true, segmentID: 0, for: id)
                try await store.setLabels(["Lavoro"], for: id)
                _ = try await store.setFlags([EntryFlag(time: 1)], for: id)
            }
        }
        let (one, two, three) = (try rig.entry("one"), try rig.entry("two"), try rig.entry("three"))
        try await rig.model.trims.trim(two.id, removing: [2.2..<2.8])
        try await pollUntil { rig.model.deletedEntries.count == 1 && rig.model.libraryEntries.contains { $0.trimmed != nil } }
        await rig.storage.measure().value
        #expect(rig.storage.items.filter(\.hasOriginal).map(\.id) == [two.id])
        let before = try rig.files()

        await rig.storage.deleteAudio(of: [one.id, two.id])?.value

        #expect(rig.storage.leftOut == 0)
        #expect(try rig.sound(of: one.id).isEmpty && rig.sound(of: two.id).isEmpty)
        #expect(try rig.sound(of: try #require(rig.model.deletedEntries.first).id).isEmpty)
        #expect(try rig.sound(of: three.id) == ["audio.wav"])
        for id in [one.id, two.id] {
            let loaded = try await rig.model.library.load(id)
            #expect(loaded.document.transcript.segments.map(\.text) == ["uno", "due"])
            #expect(loaded.entry.segmentNotes == ["1": "nota"] && loaded.entry.manifest.favoriteSegments == [0])
            #expect(loaded.entry.labels == ["Lavoro"] && loaded.entry.flags.map(\.time) == [1])
        }
        let after = try rig.files()
        for (name, data) in before where name.hasPrefix(three.id) || name.hasSuffix("transcript.json") { #expect(after[name] == data, "\(name) changed") }
        try await pollUntil { rig.model.libraryEntries.count { $0.audioDeletedAt != nil } == 2 }
        await rig.storage.measure().value
        #expect(rig.storage.items.map(\.id) == [three.id])
    }

    @Test("a recording that plays, is transcribed or trimmed, waits for its text or has no words is neither deleted nor made smaller", .timeLimit(.minutes(1)))
    func leavesWhatIsInUse() async throws {
        let rig = try await Rig.make { store, folder in
            for title in ["plays", "transcribed", "waits"] { _ = try await Self.add(title, to: store, in: folder) }
            _ = try await Self.add("trimmed", to: store, in: folder, seconds: 60)
            _ = try await Self.add("empty", to: store, in: folder, Self.noWords)
        }
        let model = rig.model
        let before = try rig.files()
        #expect(rig.storage.large.count == 4)

        let plays = try rig.entry("plays")
        model.playback.load(audioURL: try await model.library.load(plays.id).document.audioURL, transcript: Self.words, of: plays.id)
        model.settings.takesWaitingForText[try rig.entry("waits").id] = 0
        let transcribed = try await model.library.load(try rig.entry("transcribed").id)
        model.coordinator.downloadGate = nil
        model.coordinator.transcribeFile = { _, _, _ in
            try await Task.sleep(for: .seconds(600))
            throw CancellationError()
        }
        let run = Task { await model.coordinator.transcribeEntry(transcribed.entry.id, audio: transcribed.document.audioURL!, replacing: EntryEdits()) }
        try await pollUntil { model.coordinator.transcribingEntryID != nil }
        let trimmed = try rig.entry("trimmed").id
        let cut = Task { try? await model.trims.trim(trimmed, removing: [0..<1]) }
        while !model.trims.isBusy(trimmed) { await Task.yield() }
        model.trims.cancel(trimmed)

        #expect(model.trims.isBusy(trimmed))
        for (title, hold) in [("plays", RecordingStorage.Hold.inUse), ("transcribed", .inUse), ("trimmed", .inUse), ("waits", .waitsForText), ("empty", .noWords)] {
            #expect(model.storageHold(on: try rig.entry(title)) == hold, "\(title)")
        }
        #expect(rig.storage.large.isEmpty)
        rig.storage.makeSmaller(model.libraryEntries.map(\.id))
        #expect(model.takeCompression.waiting.isEmpty)

        await cut.value
        await rig.storage.deleteAudio(of: Set(model.libraryEntries.map(\.id).filter { $0 != trimmed }))?.value
        #expect(rig.storage.leftOut == 4)
        #expect(try rig.files() == before)
        run.cancel()
        model.coordinator.cancelFileTranscription()
        _ = await run.value
    }

    @Test("a recording that comes into use after the question keeps its sound", .timeLimit(.minutes(1)))
    func asksAgainBeforeEach() async throws {
        let rig = try await Rig.make { store, folder in
            for title in ["one", "two"] { _ = try await Self.add(title, to: store, in: folder) }
        }
        let ids = rig.model.libraryEntries.map(\.id).sorted()
        let delete = rig.storage.deleteAudio
        rig.storage.deleteAudio = { id in
            rig.model.playback.load(audioURL: nil, transcript: Self.words, of: ids[1])
            return await delete(id)
        }

        await rig.storage.deleteAudio(of: Set(ids))?.value

        #expect(try rig.sound(of: ids[0]).isEmpty && rig.sound(of: ids[1]) == ["audio.wav"])
        #expect(rig.storage.leftOut == 1)
    }

    @Test("an old recording gets as small as a new one with its words untouched; a file somebody brought in stays the file it was", .timeLimit(.minutes(1)))
    func makesOldOnesSmall() async throws {
        let rig = try await Rig.make { store, folder in
            _ = try await Self.add("old", to: store, in: folder, seconds: 30)
            _ = try await Self.add("brought in", to: store, in: folder, seconds: 30, source: .file)
        }
        let (old, file) = (try rig.entry("old"), try rig.entry("brought in"))
        let before = try rig.files()
        #expect(rig.storage.large.map(\.id) == [old.id])

        let work = rig.storage.makeSmaller([old.id, file.id])
        #expect(rig.storage.large.isEmpty && rig.storage.beingMadeSmaller == 1)
        try await pollUntil { (try? rig.sound(of: old.id)) == ["audio.m4a", "audio.wav"] }
        // The samples stay for whoever still reads them, until their time is over.
        rig.model.takeCompression.keepsSamples = 0
        try await pollUntil { rig.storage.beingMadeSmaller == 0 }
        await rig.model.takeCompression.run()?.value
        work?.cancel()

        #expect(try rig.sound(of: old.id) == ["audio.m4a"] && rig.sound(of: file.id) == ["audio.wav"])
        let after = try rig.files()
        #expect(after["\(old.id).parola/transcript.json"] == before["\(old.id).parola/transcript.json"])
        #expect(after["\(file.id).parola/audio.wav"] == before["\(file.id).parola/audio.wav"])
        let loaded = try await rig.model.library.load(old.id)
        #expect(loaded.document.audioURL?.lastPathComponent == "audio.m4a")
        await rig.storage.measure().value
        let bytes = Dictionary(uniqueKeysWithValues: rig.storage.items.map { ($0.id, $0.bytes) })
        #expect((bytes[old.id] ?? .max) * 4 < bytes[file.id] ?? 0)
    }
}
