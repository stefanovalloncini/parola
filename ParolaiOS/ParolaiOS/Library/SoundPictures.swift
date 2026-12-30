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
        heights = Self.heights(of: peaks, duration: duration, count: count)
        speakers = SpeakerTimeline.speakers(in: SpeakerTimeline.spans(of: segments), duration: duration, count: count)
        var labels: [String] = []
        for segment in segments {
            if let speaker = segment.speaker, !speaker.isEmpty, !labels.contains(speaker) { labels.append(speaker) }
        }
        self.labels = labels
    }

    /// The one range a finished recording is drawn in, in a row as in the player: from its own quiet bars to its own loud ones, however long it is.
    /// One that was hardly to be heard stays low all the same.
    nonisolated static func heights(of peaks: LoudnessPeaks, duration: Double, count: Int) -> [Double] {
        let bars = peaks.barHeights(count: count, duration: duration)
        let scale = LoudnessScale(levels: peaks.levels)
        guard scale.top.isFinite, scale.top > scale.bottom else { return bars }
        let loudness = min(1, max(0, (scale.top - faintest) / (audible - faintest)))
        return spread(bars, leastSpan: leastDecibels / (scale.top - scale.bottom)).map { $0 * (faintestShare + (1 - faintestShare) * loudness) }
    }

    /// An hour in a few bars comes out nearly level. The 5th and the 95th of a hundred bars set the foot and the top, so that one cough doesn't.
    /// Silence stays a dot. Bars closer together than `leastSpan` are a level sound: it isn't drawn as if it were more, and one that is low stays low.
    nonisolated static func spread(_ heights: [Double], leastSpan: Double = 0.15) -> [Double] {
        let heard = heights.filter { $0 > 0 }.sorted()
        guard !heard.isEmpty else { return heights }
        func bar(at part: Double) -> Double {
            let place = part * Double(heard.count - 1), below = Int(place)
            return heard[below] + (heard[min(below + 1, heard.count - 1)] - heard[below]) * (place - Double(below))
        }
        let low = bar(at: 0.05), high = bar(at: 0.95), middle = (low + high) / 2
        let shape = min(1, (high - low) / leastSpan), centre = (1 + lowest) / 2
        let stands = shape * centre + (1 - shape) * min(centre, middle)
        let gain = (1 - lowest) / max(high - low, leastSpan)
        return heights.map { $0 > 0 ? min(1, max(min(lowest, $0), stands + ($0 - middle) * gain)) : 0 }
    }

    nonisolated private static let lowest = 0.2
    /// What a level sound may differ from bar to bar, in decibels.
    nonisolated private static let leastDecibels = 6.0
    /// The loudest a recording gets, in decibels: at `faintest` it is a room where nobody spoke, from `audible` up a voice.
    nonisolated private static let faintest = -55.0
    nonisolated private static let audible = -45.0
    nonisolated private static let faintestShare = 0.4
}

/// How the recordings on screen sound, measured once for each file and saved in its entry. The list's rows wait for one another, so they never decode many files at once, and the one that asked last goes next: a list asks from its foot up, and what has just come into view is what is looked at. An open page waits for none of them.
@MainActor
final class SoundPictures {
    typealias Measure = @Sendable (_ bundle: URL, _ media: URL) async -> LoudnessPeaks?

    /// What a row's picture is drawn from: a new one is due when any of it changes.
    struct Key: Hashable {
        let id: LibraryEntry.ID
        let updated: Date?
        let audio: String
        let bars: Int

        init?(_ entry: LibraryEntry, bars: Int = SoundPictures.rowBars) {
            guard entry.audioDeletedAt == nil, let audio = entry.manifest.audioFilename, !audio.isEmpty else { return nil }
            id = entry.id
            updated = entry.updatedAt
            self.audio = audio
            self.bars = bars
        }
    }

    @MainActor
    private final class Run {
        let task: Task<LoudnessPeaks?, Never>
        var waiters = 0

        init(task: Task<LoudnessPeaks?, Never>) { self.task = task }
    }

    /// A row that waits for its picture.
    @MainActor
    private final class Turn {
        let key: Key
        let entry: LibraryEntry
        var waiting: CheckedContinuation<Void, Never>?
        var run: Task<Void, Never>?

        init(key: Key, entry: LibraryEntry) {
            self.key = key
            self.entry = entry
        }

        func end() {
            waiting?.resume()
            waiting = nil
        }
    }

    nonisolated static let rowBars = 24
    /// For a recording lifted out of its row.
    nonisolated static let cardBars = 58
    static let limit = 300
    /// How often a row asks for a file that can't be read, before it is left without its sound.
    static let tries = 3
    /// When an open page asks once more. A busy phone may not answer in time, and the page would keep a flat line.
    static let patience: [Duration] = [.seconds(1), .seconds(5)]

    private let measure: Measure
    private var runs: [URL: Run] = [:]
    private var kept: [Key: SoundPicture] = [:]
    private var order: [Key] = []
    private var refusals: [Key: Int] = [:]
    private var turns: [Turn] = []
    private var server: Task<Void, Never>?

    init(measure: @escaping Measure = { await LoudnessSidecar.loadOrMeasure(bundle: $0, media: $1)?.peaks }) {
        self.measure = measure
    }

    /// For a page that stays open. `waits` are the pauses after which a file that couldn't be read is asked for again.
    func peaks(for media: URL?, again waits: [Duration]) async -> LoudnessPeaks? {
        if let peaks = await peaks(for: media) { return peaks }
        for wait in waits {
            guard media != nil, (try? await Task.sleep(for: wait)) != nil else { return nil }
            if let peaks = await peaks(for: media) { return peaks }
        }
        return nil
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

    /// Nil when the sound can't be read, or the row has left the screen before its turn. A card is alone under a finger, and waits for no row.
    func picture(for key: Key, of entry: LibraryEntry) async -> SoundPicture? {
        if let hit = kept[key] { return hit }
        guard !isUnreadable(key) else { return nil }
        guard key.bars == Self.rowBars else {
            await fill(key, of: entry)
            return kept[key]
        }
        let turn = Turn(key: key, entry: entry)
        await withTaskCancellationHandler {
            await withCheckedContinuation {
                turn.waiting = $0
                turns.append(turn)
                serve()
            }
        } onCancel: {
            Task { @MainActor in self.leave(turn) }
        }
        return kept[key]
    }

    /// Starts after every row that asks in the same moment is in the list.
    private func serve() {
        guard server == nil else { return }
        server = Task(priority: .utility) {
            while let turn = turns.popLast() {
                let run = Task(priority: .utility) { await self.fill(turn.key, of: turn.entry) }
                turn.run = run
                await run.value
                turn.end()
            }
            server = nil
        }
    }

    private func leave(_ turn: Turn) {
        turn.run?.cancel()
        guard let place = turns.firstIndex(where: { $0 === turn }) else { return }
        turns.remove(at: place)
        turn.end()
    }

    private func fill(_ key: Key, of entry: LibraryEntry) async {
        guard !Task.isCancelled, kept[key] == nil, !isUnreadable(key) else { return }
        if let picture = await draw(entry, key) { keep(picture, for: key) } else if !Task.isCancelled { refusals[key, default: 0] += 1 }
    }

    private func isUnreadable(_ key: Key) -> Bool { refusals[key, default: 0] >= Self.tries }

    private func draw(_ entry: LibraryEntry, _ key: Key) async -> SoundPicture? {
        let bundle = entry.bundleURL
        guard let peaks = await peaks(for: bundle.appendingPathComponent(key.audio)) else { return nil }
        let measured = Double(peaks.levels.count) * LoudnessPeaks.secondsPerLevel
        let duration = max(entry.durationSeconds ?? 0, measured)
        let read = await BoundedFileRead.run(deadline: FileReadDeadline.header) {
            let lines = (try? Data(contentsOf: bundle.appendingPathComponent("transcript.json")))
                .flatMap { try? JSONDecoder().decode(Lines.self, from: $0) }?.segments ?? []
            return SoundPicture(
                peaks: peaks, segments: lines.map { TranscriptSegment(id: 0, start: $0.start, end: $0.end, text: "", speaker: $0.speaker) },
                duration: duration, count: key.bars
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
