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

    @Test("a take gets a fifth of its size and keeps its times", arguments: [(16_000.0, 1), (48_000.0, 2)])
    func takes(rate: Double, channels: Int) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let take = folder.appendingPathComponent("take.wav")
        let format = try #require(AVAudioFormat(standardFormatWithSampleRate: rate, channels: AVAudioChannelCount(channels)))
        let frames = Int(rate) * 20
        do {
            let file = try AVAudioFile(forWriting: take, settings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVLinearPCMBitDepthKey: 16,
            ])
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)))
            buffer.frameLength = AVAudioFrameCount(frames)
            // A beep of 50 ms at every whole second.
            for channel in 0..<channels {
                let data = try #require(buffer.floatChannelData)[channel]
                for i in 0..<frames { data[i] = i % Int(rate) < Int(rate) / 20 ? 0.5 * sin(Float(i) * 2 * .pi * 440 / Float(rate)) : 0 }
            }
            try file.write(from: buffer)
        }
        let packed = try await SoundPacking.pack(take, into: folder)
        #expect(packed.pathExtension == "m4a")
        #expect(try Data(contentsOf: packed).count * 5 < Data(contentsOf: take).count * 2)
        let (before, after) = (try Self.samples(of: take), try Self.samples(of: packed))
        #expect(abs(Double(after.count - before.count)) / rate < 0.01)
        for second in [1, 10, 19] {
            let around = Int(rate) * second - Int(rate) / 10
            let start = try #require(after[around...].firstIndex { abs($0) > 0.2 })
            #expect(abs(Double(start) / rate - Double(second)) < 0.01, "the beep of second \(second) starts at \(Double(start) / rate)")
        }
    }

    @Test("what AAC can't hold stays lossless, and a compressed file goes as it is")
    func others() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let odd = try #require(AVAudioFormat(standardFormatWithSampleRate: 96_000, channels: 1))
        #expect(SoundPacking.settings(for: odd)[AVFormatIDKey] as? AudioFormatID == kAudioFormatAppleLossless)
        let song = folder.appendingPathComponent("talk.mp3")
        try Data("not touched".utf8).write(to: song)
        let same = try await SoundPacking.pack(song, into: folder)
        #expect(same != song && same.pathExtension == "mp3")
        #expect(try Data(contentsOf: same) == Data(contentsOf: song))
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-pack-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
