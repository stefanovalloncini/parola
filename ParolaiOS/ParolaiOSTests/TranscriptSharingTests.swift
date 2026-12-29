import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("Sharing a transcript", .serialized)
@MainActor
struct TranscriptSharingTests {
    private func makeLibrary() throws -> (library: LibraryStore, audio: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-sharing-\(UUID().uuidString)", isDirectory: true)
        let audio = try TestAudio.writeWav(samples: 16_000, named: "memo.wav", in: folder)
        return (LibraryStore(libraryURL: folder.appendingPathComponent("Library", isDirectory: true)), audio)
    }

    private func spoken() -> Transcript {
        Transcript(
            segments: [
                TranscriptSegment(id: 0, start: 0, end: 1, text: "Hello there", speaker: "Anna"),
                TranscriptSegment(id: 1, start: 1, end: 2, text: "Good morning", speaker: "Ben"),
            ],
            language: "en", modelName: "test"
        )
    }

    private func offered(_ entry: LibraryEntry) -> [ShareFormat] {
        ShareFormat.offered(for: entry, hasWords: !AppModel.hasNoWords(entry))
    }

    @Test("the formats offered are the ones the recording has something for")
    func offers() async throws {
        let (library, audio) = try makeLibrary()
        let empty = Transcript(segments: [], language: "", modelName: "")
        let documents: [ShareFormat] = [.text, .word, .pdf, .markdown, .srt, .vtt]

        #expect(offered(try await library.add(transcript: spoken(), audioSource: audio)) == documents + [.audio])
        #expect(offered(try await library.add(transcript: spoken(), audioSource: nil)) == documents)
        #expect(offered(try await library.add(transcript: empty, audioSource: audio)) == [.audio])
        #expect(offered(try await library.add(transcript: empty, audioSource: nil)).isEmpty)
    }

    @Test("every file carries the recording's name and its own content, and the next share takes it away", .timeLimit(.minutes(1)))
    func files() async throws {
        let (library, audio) = try makeLibrary()
        let entry = try await library.add(transcript: spoken(), audioSource: audio, title: "Budget: Q3/Q4")
        guard case .text(let text, let title) = try await TranscriptSharing.item(.text, of: entry.id, from: library) else {
            Issue.record("expected the transcript's text")
            return
        }
        #expect(text == "Anna\nHello there\n\nBen\nGood morning" && title == "Budget: Q3/Q4")

        var earlier: URL?
        for (format, name, opening) in [
            (ShareFormat.word, "Budget- Q3-Q4.docx", "PK"), (.pdf, "Budget- Q3-Q4.pdf", "%PDF"), (.markdown, "Budget- Q3-Q4.md", "# Budget: Q3/Q4"),
            (.srt, "Budget- Q3-Q4.srt", "1\n00:00:00,000"), (.vtt, "Budget- Q3-Q4.vtt", "WEBVTT"), (.audio, "Budget- Q3-Q4.wav", "RIFF"),
        ] {
            guard case .file(let url) = try await TranscriptSharing.item(format, of: entry.id, from: library) else {
                Issue.record("expected a file for \(format)")
                continue
            }
            #expect(url.lastPathComponent == name)
            #expect(try Data(contentsOf: url).starts(with: Data(opening.utf8)), "\(format)")
            if let earlier { #expect(!FileManager.default.fileExists(atPath: earlier.path)) }
            earlier = url
        }
        #expect(try await library.load(entry.id).document.audioURL.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }

    @Test("a shared part of a recording nobody named says nothing of its beginning", .timeLimit(.minutes(1)))
    func partKeepsTheRestToItself() async throws {
        let (library, audio) = try makeLibrary()
        let entry = try await library.add(transcript: spoken(), audioSource: audio, title: nil, source: .microphone)
        try #require(Openings.ownName(of: entry) == nil)

        guard case .text(let whole, let name) = try await TranscriptSharing.item(.text, of: entry.id, from: library),
              case .text(let part, let partName) = try await TranscriptSharing.item(.text, of: entry.id, lines: [1], from: library),
              case .file(let file) = try await TranscriptSharing.item(.markdown, of: entry.id, lines: [1], from: library) else {
            Issue.record("expected texts and a file")
            return
        }
        #expect(whole.contains("Hello there") && name.contains("Hello there"))
        let written = try String(contentsOf: file, encoding: .utf8)
        #expect(written.contains("Good morning"))
        for shared in [part, partName, file.lastPathComponent, written] { #expect(!shared.contains("Hello"), "\(shared)") }
    }
}
