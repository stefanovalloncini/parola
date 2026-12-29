import AVFoundation
import Foundation
import Testing
@testable import Parola
import ParolaCore

/// Files somebody might bring in, sound ones and broken ones.
private struct SampleFiles {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-file-sound-\(UUID().uuidString)", isDirectory: true)

    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    func write(_ data: Data, as name: String) throws -> URL {
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }

    func sound(_ settings: [String: Any], as name: String) throws -> URL {
        let url = folder.appending(path: name)
        let file = try AVAudioFile(forWriting: url, settings: settings)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 16_000))
        buffer.frameLength = 16_000
        for index in 0..<16_000 { buffer.floatChannelData?[0][index] = sin(Float(index) / 10) / 2 }
        for _ in 0..<10 { try file.write(from: buffer) }
        return url
    }

    func m4a(_ name: String = "Memo.m4a") throws -> URL {
        try sound([AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1], as: name)
    }

    /// A film of a few black frames without a sound track.
    func silentFilm() async throws -> URL {
        let url = folder.appending(path: "Silent.mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        var pixels: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 64, kCVPixelFormatType_32BGRA, nil, &pixels)
        for frame in 0..<10 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(try #require(pixels), withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        return url
    }
}

@Suite("Files without sound")
@MainActor
struct FileSoundTests {
    @Test("a file with sound is never taken for one without, whatever its name says")
    func hasSound() async throws {
        let files = try SampleFiles()
        let memo = try files.m4a()
        let flac = try files.sound([AVFormatIDKey: kAudioFormatFLAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1], as: "Memo.flac")
        let wav = try TestAudio.writeWav(samples: 8_000, named: "Memo.wav", in: files.folder)
        let renamed = files.folder.appending(path: "Memo.mp3")
        try FileManager.default.copyItem(at: wav, to: renamed)
        let whole = try Data(contentsOf: wav), wholeMemo = try Data(contentsOf: memo)
        let cut = try files.write(whole.prefix(whole.count / 2), as: "Cut.wav")
        let cutMemo = try files.write(wholeMemo.prefix(wholeMemo.count / 10), as: "Cut.m4a")
        var unclosed = whole
        let sizes = try #require(whole.range(of: Data("data".utf8))).upperBound
        for start in [4, sizes] { unclosed.replaceSubrange(start..<start + 4, with: Data(count: 4)) }
        let open = try files.write(unclosed, as: "Unclosed.wav")
        #expect(try AVAudioFile(forReading: wav).length == 8_000 && (try? AVAudioFile(forReading: open).length) != 8_000)
        for file in [memo, flac, wav, renamed, cut, cutMemo, open] { #expect(await !FileSound.isMissing(in: file), "\(file.lastPathComponent)") }
        #expect(await !FileSound.isMissing(in: files.folder.appending(path: "Gone.m4a")), "a file that can't be read is no proof")
    }

    @Test("an empty file, words under a sound's name, a film without sound and a recording without its table of contents have none")
    func hasNone() async throws {
        let files = try SampleFiles()
        let whole = try Data(contentsOf: files.m4a())
        // An app that is closed while it records leaves the sound without the part that says where it is.
        let table = try #require(whole.range(of: Data("moov".utf8))).lowerBound - 4
        let length = whole[table..<table + 4].reduce(0) { $0 << 8 | Int($1) }
        let letter = Data(String(repeating: "Not a sound at all. ", count: 400).utf8)
        let broken = [
            try files.write(Data(), as: "Empty.m4a"),
            try files.write(letter, as: "Letter.m4a"), try files.write(letter, as: "Letter.mp3"), try files.write(letter, as: "Letter.wav"),
            try files.write(whole.prefix(table) + whole.suffix(from: table + length), as: "Unfinished.m4a"),
            try TestAudio.writeWav(samples: 0, named: "Nothing.wav", in: files.folder),
            try await files.silentFilm(),
        ]
        for file in broken { #expect(await FileSound.isMissing(in: file), "\(file.lastPathComponent)") }
    }

    @MainActor
    private struct Rig {
        let files: SampleFiles
        let inbox: URL
        let library: LibraryStore
        let coordinator: TranscriptionCoordinator
        let importer: ShareInboxImporter

        init() throws {
            files = try SampleFiles()
            inbox = files.folder.appending(path: "inbox", directoryHint: .isDirectory)
            library = LibraryStore(libraryURL: files.folder.appending(path: "library", directoryHint: .isDirectory))
            let settings = UserSettings(defaults: temporaryDefaults())
            settings.readsTakesAgain = false
            coordinator = TranscriptionCoordinator(library: library, settings: settings)
            coordinator.transcribeFile = { _, _, _ in throw ParolaError.unreadableFile(name: "x", reason: nil) }
            importer = ShareInboxImporter(library: library, coordinator: coordinator)
        }

        func pick(_ file: URL) throws -> URL {
            let copy = TranscriptionCoordinator.importCopyURL(for: file)
            try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: file, to: copy)
            return copy
        }
    }

    @Test("a picked file without sound becomes no recording and is named, and one with sound that fails still does", .timeLimit(.minutes(1)))
    func picked() async throws {
        let rig = try Rig()
        let letter = try rig.files.write(Data("words".utf8), as: "Letter.m4a"), copy = try rig.pick(letter)
        guard case .refused(let message) = await rig.coordinator.transcribeImportedFile(at: copy) else { Issue.record("not refused"); return }
        #expect(message.contains("“Letter”") && rig.coordinator.filePhase == .failed(message: message))
        #expect(await rig.library.list().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: copy.path) && FileManager.default.fileExists(atPath: letter.path))

        guard case .failed = await rig.coordinator.transcribeImportedFile(at: try rig.pick(rig.files.m4a())) else { Issue.record("not failed"); return }
        #expect(await rig.library.list().map(\.title) == ["Memo"])
    }

    @Test("a take of Parola's own is kept in whatever state it is", .timeLimit(.minutes(1)))
    func takesStay() async throws {
        let rig = try Rig()
        let prefix = try #require(RecordingScratch.takePrefixes.first)
        let take = try rig.files.write(Data("RIFF".utf8), as: "\(prefix)-\(UUID().uuidString).wav")
        guard case .failed = await rig.coordinator.transcribeImportedFile(at: try rig.pick(take)) else { Issue.record("refused"); return }
        #expect(await rig.library.list().count == 1)
    }

    @Test("a shared file without sound leaves the Inbox once somebody was told, and not before", .timeLimit(.minutes(1)))
    func shared() async throws {
        let rig = try Rig()
        let letter = try rig.files.write(Data("words".utf8), as: "Letter.m4a")
        let item = try ShareInbox.add(copying: letter, root: rig.inbox)
        final class Screen { var isOn = false }
        let screen = Screen()
        var told: [String] = []
        rig.importer.onRefused = { told.append($0) }
        rig.importer.isSeen = { screen.isOn }

        await rig.importer.importPending(from: rig.inbox)
        #expect(told.isEmpty)
        #expect(ShareInbox.pending(root: rig.inbox).map(\.id) == [item.id] && ShareInbox.pending(root: rig.inbox).first?.info.attempts == 0)

        screen.isOn = true
        await rig.importer.importPending(from: rig.inbox)
        #expect(told.count == 1 && ShareInbox.pending(root: rig.inbox).isEmpty)
        #expect(await rig.library.list().isEmpty && rig.coordinator.filePhase == .idle)
    }

    @Test("two messages about files are both read")
    func bothMessages() {
        let model = AppModel(libraryURL: FileManager.default.temporaryDirectory.appending(path: "parola-two-\(UUID().uuidString)"), defaults: temporaryDefaults())
        model.tellOfFile("One.")
        model.tellOfFile("Two.")
        #expect(model.lastError == "One.\n\nTwo.")
    }
}
