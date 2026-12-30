import SwiftUI

/// How the Library's browse page lays out its entries: rows, or cards in a grid.
enum LibraryLayout: String, CaseIterable, Identifiable {
    case list
    case grid

    var id: String { rawValue }

    /// The source key, as the header's More menu names it.
    var title: String {
        switch self {
        case .list: "List"
        case .grid: "Grid"
        }
    }

    /// The View menu's item, as the Finder names its own.
    var menuTitle: String {
        switch self {
        case .list: "as List"
        case .grid: "as Grid"
        }
    }

    var symbol: String {
        switch self {
        case .list: "list.bullet"
        case .grid: "square.grid.2x2"
        }
    }
}
