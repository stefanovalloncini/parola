#if os(macOS)
import AVFoundation
import CoreAudio
import Foundation
import Testing
@testable import ParolaCore

@Suite("A meeting's file holds every second its header promises")
struct MeetingFileLengthTests {
    /// What happens to the Mac's sound in a take, by the second.
    enum Take: String, CaseIterable, Sendable {
        case startsLate, playsInPieces, paused, stoppedInSilence, outputChanges, playsNothing

        var length: Int { self == .paused ? 24 : 30 }

        /// The seconds of the file in which something plays.
        var sound: [Range<Int>] {
            switch self {
            case .startsLate: [7..<30]
            case .playsInPieces: [0..<4, 9..<13, 20..<30]
            case .paused: [0..<10, 12..<24]
            case .stoppedInSilence: [0..<23]
            case .outputChanges: [0..<11, 14..<30]
            case .playsNothing: []
            }
        }
    }

    private static let output = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false)!

    @Test("a tap's file, its mix with a microphone and the small file made of it are as long as they say, with the sound in its place", arguments: Take.allCases)
    @available(macOS 14.2, *)
    func everySecondIsThere(take: Take) throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-meeting-length-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let mac = folder.appendingPathComponent("parola-system-1.wav")
        try record(take, to: mac)
        try check(mac, take: take)

        let mic = folder.appendingPathComponent("parola-meetmic-1.wav"), mixed = folder.appendingPathComponent("mixed.wav")
        try quietMicrophone(seconds: Double(take.length), to: mic)
        let start = Date()
        try MeetingTakeMixer.mix(mac: mac, mic: mic, macStart: start, micStart: start, into: mixed, mono: nil)
        try check(mixed, take: take)

        for file in [mac, mixed] {
            let small = file.deletingPathExtension().appendingPathExtension("m4a")
            try SoundPacking.compress(file, to: small)
            try check(small, take: take)
        }
    }

    private func check(_ file: URL, take: Take) throws {
        let name = file.lastPathComponent
        if file.pathExtension == "wav" {
            let (declared, held) = try waveSizes(of: file)
            #expect(declared == held, "\(name): the header says \(declared) bytes of sound, the file holds \(held)")
        }
        let reader = try AVAudioFile(forReading: file)
        let rate = reader.processingFormat.sampleRate
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: reader.processingFormat, frameCapacity: AVAudioFrameCount(rate)))
        var samples: [Float] = []
        while reader.framePosition < reader.length {
            try reader.read(into: buffer, frameCount: AVAudioFrameCount(rate))
            guard buffer.frameLength > 0, let left = buffer.floatChannelData?[0] else { break }
            samples += UnsafeBufferPointer(start: left, count: Int(buffer.frameLength))
        }
        // The middle half of each second, clear of the edges a codec smears.
        let second = Int(rate)
        let loud = (0..<take.length).filter { index in
            samples.dropFirst(index * second + second / 4).prefix(second / 2).contains { abs($0) > 0.1 }
        }
        #expect(samples.count == Int(reader.length), "\(name): \(reader.length) frames promised, \(samples.count) read")
        #expect(abs(Double(reader.length) / rate - Double(take.length)) < 0.2, "\(name): \(Double(reader.length) / rate) s")
        #expect(SoundCheck.look(at: file, hearsOneChannel: false).missingSeconds == 0, "\(name)")
        #expect(loud == take.sound.flatMap(Array.init), "\(name)")
    }

    /// The bytes of sound a WAV's header claims and those that follow it.
    private func waveSizes(of file: URL) throws -> (declared: Int, held: Int) {
        let data = try Data(contentsOf: file)
        let chunk = try #require(data.range(of: Data("data".utf8)))
        let declared = data[chunk.upperBound..<chunk.upperBound + 4].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        return (declared, data.count - chunk.upperBound - 4)
    }

    private func quietMicrophone(seconds: Double, to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: Self.output.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: Self.output, frameCapacity: AVAudioFrameCount(seconds * 16_000)))
        buffer.frameLength = buffer.frameCapacity
        try file.write(from: buffer)
    }

    /// Feeds the tap's own handler with stamped buffers, as Core Audio does, and closes the file as Stop does.
    @available(macOS 14.2, *)
    private func record(_ take: Take, to url: URL) throws {
        let timeline = HostTimeline()
        let writer = try ProcessTapAudioSource.makeWriter(outputFormat: Self.output, outputURL: url, sink: nil, tee: CaptureTee())
        let start = AudioGetCurrentHostTime() - Self.ticks(120)
        var tap = try handler(rate: 48_000, writer: writer, timeline: timeline)
        timeline.begin(at: start)
        // Six seconds of a pause stay out of the file, so what follows it comes that much later on the clock.
        var paused = 0.0
        for second in 0..<take.length {
            if take == .paused, second == 12 {
                tap.setPaused(true)
                timeline.setPaused(true, at: start + Self.ticks(12))
                try feed(tap, from: start + Self.ticks(14), rate: 48_000)
                timeline.setPaused(false, at: start + Self.ticks(18))
                tap.setPaused(false)
                paused = 6
            }
            if take == .outputChanges, second == 14 {
                tap.replaced()
                tap = try handler(rate: 44_100, writer: writer, timeline: timeline)
            }
            let from = start + Self.ticks(Double(second) + paused)
            if take.sound.contains(where: { $0.contains(second) }) {
                try feed(tap, from: from, rate: take == .outputChanges && second >= 14 ? 44_100 : 48_000)
            } else {
                for tick in 1...10 { tap.writeQuiet(upTo: from + Self.ticks(Double(tick) / 10 - 0.2)) }
            }
        }
        if let tail = timeline.close(at: start + Self.ticks(Double(take.length) + paused)) { writer.writeSilence(tail, format: Self.output) }
        writer.close()
        #expect(writer.failure == nil)
    }

    @available(macOS 14.2, *)
    private func handler(rate: Double, writer: CaptureFileWriter, timeline: HostTimeline) throws -> TapHandler {
        let source = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true))
        let description = source.streamDescription.pointee
        return TapHandler(
            converter: try #require(CaptureConverter.make(from: source, to: Self.output)), writer: writer, outputFormat: Self.output,
            srcFormat: source, currentFormat: { description }, onFormatChange: {}, onLevel: { _ in }, hostTimeline: timeline
        )
    }

    /// One second of a tone in buffers of ten milliseconds.
    @available(macOS 14.2, *)
    private func feed(_ tap: TapHandler, from start: UInt64, rate: Double) throws {
        let source = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 2, interleaved: true))
        let frames = AVAudioFrameCount(rate / 100)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: source, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try #require(buffer.floatChannelData?[0])
        for frame in 0..<Int(frames) {
            let value = 0.4 * sin(2 * .pi * 300 * Float(frame) / Float(rate))
            samples[2 * frame] = value
            samples[2 * frame + 1] = value
        }
        for callback in 0..<100 { tap.process(bufferList: buffer.audioBufferList, at: start + Self.ticks(Double(callback) / 100)) }
    }

    private static func ticks(_ seconds: Double) -> UInt64 {
        AudioConvertNanosToHostTime(UInt64(max(0, seconds) * 1e9))
    }
}
#endif
