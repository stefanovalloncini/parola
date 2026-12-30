import AppKit
import Foundation
import Testing
@testable import Parola
@testable import ParolaCore
import ParolaTestSupport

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

    /// Two voices nobody named, one of them twice, and two names that look like labels.
    private static func transcript() -> Transcript {
        let speakers = ["Speaker 1", "Speaker 2", "Speaker 1", "Speaker Mike", "Voce 7"]
        var transcript = Transcript(
            segments: speakers.enumerated().map { id, speaker in
                let start = Double(id * 2)
                return TranscriptSegment(
                    id: id, start: start, end: start + 2, text: "line \(id)", speaker: speaker,
                    words: [WordTiming(id: "\(id)-0", word: "line \(id)", start: start, end: start + 2, probability: 1, speaker: speaker)]
                )
            },
            language: "it", modelName: "stub"
        )
        transcript.summary = Summary(text: "Speaker 1 talks.", actionItems: ["Speaker 2: send the notes"])
        return transcript
    }

    private func openModel(_ label: String) async throws -> (model: AppModel, undo: UndoManager, id: LibraryEntry.ID) {
        let model = PeopleTestSupport.makeModel(label)
        let entry = try await model.library.add(transcript: Self.transcript(), audioSource: nil, category: .transcription)
        await model.refreshLibraryAndWait()
        try await PeopleTestSupport.open(model, entry: entry)
        let undo = UndoManager()
        undo.groupsByEvent = false
        model.undoManager = undo
        return (model, undo, entry.id)
    }

    private func labels(_ model: AppModel) -> [String?]? { model.transcript?.segments.map(\.speaker) }

    @Test("every language of the app has its words, and a name stays as it was given", arguments: ["en", "it", "es", "fr", "de"])
    func everyLanguage(language: String) throws {
        let words = try Self.words(language)
        #expect(words.drawn("Speaker 3") == Self.numbered[language])
        #expect(words.drawn("Unknown") == Self.unknown[language])
        for name in ["Speaker Mike", "Speaker 03", "Voce 1", "SPEAKER_01", "Anna"] { #expect(words.drawn(name) == name) }
        #expect(words.label(typed: Self.numbered[language] ?? "", among: ["Speaker 1", "Speaker 3"]) == "Speaker 3")
    }

    @Test("the field of a voice nobody named starts empty, and emptied again it changes nothing")
    func fieldStartsEmpty() throws {
        let words = try Self.words("it")
        #expect(SpeakerWords.field(for: "Speaker 1").isEmpty)
        #expect(words.placeholder(for: "Speaker 1") == "Voce 1")
        #expect(SpeakerWords.field(for: "Speaker Mike") == "Speaker Mike")

        var drafts = SpeakerNameDrafts()
        #expect(drafts.field(of: "Speaker 1").isEmpty)
        #expect(drafts.field(of: "Speaker Mike") == "Speaker Mike")
        #expect(drafts.renames.isEmpty)
        drafts.rename("Speaker 1", to: "")
        #expect(drafts.typed.isEmpty && drafts.renames.isEmpty)
        drafts.rename("Speaker 1", to: "Anna")
        #expect(drafts.renames == ["Speaker 1": "Anna"])
        drafts.merge("Speaker 2", into: "Speaker 1")
        #expect(drafts.outcome(of: "Speaker 2").name == "Anna")
    }

    @Test("saving without typing, or typing what already stands there, changes nothing", arguments: [nil, "", "  ", "Voce 1", "voce 1 ", "Speaker 1"])
    func nothingTyped(typed: String?) async throws {
        let (model, undo, id) = try await openModel("words-nothing-\(typed ?? "nil")")
        let people = model.peopleController, words = try Self.words("it"), before = model.transcript
        let known = people.people.map(\.name)
        var drafts = SpeakerNameDrafts()
        if let typed { drafts.rename("Speaker 1", to: typed) }

        people.applySpeakerRenames(drafts.renames, merging: drafts.merged, words: words)
        if let typed {
            people.renameSpeakerLabel("Speaker 1", to: typed, words: words)
            await people.nameSpeaker("Speaker 1", typed: typed, words: words)
            await people.nameSpeaker("Speaker 1", typed: typed, turnAt: 2, words: words)
            await people.nameLine(0, typed: typed, words: words)
        }

        #expect(model.transcript == before)
        #expect(!undo.canUndo)
        #expect(people.people.map(\.name) == known)
        #expect(try await model.library.load(id).document.transcript.segments == Self.transcript().segments)
    }

    @Test("Voce 2 typed for voice 1 joins the two under the stored label, makes nobody, and one undo parts them", arguments: ["Voce 2", "Speaker 2"])
    func joinsByTheDrawnWords(typed: String) async throws {
        let words = try Self.words("it"), joined = ["Speaker 2", "Speaker 2", "Speaker 2", "Speaker Mike", "Voce 7"]
        let (model, undo, _) = try await openModel("words-join-\(typed)")
        let people = model.peopleController, before = model.transcript, known = people.people.map(\.name)

        people.renameSpeakerLabel("Speaker 1", to: typed, words: words)
        #expect(labels(model) == joined)
        undo.undo()
        #expect(model.transcript == before)

        await people.nameSpeaker("Speaker 1", typed: typed, words: words)
        #expect(labels(model) == joined)
        #expect(people.people.map(\.name) == known)
        #expect(people.speakerAssignments.isEmpty)
        undo.undo()
        #expect(model.transcript == before)

        await people.nameSpeaker("Speaker 1", typed: typed, turnAt: 2, words: words)
        #expect(labels(model) == ["Speaker 1", "Speaker 2", "Speaker 2", "Speaker Mike", "Voce 7"])
        undo.undo()
        await people.nameLine(0, typed: typed, words: words)
        #expect(labels(model) == ["Speaker 2", "Speaker 2", "Speaker 1", "Speaker Mike", "Voce 7"])
        #expect(people.people.map(\.name) == known)
    }

    @Test("somebody's lines given to Voce 2 are nobody's by name, and one undo gives them back")
    func namedSpeakerJoinsAVoice() async throws {
        let words = try Self.words("it")
        let (model, undo, _) = try await openModel("words-named-join")
        let people = model.peopleController
        await people.nameSpeaker("Speaker 1", typed: "Anna", words: words)
        let named = model.transcript, assigned = people.speakerAssignments
        #expect(assigned.keys.sorted() == ["Anna"])

        await people.nameSpeaker("Anna", typed: "Voce 2", words: words)
        #expect(labels(model) == ["Speaker 2", "Speaker 2", "Speaker 2", "Speaker Mike", "Voce 7"])
        #expect(people.speakerAssignments.isEmpty)
        undo.undo()
        #expect(model.transcript == named)
        #expect(people.speakerAssignments == assigned)

        people.renameSpeakerLabel("Anna", to: "Voce 2", words: words)
        #expect(labels(model) == ["Speaker 2", "Speaker 2", "Speaker 2", "Speaker Mike", "Voce 7"])
        #expect(people.speakerAssignments.isEmpty, "voice 2 isn't Anna's")
        undo.undo()
        #expect(model.transcript == named)
        #expect(people.speakerAssignments == assigned)

        var drafts = SpeakerNameDrafts()
        drafts.merge("Anna", into: "Speaker 2")
        people.applySpeakerRenames(drafts.renames, merging: drafts.merged, words: words)
        #expect(people.speakerAssignments == ["Speaker 2": assigned["Anna"]], "a merge on purpose brings the person along")
    }

    @Test("somebody named by mistake goes back to a number, and a missed voice gets one, without a person for either")
    func numbersTheTranscriptLacks() async throws {
        let words = try Self.words("it")
        let (model, undo, _) = try await openModel("words-lacks")
        let people = model.peopleController, before = model.transcript
        await people.nameSpeaker("Speaker 1", typed: "Anna", words: words)
        let known = people.people.map(\.name)

        await people.nameSpeaker("Anna", typed: "Voce 1", words: words)
        #expect(model.transcript == before)
        #expect(people.speakerAssignments.isEmpty)
        undo.undo()
        people.renameSpeakerLabel("Anna", to: "Voce 1", words: words)
        #expect(model.transcript == before)
        #expect(people.speakerAssignments.isEmpty)

        await people.nameLine(2, typed: "Voce 3", words: words)
        await people.nameSpeaker("Speaker 2", typed: "Speaker 4", turnAt: 1, words: words)
        #expect(labels(model) == ["Speaker 1", "Speaker 4", "Speaker 3", "Speaker Mike", "Voce 7"])
        #expect(people.people.map(\.name) == known)
    }

    @Test("two voices swapped by their drawn words swap their labels")
    func swap() async throws {
        let (model, _, _) = try await openModel("words-swap")
        model.peopleController.applySpeakerRenames(["Speaker 1": "Voce 2", "Speaker 2": "Voce 1"], words: try Self.words("it"))
        #expect(labels(model) == ["Speaker 2", "Speaker 1", "Speaker 2", "Speaker Mike", "Voce 7"])
    }

    @Test("a typed name that is no number of a voice is a name, Voce 09 and somebody's own Voce 7 too")
    func namesStayNames() async throws {
        let words = try Self.words("it")
        let (model, _, id) = try await openModel("words-names")
        let people = model.peopleController
        people.renameSpeakerLabel("Speaker 1", to: "Voce 09", words: words)
        #expect(labels(model)?.first == "Voce 09")
        await people.nameSpeaker("Voce 09", typed: "Anna", words: words)
        #expect(people.person(forSpeaker: "Anna")?.name == "Anna")
        people.renameSpeakerLabel("Speaker 2", to: "Voce 7", words: words)
        #expect(labels(model) == ["Anna", "Voce 7", "Anna", "Speaker Mike", "Voce 7"])
        #expect(await model.flushPendingTranscriptSave())
        #expect(try await model.library.load(id).document.transcript.segments.map(\.speaker) == labels(model))
    }

    @Test("copying, mailing and exporting leave the transcript in the library as it is")
    func outletsOnlyRead() async throws {
        let (model, undo, id) = try await openModel("words-outlets")
        let stored = try await model.library.load(id).document.transcript, before = model.transcript
        let board = NSPasteboard(name: NSPasteboard.Name("SpeakerWordsTests-\(UUID().uuidString)"))
        await model.copyTranscript(to: board)
        #expect(board.string(forType: .string)?.hasPrefix(SpeakerWords.app.drawn("Speaker 1") + "\nline 0") == true)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("parola-words-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: file) }
        try await model.exportTranscript(spec: .standard(for: .txt), to: file)
        #expect(try String(contentsOf: file, encoding: .utf8).hasPrefix("Speaker 1: line 0"))
        #expect(model.transcript == before && !undo.canUndo)
        #expect(try await model.library.load(id).document.transcript == stored)
    }

    @Test("the bridge's export and a Shortcut's get the stored labels, the files a person asks for the app's words")
    func whoGetsTheWords() async throws {
        let (model, _, _) = try await openModel("words-who")
        #expect(model.exportSpec(for: .txt).options.speakerWords == nil)
        #expect(model.makeExporter(for: .txt).options.speakerWords == .app)
        #expect(DeliveryController.sampleDeliveryPayload().speakerWords == .app)
        #expect(DeliveryController.sampleDeliveryPayload().speakers == ["Speaker 1", "Speaker 2"])
    }

    @Test("an answer about the library reads in the words, and its numbers still open the passages they name")
    func citationsGoOn() throws {
        func passage(_ number: Int, _ entry: String, _ text: String) -> LibraryPassage {
            LibraryPassage(number: number, entryID: entry, title: entry, createdAt: .distantPast, segmentID: 0, start: 0, text: text)
        }
        let passages = [passage(39, "a", "Speaker 1: quanto costa?"), passage(41, "b", "Speaker 3: poco")]
        let text = "Lo **Speaker 1** chiede quanto costa [39]. Speaker 3 non c'entra."
        let blocks = AskCitationLinks.blocks(of: text, from: passages, words: try Self.words("it"))
        guard case .text(let words) = blocks.first else { Issue.record("no text"); return }
        #expect(String(words.characters) == "La Voce 1 chiede quanto costa [1]. Speaker 3 non c'entra.")
        let links = words.runs.compactMap(\.link)
        #expect(links.compactMap { AskCitationLinks.citation(for: $0, in: passages)?.entryID } == ["a"])
    }

    @Test("a chat reply is found by what it holds and by what it reads, a question only by what was typed")
    func chatSearch() throws {
        let mentions = SpeakerMentions(of: ["Speaker 1"], words: try Self.words("it"))
        let reply = ChatMessage(role: .assistant, text: "Lo Speaker 1 ha detto di sì.")
        #expect(ChatSearch.matches(reply, query: "la voce 1", mentions: mentions))
        #expect(ChatSearch.matches(reply, query: "speaker 1", mentions: mentions))
        #expect(!ChatSearch.matches(ChatMessage(role: .user, text: "Speaker 1?"), query: "voce 1", mentions: mentions))
    }

    @Test("a summary and a chapter's title read in the app's words, and what is stored and edited stays")
    func textsAboutTheTranscript() async throws {
        let (model, undo, id) = try await openModel("words-ai")
        model.smartChapters = [Chapter(title: "Speaker 1 apre", start: 0)]
        let shown = SpeakerWords.app.drawn("Speaker 1"), before = model.transcript
        #expect(model.peopleController.mentions.drawn("Speaker 1 talks.") == "\(shown) talks.")

        let summary = HostedWindow(SummaryPane().environment(model))
        defer { summary.close() }
        let words = HostedAccessibility.words(in: summary.host).joined(separator: "\n")
        #expect(words.contains("\(shown) talks."))
        #expect(words.contains(SpeakerWords.app.drawn("Speaker 2") + ": send the notes"))

        let chapter = try #require(model.smartChapters.first)
        let heading = HostedWindow(ChapterHeading(host: .main(model), chapter: chapter).environment(model), width: 600, height: 80)
        defer { heading.close() }
        #expect(HostedAccessibility.words(in: heading.host).contains { $0.contains("\(shown) apre") })
        model.renamingChapterID = chapter.id
        _ = await waitUntil { HostedAccessibility.words(in: heading.host).contains { $0.contains("Speaker 1 apre") } }
        model.renamingChapterID = nil
        model.renameChapter(chapter.id, to: chapter.title)
        #expect(model.smartChapters == [chapter])
        #expect(!undo.canUndo)
        #expect(model.transcript == before)
        #expect(try await model.library.load(id).document.transcript.summary?.text == "Speaker 1 talks.")
    }

    @Test("the search among the turns finds a voice by its label and by the words")
    func turnSearch() {
        let turns = [
            TranscriptEditorTurn(range: NSRange(location: 0, length: 5), label: "Voce 1, 0:00", speaker: "Speaker 1"),
            TranscriptEditorTurn(range: NSRange(location: 5, length: 5), label: "Anna, 0:04", speaker: "Anna"),
        ]
        for filter in ["voce 1", "Speaker 1"] {
            let found = TranscriptEditorTextView.turn(in: turns, from: 0, hasCurrent: false, forward: true, filter: filter)
            #expect(found == turns[0])
        }
        #expect(TranscriptEditorTextView.turn(in: turns, from: 0, hasCurrent: false, forward: true, filter: "Voce 2") == nil)
    }
}
