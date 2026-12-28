import Foundation
import Observation
import ParolaCore

/// What has just gone to Recently Deleted, for as long as the library offers to bring it back.
@MainActor
@Observable
final class LibraryDeletions {
    struct Offer: Equatable, Identifiable {
        let id = UUID()
        let entries: [LibraryEntry.ID]
    }

    private(set) var offer: Offer?

    func offerUndo(of entries: [LibraryEntry.ID]) {
        guard !entries.isEmpty else { return }
        offer = Offer(entries: entries)
    }

    /// The offer goes once it is taken, so a second tap brings nothing back twice.
    func take() -> [LibraryEntry.ID] {
        defer { offer = nil }
        return offer?.entries ?? []
    }

    func dismiss(_ id: Offer.ID) {
        if offer?.id == id { offer = nil }
    }

    /// Recovered or deleted for good in Recently Deleted, nothing is left to bring back.
    func libraryChanged(deleted: [LibraryEntry]) {
        guard let offer else { return }
        let left = Set(deleted.map(\.id))
        if !offer.entries.contains(where: left.contains) { self.offer = nil }
    }
}
