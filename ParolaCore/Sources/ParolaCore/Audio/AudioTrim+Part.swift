import AVFoundation
import Foundation

extension AudioTrim {
    /// The kind of file a part of `media` is written as, which a compressed sound changes to MPEG-4. Reads the file's header: a `.wav` or `.caf` can hold either.
    public static func partExtension(of media: URL) -> String {
        let own = media.pathExtension.lowercased()
        if ["mov", "mp4", "m4v"].contains(own) { return own }
        let format = (try? AVAudioFile(forReading: media))?.fileFormat.settings[AVFormatIDKey] as? AudioFormatID
        return format == kAudioFormatLinearPCM ? pcmExtension(of: media) : "m4a"
    }

    /// Writes `stretches` of a recording one after another to `destination`, with its picture when it has one, in the quality a trim keeps.
    /// The recording itself is only read.
    public static func writePart(
        _ stretches: [Range<Double>], of media: URL, transcript: Transcript, duration: Double?, to destination: URL, stop: Stop = Stop()
    ) async throws {
        let source = try await check(media: media, transcript: transcript, duration: duration, stop: stop)
        guard let plan = TrimPlan(keeping: stretches, duration: source.seconds, sampleRate: source.sampleRate) else { throw TrimRefusal.nothingToRemove }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-part-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let rendered = if source.video == nil {
            try await offActorThrowingIO(qos: .userInitiated) { try render(source, plan: plan, into: folder, stop: stop) }
        } else {
            try await VideoTrim.render(source, plan: plan, into: folder, stop: stop)
        }
        try await offActorThrowingIO(qos: .userInitiated) {
            let files = FileManager.default
            if files.fileExists(atPath: destination.path) { try files.removeItem(at: destination) }
            try files.moveItem(at: rendered.url, to: destination)
        }
    }
}

extension TrimPlan {
    /// A plan that leaves only `stretches`, however short: a longer part would hold somebody else's words. Nil when that is the whole recording, or nothing.
    public init?(keeping stretches: [Range<Double>], duration: Double, sampleRate: Double) {
        guard duration.isFinite, duration > 0 else { return nil }
        let kept = stretches.map { max(0, min($0.lowerBound, duration))..<max(0, min($0.upperBound, duration)) }.sorted { $0.lowerBound < $1.lowerBound }
        var removed: [Range<Double>] = []
        var from = 0.0
        for stretch in kept {
            if stretch.lowerBound > from { removed.append(from..<stretch.lowerBound) }
            from = max(from, stretch.upperBound)
        }
        if from < duration { removed.append(from..<duration) }
        self.init(removing: removed, keepingAtLeast: 1 / sampleRate, duration: duration, sampleRate: sampleRate)
    }
}
