import AVFoundation
import Foundation

/// Makes a recording's sound small for the way to iCloud and back. A take is plain samples; a file that is compressed already goes as it is.
enum SoundPacking {
    private static let plain: Set<String> = ["wav", "wave", "aif", "aiff", "caf"]

    /// A file of its own in `folder`, which the caller removes.
    static func pack(_ sound: URL, into folder: URL) async throws -> URL {
        try await offActorThrowingIO {
            let isPlain = plain.contains(sound.pathExtension.lowercased())
            let packed = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(isPlain ? "m4a" : sound.pathExtension)
            guard isPlain else {
                try FileManager.default.copyItem(at: sound, to: packed)
                return packed
            }
            do {
                try compress(sound, to: packed)
            } catch {
                try? FileManager.default.removeItem(at: packed)
                throw error
            }
            return packed
        }
    }

    /// AAC at a rate where Whisper and Parakeet get no more words wrong than from the samples, a fifth of their size. Lossless for what AAC has no layout or rate for.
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

    private static func compress(_ sound: URL, to packed: URL) throws {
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
}
