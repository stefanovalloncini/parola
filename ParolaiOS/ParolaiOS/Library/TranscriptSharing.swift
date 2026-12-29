import LinkPresentation
import Observation
import ParolaCore
import SwiftUI

/// What a recording is shared as, in the order the menus list it.
enum ShareFormat: CaseIterable, Identifiable {
    case text, word, pdf, markdown, srt, vtt, audio, video

    /// The kinds a menu keeps apart: to read, for a video, to listen to.
    static let groups: [[ShareFormat]] = [[.text, .word, .pdf, .markdown], [.srt, .vtt], [.audio, .video]]

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .text: "Text"
        case .word: "Word Document"
        case .pdf: "PDF"
        case .markdown: "Markdown"
        case .srt: "Subtitles (.srt)"
        case .vtt: "Subtitles (.vtt)"
        case .audio: "Audio"
        case .video: "Video"
        }
    }

    var symbol: String {
        switch self {
        case .text: "text.alignleft"
        case .word: "doc.text"
        case .pdf: "doc.richtext"
        case .markdown: "number"
        case .srt, .vtt: "captions.bubble"
        case .audio: "waveform"
        case .video: "film"
        }
    }

    /// The file's format; nil for what goes out as it is.
    var export: ExportFormat? {
        switch self {
        case .text, .audio, .video: nil
        case .word: .docx
        case .pdf: .pdf
        case .markdown: .md
        case .srt: .srt
        case .vtt: .vtt
        }
    }

    /// The formats for the words alone.
    static let words = allCases.filter { $0 != .audio && $0 != .video }

    /// Everything there is to share of a recording: its words in each format, and its media as it was recorded or imported.
    static func offered(for entry: LibraryEntry, hasWords: Bool) -> [ShareFormat] {
        let media = AppModel.hasStoredAudio(entry) ? entry.manifest.audioFilename.map { EntrySourceKind(fileName: $0) == .video ? video : audio } : nil
        return (hasWords ? words : []) + [media].compactMap(\.self)
    }
}

struct SharePayload: Identifiable {
    enum Item: Equatable {
        case text(String, title: String)
        case file(URL)
    }

    let id = UUID()
    let item: Item

    var activityItem: Any {
        switch item {
        case .text(let text, let title): SharedText(text: text, title: title)
        case .file(let url): url
        }
    }
}

/// Text under the recording's name: the share sheet shows it, and Mail takes it as the subject.
final class SharedText: NSObject, UIActivityItemSource {
    private let text: String
    private let title: String

    init(text: String, title: String) {
        self.text = text
        self.title = title
    }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { text }

    func activityViewController(_ controller: UIActivityViewController, itemForActivityType activity: UIActivity.ActivityType?) -> Any? { text }

    func activityViewController(_ controller: UIActivityViewController, subjectForActivityType activity: UIActivity.ActivityType?) -> String { title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.title = title
        let symbol = UIImage(systemName: ShareFormat.text.symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 40))
        if let icon = symbol?.withTintColor(UIColor(DS.Color.accentFill), renderingMode: .alwaysOriginal) {
            metadata.iconProvider = NSItemProvider(object: icon)
        }
        return metadata
    }
}

/// Makes what is shared, then hands it to the system's sheet. A second choice takes the place of the one still being made.
@MainActor
@Observable
final class TranscriptSharing {
    var payload: SharePayload?
    /// The file takes longer than a moment.
    private(set) var isSlow = false
    @ObservationIgnored private var run: Task<Void, Never>?
    @ObservationIgnored private var slowNotice: Task<Void, any Error>?

    @discardableResult
    func share(
        _ format: ShareFormat, of id: LibraryEntry.ID, lines: Set<TranscriptSegment.ID>? = nil, from library: LibraryStore, failed: @escaping @MainActor (any Error) -> Void
    ) -> Task<Void, Never> {
        stop()
        let notice = Task {
            try await Task.sleep(for: .milliseconds(400))
            try Task.checkCancellation()
            isSlow = true
        }
        slowNotice = notice
        let task = Task {
            defer { notice.cancel() }
            do {
                let item = try await Self.item(format, of: id, lines: lines, from: library)
                try Task.checkCancellation()
                isSlow = false
                payload = SharePayload(item: item)
            } catch {
                guard !Task.isCancelled else { return }
                isSlow = false
                ParolaLog.error(.export, "a transcript was not shared", [.error: .error(error)])
                failed(error)
            }
        }
        run = task
        return task
    }

    func stop() {
        run?.cancel()
        slowNotice?.cancel()
        isSlow = false
    }

    /// The files are named after the recording, in a folder of their own that the next share clears away. With `lines`, only those go out, at their own times. Of several made together, none may clear the others away.
    static func item(
        _ format: ShareFormat, of id: LibraryEntry.ID, lines: Set<TranscriptSegment.ID>? = nil, from library: LibraryStore, clearsEarlier: Bool = true
    ) async throws -> SharePayload.Item {
        let loaded = try await library.load(id)
        var transcript = loaded.document.transcript
        // The first words may lie outside the part.
        let title = lines == nil ? Openings.name(of: loaded.entry, saying: transcript) : Openings.publicName(of: loaded.entry)
        var part: (stretches: [Range<Double>], of: Transcript)?
        if let lines {
            // Without its lines a part would be the whole recording, with everybody's words.
            guard let chosen = ParolaCore.TranscriptPart(lines, of: transcript) else { throw LibraryStore.LibraryError.staleContent(id) }
            part = (chosen.sound(in: transcript), transcript)
            transcript.segments.removeAll { !lines.contains($0.id) }
            transcript.chapters = nil
        }
        if clearsEarlier { await Task.detached(priority: .utility) { TranscriptShareFile.clearFolders() }.value }
        if format == .audio || format == .video {
            guard let audio = loaded.document.audioURL else { throw CocoaError(.fileNoSuchFile) }
            let name = TranscriptShareFile.newFolder().appendingPathComponent(TranscriptShareFile.safeName(for: Openings.whole(title)))
            if let part {
                let cut = name.appendingPathExtension(await Task.detached { AudioTrim.partExtension(of: audio) }.value)
                if try await write(part.stretches, of: audio, transcript: part.of, duration: loaded.entry.durationSeconds, to: cut) { return .file(cut) }
            }
            let copy = name.appendingPathExtension(audio.pathExtension)
            try await FileCopier.copy(from: audio, to: copy)
            return .file(copy)
        }
        guard let export = format.export else {
            let text = await Task.detached(priority: .userInitiated) { [transcript] in TranscriptParagraphRule.plainText(of: transcript, speakerWords: .app) }.value
            return .text(text, title: title)
        }
        var spec = ExportPreset.formatPreset(for: export).spec
        spec.options.documentTitle = title
        spec.options.speakerWords = .app
        if lines == nil { spec.options.takeNotes = loaded.entry.takeNotes }
        return .file(try await Task.detached(priority: .userInitiated) { [spec, transcript] in
            let data = try Exporters.exporter(for: spec).render(transcript)
            return try TranscriptShareFile.write(title: Openings.whole(title), data: data, fileExtension: export.fileExtension)
        }.value)
    }
}

private extension TranscriptSharing {
    /// The sound of some lines, cut with what Trim cuts with; the recording is only read. False where they are all of it.
    static func write(
        _ stretches: [Range<Double>], of audio: URL, transcript: Transcript, duration: Double?, to file: URL
    ) async throws -> Bool {
        let stop = AudioTrim.Stop()
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try await withTaskCancellationHandler {
                try await AudioTrim.writePart(stretches, of: audio, transcript: transcript, duration: duration, to: file, stop: stop)
            } onCancel: { stop.stop() }
            return true
        } catch TrimRefusal.nothingToRemove where stretches.reduce(0, { $0 + $1.upperBound - $1.lowerBound }) >= (duration ?? .infinity) - 0.5 {
            return false
        } catch let refusal as TrimRefusal {
            ParolaLog.error(.export, "a part of a recording was not cut out", [.error: .error(refusal)])
            throw PresentedFailure(message: String(localized: "Parola can't cut a part out of this recording. You can still share the whole recording."))
        }
    }
}

extension TranscriptShareFile {
    /// Takes away what was shared before, so no copy of a recording outlives the recording for long.
    nonisolated static func clearFolders() {
        let temporary = FileManager.default.temporaryDirectory
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        for name in names where name.hasPrefix(folderPrefix) {
            try? FileManager.default.removeItem(at: temporary.appendingPathComponent(name))
        }
        try? FileManager.default.removeItem(at: LibraryShareFiles.folder)
    }
}
