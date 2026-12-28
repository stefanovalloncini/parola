import Foundation
import ParolaCore

/// Several recordings as files to share in one go, each named after its recording.
enum LibraryShareFiles {
    nonisolated static var folder: URL { FileManager.default.temporaryDirectory.appending(path: "Shared Recordings", directoryHint: .isDirectory) }

    /// The files shared before make room: by now whoever got them has a copy.
    nonisolated static func empty(_ folder: URL) async throws {
        try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        }.value
    }

    /// A second recording of the same name gets a number, as Auto-Export's files do.
    nonisolated static func write(_ item: AppModel.ShareItem, named title: String, in folder: URL) async throws -> URL {
        try await Task.detached(priority: .userInitiated) {
            let ending = switch item {
            case .text: "txt"
            case .audio(let url): url.pathExtension
            }
            let name = SidecarSource(fileExtension: ending, folder: folder, baseName: TranscriptShareFile.safeName(for: title), owner: "").baseName
            var file = folder.appending(path: "\(name).\(ending)")
            var number = 1
            while FileManager.default.fileExists(atPath: file.path) {
                number += 1
                file = folder.appending(path: "\(name) (\(number)).\(ending)")
            }
            switch item {
            case .text(let text): try Data(text.utf8).write(to: file, options: .atomic)
            case .audio(let url): try FileManager.default.copyItem(at: url, to: file)
            }
            return file
        }.value
    }
}

extension AppModel {
    enum ShareItem: Equatable {
        case text(String)
        case audio(URL)
    }

    /// The transcript as text, or the entry's audio while nothing has been transcribed.
    func shareItem(for id: LibraryEntry.ID) async -> ShareItem? {
        guard let loaded = try? await library.load(id) else { return nil }
        let transcript = loaded.document.transcript
        let text = await Task.detached(priority: .userInitiated) { TranscriptParagraphRule.plainText(of: transcript) }.value
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .text(text) }
        return loaded.document.audioURL.map(ShareItem.audio)
    }

    static func offersShare(_ entry: LibraryEntry) -> Bool {
        entry.manifest.audioFilename != nil || entry.wordCount != 0
    }

    /// The text of each recording, or its sound while it has none; one with neither is left out.
    func shareFiles(for ids: [LibraryEntry.ID], in folder: URL = LibraryShareFiles.folder) async throws -> [URL] {
        try await LibraryShareFiles.empty(folder)
        var files: [URL] = []
        for id in ids {
            try Task.checkCancellation()
            guard let entry = libraryEntries.first(where: { $0.id == id }), let item = await shareItem(for: id) else { continue }
            files.append(try await LibraryShareFiles.write(item, named: LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed), in: folder))
        }
        return files
    }
}
