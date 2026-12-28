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

    nonisolated static func make(peaks: LoudnessPeaks, segments: [TranscriptSegment], duration: Double) -> SoundPicture {
        let spans = SpeakerTimeline.spans(of: segments)
        let slice = duration / Double(barCount)
        let speakers: [String?] = (0..<barCount).map { bar in
            let (from, to) = (Double(bar) * slice, Double(bar + 1) * slice)
            var talk: [String: Double] = [:]
            for span in spans where span.end > from && span.start < to { talk[span.speaker, default: 0] += min(span.end, to) - max(span.start, from) }
            return talk.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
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
            guard !Task.isCancelled, self.kept[key] == nil, entry.audioDeletedAt == nil,
                  let name = entry.manifest.audioFilename, !name.isEmpty,
                  let peaks = await loudness.peaks(for: entry.bundleURL.appendingPathComponent(name)) else { return }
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
