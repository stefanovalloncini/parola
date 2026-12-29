import Foundation

extension AudioTrim {
    /// The kind of file a part of `media` is written as, which a compressed sound changes to AAC.
    public static func partExtension(of media: URL) -> String {
        let own = media.pathExtension.lowercased()
        return ["wav", "aif", "aiff", "aifc", "caf", "mov", "mp4", "m4v"].contains(own) ? own : "m4a"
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
    /// A plan that leaves only `stretches`; one shorter than ``shortestKept`` grows at its end. Nil when that is the whole recording.
    public init?(keeping stretches: [Range<Double>], duration: Double, sampleRate: Double) {
        guard duration.isFinite, duration > 0 else { return nil }
        var kept = stretches.map { max(0, min($0.lowerBound, duration))..<max(0, min($0.upperBound, duration)) }.sorted { $0.lowerBound < $1.lowerBound }
        guard let last = kept.last else { return nil }
        let missing = Self.shortestKept - kept.reduce(0) { $0 + ($1.upperBound - $1.lowerBound) }
        if missing > 0 {
            let end = min(duration, last.upperBound + missing)
            kept[kept.count - 1] = max(0, min(last.lowerBound, end - Self.shortestKept))..<end
        }
        var removed: [Range<Double>] = []
        var from = 0.0
        for stretch in kept {
            if stretch.lowerBound > from { removed.append(from..<stretch.lowerBound) }
            from = max(from, stretch.upperBound)
        }
        if from < duration { removed.append(from..<duration) }
        self.init(removing: removed, duration: duration, sampleRate: sampleRate)
    }
}
