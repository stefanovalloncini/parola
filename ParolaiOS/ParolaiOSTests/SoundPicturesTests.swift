import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Sound pictures")
struct SoundPicturesTests {
    /// Measures a file until it is told to finish or its run is cancelled.
    @MainActor
    private final class Meter {
        private(set) var started: [String] = []
        private(set) var stopped: [String] = []
        private var waiting: [String: CheckedContinuation<Void, Never>] = [:]

        func measure(_ name: String) async -> LoudnessPeaks? {
            started.append(name)
            await withTaskCancellationHandler {
                await withCheckedContinuation { waiting[name] = $0 }
            } onCancel: {
                Task { @MainActor in
                    self.stopped.append(name)
                    self.finish(name)
                }
            }
            return Task.isCancelled ? nil : LoudnessPeaks(levels: Array(repeating: 200, count: 100))
        }

        func finish(_ name: String) { waiting.removeValue(forKey: name)?.resume() }
    }

    private let meter = Meter()
    private let sounds: SoundPictures

    init() {
        sounds = SoundPictures { [meter] bundle, _ in await meter.measure(bundle.deletingPathExtension().lastPathComponent) }
    }

    private func entry(_ name: String) -> LibraryEntry {
        LibraryEntry(
            id: name, bundleURL: URL(filePath: "/nowhere/\(name).parola", directoryHint: .isDirectory),
            manifest: ParolaDocument.Manifest(originalAudioName: name, modelName: "test", language: "en", audioFilename: "audio.m4a")
        )
    }

    private func row(_ name: String) throws -> Task<SoundPicture?, Never> {
        let entry = entry(name)
        let key = try #require(SoundPictures.Key(entry))
        return Task { await sounds.picture(for: key, of: entry) }
    }

    @Test("rows are measured one after another, and one that scrolls away gives up its turn")
    func oneAtATime() async throws {
        let first = try row("first")
        try await pollUntil { meter.started == ["first"] }
        let second = try row("second")
        let third = try row("third")
        second.cancel()
        try await Task.sleep(for: .milliseconds(50))
        #expect(meter.started == ["first"])

        first.cancel()
        try await pollUntil { meter.started == ["first", "third"] }
        #expect(meter.stopped == ["first"])
        meter.finish("third")
        #expect(await third.value?.heights.count == SoundPictures.rowBars)
        #expect(await first.value == nil)
        #expect(await second.value == nil)
    }

    @Test("rows that ask from the foot of a list up are drawn from its top down, and one that comes into view goes next", .timeLimit(.minutes(1)))
    func newestFirst() async throws {
        let rows = try ["third", "second", "first"].map { try row($0) }
        try await pollUntil { meter.started == ["first"] }
        let shown = try row("just shown")
        try await Task.sleep(for: .milliseconds(50))
        for name in ["first", "just shown", "second", "third"] {
            try await pollUntil { meter.started.last == name }
            meter.finish(name)
        }
        #expect(meter.started == ["first", "just shown", "second", "third"])
        #expect(await shown.value != nil)
        for row in rows { #expect(await row.value != nil) }
    }

    @Test("a recording lifted from its row doesn't wait for the other rows, and is drawn in more bars")
    func cardWaitsForNoRow() async throws {
        let row = try row("row")
        try await pollUntil { meter.started == ["row"] }
        let lifted = entry("lifted")
        let key = try #require(SoundPictures.Key(lifted, bars: SoundPictures.cardBars))
        let card = Task { await sounds.picture(for: key, of: lifted) }
        try await pollUntil { meter.started == ["row", "lifted"] }
        meter.finish("lifted")
        #expect(await card.value?.heights.count == SoundPictures.cardBars)
        #expect(sounds.shown(for: try #require(SoundPictures.Key(lifted))) == nil)
        meter.finish("row")
        #expect(await row.value?.heights.count == SoundPictures.rowBars)
    }

    @Test("a row that leaves doesn't stop the measuring its open page waits for")
    func pageKeepsTheRun() async throws {
        let media = entry("open").bundleURL.appendingPathComponent("audio.m4a")
        let row = try row("open")
        try await pollUntil { meter.started == ["open"] }
        let page = Task { await sounds.peaks(for: media) }
        try await Task.sleep(for: .milliseconds(20))
        row.cancel()
        try await Task.sleep(for: .milliseconds(20))
        #expect(meter.stopped.isEmpty)
        meter.finish("open")
        #expect(await page.value?.levels.count == 100)
        #expect(meter.started == ["open"])
    }

    /// A file that can't be read the first times, as on a busy phone.
    @MainActor
    private final class Stubborn {
        private var refusals: Int
        private(set) var asked = 0

        init(refusals: Int) { self.refusals = refusals }

        func measure() -> LoudnessPeaks? {
            asked += 1
            refusals -= 1
            return refusals < 0 ? LoudnessPeaks(levels: Array(repeating: 200, count: 100)) : nil
        }
    }

    @Test("an open page asks again for a sound that couldn't be read the first time")
    func pageAsksAgain() async throws {
        let file = Stubborn(refusals: 2)
        let sounds = SoundPictures { _, _ in await file.measure() }
        let media = entry("busy").bundleURL.appendingPathComponent("audio.m4a")
        let peaks = await sounds.peaks(for: media, again: [.milliseconds(1), .milliseconds(1)])
        #expect(peaks?.levels.count == 100)
        #expect(file.asked == 3)
    }

    @Test("a row whose sound couldn't be read is drawn when it comes back, and a file that never can be is left alone")
    func rowAsksAgain() async throws {
        let busy = Stubborn(refusals: 1), broken = Stubborn(refusals: 100)
        let sounds = SoundPictures { bundle, _ in await bundle.lastPathComponent == "busy.parola" ? busy.measure() : broken.measure() }
        let busyEntry = entry("busy"), brokenEntry = entry("broken")
        let busyKey = try #require(SoundPictures.Key(busyEntry)), brokenKey = try #require(SoundPictures.Key(brokenEntry))
        #expect(await sounds.picture(for: busyKey, of: busyEntry) == nil)
        #expect(await sounds.picture(for: busyKey, of: busyEntry) != nil)
        for _ in 0..<6 { #expect(await sounds.picture(for: brokenKey, of: brokenEntry) == nil) }
        #expect(broken.asked == SoundPictures.tries)
    }

    @Test("a picture reaches from its own quietest bar to its loudest, silence stays a dot, and a level sound stays level")
    func spread() {
        let hour = SoundPicture.spread([0.25, 0.4, 0, 0.64])
        #expect(abs(hour[0] - 0.2) < 1e-9 && hour[2] == 0 && abs(hour[3] - 1) < 1e-9)
        #expect(hour[1] > hour[0] && hour[1] < hour[3])
        let level = SoundPicture.spread([0.8, 0.82])
        #expect(level[1] - level[0] < 0.12 && level.allSatisfy { (0.2...1).contains($0) })
        #expect(SoundPicture.spread([0, 0]) == [0, 0] && SoundPicture.spread([]).isEmpty)
    }

    @Test("one cough doesn't set the scale for an hour")
    func cough() {
        let hour = (0..<100).map { 0.4 + 0.02 * Double($0 % 10) }
        let drawn = SoundPicture.spread(hour), coughed = SoundPicture.spread(hour + [1])
        #expect(coughed.last == 1 && zip(drawn, coughed).allSatisfy { abs($0 - $1) < 0.06 })
    }

    @Test("a room where nobody spoke stays low, and a voice from far off still shows")
    func quiet() {
        func bars(_ decibels: [Double]) -> [Double] {
            let levels = (0..<2_400).map { LoudnessPeaks.level(decibels: decibels[$0 / 25 % decibels.count] + Double($0 % 3)) }
            return SoundPicture.heights(of: LoudnessPeaks(levels: levels), duration: 240, count: 24)
        }
        let room = bars([-64, -63, -62]), far = bars([-60, -44, -52]), near = bars([-40, -18, -28])
        #expect((room.max() ?? 1) < 0.35)
        #expect((far.max() ?? 0) > 0.6 && (near.max() ?? 0) > 0.9)
    }
}
