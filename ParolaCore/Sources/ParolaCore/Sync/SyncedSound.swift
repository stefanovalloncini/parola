import Foundation

/// The sound iCloud holds of a recording. It goes there by itself, apart from the words, and a device fetches it when it wants it.
public struct SyncedSound: Codable, Equatable, Sendable {
    /// The `contentID` of the words it belongs to: a trimmed recording has another sound under the same name.
    public let contentID: UUID?
    public let bytes: Int
    public let fileExtension: String
    /// Deleted by hand on one device. It stays noted, or another device that has the sound would send it again.
    public let isRemoved: Bool

    public init(contentID: UUID?, bytes: Int, fileExtension: String, isRemoved: Bool = false) {
        self.contentID = contentID
        self.bytes = bytes
        self.fileExtension = fileExtension
        self.isRemoved = isRemoved
    }

    var removed: SyncedSound { SyncedSound(contentID: contentID, bytes: 0, fileExtension: fileExtension, isRemoved: true) }
}

extension LibraryStore {
    /// An entry's own sound as sync sees it: where it is, and the words it belongs to. Nil without one, and for a video, whose picture is too large to send.
    nonisolated func syncedSoundFile(of id: LibraryEntry.ID) -> (file: URL, contentID: UUID?)? {
        guard let bundleURL = try? bundle(id), let manifest = try? makeEntry(bundleURL: bundleURL).manifest,
              let file = ParolaDocument.audioURL(in: bundleURL, manifest: manifest), !Self.videoExtensions.contains(file.pathExtension.lowercased())
        else { return nil }
        return (file, manifest.contentID)
    }

    private nonisolated static let videoExtensions: Set<String> = ["mp4", "m4v", "mov", "mkv", "webm", "avi", "wmv"]

    /// Puts a fetched sound into its entry. False, and the file left where it is, when the entry has one by now, holds other words, or its audio was deleted here.
    func takeIn(sound file: URL, _ sound: SyncedSound, for id: LibraryEntry.ID) throws -> Bool {
        let bundleURL = try bundle(id)
        guard FileManager.default.fileExists(atPath: bundleURL.path) else { return false }
        let manifest = try makeEntry(bundleURL: bundleURL).manifest
        guard manifest.audioFilename == nil, manifest.audioDeletedAt == nil, manifest.contentID == sound.contentID,
              !sound.fileExtension.isEmpty, sound.fileExtension.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        let name = "audio.\(sound.fileExtension)"
        let target = bundleURL.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: file, to: target)
        cachedLoaded.remove(id)
        do {
            try ParolaDocument.updateManifest(at: bundleURL) { $0.audioFilename = name }
        } catch {
            try? FileManager.default.moveItem(at: target, to: file)
            throw error
        }
        _ = try recacheEntry(at: bundleURL)
        return true
    }
}
