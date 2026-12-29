import Foundation
import ParolaCore

/// A recording as a row of bars: how loud each stretch of it is, and who speaks in it.
struct SoundPicture: Equatable, Sendable {
    /// How much room there is for it: a card's whole width, or the end of a row.
    enum Size: CaseIterable {
        case card, row

        var bars: Int { self == .card ? 56 : 24 }
    }

    let heights: [Double]
    /// Who speaks in each bar; nil in a pause, or where nobody was told apart.
    let speakers: [String?]
    /// Every speaker, in the order they are first heard.
    let labels: [String]

    /// The file an entry's picture is drawn from; nil for one without sound, or whose audio was deleted.
    nonisolated static func media(of entry: LibraryEntry) -> URL? {
        guard entry.audioDeletedAt == nil, let name = entry.manifest.audioFilename, !name.isEmpty else { return nil }
        return entry.bundleURL.appendingPathComponent(name, isDirectory: false)
    }

    nonisolated static func make(peaks: LoudnessPeaks, segments: [TranscriptSegment], duration: Double, size: Size = .card) -> SoundPicture {
        let speakers = SpeakerTimeline.speakers(in: SpeakerTimeline.spans(of: segments), duration: duration, count: size.bars)
        var labels: [String] = []
        for segment in segments {
            if let speaker = segment.speaker, !speaker.isEmpty, !labels.contains(speaker) { labels.append(speaker) }
        }
        let heights = peaks.barHeights(count: size.bars, duration: duration)
        return SoundPicture(heights: size == .row ? spread(heights) : heights, speakers: speakers, labels: labels)
    }

    /// An hour in a few bars comes out nearly level, so a row's picture is drawn from its own quietest bar to its own loudest. Silence stays a dot,
    /// and a sound that is level stays so: less than `leastSpan` between its bars isn't drawn as if it were more.
    nonisolated static func spread(_ heights: [Double]) -> [Double] {
        let heard = heights.filter { $0 > 0 }
        guard let low = heard.min(), let high = heard.max() else { return heights }
        let span = max(high - low, leastSpan)
        let foot = (high + low - span) / 2
        return heights.map { $0 > 0 ? lowest + (1 - lowest) * ($0 - foot) / span : 0 }
    }

    nonisolated private static let leastSpan = 0.15
    nonisolated private static let lowest = 0.2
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
    private var kept: [Key: [SoundPicture.Size: SoundPicture]] = [:]
    private var order: [Key] = []
    private var last: Task<Void, Never>?
    static let limit = 300

    init(loudness: EntryLoudness) {
        self.loudness = loudness
    }

    func shown(for entry: LibraryEntry, size: SoundPicture.Size = .card) -> SoundPicture? {
        kept[Key(id: entry.id, updated: entry.updatedAt)]?[size]
    }

    /// Nil for an entry without sound, or whose sound can't be read.
    func picture(for entry: LibraryEntry, size: SoundPicture.Size = .card) async -> SoundPicture? {
        let key = Key(id: entry.id, updated: entry.updatedAt)
        if let hit = kept[key] { return hit[size] }
        let before = last
        let turn = Task { [loudness] in
            await before?.value
            guard !Task.isCancelled, self.kept[key] == nil, let media = SoundPicture.media(of: entry),
                  let peaks = await loudness.peaks(for: media) else { return }
            let bundle = entry.bundleURL
            let seconds = entry.durationSeconds
            let pictures = try? await OffMain.io(qos: .utility) {
                let data = try? Data(contentsOf: bundle.appendingPathComponent("transcript.json"))
                let segments = (data.flatMap { try? JSONDecoder().decode(Lines.self, from: $0) }?.segments ?? [])
                    .map { TranscriptSegment(id: 0, start: $0.start, end: $0.end, text: "", speaker: $0.speaker) }
                let duration = max(seconds ?? 0, Double(peaks.levels.count) * LoudnessPeaks.secondsPerLevel)
                return Dictionary(uniqueKeysWithValues: SoundPicture.Size.allCases.map {
                    ($0, SoundPicture.make(peaks: peaks, segments: segments, duration: duration, size: $0))
                })
            }
            if let pictures { self.keep(pictures, for: key) }
        }
        last = turn
        await withTaskCancellationHandler { await turn.value } onCancel: { turn.cancel() }
        return kept[key]?[size]
    }

    private func keep(_ pictures: [SoundPicture.Size: SoundPicture], for key: Key) {
        kept[key] = pictures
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
