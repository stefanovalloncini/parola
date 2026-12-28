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
            return {
                WidgetSnapshot.make(
                    entries: entries,
                    liveCaptionsOn: liveCaptionsOn,
                    // The time is under it, and the first words are nobody else's business.
                    title: { LibraryEntryDisplay.isUnnamed($0) ? String(localized: "Voice recording") : LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) }
                )
            }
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
