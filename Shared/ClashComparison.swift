import Foundation
import ParolaCore

/// What sets two versions of a recording apart, as the question shows it: a line of each where they first differ.
struct ClashComparison: Equatable {
    struct Version: Equatable {
        let device: String?
        let editedAt: Date
        let line: String
    }

    let title: String
    let here: Version
    let there: Version

    init(_ clash: LibrarySync.Clash) {
        let lines = Self.firstDifference(clash.here, clash.there)
        let manifest = clash.here.manifest
        title = LibraryEntryDisplay.title(for: LibraryEntry(id: clash.id, bundleURL: URL(fileURLWithPath: "/"), manifest: manifest))
        here = Version(device: clash.here.editedOn, editedAt: clash.here.editedAt, line: lines.here)
        there = Version(device: clash.there.editedOn, editedAt: clash.there.editedAt, line: lines.there)
    }

    private static func firstDifference(_ here: SyncedRecording, _ there: SyncedRecording) -> (here: String, there: String) {
        let (mine, theirs) = (here.transcript.segments.map(\.text), there.transcript.segments.map(\.text))
        for index in 0..<max(mine.count, theirs.count) {
            let pair = (index < mine.count ? mine[index] : "", index < theirs.count ? theirs[index] : "")
            if pair.0 != pair.1 { return (clean(pair.0), clean(pair.1)) }
        }
        if here.manifest.title != there.manifest.title { return (clean(here.manifest.title ?? ""), clean(there.manifest.title ?? "")) }
        let (notes, theirNotes) = (allNotes(here), allNotes(there))
        if notes != theirNotes { return (clean(notes), clean(theirNotes)) }
        // Speakers, a summary or a chat: said in a word rather than quoted.
        return ("", "")
    }

    private static func allNotes(_ recording: SyncedRecording) -> String {
        let lines = recording.manifest.segmentNotes.sorted { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) }.map(\.value)
        return ((recording.manifest.takeNotes ?? []).map(\.text) + lines).joined(separator: "\n")
    }

    private static func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
}
