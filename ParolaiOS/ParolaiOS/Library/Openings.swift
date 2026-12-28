import Foundation
import Observation
import ParolaCore

/// The first words of the recordings nobody and nothing has named, which the library lists them by.
@MainActor
@Observable
final class Openings {
    private var words: [LibraryEntry.ID: String] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let library: LibraryStore

    init(library: LibraryStore) {
        self.library = library
    }

    func libraryChanged(active: [LibraryEntry]) {
        guard active.contains(where: LibraryEntryDisplay.isUnnamed) else { return }
        reading?.cancel()
        let known = generation
        reading = Task(priority: .utility) { [weak self, library] in
            guard let read = await library.excerpts(after: known), !Task.isCancelled else { return }
            self?.generation = read.generation
            self?.words = read.byEntry
        }
    }

    /// Nil for an entry with a name, and for one brought back after a crash, whose title says so. Its stored name is a date, and the date stands beside every title.
    func title(for entry: LibraryEntry) -> String? {
        Self.plainTitle(for: entry).map { words[entry.id] ?? $0 }
    }

    /// For a page that shows the words anyway.
    static func plainTitle(for entry: LibraryEntry) -> String? {
        LibraryEntryDisplay.isUnnamed(entry) && !InflightRecovery.isRecovered(entry) ? String(localized: "Voice recording") : nil
    }
}
