import Foundation
import PDFKit
import Testing
@testable import ParolaCore

@Suite("Words for voices nobody named", .tags(.fileSystem))
struct SpeakerWordsTests {
    private static let italian = SpeakerWords(numbered: "Voce %lld", unknown: "Sconosciuto", language: "it")
    private static let english = SpeakerWords(numbered: "Speaker %lld", unknown: "Unknown")

    private static let transcript = Transcript(
        segments: [
            TranscriptSegment(id: 0, start: 0, end: 2, text: "Buongiorno.", speaker: "Speaker 1"),
            TranscriptSegment(id: 1, start: 2, end: 4, text: "Salve.", speaker: "Speaker 12"),
            TranscriptSegment(id: 2, start: 4, end: 6, text: "Eccomi.", speaker: "Speaker Mike"),
            TranscriptSegment(id: 3, start: 6, end: 8, text: "Anche io.", speaker: "Unknown"),
        ],
        language: "it", modelName: "x", sourceURL: URL(fileURLWithPath: "/tmp/riunione.wav"), durationSeconds: 8
    )

    private func render(_ format: ExportFormat, words: SpeakerWords?, length: CaptionLength = .none) throws -> Data {
        var spec = ExportSpec.standard(for: format)
        spec.options.speakers = true
        spec.options.captionLength = length
        spec.options.speakerWords = words
        return try Exporters.exporter(for: spec).render(Self.transcript)
    }

    private func text(_ data: Data, _ format: ExportFormat) -> String {
        format == .pdf ? PDFDocument(data: data)?.string ?? "" : String(decoding: data, as: UTF8.self)
    }

    // MARK: - One label

    @Test("a label detection made is drawn in the words", arguments: [
        ("Speaker 1", "Voce 1"), ("Speaker 12", "Voce 12"), ("Unknown", "Sconosciuto"),
    ])
    func drawsDetected(label: String, drawn: String) {
        #expect(Self.italian.drawn(label) == drawn)
        #expect(Self.english.drawn(label) == label)
        #expect(SpeakerWords.isDetected(label))
    }

    @Test("a name stays as it was given, however much it looks like a label", arguments: [
        "Speaker Mike", "Speaker", "Speaker ", "Speaker 01", "Speaker 0", "Speaker 1a", "Speaker 1 ", " Speaker 1", "Speaker  1", "speaker 1",
        "SPEAKER_01", "Speaker ١", "Speaker ²", "Speaker -1", "Voce 1", "unknown", "Anna", "",
    ])
    func keepsNames(name: String) {
        #expect(Self.italian.drawn(name) == name)
        #expect(!SpeakerWords.isDetected(name))
    }

    // MARK: - What somebody types

    @Test("a typed name that reads like a voice of the transcript is that voice", arguments: [
        ("Voce 2", "Speaker 2"), (" voce 2 ", "Speaker 2"), ("Speaker 2", "Speaker 2"), ("speaker 2", "Speaker 2"), ("Sconosciuto", "Unknown"),
    ])
    func typedVoice(typed: String, label: String) {
        #expect(Self.italian.label(typed: typed, among: ["Speaker 1", "Speaker 2", "Anna", "Unknown"]) == label)
    }

    @Test("a number the transcript doesn't hold is a voice too, one that was missed or somebody named by mistake", arguments: [
        ("Voce 3", "Speaker 3"), ("voce 12", "Speaker 12"), ("Speaker 3", "Speaker 3"),
    ])
    func typedNumber(typed: String, label: String) {
        #expect(Self.italian.label(typed: typed, among: ["Speaker 1", "Anna"]) == label)
        #expect(Self.italian.label(typed: typed, among: []) == label)
    }

    @Test("any other typed name is itself: somebody's own, a new one, or the words of another language", arguments: [
        "Voce", "Voce 03", "Voce 0", "Voce Anna", "Voce 3 bis", "Una Voce 3", "Sprecher 2", "Speaker Mike", "Sconosciuto", "Anna", "Marco",
    ])
    func typedName(typed: String) {
        #expect(Self.italian.label(typed: typed, among: ["Speaker 1", "Speaker 2", "Anna"]) == typed)
    }

    @Test("a speaker somebody named Voce 2 comes before the voice drawn the same")
    func ownNameFirst() {
        #expect(Self.italian.label(typed: "Voce 2", among: ["Speaker 2", "Voce 2"]) == "Voce 2")
    }

    // MARK: - Exports

    @Test("a format a person reads takes the words", arguments: [
        ExportFormat.txt, .md, .html, .docx, .pdf, .srt, .vtt, .avid,
    ])
    func readFormats(format: ExportFormat) throws {
        let out = text(try render(format, words: Self.italian), format)
        #expect(out.contains("Voce 1"))
        #expect(out.contains("Voce 12"))
        #expect(out.contains("Sconosciuto"))
        #expect(out.contains("Speaker Mike"))
        #expect(!out.contains("Speaker 1"))
        #expect(!out.contains("Unknown"))
    }

    @Test("captions cut to a length take them too", arguments: [ExportFormat.srt, .vtt, .avid])
    func cutCaptions(format: ExportFormat) throws {
        let out = text(try render(format, words: Self.italian, length: .medium), format)
        #expect(out.contains("Voce 12"))
        #expect(!out.contains("Speaker 1"))
    }

    @Test("a format a program reads holds the labels as stored, words or none", arguments: [
        ExportFormat.json, .jsonl, .csv, .tsv, .dote, .fcpxml, .lrc,
    ])
    func programFormats(format: ExportFormat) throws {
        #expect(try render(format, words: Self.italian) == render(format, words: nil))
    }

    @Test("without words every format writes what is stored", arguments: ExportFormat.allCases)
    func storedByDefault(format: ExportFormat) throws {
        let out = text(try render(format, words: nil), format)
        #expect(!out.contains("Voce"))
    }

    @Test("a typed name that is drawn like a voice stays a turn of its own")
    func turnsAreCutOnLabels() throws {
        var transcript = Self.transcript
        transcript.segments[1].speaker = "Voce 1"
        var spec = ExportSpec.standard(for: .txt)
        spec.options.grouping = .speakerParagraphs
        spec.options.speakerWords = Self.italian
        let out = try Exporters.exporter(for: spec).renderText(transcript)
        #expect(out.hasPrefix("Voce 1: Buongiorno.\nVoce 1: Salve.\n"))
        #expect(TranscriptParagraphRule.plainText(of: transcript, speakerWords: Self.italian).hasPrefix("Voce 1\nBuongiorno.\n\nVoce 1\nSalve."))
    }

    @Test("the words are never saved with a preset, and stay on when the format changes")
    func neverSaved() throws {
        var spec = ExportSpec.standard(for: .txt)
        spec.options.speakerWords = Self.italian
        let saved = try JSONEncoder().encode(spec)
        #expect(!String(decoding: saved, as: UTF8.self).contains("Voce"))
        #expect(try JSONDecoder().decode(ExportSpec.self, from: saved) == .standard(for: .txt))
        #expect(spec.changing(format: .srt).options.speakerWords == Self.italian)
    }

    // MARK: - Other texts

    @Test("copied text, stamped text, line notes and the summary page take the words when they are handed in")
    func texts() {
        let plain = TranscriptParagraphRule.plainText(of: Self.transcript, speakerWords: Self.italian)
        #expect(plain == "Voce 1\nBuongiorno.\n\nVoce 12\nSalve.\n\nSpeaker Mike\nEccomi.\n\nSconosciuto\nAnche io.")
        #expect(TranscriptParagraphRule.plainText(of: Self.transcript).hasPrefix("Speaker 1\nBuongiorno."))
        #expect(TranscriptTimestampedText.render(Self.transcript, speakerWords: Self.italian).hasPrefix("00:00  Voce 1: Buongiorno."))
        #expect(TranscriptTimestampedText.render(Self.transcript).hasPrefix("00:00  Speaker 1: Buongiorno."))
        let notes = NotesMarkdownRenderer.render(transcript: Self.transcript, notes: ["0": "Hm"], title: "R", speakerWords: Self.italian)
        #expect(notes.contains("· Voce 1**"))
        let summary = Summary(text: "Speaker 1 said yes.", actionItems: ["Speaker 1: send it"])
        let mentions = SpeakerMentions(of: Self.transcript.uniqueSpeakers, words: Self.italian)
        #expect(summary.page(actionItemsHeading: "Tasks", mentions: mentions) == "Voce 1 said yes.\n\n## Tasks\n\n- Voce 1: send it")
        #expect(summary.page(actionItemsHeading: "Tasks").hasSuffix("- Speaker 1: send it"))
    }

    @Test("a sidecar run writes the words in what a person reads and the labels in the rest, over the same names")
    func sidecars() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-words-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let jobs = SidecarExportPlanner.plan(
            presets: [.formatPreset(for: .txt), .formatPreset(for: .json)],
            source: SidecarSource(fileExtension: "wav", folder: folder, baseName: "clip", owner: "entry")
        )
        let results = await ExportRunner.run(jobs, transcript: Self.transcript, speakerWords: Self.italian)
        let written = results.compactMap(\.written).map(\.lastPathComponent)
        #expect(written == ["clip.txt", "clip.json"])
        #expect(results.map(\.job) == jobs)
        let txt = try String(contentsOf: folder.appendingPathComponent("clip.txt"), encoding: .utf8)
        let json = try String(contentsOf: folder.appendingPathComponent("clip.json"), encoding: .utf8)
        #expect(txt.hasPrefix("Voce 1: Buongiorno."))
        #expect(json.contains("Speaker 12"))
        #expect(!json.contains("Voce"))
    }

    // MARK: - Notes sent to other apps

    private static func payload(words: SpeakerWords?) -> DeliveryPayload {
        var payload = DeliveryPayload(
            entryID: "entry", title: "Riunione", createdAt: Date(timeIntervalSince1970: 1_780_272_000), language: "it", modelName: "x",
            speakers: transcript.uniqueSpeakers, transcript: transcript,
            summary: Summary(
                text: "Lo Speaker 1 dice di sì.", chapters: [Chapter(title: "Speaker 1 apre", start: 0)], actionItems: ["Speaker 12: send it"]
            ),
            favorites: [0], markdown: ""
        )
        payload.speakerWords = words
        return payload
    }

    @Test("a note in Obsidian, Bear or Apple Notes takes the words, in its properties too")
    func notes() {
        let note = ObsidianNoteRenderer.render(Self.payload(words: Self.italian), options: ObsidianNoteOptions(wikilinks: true), title: "R")
        #expect(note.contains(#"speakers: ["[[Voce 1]]", "[[Voce 12]]", "[[Speaker Mike]]", "[[Sconosciuto]]"]"#))
        #expect(note.contains("**[[Voce 1]]:** Buongiorno."))
        #expect(note.contains("- [ ] Voce 12: send it"))
        #expect(note.contains("La Voce 1 dice di sì."))
        #expect(note.contains("— Voce 1 apre"))
        let stored = ObsidianNoteRenderer.render(Self.payload(words: nil), options: ObsidianNoteOptions(), title: "R")
        #expect(stored.contains("**Speaker 1:** Buongiorno."))
    }

    @Test("a page in Notion takes them, and a webhook gets the same bytes with them or without")
    func notionAndWebhook() throws {
        let page = String(describing: NotionBlocks.blocks(for: Self.payload(words: Self.italian)))
        #expect(page.contains("Voce 1 "))
        #expect(page.contains("Voce 12: send it"))
        #expect(page.contains("La Voce 1 dice di sì."))
        #expect(page.contains("Voce 1 apre"))
        let plain = try WebhookBody(Self.payload(words: nil), includeSegments: true).encoded()
        let handed = try WebhookBody(Self.payload(words: Self.italian), includeSegments: true).encoded()
        #expect(handed == plain)
        #expect(String(decoding: plain, as: UTF8.self).contains(#""speaker":"Speaker 1""#))
        #expect(String(decoding: plain, as: UTF8.self).contains("Lo Speaker 1 dice di sì."))
    }

    @Test("what is hidden is hidden, and a voice is still drawn after it")
    func hiddenNotes() async throws {
        var payload = Self.payload(words: Self.italian)
        payload.transcript.segments[2].speaker = "Giulia Ferri"
        let finder = PersonalDataFinder(
            rules: PersonalDataRules(), makeTagger: { _ in WordTagger(isPerson: { _ in false }, nouns: { _ in [] }, people: { _ in [] }) }
        )
        let hidden = try await payload.hidingPersonalData(with: finder).payload
        #expect(hidden.speakers.first == "Speaker 1")
        let note = ObsidianNoteRenderer.render(hidden, options: ObsidianNoteOptions(), title: "R")
        #expect(note.contains("**Voce 1:** Buongiorno."))
        #expect(!note.contains("Giulia"))
    }

    @Test("text for a language model keeps the labels its answers are read back by")
    func modelsReadLabels() {
        #expect(Self.transcript.promptText.contains("Speaker 1: Buongiorno."))
    }
}
