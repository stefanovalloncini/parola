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

    @Test("a picture reaches from its own quietest bar to its loudest, silence stays a dot, and a level sound stays level")
    func spread() {
        let hour = SoundPicture.spread([0.25, 0.4, 0, 0.64])
        #expect(abs(hour[0] - 0.2) < 1e-9 && hour[2] == 0 && abs(hour[3] - 1) < 1e-9)
        #expect(hour[1] > hour[0] && hour[1] < hour[3])
        let level = SoundPicture.spread([0.8, 0.82])
        #expect(level[1] - level[0] < 0.12 && level.allSatisfy { (0.2...1).contains($0) })
        #expect(SoundPicture.spread([0, 0]) == [0, 0] && SoundPicture.spread([]).isEmpty)
    }
}
