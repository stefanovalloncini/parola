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

    private static func compress(_ sound: URL, to packed: URL) throws {
        let input = try AVAudioFile(forReading: sound)
        let format = input.processingFormat
        // Lossless, so a device that transcribes it hears what was recorded.
        let output = try AVAudioFile(forWriting: packed, settings: [
            AVFormatIDKey: kAudioFormatAppleLossless, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: format.channelCount,
            AVEncoderBitDepthHintKey: 16,
        ], commonFormat: format.commonFormat, interleaved: format.isInterleaved)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1 << 16) else { throw CocoaError(.fileReadUnknown) }
        while input.framePosition < input.length {
            try Task.checkCancellation()
            try input.read(into: buffer)
            guard buffer.frameLength > 0 else { break }
            try output.write(from: buffer)
        }
    }
}
