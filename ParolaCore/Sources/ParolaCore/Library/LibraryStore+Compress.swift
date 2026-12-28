import AVFoundation
import Foundation

extension LibraryStore {
    /// Stores an entry's audio as AAC when it is plain samples, a tenth of the size for a take. The samples stay beside it until ``removeReplacedAudio(of:)``, for whoever still reads them. False when the entry keeps the audio it has.
    @discardableResult
    public func compressAudio(of id: LibraryEntry.ID) async throws -> Bool {
        let bundleURL = try bundle(id)
        guard FileManager.default.fileExists(atPath: bundleURL.path) else { throw LibraryError.notFound(id) }
        guard let current = try audioToCompress(at: bundleURL), let stamp = AudioTrim.AudioStamp(of: current) else { return false }
        let staged = bundleURL.appendingPathComponent("\(Self.replacingPrefix)\(UUID().uuidString).m4a")
        defer { try? FileManager.default.removeItem(at: staged) }
        let isGood = try await offActorThrowingIO(qos: .utility) {
            Self.removeLeftoverReplacements(in: bundleURL)
            guard (try? AVAudioFile(forReading: current)).map({ $0.length > 0 }) == true else { return false }
            try SoundPacking.compress(current, to: staged)
            guard try SoundPacking.holdsTheSame(staged, as: current) else { return false }
            try DiskFlush.flush(staged)
            return true
        }
        guard isGood else { return false }

        await beginMutation(of: id)
        defer { endMutation(of: id) }
        guard try audioToCompress(at: bundleURL) == current, AudioTrim.AudioStamp(of: current) == stamp else { return false }
        let target = bundleURL.appendingPathComponent("audio.m4a")
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: staged, to: target)
        do {
            try ParolaDocument.updateManifest(at: bundleURL) { $0.audioFilename = target.lastPathComponent }
        } catch {
            try? FileManager.default.removeItem(at: target)
            throw error
        }
        cachedLoaded.remove(id)
        try recacheEntry(at: bundleURL)
        return true
    }

    /// Deletes the samples ``compressAudio(of:)`` left beside the smaller file.
    public func removeReplacedAudio(of id: LibraryEntry.ID) throws {
        let bundleURL = try bundle(id)
        guard FileManager.default.fileExists(atPath: bundleURL.path) else { return }
        let manifest = try makeEntry(bundleURL: bundleURL).manifest
        guard let current = manifest.audioFilename, !SoundPacking.isPlain(URL(fileURLWithPath: current)),
              FileManager.default.fileExists(atPath: bundleURL.appendingPathComponent(current).path) else { return }
        for name in try FileManager.default.contentsOfDirectory(atPath: bundleURL.path) {
            let file = bundleURL.appendingPathComponent(name)
            if name.hasPrefix("audio."), SoundPacking.isPlain(file) { try FileManager.default.removeItem(at: file) }
        }
    }

    private func audioToCompress(at bundleURL: URL) throws -> URL? {
        let manifest = try makeEntry(bundleURL: bundleURL).manifest
        guard manifest.deletedAt == nil, let audio = ParolaDocument.audioURL(in: bundleURL, manifest: manifest), SoundPacking.isPlain(audio) else { return nil }
        return audio
    }
}
