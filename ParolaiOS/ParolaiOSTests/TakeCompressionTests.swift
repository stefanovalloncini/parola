import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Making takes small")
struct TakeCompressionTests {
    @MainActor private struct Rig {
        let root: URL
        let library: LibraryStore
        let defaults: UserDefaults

        func compression() -> TakeCompression {
            let compression = TakeCompression(library: library, defaults: defaults)
            compression.pause = .zero
            return compression
        }

        func addTake() async throws -> LibraryEntry {
            let audio = try TestAudio.writeWav(samples: 16_000 * 6, named: "take-\(UUID().uuidString).wav", in: root)
            return try await library.add(
                transcript: Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 4, text: "Hello.")], language: "en", modelName: "base"),
                audioSource: audio, title: nil, source: .microphone
            )
        }

        func audioFiles(of entry: LibraryEntry) throws -> [String] {
            try FileManager.default.contentsOfDirectory(atPath: entry.bundleURL.path).filter { $0.hasPrefix("audio.") }.sorted()
        }
    }

    private func makeRig() throws -> Rig {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-takes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return Rig(root: root, library: LibraryStore(libraryURL: root.appendingPathComponent("library")), defaults: try #require(UserDefaults(suiteName: "parola-takes-\(UUID().uuidString)")))
    }

    @Test("a take gets small after its run, its samples go later, and a recording from before stays as it is")
    func compresses() async throws {
        let rig = try makeRig()
        defer { try? FileManager.default.removeItem(at: rig.root) }
        let (older, take) = (try await rig.addTake(), try await rig.addTake())
        rig.compression().add(take.id)

        let afterRestart = rig.compression()
        await afterRestart.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.m4a", "audio.wav"])
        await afterRestart.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.m4a", "audio.wav"], "someone may still be reading the samples")

        let later = rig.compression()
        later.keepsSamples = 0
        await later.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.m4a"])
        #expect(try await rig.library.load(take.id).document.audioURL?.lastPathComponent == "audio.m4a")
        #expect(try rig.audioFiles(of: older) == ["audio.wav"])
        #expect(later.waiting.isEmpty)
    }

    @Test("a take that is open or a run that holds the model puts it off, and a take that is gone is forgotten")
    func waits() async throws {
        let rig = try makeRig()
        defer { try? FileManager.default.removeItem(at: rig.root) }
        let take = try await rig.addTake()
        let compression = rig.compression()
        compression.add(take.id)
        compression.isBusy = { true }
        await compression.run()?.value
        compression.isBusy = { false }
        compression.isOpen = { $0 == take.id }
        await compression.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.wav"])
        #expect(compression.waiting == [take.id: 0])

        compression.isOpen = { _ in false }
        try await rig.library.purge(take.id)
        await compression.run()?.value
        #expect(compression.waiting.isEmpty)
    }

    @Test("a device without room for the smaller file keeps the recording as it is, says so, and goes on once there is room")
    func waitsForRoom() async throws {
        let rig = try makeRig()
        defer { try? FileManager.default.removeItem(at: rig.root) }
        let take = try await rig.addTake()
        let compression = rig.compression()
        compression.freeSpace = { _ in AudioTrims.spareBytes }
        compression.add(take.id)
        await compression.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.wav"])
        #expect(compression.waiting == [take.id: 0] && compression.lacksRoom)

        compression.freeSpace = { _ in AudioTrims.spareBytes * 2 }
        await compression.run()?.value
        #expect(try rig.audioFiles(of: take) == ["audio.m4a", "audio.wav"])
        #expect(!compression.lacksRoom)
    }
}
