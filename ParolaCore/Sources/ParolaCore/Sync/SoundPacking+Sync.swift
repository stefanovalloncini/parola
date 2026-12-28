import Foundation

extension SoundPacking {
    /// A file of its own in `folder` for the way to iCloud, which the caller removes. A file that is compressed already goes as it is.
    static func pack(_ sound: URL, into folder: URL) async throws -> URL {
        try await offActorThrowingIO {
            let isPlain = isPlain(sound)
            let packed = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(isPlain ? "m4a" : sound.pathExtension)
            guard isPlain else {
                try FileManager.default.copyItem(at: sound, to: packed)
                return packed
            }
            do {
                try compress(sound, to: packed)
            } catch {
                try? FileManager.default.removeItem(at: packed)
                throw error
            }
            return packed
        }
    }
}
