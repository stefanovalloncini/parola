import AVFoundation
import Foundation
import ParolaCore
import ParolaDictation

/// The dictation scratch files a launch finds: those to offer in History, and those to delete, with no audio in them or a password.
struct InterruptedDictations {
    var offered: [(url: URL, modified: Date)] = []
    var empty: [URL] = []
}

extension AppModel {
    /// A dictation's file is written as it records; one quiet this long belongs to no take still running.
    nonisolated static let interruptedDictationQuiet: TimeInterval = 30

    nonisolated static func interruptedDictations(
        in files: [(url: URL, modified: Date)], inUse: Set<String>, now: Date
    ) -> InterruptedDictations {
        var found = InterruptedDictations()
        let prefixes = [RecordingScratch.dictationPrefix, RecordingScratch.privatePrefix]
        for file in files where prefixes.contains(where: { file.url.lastPathComponent.hasPrefix($0 + "-") }) {
            guard !inUse.contains(file.url.resolvingSymlinksInPath().path),
                  file.modified < now.addingTimeInterval(-interruptedDictationQuiet) else { continue }
            let bytes = (try? file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            if bytes > emptyTakeBytes, !file.url.lastPathComponent.hasPrefix(RecordingScratch.privatePrefix + "-") {
                found.offered.append(file)
            } else {
                found.empty.append(file.url)
            }
        }
        return found
    }

    /// Dictations a quit or a crash cut short come back in History, untranscribed; returns the files it took or deleted.
    func pickUpInterruptedDictations(in files: [(url: URL, modified: Date)]) async -> Set<URL> {
        guard activeSideEffects.contains(.dictationHistorySweep), dictationHistoryIsOn, dictationHistory.store != nil,
              dictationController.state == .idle else { return [] }
        let found = Self.interruptedDictations(in: files, inUse: inflightFilesInUse, now: Date())
        var handled = Set(found.empty)
        for file in found.empty { try? FileManager.default.removeItem(at: file) }
        for (file, modified) in found.offered {
            handled.insert(file)
            let duration = try? await OffMain.io(qos: .utility) { Self.readableDictationDuration(file) }
            guard let duration, duration > 0 else {
                try? FileManager.default.removeItem(at: file)
                continue
            }
            let record = DictationRecord(
                date: modified, duration: duration, rawText: "", finalText: "", outcome: .empty, interrupted: true
            )
            dictationHistory.adoptInterrupted(record, audio: file)
        }
        if !found.offered.isEmpty {
            ParolaLog.notice(.appRecovery, "interrupted dictations brought back", [.count: .int(found.offered.count)])
        }
        return handled
    }

    nonisolated static func readableDictationDuration(_ file: URL) -> TimeInterval? {
        guard WAVHeaderRepair.makeReadable(file), let audio = try? AVAudioFile(forReading: file),
              audio.fileFormat.sampleRate > 0 else { return nil }
        return Double(audio.length) / audio.fileFormat.sampleRate
    }
}
