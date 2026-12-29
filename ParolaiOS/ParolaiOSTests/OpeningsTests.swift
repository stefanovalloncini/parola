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
        try await pollUntil { openings.name(of: take) == "Buy the bread before eight" }

        #expect(openings.name(of: named) == "Weekly sync")
        #expect(openings.name(of: silent) == String(localized: "Voice recording"), "the date is beside it anyway")
        #expect(openings.name(of: recovered) == LibraryEntryDisplay.listTitle(for: recovered, showsAITitle: .unlessNamed))
        let transcript = try await library.load(take.id).document.transcript
        #expect(Openings.name(of: take, saying: transcript) == openings.name(of: take), "the row, the page and the file")
        #expect(Openings.publicName(of: take) == String(localized: "Voice recording"))

        try await library.delete(take.id)
        let later = Openings(library: library)
        later.libraryChanged(active: await library.list(), deleted: await library.listDeleted())
        try await pollUntil { later.name(of: take) == "Buy the bread before eight" }
    }

    @Test("a name is a sentence, or what fits of a long one")
    func firstWords() {
        #expect(Openings.firstWords(of: "Quick note before I forget. For the launch video, start with the phone.") == "Quick note before I forget")
        #expect(Openings.firstWords(of: "Okay. So, are we all here? Good.") == "Okay. So, are we all here?")
        #expect(Openings.firstWords(of: "Groceries: oat milk, eggs, two lemons, parmesan, and the good bread from the corner") == "Groceries: oat milk, eggs, two lemons, parmesan, and the…")
        #expect(Openings.whole("The good…") == "The good" && Openings.firstWords(of: " \n") == nil)
    }
}
