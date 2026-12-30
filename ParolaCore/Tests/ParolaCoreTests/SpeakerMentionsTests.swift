import Foundation
import Testing
@testable import ParolaCore

@Suite("Voices mentioned in a text about a transcript")
struct SpeakerMentionsTests {
    private static let words = [
        "en": SpeakerWords(numbered: "Speaker %lld", unknown: "Unknown", language: "en"),
        "it": SpeakerWords(numbered: "Voce %lld", unknown: "Sconosciuto", language: "it"),
        "es": SpeakerWords(numbered: "Hablante %lld", unknown: "Desconocido", language: "es"),
        "fr": SpeakerWords(numbered: "Intervenant %lld", unknown: "Inconnu", language: "fr"),
        "de": SpeakerWords(numbered: "Sprecher %lld", unknown: "Unbekannt", language: "de"),
    ]

    private func mentions(_ language: String, of labels: [String] = ["Speaker 1", "Speaker 2", "Speaker 12", "Anna"]) throws -> SpeakerMentions {
        SpeakerMentions(of: labels, words: try #require(Self.words[language]))
    }

    @Test("every language draws its word", arguments: [
        ("en", "Speaker 1 asks, Speaker 12 answers."), ("it", "Voce 1 asks, Voce 12 answers."), ("es", "Hablante 1 asks, Hablante 12 answers."),
        ("fr", "Intervenant 1 asks, Intervenant 12 answers."), ("de", "Sprecher 1 asks, Sprecher 12 answers."),
    ])
    func languages(language: String, drawn: String) throws {
        #expect(try mentions(language).drawn("Speaker 1 asks, Speaker 12 answers.") == drawn)
    }

    @Test("punctuation, quotes and Markdown around a mention stay", arguments: [
        ("Speaker 1.", "Voce 1."), ("(Speaker 1)", "(Voce 1)"), ("**Speaker 1:** sì", "**Voce 1:** sì"), ("_Speaker 1_", "_Voce 1_"),
        ("“Speaker 1”, Speaker 2; Speaker 12?", "“Voce 1”, Voce 2; Voce 12?"), ("Speaker 1's idea", "Voce 1's idea"), ("Speaker 1/Speaker 2", "Voce 1/Voce 2"),
        ("- Speaker 2: chiama Speaker 1 [3]", "- Voce 2: chiama Voce 1 [3]"), ("Speaker 1\nSpeaker 2", "Voce 1\nVoce 2"), ("Ha parlato Speaker 1, 2 volte", "Ha parlato Voce 1, 2 volte"),
    ])
    func surroundings(text: String, drawn: String) throws {
        #expect(try mentions("it").drawn(text) == drawn)
    }

    @Test("what isn't a voice of this transcript stays", arguments: [
        "Speaker 9 costa 80 euro", "Speaker 11", "Speaker 123", "Speaker 1a", "Speaker 1.5", "Speaker 01", "Loudspeaker 1", "MySpeaker 1", "Speaker", "Speaker Mike",
        "speaker 1", "Speakers 1", "Anna", "Unknown", "Il Speaker 9", "",
    ])
    func staysAsItIs(text: String) throws {
        #expect(try mentions("it").drawn(text) == text)
    }

    @Test("a voice named since is nobody's number any more")
    func namedSince() throws {
        #expect(try mentions("it", of: ["Anna", "Speaker 2"]).drawn("Speaker 1 e Speaker 2") == "Speaker 1 e Voce 2")
        #expect(SpeakerMentions.none.drawn("Speaker 1") == "Speaker 1")
    }

    @Test("an Italian article before a mention turns feminine and keeps its capital", arguments: [
        ("lo Speaker 1", "la Voce 1"), ("Lo Speaker 1", "La Voce 1"), ("il Speaker 1", "la Voce 1"), ("dello Speaker 1", "della Voce 1"),
        ("del Speaker 1", "della Voce 1"), ("Allo Speaker 2", "Alla Voce 2"), ("al Speaker 2", "alla Voce 2"), ("dallo Speaker 2", "dalla Voce 2"),
        ("Dal Speaker 2", "Dalla Voce 2"), ("nello Speaker 12", "nella Voce 12"), ("nel Speaker 12", "nella Voce 12"), ("sullo Speaker 1", "sulla Voce 1"),
        ("sul Speaker 1", "sulla Voce 1"), ("lo **Speaker 1** dice", "la **Voce 1** dice"), ("dirlo Speaker 1", "dirlo Voce 1"),
        ("la Speaker 1", "la Voce 1"), ("Chi lo sa? Speaker 1", "Chi lo sa? Voce 1"), ("lo Speaker 9 e lo Speaker 1", "lo Speaker 9 e la Voce 1"),
    ])
    func italianArticles(text: String, drawn: String) throws {
        #expect(try mentions("it").drawn(text) == drawn)
    }

    @Test("a French article before a mention is elided and keeps its capital", arguments: [
        ("le Speaker 1", "l'Intervenant 1"), ("Le Speaker 1", "L'Intervenant 1"), ("du Speaker 1", "de l'Intervenant 1"), ("Du Speaker 1", "De l'Intervenant 1"),
        ("au Speaker 2", "à l'Intervenant 2"), ("Au Speaker 2", "À l'Intervenant 2"), ("de Speaker 12", "d'Intervenant 12"), ("De Speaker 12", "D'Intervenant 12"),
        ("le **Speaker 1** dit", "l'**Intervenant 1** dit"), ("monde Speaker 1", "monde Intervenant 1"),
    ])
    func frenchArticles(text: String, drawn: String) throws {
        #expect(try mentions("fr").drawn(text) == drawn)
    }

    @Test("German and Spanish leave the article as it is", arguments: [("de", "Der Speaker 1", "Der Sprecher 1"), ("es", "del Speaker 1", "del Hablante 1")])
    func otherArticles(language: String, text: String, drawn: String) throws {
        #expect(try mentions(language).drawn(text) == drawn)
    }

    @Test("a question that names a voice as the app draws it asks about its stored label", arguments: [
        ("it", "Cosa dice Voce 1?", "Cosa dice Speaker 1?"), ("it", "voce 12 e VOCE 2", "Speaker 12 e Speaker 2"),
        ("de", "Was will Sprecher 2?", "Was will Speaker 2?"), ("fr", "Que dit l'intervenant 1 ?", "Que dit l'Speaker 1 ?"),
        ("it", "Voce 9, Voce 1a e invoce 1", "Voce 9, Voce 1a e invoce 1"), ("en", "What does Speaker 1 say?", "What does Speaker 1 say?"),
    ])
    func asked(language: String, typed: String, sent: String) throws {
        #expect(try mentions(language).stored(typed) == sent)
    }

    private actor Heard: LanguageModel {
        var turns: [ChatTurn] = []
        func respond(history: [ChatTurn]) async throws -> String {
            turns = history
            return "Speaker 1 brings the tables."
        }
    }

    @Test("the model gets the stored label, and the chat keeps what was typed")
    func chatKeepsTheQuestion() async throws {
        let model = Heard()
        let session = TranscriptChatSession(
            transcript: Transcript(
                segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: "I bring the tables.", speaker: "Speaker 1")], language: "en", modelName: "tiny"
            ),
            model: model
        )
        await session.understand(try #require(Self.words["it"]))
        _ = try await session.ask("Cosa porta Voce 1?")
        _ = try await session.ask("E poi?")
        #expect(await model.turns.map(\.text) == ["Cosa porta Speaker 1?", "Speaker 1 brings the tables.", "E poi?"])
        #expect(await session.history.first?.text == "Cosa porta Voce 1?")
    }

    @Test("links and styles stay on their words")
    func attributed() throws {
        var text = AttributedString("Lo ")
        var bold = AttributedString("Speaker 1")
        bold.inlinePresentationIntent = .stronglyEmphasized
        var link = AttributedString("[2]")
        link.link = URL(string: "parola-citation://2")
        text += bold + AttributedString(" risponde a Speaker 12 ") + link

        let drawn = try mentions("it").drawn(text)
        #expect(String(drawn.characters) == "La Voce 1 risponde a Voce 12 [2]")
        let strong = drawn.runs.filter { $0.inlinePresentationIntent == .stronglyEmphasized }.map { String(drawn[$0.range].characters) }
        #expect(strong == ["Voce 1"])
        let linked = drawn.runs.filter { $0.link != nil }.map { String(drawn[$0.range].characters) }
        #expect(linked == ["[2]"])
        #expect(try mentions("it").drawn(AttributedString("Anna")) == AttributedString("Anna"))
    }

    @Test("an answer about the library knows the speakers of the recordings it cites, and no others")
    func citedSpeakers() {
        func passage(_ number: Int, _ entry: String, _ text: String) -> LibraryPassage {
            LibraryPassage(number: number, entryID: entry, title: entry, createdAt: .distantPast, segmentID: 0, start: 0, text: text)
        }
        let passages = [
            passage(1, "a", "Speaker 1: ciao\nancora\nAnna: salve"), passage(2, "a", "Speaker 2: poi"), passage(3, "b", "Speaker 3: altro"),
        ]
        #expect(LibraryAnswer(question: "", text: "Speaker 1 saluta [1].", passages: passages).speakers == ["Speaker 1", "Speaker 2", "Anna"])
        #expect(LibraryAnswer(question: "", text: "Speaker 1 saluta.", passages: passages).speakers.isEmpty)
        #expect(LibraryAnswer.speakers(citedIn: "Speaker 3 [3", from: passages).isEmpty)
    }

    @Test("a chapter's title is drawn in Markdown, and stays in the formats a program reads")
    func chapterTitles() throws {
        let transcript = Transcript(
            segments: [TranscriptSegment(id: 0, start: 0, end: 1, text: "Ciao", speaker: "Speaker 1")], language: "it", modelName: "x",
            chapters: [Chapter(title: "Lo Speaker 1 apre", start: 0)]
        )
        func text(_ format: ExportFormat, _ words: SpeakerWords?) throws -> String {
            var spec = ExportSpec.standard(for: format)
            spec.options.speakerWords = words
            return try Exporters.exporter(for: spec).renderText(transcript)
        }
        #expect(try text(.md, Self.words["it"]).contains("## La Voce 1 apre"))
        #expect(try text(.md, nil).contains("## Lo Speaker 1 apre"))
        for format in [ExportFormat.json, .fcpxml] { #expect(try text(format, Self.words["it"]) == text(format, nil)) }
    }
}
