import Foundation
import SwiftUI
import ParolaCore
import os

extension AppModel {
    /// Renames in what the library holds, not in the page's copy, which can lack a summary or a chat saved since; returns the result.
    /// Labels that end up under one name are one speaker from then on.
    func applySpeakerRenames(
        _ renames: [String: String], on transcript: Transcript, entryID: LibraryEntry.ID, by edits: LineEdits? = nil, words: SpeakerWords = .app
    ) async -> Transcript {
        if let reason = namingBlocker(for: entryID) {
            lastError = reason
            return transcript
        }
        let labels = transcript.uniqueSpeakers
        var names: [String: String] = [:], spelled: [String: String] = [:]
        for (label, typed) in renames where !typed.allSatisfy(\.isWhitespace) && words.label(typed: typed, among: [label]) != label {
            let other = labels.filter { $0 != label }.speaker(named: typed, words: words)
            if other == nil, spelled[typed] == nil { spelled[typed] = await spelling(of: typed, among: [], words: words) }
            names[label] = other ?? spelled[typed]
        }
        do {
            let stored = try await (edits ?? LineEdits(library: library, entryID: entryID)).rename(names, seen: transcript)
            refreshLibrary()
            return stored
        } catch let changed as LineEdits.OtherVoices {
            lastError = String(localized: "The speakers of this recording have changed, so your names weren't given. Look at them and try again.")
            return changed.stored
        } catch {
            lastError = FailureText.message(for: error)
            return transcript
        }
    }

    /// Names the one turn a line is part of and leaves the speaker their other turns. A line the library holds differently by now is left alone.
    func nameTurn(
        at line: TranscriptSegment, _ typed: String, on transcript: Transcript, entryID: LibraryEntry.ID, by edits: LineEdits? = nil,
        words: SpeakerWords = .app
    ) async -> Transcript {
        guard let label = line.speaker, !typed.allSatisfy(\.isWhitespace), typed.trimmingCharacters(in: .whitespacesAndNewlines) != label else { return transcript }
        if let reason = namingBlocker(for: entryID) {
            lastError = reason
            return transcript
        }
        let others = transcript.uniqueSpeakers.filter { $0 != label }
        // Their own name in other letters would make a second person of one turn.
        guard others.speaker(named: typed, words: words) != nil || [label].speaker(named: typed, words: words) == nil else { return transcript }
        let name = await spelling(of: typed, among: others, words: words)
        do {
            let stored = try await (edits ?? LineEdits(library: library, entryID: entryID)).nameTurn(at: line, name, seen: transcript)
            refreshLibrary()
            return stored
        } catch {
            lastError = FailureText.message(for: error)
            return transcript
        }
    }

    /// The name as the transcript or the people list spells it, there counted as a use. Another speaker of the transcript is no new person, and
    /// a numbered voice is nobody.
    func spelling(of typed: String, among labels: [String], words: SpeakerWords = .app) async -> String {
        if let label = labels.speaker(named: typed, words: words) { return label }
        let label = words.label(typed: typed, among: labels)
        if SpeakerWords.isDetected(label) { return label }
        return await peopleStore.recordUsage(name: typed).name
    }
}

extension [String] {
    /// The one of these speakers a typed name is another spelling of, a voice nobody named by the `words` it is drawn in too.
    func speaker(named typed: String, words: SpeakerWords = .app) -> String? {
        let name = Person.normalizedName(typed), voice = words.label(typed: typed, among: self)
        return first { $0 == typed.trimmingCharacters(in: .whitespacesAndNewlines) } ?? first { Person.normalizedName($0) == name } ?? first { $0 == voice }
    }
}

extension AppModel {
    /// Why nobody can be named now: a name given while the text is written anew would have the new text thrown away.
    func namingBlocker(for entryID: LibraryEntry.ID) -> String? {
        guard coordinator.transcribingEntryID == entryID else { return nil }
        return String(localized: "The text of this recording is being written again. You can name its speakers once it's done.")
    }
}

extension Transcript {
    /// Whether each of these labels stands on the lines it stood on in `seen`: found anew, "Speaker 1" can be another voice.
    func hasVoices(of seen: Transcript, named labels: Set<String>) -> Bool {
        func lines(_ transcript: Transcript) -> [String: [Double]] {
            Dictionary(grouping: transcript.segments.filter { labels.contains($0.speaker ?? "") }) { $0.speaker ?? "" }.mapValues { $0.map(\.start) }
        }
        return lines(self) == lines(seen)
    }
}
