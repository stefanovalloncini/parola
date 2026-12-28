import AVFoundation
import Foundation
import Testing
@testable import ParolaCore

@Suite("Making a take small")
struct AudioCompressionTests {
    /// What a take is made of: 32-bit samples at 16 kHz, here a tone that gets louder every ten seconds.
    private static func makeTake(seconds: Int, in folder: URL) throws -> URL {
        let url = folder.appendingPathComponent("take-\(UUID().uuidString).wav")
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false))
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        for second in 0..<seconds {
            let loudness = Float(second / 10) * 0.1
            for i in 0..<16_000 { try #require(buffer.floatChannelData)[0][i] = loudness * sin(Float(i) * 2 * .pi * 440 / 16_000) }
            try file.write(from: buffer)
        }
        return url
    }

    private static func makeLibrary() throws -> (LibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-compress-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return (LibraryStore(libraryURL: root.appendingPathComponent("library")), root)
    }

    private static func add(_ audio: URL, to store: LibraryStore) async throws -> LibraryEntry {
        try await store.add(
            transcript: Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 4, text: "Buy the bread.")], language: "en", modelName: "base"),
            audioSource: audio, title: "Shopping", source: .microphone
        )
    }

    private static func names(in entry: LibraryEntry) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: entry.bundleURL.path).filter { $0.hasPrefix("audio.") || $0.hasPrefix(".replacing-") }.sorted()
    }

    @Test("a take gets a tenth of its size and keeps the rest of the entry; its samples stay until they are cleared")
    func compresses() async throws {
        let (store, root) = try Self.makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let entry = try await Self.add(try Self.makeTake(seconds: 40, in: root), to: store)
        try Data("half".utf8).write(to: entry.bundleURL.appendingPathComponent(".replacing-crashed.m4a"))
        let before = try #require(try await store.load(entry.id).document.audioURL)
        let samples = try Data(contentsOf: before).count

        #expect(try await store.compressAudio(of: entry.id))

        let loaded = try await store.load(entry.id)
        let after = try #require(loaded.document.audioURL)
        #expect(after.lastPathComponent == "audio.m4a")
        #expect(try Data(contentsOf: after).count * 8 < samples)
        #expect(loaded.entry.title == "Shopping" && loaded.document.transcript.text == "Buy the bread.")
        #expect(loaded.entry.sourceDigest == entry.sourceDigest, "a copy of the take left behind is still known as saved")
        #expect(abs(try AVAudioFile(forReading: after).length - 40 * 16_000) < 1_600)
        #expect(try Self.names(in: entry) == ["audio.m4a", "audio.wav"])

        try await store.removeReplacedAudio(of: entry.id)
        #expect(try Self.names(in: entry) == ["audio.m4a"])
        #expect(try await store.compressAudio(of: entry.id) == false)
        #expect(try Self.names(in: entry) == ["audio.m4a"])
    }

    @Test("an entry in Recently Deleted, one without audio and a file that can't be read keep what they have")
    func leavesAlone() async throws {
        let (store, root) = try Self.makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let broken = root.appendingPathComponent("broken.wav")
        try Data("RIFFnothing".utf8).write(to: broken)
        let unreadable = try await Self.add(broken, to: store)
        #expect(try await store.compressAudio(of: unreadable.id) == false)
        try await store.removeReplacedAudio(of: unreadable.id)
        #expect(try Self.names(in: unreadable) == ["audio.wav"])

        let deleted = try await Self.add(try Self.makeTake(seconds: 12, in: root), to: store)
        try await store.delete(deleted.id)
        #expect(try await store.compressAudio(of: deleted.id) == false)
        #expect(try Self.names(in: deleted) == ["audio.wav"])
    }

    @Test("a smaller file that lost a stretch, or its end, isn't taken for the same sound")
    func findsDamage() throws {
        let (_, root) = try Self.makeLibrary()
        defer { try? FileManager.default.removeItem(at: root) }
        let take = try Self.makeTake(seconds: 40, in: root)
        let packed = root.appendingPathComponent("packed.m4a"), short = root.appendingPathComponent("short.m4a"), silent = root.appendingPathComponent("silent.m4a")
        try SoundPacking.compress(take, to: packed)
        #expect(try SoundPacking.holdsTheSame(packed, as: take))
        try SoundPacking.compress(try Self.makeTake(seconds: 38, in: root), to: short)
        #expect(try SoundPacking.holdsTheSame(short, as: take) == false)

        let whole = try AVAudioFile(forReading: take)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: whole.processingFormat, frameCapacity: AVAudioFrameCount(whole.length)))
        try whole.read(into: buffer)
        for i in (24 * 16_000)..<(28 * 16_000) { try #require(buffer.floatChannelData)[0][i] = 0 }
        let gap = root.appendingPathComponent("gap.wav")
        do {
            let file = try AVAudioFile(forWriting: gap, settings: whole.processingFormat.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: buffer)
        }
        try SoundPacking.compress(gap, to: silent)
        #expect(try SoundPacking.holdsTheSame(silent, as: take) == false)
    }
}
