import Foundation
import ParolaCore

/// A recording as a row of bars: how loud each stretch of it is, and who speaks in it.
struct SoundPicture: Equatable, Sendable {
    static let barCount = 56

    let heights: [Double]
    /// Who speaks in each bar; nil in a pause, or where nobody was told apart.
    let speakers: [String?]
    /// Every speaker, in the order they are first heard.
    let labels: [String]

    /// The file an entry's picture is drawn from; nil for one without sound, or whose audio was deleted.
    nonisolated static func media(of entry: LibraryEntry) -> URL? {
        guard entry.audioDeletedAt == nil, let name = entry.manifest.audioFilename, !name.isEmpty else { return nil }
        return entry.bundleURL.appendingPathComponent(name)
    }

    nonisolated static func make(peaks: LoudnessPeaks, segments: [TranscriptSegment], duration: Double) -> SoundPicture {
        let speakers = SpeakerTimeline.speakers(in: SpeakerTimeline.spans(of: segments), duration: duration, count: barCount)
        var labels: [String] = []
        for segment in segments {
            if let speaker = segment.speaker, !speaker.isEmpty, !labels.contains(speaker) { labels.append(speaker) }
        }
        return SoundPicture(heights: peaks.barHeights(count: barCount, duration: duration), speakers: speakers, labels: labels)
    }
}

/// The sound pictures of the entries on screen, worked out one after another so that a page of them never decodes many files at once.
@MainActor
final class SoundPictures {
    private struct Key: Hashable {
        let id: LibraryEntry.ID
        let updated: Date?
    }

    /// Its owner.
    private unowned let loudness: EntryLoudness
    private var kept: [Key: SoundPicture] = [:]
    private var order: [Key] = []
    private var last: Task<Void, Never>?
    static let limit = 200

    init(loudness: EntryLoudness) {
        self.loudness = loudness
    }

    func shown(for entry: LibraryEntry) -> SoundPicture? {
        kept[Key(id: entry.id, updated: entry.updatedAt)]
    }

    /// Nil for an entry without sound, or whose sound can't be read.
    func picture(for entry: LibraryEntry) async -> SoundPicture? {
        let key = Key(id: entry.id, updated: entry.updatedAt)
        if let hit = kept[key] { return hit }
        let before = last
        let turn = Task { [loudness] in
            await before?.value
            guard !Task.isCancelled, self.kept[key] == nil, let media = SoundPicture.media(of: entry),
                  let peaks = await loudness.peaks(for: media) else { return }
            let bundle = entry.bundleURL
            let seconds = entry.durationSeconds
            let picture = try? await OffMain.io(qos: .utility) {
                let data = try? Data(contentsOf: bundle.appendingPathComponent("transcript.json"))
                let segments = data.flatMap { try? JSONDecoder().decode(Lines.self, from: $0) }?.segments ?? []
                return SoundPicture.make(
                    peaks: peaks, segments: segments.map { TranscriptSegment(id: 0, start: $0.start, end: $0.end, text: "", speaker: $0.speaker) },
                    duration: max(seconds ?? 0, Double(peaks.levels.count) * LoudnessPeaks.secondsPerLevel)
                )
            }
            if let picture { self.keep(picture, for: key) }
        }
        last = turn
        await withTaskCancellationHandler { await turn.value } onCancel: { turn.cancel() }
        return kept[key]
    }

    private func keep(_ picture: SoundPicture, for key: Key) {
        kept[key] = picture
        order.append(key)
        while order.count > Self.limit { kept[order.removeFirst()] = nil }
    }

    /// Only what the picture needs, so that an hour's words aren't decoded for it.
    private struct Lines: Decodable {
        struct Line: Decodable {
            let start: Double
            let end: Double
            let speaker: String?
        }

        let segments: [Line]
    }
}
