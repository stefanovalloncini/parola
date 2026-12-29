import AppKit
import Foundation
import ParolaCore
import UniformTypeIdentifiers

extension AppModel {
    nonisolated static func hasStoredAudio(_ entry: LibraryEntry) -> Bool {
        entry.manifest.audioFilename?.isEmpty == false
    }

    var selectedEntryHasStoredAudio: Bool {
        guard let id = selectedEntryID, let entry = libraryEntry(id: id) else { return false }
        return Self.hasStoredAudio(entry)
    }

    nonisolated static func storedAudioURL(of entry: LibraryEntry) throws -> URL {
        guard let name = entry.manifest.audioFilename, !name.isEmpty else {
            throw ParolaError.ioError(
                entry.audioDeletedAt.map { audioDeletedNote(on: $0) } ?? String(localized: "This transcript came in without its audio.")
            )
        }
        let url = entry.bundleURL.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw ParolaError.ioError(String(localized: "The file was moved or deleted."))
        }
        return url
    }

    /// A byte copy of the entry's own file. The entry's file is never the one removed to make room.
    nonisolated static func copyStoredAudio(of entry: LibraryEntry, to destination: URL) throws {
        let source = try storedAudioURL(of: entry)
        try refuseOwnAudio(source, as: destination)
        let fileManager = FileManager.default
        if fileManager.fileExists(atPath: destination.path) { try fileManager.removeItem(at: destination) }
        do {
            try fileManager.copyItem(at: source, to: destination)
        } catch {
            try? fileManager.removeItem(at: destination)
            throw error
        }
    }

    private nonisolated static func refuseOwnAudio(_ source: URL, as destination: URL) throws {
        guard source.resolvingSymlinksInPath().path != destination.resolvingSymlinksInPath().path else {
            throw ParolaError.ioError(String(localized: "That file is the transcript's own audio. Choose another name or folder."))
        }
    }

    func exportAudio(of id: LibraryEntry.ID, to url: URL) async throws {
        guard let entry = libraryEntry(id: id) else { throw ParolaError.ioError(String(localized: "That transcript isn't in the library.")) }
        try await OffMain.io {
            try Self.copyStoredAudio(of: entry, to: url)
            OutputMarker.mark(url)
        }
    }

    /// Writes only the chosen lines' sound, one stretch after another; the entry's own file is only read.
    func exportAudio(of id: LibraryEntry.ID, lines: Set<TranscriptSegment.ID>, to url: URL) async throws {
        guard let entry = libraryEntry(id: id), let transcript, selectedEntryID == id, let part = TranscriptPart(lines, of: transcript) else {
            throw ParolaError.ioError(String(localized: "That transcript isn't in the library."))
        }
        do {
            let media = try await OffMain.io {
                let media = try Self.storedAudioURL(of: entry)
                try Self.refuseOwnAudio(media, as: url)
                return media
            }
            try await AudioTrim.writePart(
                part.sound(in: transcript), of: media, transcript: transcript, duration: entry.durationSeconds, to: url
            )
        } catch let refusal as TrimRefusal {
            ParolaLog.error(.export, "a part of a recording was not cut out", [.error: .error(refusal)])
            throw ParolaError.ioError(String(localized: "Parola can't cut a part out of this recording. You can still export the whole recording."))
        }
        try await OffMain.io { OutputMarker.mark(url) }
    }

    /// `lines` nil exports the file as it is.
    func exportAudio(of id: LibraryEntry.ID, lines: Set<TranscriptSegment.ID>? = nil) {
        guard let entry = libraryEntry(id: id), Self.hasStoredAudio(entry) else { return }
        let name = TranscriptShareFile.safeName(for: LibraryEntryDisplay.listTitle(for: entry, showsAITitle: settings.showAITitles)) + partSuffix(lines)
        Task { [weak self] in
            let stored = entry.bundleURL.appendingPathComponent(entry.manifest.audioFilename ?? "", isDirectory: false)
            let part = lines == nil ? nil : try? await OffMain.io { AudioTrim.partExtension(of: stored) }
            let fileExtension = part ?? stored.pathExtension
            let types = UTType(filenameExtension: fileExtension).map { [$0] } ?? []
            guard let self, let url = await filePicker.chooseSaveDestination(
                suggestedName: fileExtension.isEmpty ? name : "\(name).\(fileExtension)", allowedTypes: types,
                message: PersonalDataHider(self).notHiddenNote
            ) else { return }
            await tellSaving(url, orLog: "audio export failed") {
                if let lines {
                    try await exportAudio(of: id, lines: lines, to: url)
                } else {
                    try await exportAudio(of: id, to: url)
                }
            }
        }
    }
}
