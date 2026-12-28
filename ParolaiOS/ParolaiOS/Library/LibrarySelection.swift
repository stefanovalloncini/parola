import Foundation
import Observation
import ParolaCore
import SwiftUI

/// The recordings picked in the library, for one action on all of them.
@MainActor
@Observable
final class LibrarySelection {
    /// The list turns this on itself when two fingers are drawn over its rows.
    var mode: EditMode = .inactive {
        didSet { if !mode.isEditing { chosen = [] } }
    }
    var chosen: Set<LibraryEntry.ID> = []
    /// What the list shows, in its order, without the recording being written.
    private(set) var choosable: [LibraryEntry.ID] = []

    var isOn: Bool { mode.isEditing }

    /// What is picked, in the list's order.
    var ids: [LibraryEntry.ID] { choosable.filter(chosen.contains) }

    var title: Text {
        switch chosen.count {
        case 0: Text("Select Recordings")
        case 1: Text("1 Selected")
        case let count: Text("\(count) Selected")
        }
    }

    var hasAll: Bool { !choosable.isEmpty && chosen.count == choosable.count }

    /// A recording that leaves the list is no longer picked: nothing acts on what isn't shown.
    func list(_ shown: [LibraryEntry.ID], except busy: LibraryEntry.ID?) {
        let ids = shown.filter { $0 != busy }
        if ids != choosable { choosable = ids }
        let kept = chosen.intersection(ids)
        if kept != chosen { chosen = kept }
    }

    func chooseAll(_ all: Bool) { chosen = all ? Set(choosable) : [] }
}
