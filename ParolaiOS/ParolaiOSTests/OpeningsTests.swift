import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Opening words as titles")
struct OpeningsTests {
    @Test("only a recording without any name is listed by its first words")
    func unnamedOnly() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-openings-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let library = LibraryStore(libraryURL: root)
        func add(_ text: String, title: String?, by source: TitleSource? = nil) async throws -> LibraryEntry {
            let segments = text.isEmpty ? [] : [TranscriptSegment(id: 0, start: 0, end: 4, text: text)]
            return try await library.add(
                transcript: Transcript(segments: segments, language: "en", modelName: "base"), audioSource: nil,
                title: title, titleSource: source, source: .microphone
            )
        }
        let take = try await add("Buy the bread before eight.", title: InflightRecovery.takeName(startedAt: Date()))
        let named = try await add("We start on Monday.", title: "Weekly sync", by: .user)
        let silent = try await add("", title: InflightRecovery.takeName(startedAt: Date()))
        let recovered = try await add("The last words.", title: InflightRecovery.recoveredTitle(startedAt: Date()))

        let openings = Openings(library: library)
        openings.libraryChanged(active: await library.list())
        try await pollUntil { openings.title(for: take) == "Buy the bread before eight." }

        #expect(openings.title(for: take) == "Buy the bread before eight.")
        #expect(openings.title(for: named) == nil)
        #expect(openings.title(for: silent) == String(localized: "Voice recording"), "the date is beside it anyway")
        #expect(openings.title(for: recovered) == nil)
    }
}
