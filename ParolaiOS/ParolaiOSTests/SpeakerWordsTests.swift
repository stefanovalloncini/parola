import Foundation
import Testing
@testable import Parola
@testable import ParolaCore

@MainActor
@Suite("Voices nobody named, in the app's words")
struct SpeakerWordsTests {
    private nonisolated static let numbered = [
        "en": "Speaker 3", "it": "Voce 3", "es": "Hablante 3", "fr": "Intervenant 3", "de": "Sprecher 3",
    ]
    private nonisolated static let unknown = [
        "en": "Unknown", "it": "Sconosciuto", "es": "Desconocido", "fr": "Inconnu", "de": "Unbekannt",
    ]

    private static func words(_ language: String) throws -> SpeakerWords {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        return SpeakerWords(in: try #require(Bundle(path: path)), language: language)
    }

    private static let page = Transcript(
        segments: ["Speaker 1", "Speaker 2", "Speaker 1", "Voce 7"].enumerated().map { id, speaker in
            TranscriptSegment(id: id, start: Double(id), end: Double(id) + 1, text: "line \(id)", speaker: speaker)
        },
        language: "it", modelName: "stub"
    )

    private func makeModel() async throws -> (AppModel, LibraryEntry.ID) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-words-\(UUID().uuidString)", isDirectory: true)
        let model = AppModel(libraryURL: folder, defaults: temporaryDefaults())
        return (model, try await model.library.add(transcript: Self.page, audioSource: nil).id)
    }

    @Test("every language of the app has its words, and a name stays as it was given", arguments: ["en", "it", "es", "fr", "de"])
    func everyLanguage(language: String) throws {
        let words = try Self.words(language)
        #expect(words.drawn("Speaker 3") == Self.numbered[language])
        #expect(words.drawn("Unknown") == Self.unknown[language])
        for name in ["Speaker Mike", "Speaker 03", "Voce 1", "SPEAKER_01", "Anna"] { #expect(words.drawn(name) == name) }
    }

    @Test("a typed name finds a voice by its label and by the words, somebody's own name first")
    func findsTheVoice() throws {
        let words = try Self.words("it")
        let labels = ["Speaker 1", "Speaker 2", "Voce 7", "Speaker 7"]
        #expect(labels.speaker(named: "voce 2 ", words: words) == "Speaker 2")
        #expect(labels.speaker(named: "Speaker 2", words: words) == "Speaker 2")
        #expect(labels.speaker(named: "Voce 7", words: words) == "Voce 7")
        #expect(labels.speaker(named: "Voce 9", words: words) == nil)
    }

    @Test("a name typed as a voice reads says that the two become one")
    func saysTheyMeet() throws {
        let words = try Self.words("it")
        var drafts = SpeakerNameDrafts()
        #expect(drafts.field(of: "Speaker 1").isEmpty)
        drafts.rename("Speaker 1", to: "Voce 2")
        #expect(drafts.other(whoIs: "Speaker 1", among: ["Speaker 1", "Speaker 2"], words: words) == "Speaker 2")
        drafts.rename("Speaker 1", to: "")
        #expect(drafts.renames.isEmpty)
    }

    @Test("typing what already stands there changes nothing and makes nobody", arguments: ["", "  ", "Voce 1", "voce 1 ", "Speaker 1"])
    func nothingTyped(typed: String) async throws {
        let (model, id) = try await makeModel()
        let words = try Self.words("it"), known = await model.peopleStore.people.map(\.name)
        #expect(await model.applySpeakerRenames(["Speaker 1": typed], on: Self.page, entryID: id, words: words) == Self.page)
        #expect(await model.nameTurn(at: Self.page.segments[2], typed, on: Self.page, entryID: id, words: words) == Self.page)
        #expect(try await model.library.load(id).document.transcript == Self.page)
        #expect(await model.peopleStore.people.map(\.name) == known)
    }

    @Test("Voce 2 typed for voice 1 joins the two under the stored label and makes nobody", arguments: ["Voce 2", "Speaker 2"])
    func joins(typed: String) async throws {
        let words = try Self.words("it")
        let (model, id) = try await makeModel()
        let known = await model.peopleStore.people.map(\.name)
        let turn = await model.nameTurn(at: Self.page.segments[2], typed, on: Self.page, entryID: id, words: words)
        #expect(turn.segments.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 2", "Voce 7"])
        let all = await model.applySpeakerRenames(["Speaker 1": typed], on: turn, entryID: id, words: words)
        #expect(all.segments.map(\.speaker) == ["Speaker 2", "Speaker 2", "Speaker 2", "Voce 7"])
        #expect(try await model.library.load(id).document.transcript == all)
        #expect(await model.peopleStore.people.map(\.name) == known)
    }

    @Test("a typed name that is no number of a voice is a name, Voce 09 too")
    func namesStayNames() async throws {
        let (model, id) = try await makeModel()
        let named = await model.applySpeakerRenames(["Speaker 1": "Voce 09", "Speaker 2": "Anna"], on: Self.page, entryID: id, words: try Self.words("it"))
        #expect(named.uniqueSpeakers == ["Voce 09", "Anna", "Voce 7"])
    }

    @Test("a number the recording doesn't hold is a voice, one that was missed or somebody named by mistake, and makes nobody")
    func numbersTheRecordingLacks() async throws {
        let (model, id) = try await makeModel()
        let words = try Self.words("it")
        let named = await model.applySpeakerRenames(["Speaker 1": "Anna"], on: Self.page, entryID: id, words: words)
        let known = await model.peopleStore.people.map(\.name)
        #expect(await model.applySpeakerRenames(["Anna": "Voce 1"], on: named, entryID: id, words: words) == Self.page)
        let turn = await model.nameTurn(at: Self.page.segments[2], "voce 3", on: Self.page, entryID: id, words: words)
        #expect(turn.segments.map(\.speaker) == ["Speaker 1", "Speaker 2", "Speaker 3", "Voce 7"])
        #expect(await model.spelling(of: "Speaker 4", among: turn.uniqueSpeakers, words: words) == "Speaker 4")
        #expect(await model.peopleStore.people.map(\.name) == known)
    }

    @Test("an answer about the library reads in the words, and its numbers still open the passages they name")
    func citationsGoOn() throws {
        func passage(_ number: Int, _ entry: String, _ text: String) -> LibraryPassage {
            LibraryPassage(number: number, entryID: entry, title: entry, createdAt: .distantPast, segmentID: 0, start: 0, text: text)
        }
        let passages = [passage(39, "a", "Speaker 1: quanto costa?"), passage(41, "b", "Speaker 3: poco")]
        let text = "Lo **Speaker 1** chiede quanto costa [39]. Speaker 3 non c'entra."
        for isArriving in [false, true] {
            let blocks = NumberedAnswer.blocks(of: text, from: passages, isArriving: isArriving, words: try Self.words("it"))
            guard case .text(let words) = blocks.first else { Issue.record("no text"); return }
            #expect(String(words.characters) == "La Voce 1 chiede quanto costa\u{202F}1. Speaker 3 non c'entra.")
            let links = words.runs.compactMap(\.link)
            #expect(links.compactMap { AskCitationLinks.citation(for: $0, in: passages)?.entryID } == ["a"])
        }
    }

    @Test("sharing leaves the recording as it is")
    func sharingOnlyReads() async throws {
        let (model, id) = try await makeModel()
        let item = try await TranscriptSharing.item(.text, of: id, from: model.library)
        guard case .text(let text, _) = item else { Issue.record("no text"); return }
        #expect(text.hasPrefix(SpeakerWords.app.drawn("Speaker 1") + "\nline 0"))
        #expect(try await model.library.load(id).document.transcript == Self.page)
    }
}
