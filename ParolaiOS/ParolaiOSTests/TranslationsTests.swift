import Foundation
import Testing
import ParolaCore
@testable import Parola

@MainActor
@Suite("Translations")
struct TranslationsTests {
    /// Gives each line back in capitals, one batch each time it is let go on.
    private struct Capitals: LineTranslating {
        let gate: Gate

        func translate(_ lines: [(id: Int, text: String)]) async throws -> [Int: String] {
            await gate.pass(lines.map(\.id))
            try Task.checkCancellation()
            return Dictionary(uniqueKeysWithValues: lines.map { ($0.id, $0.text.uppercased()) })
        }
    }

    private actor Gate {
        private(set) var asked: [[Int]] = []
        private var permits: Int
        private var waiting: [CheckedContinuation<Void, Never>] = []

        init(permits: Int) { self.permits = permits }

        func pass(_ ids: [Int]) async {
            asked.append(ids)
            if permits > 0 { permits -= 1 } else { await withCheckedContinuation { waiting.append($0) } }
        }

        func open() {
            permits = .max
            waiting.forEach { $0.resume() }
            waiting = []
        }
    }

    private struct Fixture {
        let library: LibraryStore
        let translations: Translations
        let entryID: LibraryEntry.ID
        let gate: Gate

        func stored() async throws -> Transcript { try await library.load(entryID).document.transcript }
    }

    private func fixture(lines: Int = 2, translation: TranscriptTranslation? = nil, permits: Int = .max) async throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-ios-translations-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let library = LibraryStore(libraryURL: folder, extraIndexer: nil)
        let segments = (0..<lines).map { TranscriptSegment(id: $0, start: Double($0), end: Double($0) + 1, text: "line \($0)") }
        var transcript = Transcript(segments: segments, language: "en", modelName: "openai_whisper-tiny")
        transcript.translation = translation
        let entry = try await library.add(transcript: transcript, audioSource: nil)
        let gate = Gate(permits: permits)
        let translations = Translations(library: library, defaults: try #require(UserDefaults(suiteName: "translations-\(UUID().uuidString)")))
        translations.system = TranslationSystem(targets: { _ in [] }, open: { _, _ in Capitals(gate: gate) })
        return Fixture(library: library, translations: translations, entryID: entry.id, gate: gate)
    }

    private func translation(into language: String, _ lines: [Int: String]) -> TranscriptTranslation {
        TranscriptTranslation(targetLanguage: language, segments: lines, createdAt: Date(timeIntervalSince1970: 0), provider: "apple")
    }

    private func wait(until done: () async -> Bool) async {
        for _ in 0..<400 {
            if await done() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test("a translation is kept with the entry, and only lines without one are sent the next time")
    func fillsWhatIsMissing() async throws {
        let fixture = try await fixture(translation: translation(into: "it", [0: "riga 0"]))
        await fixture.translations.start(fixture.entryID, into: "it")?.value
        #expect(await fixture.gate.asked == [[1]])
        #expect(try await fixture.stored().translation?.segments == [0: "riga 0", 1: "LINE 1"])
        #expect(fixture.translations.saved?.entryID == fixture.entryID)
        #expect(fixture.translations.run == nil)
    }

    @Test("a line reworded while it was translated doesn't get the translation of its old words")
    func skipsRewordedLines() async throws {
        let fixture = try await fixture(permits: 0)
        let run = fixture.translations.start(fixture.entryID, into: "it")
        await wait { await !fixture.gate.asked.isEmpty }
        _ = try await fixture.library.mutateTranscript(for: fixture.entryID) { $0.segments[0].text = "other words" }
        await fixture.gate.open()
        await run?.value
        let stored = try await fixture.stored()
        #expect(stored.segments[0].text == "other words")
        #expect(stored.translation?.segments == [1: "LINE 1"])
    }

    @Test("Stop keeps the lines that came back")
    func stopKeepsLines() async throws {
        let fixture = try await fixture(lines: Translations.linesAtOnce + 1, permits: 1)
        let run = fixture.translations.start(fixture.entryID, into: "it")
        await wait { await fixture.gate.asked.count == 2 }
        fixture.translations.stop()
        #expect(fixture.translations.run == nil)
        await fixture.gate.open()
        await run?.value
        #expect(try await fixture.stored().translation?.segments.count == Translations.linesAtOnce)
    }

    @Test("Stop leaves a whole translation into another language where it was")
    func stopKeepsTheOther() async throws {
        let french = translation(into: "fr", [0: "ligne 0"])
        let fixture = try await fixture(lines: Translations.linesAtOnce + 1, translation: french, permits: 1)
        let run = fixture.translations.start(fixture.entryID, into: "it")
        await wait { await fixture.gate.asked.count == 2 }
        fixture.translations.stop()
        await fixture.gate.open()
        await run?.value
        #expect(try await fixture.stored().translations == [french])
    }

    @Test("Remove Translation drops the one shown and nothing else")
    func removesOne() async throws {
        let fixture = try await fixture(translation: translation(into: "fr", [0: "ligne 0", 1: "ligne 1"]))
        await fixture.translations.start(fixture.entryID, into: "it")?.value
        #expect(try await fixture.stored().translations.map(\.targetLanguage) == ["it", "fr"])
        await fixture.translations.remove(from: fixture.entryID)
        let stored = try await fixture.stored()
        #expect(stored.translations.map(\.targetLanguage) == ["fr"])
        #expect(stored.segments.map(\.text) == ["line 0", "line 1"])
    }
}
