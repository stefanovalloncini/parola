import AVFoundation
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

    @Test("of two recordings dragged out together, one doesn't take the other's file away")
    func draggedTogether() async throws {
        let (library, audio) = try makeLibrary()
        let one = try await library.add(transcript: spoken(), audioSource: audio), other = try await library.add(transcript: spoken(), audioSource: nil)
        let first = try await TranscriptSharing.file(.word, of: one.id, from: library)
        let second = try await TranscriptSharing.file(.word, of: other.id, from: library)
        #expect(FileManager.default.fileExists(atPath: first.path) && FileManager.default.fileExists(atPath: second.path))
    }

    @Test("a recording let go over its own window is not taken in again")
    func draggedOntoItself() async throws {
        let (library, audio) = try makeLibrary()
        let entry = try await library.add(transcript: Transcript(segments: [], language: "", modelName: ""), audioSource: audio)
        let dragged = TranscriptSharing.dragged(entry, named: "Memo", from: library)
        #expect(dragged.registeredContentTypes.contains { $0.conforms(to: .audio) })
        #expect(DroppedFiles.arriving(in: [dragged]).isEmpty)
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

    @Test("the sound of a part holds only its lines, and the recording stays as it is", .timeLimit(.minutes(1)))
    func soundOfAPart() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-sharing-\(UUID().uuidString)", isDirectory: true)
        let library = LibraryStore(libraryURL: folder.appendingPathComponent("Library", isDirectory: true))
        var transcript = spoken()
        transcript.segments = (0..<4).map { TranscriptSegment(id: $0, start: Double($0) * 5 + 1, end: Double($0) * 5 + 4, text: "Line \($0)") }
        let entry = try await library.add(transcript: transcript, audioSource: TestAudio.writeWav(samples: 20 * 16_000, named: "talk.wav", in: folder), title: "Talk")
        let stored = try #require(try await library.load(entry.id).document.audioURL), before = try Data(contentsOf: stored)
        func seconds(_ lines: Set<Int>) async throws -> Double {
            guard case .file(let url) = try await TranscriptSharing.item(.audio, of: entry.id, lines: lines, from: library) else { return 0 }
            #expect(url.lastPathComponent == "Talk.wav")
            let file = try AVAudioFile(forReading: url)
            return Double(file.length) / file.processingFormat.sampleRate
        }

        #expect(abs(try await seconds([1, 2]) - 8.5) < 0.01, "from 5.75 to 14.25: a breath on either side")
        #expect(abs(try await seconds([0, 3]) - 7) < 0.01, "without the lines between them")
        #expect(try Data(contentsOf: stored) == before)
        await #expect(throws: LibraryStore.LibraryError.self) { try await seconds([9]) }
    }
}
