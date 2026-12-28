import AVFoundation
import Foundation
import Testing
@testable import ParolaCore

@Suite("A sound on its way to iCloud")
struct SoundPackingTests {
    private static func samples(of file: URL) throws -> [Float] {
        let audio = try AVAudioFile(forReading: file)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: AVAudioFrameCount(audio.length)))
        try audio.read(into: buffer)
        return Array(UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0], count: Int(buffer.frameLength)))
    }

    @Test("a take is packed smaller and comes out the same, sample for sample; other files go as they are")
    func lossless() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-pack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = folder.appendingPathComponent("take.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
        do {
            let file = try AVAudioFile(forWriting: take, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16,
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160_000))
            buffer.frameLength = 160_000
            for i in 0..<160_000 { try #require(buffer.floatChannelData)[0][i] = 0.4 * sin(Float(i) * 0.05) * sin(Float(i) * 0.0004) }
            try file.write(from: buffer)
        }
        let packed = try await SoundPacking.pack(take, into: folder)
        #expect(packed.pathExtension == "m4a")
        #expect(try Data(contentsOf: packed).count < Data(contentsOf: take).count * 3 / 4)
        #expect(try Self.samples(of: packed) == Self.samples(of: take))

        let song = folder.appendingPathComponent("talk.mp3")
        try Data("not touched".utf8).write(to: song)
        let same = try await SoundPacking.pack(song, into: folder)
        #expect(same != song && same.pathExtension == "mp3")
        #expect(try Data(contentsOf: same) == Data(contentsOf: song))
    }
}
