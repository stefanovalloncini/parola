import Foundation
import ParolaCore

/// How much longer a recording can be before the phone is full. It is only said when that is soon.
enum RecordingRoom {
    /// 32-bit samples at 16 kHz, as a recording is written until it is over.
    static let bytesPerSecond = 64_000.0
    /// What saving it and the phone itself still need.
    static let spareBytes: Int64 = 100_000_000
    static let worthSaying = 2 * 3_600.0

    static func seconds(free: Int64) -> Double { Double(max(0, free - spareBytes)) / bytesPerSecond }

    /// Nil while there is room for about two hours. In steps of five minutes from ten on, as it is no exact figure.
    static func note(free: Int64?, locale: Locale = AppFormat.locale) -> String? {
        guard let free else { return nil }
        let seconds = seconds(free: free)
        guard seconds < worthSaying else { return nil }
        let minutes = Int(seconds / 60)
        guard minutes > 0 else { return String(localized: "Room for less than a minute.") }
        let shown = minutes < 10 ? minutes : minutes / 5 * 5
        guard let time = LibraryRowFormat.spokenDuration(Double(shown * 60), locale: locale) else { return nil }
        return String(localized: "Room for \(time).")
    }

    @concurrent
    static func freeBytes() async -> Int64? {
        #if DEBUG
        if let bytes = ProcessInfo.processInfo.environment["PAROLA_UITEST_FREE_BYTES"].flatMap(Int64.init) { return bytes }
        #endif
        return DiskSpace.freeBytes(at: RecordingScratch.directory)
    }
}
