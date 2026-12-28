import Foundation
import Observation
import ParolaCore

extension AppModel {
    func startWidgetPublishing() {
        widgets.start { [weak self] in
            guard let self else { return { .empty } }
            // Dictated text is often private, and the widgets show on the Home and Lock Screens.
            let entries = libraryEntries.filter { $0.category != .dictation }
            let liveCaptionsOn = widgets.liveCaptionsOpen
            let recent = WidgetSnapshot.recent(in: entries).filter { SoundPictures.Key($0) != nil }
            let drawn = Dictionary(uniqueKeysWithValues: recent.compactMap { entry in
                SoundPictures.Key(entry).flatMap(sounds.shown).map { (entry.id, $0.forWidget(kind: EntrySourceKind(entry: entry))) }
            })
            let waiting = Set(recent.map(\.id)).subtracting(drawn.keys)
            return {
                // Until the app has drawn it anew, a recording keeps the picture the widgets show.
                let before = waiting.isEmpty ? [] : WidgetSnapshotStore.read()?.recents ?? []
                let sounds = drawn.merging(before.compactMap { old in waiting.contains(old.id) ? old.sound.map { (old.id, $0) } : nil }) { new, _ in new }
                return WidgetSnapshot.make(
                    entries: entries,
                    liveCaptionsOn: liveCaptionsOn,
                    // The time is under it, and the first words are nobody else's business.
                    title: { LibraryEntryDisplay.isUnnamed($0) ? String(localized: "Voice recording") : LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) },
                    sound: { sounds[$0.id] }
                )
            }
        }
        widgets.draw = { [weak self] in
            guard let self else { return false }
            var isNew = false
            for entry in WidgetSnapshot.recent(in: libraryEntries.filter { $0.category != .dictation }) {
                guard let key = SoundPictures.Key(entry), sounds.shown(for: key) == nil else { continue }
                if await sounds.picture(for: key, of: entry) != nil { isNew = true }
            }
            return isNew
        }
        observeWidgetState()
    }

    private func observeWidgetState() {
        withObservationTracking {
            _ = libraryEntries
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.widgets.schedule()
                self?.observeWidgetState()
            }
        }
    }
}

private extension SoundPicture {
    func forWidget(kind: EntrySourceKind) -> WidgetSnapshot.Sound {
        let slots = DS.speakerSlots(labels: labels)
        return WidgetSnapshot.Sound(
            heights: heights,
            speakers: labels.isEmpty ? nil : speakers.map { $0.flatMap { slots[$0] } ?? -1 },
            kind: "\(kind)"
        )
    }
}
