import AVFoundation
import Foundation
import Testing
@testable import ParolaCore

@Suite("A part of a recording")
struct TranscriptPartTests {
    private static let transcript: Transcript = {
        var transcript = Transcript(
            segments: [
                TranscriptSegment(id: 0, start: 0, end: 2, text: "First.", speaker: "Ada"),
                TranscriptSegment(id: 1, start: 3, end: 5, text: "Second.", speaker: "Bo"),
                TranscriptSegment(id: 2, start: 5, end: 7, text: "Third.", speaker: "Ada"),
                TranscriptSegment(id: 3, start: 9, end: 10, text: "Fourth.", speaker: "Bo"),
            ],
            language: "en", modelName: "m"
        )
        transcript.chapters = [Chapter(title: "Opening", start: 0), Chapter(title: "Middle", start: 5)]
        transcript.actionItems = [ActionItem(task: "Call Cy")]
        return transcript
    }()

    @Test("lines that follow one another are one stretch, and its sound takes a breath but no word of the next line")
    func stretches() throws {
        let one = try #require(TranscriptPart([1, 2], of: Self.transcript))
        #expect(one.stretches == [3..<7] && one.count == 2)
        #expect(one.sound(in: Self.transcript) == [2.75..<7.25])
        let two = try #require(TranscriptPart([0, 3], of: Self.transcript))
        #expect(two.stretches == [0..<2, 9..<10] && two.span == 0..<10)
        #expect(TranscriptPart([1], of: Self.transcript)?.sound(in: Self.transcript) == [2.75..<5])
        #expect(TranscriptPart([9], of: Self.transcript) == nil)

        // Bo talks into Ada's line and on after it: no breath takes more of Bo's words along.
        var overlapping = Self.transcript
        overlapping.segments = [
            TranscriptSegment(id: 0, start: 0, end: 2.2, text: "One.", speaker: "Bo"),
            TranscriptSegment(id: 1, start: 2, end: 4, text: "Two.", speaker: "Ada"),
            TranscriptSegment(id: 2, start: 3.9, end: 6, text: "Three.", speaker: "Bo"),
        ]
        #expect(TranscriptPart([1], of: overlapping)?.sound(in: overlapping) == [2..<4])
    }

    @Test("an export of some lines takes their chapters and notes along, and nothing written about the rest")
    func covers() {
        var spec = ExportSpec.standard(for: .md)
        spec.options.lines = [1, 2]
        let part = spec.changing(format: .json).covering(Self.transcript, favorites: [])
        #expect(part.segments.map(\.id) == [1, 2])
        #expect(part.chapterList.map(\.title) == ["Middle"])
        #expect(part.actionItems == nil && part.summary == nil)
        let notes = [TakeNote(time: 1, text: "early"), TakeNote(time: 4, text: "in it"), TakeNote(time: 9, text: "late")]
        #expect(spec.covering(notes, of: Self.transcript).map(\.text) == ["in it"])

        // Lines that aren't neighbours: what was said between them stays behind, with its chapter and its note.
        spec.options.lines = [0, 3]
        #expect(spec.covering(Self.transcript, favorites: []).chapterList.map(\.title) == ["Opening"])
        #expect(spec.covering(notes, of: Self.transcript).map(\.text) == ["early", "late"])

        spec.options.lines = [1, 2]
        spec.options.favoritesOnly = true
        #expect(spec.covering(Self.transcript, favorites: [0, 2]).segments.map(\.id) == [2])
        spec.options = ExportOptions()
        #expect(spec.covering(Self.transcript, favorites: []) == Self.transcript && spec.covering(notes, of: Self.transcript) == notes)
    }

    @Test("a plan keeps only its stretches, however short they are")
    func plans() throws {
        let plan = try #require(TrimPlan(keeping: [2..<4, 6..<7], duration: 10, sampleRate: 16_000))
        #expect(plan.kept == [2..<4, 6..<7])
        let short = try #require(TrimPlan(keeping: [9.8..<10], duration: 10, sampleRate: 16_000))
        #expect(abs(short.keptDuration - 0.2) < 0.001)
        #expect(TrimPlan(keeping: [4..<4], duration: 10, sampleRate: 16_000) == nil)
        #expect(TrimPlan(keeping: [0..<10], duration: 10, sampleRate: 16_000) == nil)
    }

    @Test("the sound of a part is written beside the recording, which stays as it was")
    func writes() async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let media = folder.appendingPathComponent("audio.wav")
        try Self.record(ten: media, [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16])
        let before = try Data(contentsOf: media)
        let part = folder.appendingPathComponent("part.\(AudioTrim.partExtension(of: media))")
        try await AudioTrim.writePart([3..<7], of: media, transcript: Self.transcript, duration: 10, to: part)
        #expect(abs(Double(try AVAudioFile(forReading: part).length) / 16_000 - 4) < 0.01)
        #expect(try Data(contentsOf: media) == before)
        #expect(part.pathExtension == "wav" && AudioTrim.partExtension(of: URL(fileURLWithPath: "/a/lecture.mp3")) == "m4a")
    }

    @Test("a line of a third of a second is written as long as it is, with nobody else's words after it", arguments: ["wav", "m4a", "caf"])
    func writesAShortLine(kind: String) async throws {
        let folder = try Self.folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let media = folder.appendingPathComponent("audio.\(kind)")
        try Self.record(ten: media, kind == "wav" ? [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16] : [AVFormatIDKey: kAudioFormatMPEG4AAC])
        // A .caf can hold compressed sound, whose part is MPEG-4.
        #expect(AudioTrim.partExtension(of: media) == (kind == "wav" ? "wav" : "m4a"))
        let part = folder.appendingPathComponent("part.\(AudioTrim.partExtension(of: media))")
        try await AudioTrim.writePart([3..<3.3], of: media, transcript: Self.transcript, duration: 10, to: part)
        #expect(abs(Double(try AVAudioFile(forReading: part).length) / 16_000 - 0.3) < 0.07)
    }

    private static func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-part-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Ten seconds of silence.
    private static func record(ten url: URL, _ settings: [String: Any]) throws {
        let format = try #require(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16_000, channels: 1, interleaved: false))
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160_000))
        buffer.frameLength = 160_000
        let file = try AVAudioFile(forWriting: url, settings: settings.merging([AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1]) { $1 })
        try file.write(from: buffer)
    }
}
