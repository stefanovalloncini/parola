import Foundation
import ParolaCore

/// A recording as a few bars, for a row or a widget: how loud each stretch of it is beside the others, and who speaks in it.
struct SoundPicture: Equatable, Sendable {
    let heights: [Double]
    /// Who speaks in each bar; nil in a pause, or where nobody was told apart.
    let speakers: [String?]
    /// Every speaker, in the order they are first heard.
    let labels: [String]

    nonisolated init(peaks: LoudnessPeaks, segments: [TranscriptSegment], duration: Double, count: Int) {
        heights = Self.spread(peaks.barHeights(count: count, duration: duration))
        speakers = SpeakerTimeline.speakers(in: SpeakerTimeline.spans(of: segments), duration: duration, count: count)
        var labels: [String] = []
        for segment in segments {
            if let speaker = segment.speaker, !speaker.isEmpty, !labels.contains(speaker) { labels.append(speaker) }
        }
        self.labels = labels
    }

    /// An hour in a few bars comes out nearly level, so each picture is drawn from its own quietest bar to its own loudest. Silence stays a dot,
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

/// How the recordings on screen sound, measured once for each file and saved in its entry. The list's rows wait for one another, so they never decode many files at once; an open page waits for none of them.
@MainActor
final class SoundPictures {
    typealias Measure = @Sendable (_ bundle: URL, _ media: URL) async -> LoudnessPeaks?

    /// What a row's picture is drawn from: a new one is due when any of it changes.
    struct Key: Hashable {
        let id: LibraryEntry.ID
        let updated: Date?
        let audio: String

        init?(_ entry: LibraryEntry) {
            guard entry.audioDeletedAt == nil, let audio = entry.manifest.audioFilename, !audio.isEmpty else { return nil }
            id = entry.id
            updated = entry.updatedAt
            self.audio = audio
        }
    }

    @MainActor
    private final class Run {
        let task: Task<LoudnessPeaks?, Never>
        var waiters = 0

        init(task: Task<LoudnessPeaks?, Never>) { self.task = task }
    }

    nonisolated static let rowBars = 24
    static let limit = 300

    private let measure: Measure
    private var runs: [URL: Run] = [:]
    private var kept: [Key: SoundPicture] = [:]
    private var order: [Key] = []
    private var unreadable: Set<Key> = []
    private var last: Task<Void, Never>?

    init(measure: @escaping Measure = { await LoudnessSidecar.loadOrMeasure(bundle: $0, media: $1)?.peaks }) {
        self.measure = measure
    }

    /// Only an entry's own media keeps its peaks, in the `.parola` bundle beside it. Whoever asks for a file that is being measured waits for that run, and it ends with the last of them.
    func peaks(for media: URL?) async -> LoudnessPeaks? {
        guard let media, !Task.isCancelled else { return nil }
        let bundle = media.deletingLastPathComponent()
        guard bundle.pathExtension == "parola" else { return nil }
        let run = runs[media] ?? Run(task: Task(priority: .utility) { [measure] in await measure(bundle, media) })
        run.waiters += 1
        runs[media] = run
        let peaks = await withTaskCancellationHandler { await run.task.value } onCancel: {
            Task { @MainActor in self.leave(run, of: media) }
        }
        if runs[media] === run { runs[media] = nil }
        return Task.isCancelled ? nil : peaks
    }

    private func leave(_ run: Run, of media: URL) {
        run.waiters -= 1
        guard run.waiters == 0 else { return }
        run.task.cancel()
        if runs[media] === run { runs[media] = nil }
    }

    func shown(for key: Key) -> SoundPicture? { kept[key] }

    /// Nil when the sound can't be read, or the row has left the screen before its turn.
    func picture(for key: Key, of entry: LibraryEntry) async -> SoundPicture? {
        if let hit = kept[key] { return hit }
        guard !unreadable.contains(key) else { return nil }
        let before = last
        let turn = Task(priority: .utility) {
            await before?.value
            guard !Task.isCancelled, self.kept[key] == nil else { return }
            let picture = await self.draw(entry, audio: key.audio)
            if let picture { self.keep(picture, for: key) } else if !Task.isCancelled { self.unreadable.insert(key) }
        }
        last = turn
        await withTaskCancellationHandler { await turn.value } onCancel: { turn.cancel() }
        return kept[key]
    }

    private func draw(_ entry: LibraryEntry, audio: String) async -> SoundPicture? {
        let bundle = entry.bundleURL
        guard let peaks = await peaks(for: bundle.appendingPathComponent(audio)) else { return nil }
        let measured = Double(peaks.levels.count) * LoudnessPeaks.secondsPerLevel
        let duration = max(entry.durationSeconds ?? 0, measured)
        let read = await BoundedFileRead.run(deadline: FileReadDeadline.header) {
            let lines = (try? Data(contentsOf: bundle.appendingPathComponent("transcript.json")))
                .flatMap { try? JSONDecoder().decode(Lines.self, from: $0) }?.segments ?? []
            return SoundPicture(
                peaks: peaks, segments: lines.map { TranscriptSegment(id: 0, start: $0.start, end: $0.end, text: "", speaker: $0.speaker) },
                duration: duration, count: Self.rowBars
            )
        }
        guard case .done(let picture) = read else { return nil }
        return picture
    }

    private func keep(_ picture: SoundPicture, for key: Key) {
        kept[key] = picture
        order.append(key)
        while order.count > Self.limit { kept[order.removeFirst()] = nil }
    }

    /// Only what the picture needs, so that an hour's words aren't kept for it.
    private struct Lines: Decodable {
        struct Line: Decodable {
            let start: Double
            let end: Double
            let speaker: String?
        }

        let segments: [Line]
    }
}
