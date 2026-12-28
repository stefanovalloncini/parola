import Accelerate
import AVFoundation
import Foundation

/// Makes a file of plain samples small. A take is written as samples, so a crash leaves a file that can be read.
enum SoundPacking {
    private static let plain: Set<String> = ["wav", "wave", "aif", "aiff", "caf"]

    static func isPlain(_ sound: URL) -> Bool { plain.contains(sound.pathExtension.lowercased()) }

    /// AAC at a rate where Whisper and Parakeet get no more words wrong than from the samples. Lossless for what AAC has no layout or rate for.
    static func settings(for format: AVAudioFormat) -> [String: Any] {
        let (rate, channels) = (format.sampleRate, format.channelCount)
        guard channels <= 2, [16_000, 22_050, 24_000, 32_000, 44_100, 48_000].contains(rate) else {
            return [AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels, AVEncoderBitDepthHintKey: 16]
        }
        return [
            AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: rate, AVNumberOfChannelsKey: channels,
            AVEncoderBitRateKey: (rate <= 24_000 ? 48_000 : 64_000) * Int(channels),
        ]
    }

    static func compress(_ sound: URL, to packed: URL) throws {
        let input = try AVAudioFile(forReading: sound)
        let format = input.processingFormat
        let output = try AVAudioFile(
            forWriting: packed, settings: settings(for: format), commonFormat: format.commonFormat, interleaved: format.isInterleaved
        )
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else { throw CocoaError(.fileReadUnknown) }
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
    }

    /// Reads both files to the end: whether they are as long as each other, and as loud in every stretch of four seconds.
    static func holdsTheSame(_ packed: URL, as sound: URL) throws -> Bool {
        let before = try AVAudioFile(forReading: sound), after = try AVAudioFile(forReading: packed)
        let rate = before.processingFormat.sampleRate
        guard after.processingFormat.sampleRate == rate, after.processingFormat.channelCount == before.processingFormat.channelCount,
              abs(after.length - before.length) <= Int64(rate / 10) else { return false }
        let stretch = AVAudioFrameCount(rate * 4)
        while before.framePosition < before.length {
            guard let was = try power(of: before, frames: stretch), let isNow = try power(of: after, frames: stretch) else { break }
            // Near silence a codec may drop what no one hears.
            guard max(was, isNow) < 1e-6 || (0.25...4).contains(isNow / was) else { return false }
        }
        return after.length - after.framePosition <= Int64(rate / 10)
    }

    /// The mean square of the next `frames`, or nil at the end.
    private static func power(of file: AVAudioFile, frames: AVAudioFrameCount) throws -> Float? {
        guard file.framePosition < file.length, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames) else { return nil }
        try file.read(into: buffer)
        guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { return nil }
        let count = Int(file.processingFormat.channelCount)
        return (0..<count).reduce(Float(0)) { sum, channel in
            sum + vDSP.meanSquare(UnsafeBufferPointer(start: channels[channel], count: Int(buffer.frameLength)))
        } / Float(count)
    }
}
