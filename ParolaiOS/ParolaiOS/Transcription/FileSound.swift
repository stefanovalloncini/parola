import AVFoundation
import ParolaCore

/// Whether a file somebody brought in has any sound at all. Only a sure no counts: whatever iOS can't say for certain is taken in.
nonisolated enum FileSound {
    static func isMissing(in file: URL) async -> Bool {
        await AsyncTimeout.run(FileReadDeadline.header) { await isSilentToAll(file) } ?? false
    }

    /// What AVFoundation finds.
    private enum Finding { case sound, none, unreadable }

    private static func isSilentToAll(_ file: URL) async -> Bool {
        // A file that can't be read at all, as while the iPhone is locked, says nothing about what is in it.
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        do {
            guard let head = try handle.read(upToCount: 12), !head.isEmpty else { return true }
            // A recorder that was closed before it finished leaves a WAV that says it is empty. The run reads it by its size.
            let isWAV = head.prefix(4) == Data("RIFF".utf8) && head.suffix(4) == Data("WAVE".utf8)
            if isWAV, try handle.seekToEnd() > RecordingScratch.emptyTakeBytes { return false }
        } catch { return false }

        let finding = await look(in: file)
        guard finding != .sound else { return false }
        // Core Audio reads kinds that AVFoundation doesn't open.
        do {
            return try AVAudioFile(forReading: file).length == 0
        } catch {
            return finding == .none || isAboutTheFile((error as NSError).code)
        }
    }

    private static func look(in file: URL) async -> Finding {
        let asset = AVURLAsset(url: file)
        do {
            guard try await !asset.loadTracks(withMediaType: .audio).isEmpty else {
                return try await asset.loadTracks(withMediaType: .muxed).isEmpty ? .none : .sound
            }
            let length = try await asset.load(.duration)
            return length.isNumeric && length.seconds <= 0 ? .none : .sound
        } catch let error as AVError {
            switch error.code {
            case .fileFormatNotRecognized, .fileFailedToParse, .failedToLoadMediaData: return .unreadable
            // Any other failure may be the moment's, and not the file's.
            case .unknown: return isAboutTheFile((error.userInfo[NSUnderlyingErrorKey] as? NSError)?.code ?? 0) ? .unreadable : .sound
            default: return .sound
            }
        } catch {
            return .sound
        }
    }

    private static func isAboutTheFile(_ code: Int) -> Bool {
        [kAudioFileUnsupportedFileTypeError, kAudioFileUnsupportedDataFormatError, kAudioFileInvalidFileError].contains { Int($0) == code }
    }
}
