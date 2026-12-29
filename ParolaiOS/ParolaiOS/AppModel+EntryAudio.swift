import Foundation
import ParolaCore

extension AppModel {
    nonisolated static func audioDeletedNote(on date: Date, bundle: Bundle = .main) -> String {
        String(localized: "This transcript's audio was deleted on \(AppFormat.day(date)), so it can't be played or transcribed again.", bundle: bundle)
    }

    nonisolated static func hasStoredAudio(_ entry: LibraryEntry) -> Bool {
        entry.manifest.audioFilename?.isEmpty == false
    }

    /// A take saved as audio alone, or a run that heard nothing; a bundle stamped before word counts goes by its model.
    nonisolated static func hasNoWords(_ entry: LibraryEntry) -> Bool {
        entry.wordCount.map { $0 == 0 } ?? entry.modelName.isEmpty
    }

    /// Why Delete Audio can't run on this entry now, or nil when it can. Playing is no reason: the delete stops it first.
    func audioDeletionBlocker(for entry: LibraryEntry) -> String? {
        if let deleted = entry.audioDeletedAt ?? audioDeletions[entry.id] { return Self.audioDeletedNote(on: deleted) }
        guard Self.hasStoredAudio(entry) else { return String(localized: "This transcript came in without its audio.") }
        if Self.hasNoWords(entry) {
            return String(localized: "This recording has no transcribed words yet, so its audio is all it holds.")
        }
        if coordinator.transcribingEntryID == entry.id || coordinator.speakers.runningID == entry.id || trims.isBusy(entry.id) { return Self.stillWorkingNote() }
        return nil
    }

    nonisolated static func stillWorkingNote(bundle: Bundle = .main) -> String {
        String(localized: "Parola is still working on this recording. Try again when it finishes.", bundle: bundle)
    }

    /// Why Trim Audio can't run on this recording now, or nil when it can. Playing is no reason: the trim stops it first.
    func trimBlocker(for id: LibraryEntry.ID) -> String? {
        guard let entry = libraryEntries.first(where: { $0.id == id }) else {
            return deletedEntries.contains { $0.id == id }
                ? String(localized: "This transcript is in Recently Deleted.")
                : String(localized: "That transcript isn't in the library.")
        }
        if let deleted = entry.audioDeletedAt ?? audioDeletions[id] { return Self.audioDeletedNote(on: deleted) }
        guard Self.hasStoredAudio(entry) else { return String(localized: "This transcript came in without its audio.") }
        if coordinator.transcribingEntryID == id || coordinator.speakers.runningID == id || textIsComing(for: id) { return Self.stillWorkingNote() }
        // A result made from the words of before would land on the trimmed recording unmarked.
        if summaries.isWriting(id) || translations.run?.entryID == id || runningPrompt?.entryID == id || chats[id].isAnswering {
            return String(localized: "Wait for Parola to finish with this transcript, then trim.")
        }
        if coordinator.hasTake { return String(localized: "Parola is recording. Trim when the recording is over.") }
        return nil
    }

    func connectTrims() {
        trims.blocker = { [weak self] in self?.trimBlocker(for: $0) }
        coordinator.speakers.isBeingTrimmed = { [weak self] in self?.trims.isBusy($0) ?? false }
        trims.settledOne = { [weak self] in self?.refreshLibrary() }
        trims.trimmed = { [weak self] outcome in
            guard let self else { return }
            // The samples of a take made small a moment ago lie in its original too.
            if takeCompression.waiting[outcome.entry.id] != nil { takeCompression.add(outcome.original.id) }
            places.trimmed(outcome.entry.id, by: outcome.plan)
            refreshLibrary()
            coordinator.speakers.lookAgain()
        }
        trims.restored = { [weak self] outcome in
            guard let self else { return }
            // Made small after its trim, so the original is one that was still waiting for it.
            if outcome.replaced.manifest.audioFilename != outcome.entry.manifest.audioFilename { takeCompression.add(outcome.entry.id) }
            places.forget(outcome.entry.id)
            refreshLibrary()
            coordinator.speakers.lookAgain()
        }
    }

    func connectPlayback() {
        playback.setRate(settings.playbackRate)
        playback.onRateChanged = { [weak self] in self?.settings.playbackRate = $0 }
        playback.onPlace = { [weak self] id, time, duration in self?.places.keep(time, of: id, duration: duration) }
        playback.skipsSilences = { [weak self] in self?.settings.skipSilences ?? false }
        playback.title = { [weak self] in
            guard let self, let entry = libraryEntries.first(where: { $0.id == self.playback.entryID }) else { return String(localized: "Transcript") }
            return LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed)
        }
    }

    func canDeleteAudio(of entry: LibraryEntry) -> Bool {
        audioDeletionBlocker(for: entry) == nil
    }

    /// Deletes the entry's media for good and keeps its transcript; the caller stops any playback of it first.
    @discardableResult
    func deleteAudio(of id: LibraryEntry.ID) async -> LibraryEntry? {
        do {
            let entry = try await library.deleteAudio(of: id)
            await library.deleteAudioOfReplacedCopies(of: id)
            audioDeletions[id] = entry.audioDeletedAt ?? Date()
            refreshLibrary()
            return entry
        } catch {
            ParolaLog.error(.library, "the audio was not deleted", [.error: .error(error)])
            lastError = AudioDeletionFailure.message(for: error)
            refreshLibrary()
            return nil
        }
    }
}

enum AudioDeletionCopy {
    static func title(for entry: LibraryEntry?) -> String {
        guard let entry else { return "" }
        return String(localized: "Delete the audio of “\(LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed))”?")
    }

    static var message: String { String(localized: "The audio file is deleted from your library, with its video if it has one, and can't be brought back. The transcript stays, but it can't be played or transcribed again.") }
}
