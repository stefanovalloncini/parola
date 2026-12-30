import Foundation
import Observation
import ParolaCore
import UIKit

/// How an iPad's window was left: which recording was open, and what stood beside it.
@MainActor
@Observable
final class PadLayout {
    static let isPad = UIDevice.current.userInterfaceIdiom == .pad

    @ObservationIgnored private let defaults: UserDefaults
    /// Whether somebody wants the list beside a text where there is room for both.
    private var wantsList: Bool?
    /// Whether a recording's notes or its summary open beside its text. Off once somebody closes that panel.
    var showsPanel: Bool { didSet { defaults.set(showsPanel, forKey: "pad.showsPanel") } }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        wantsList = defaults.object(forKey: Self.listKey) as? Bool
        showsPanel = defaults.object(forKey: "pad.showsPanel") as? Bool ?? true
    }

    var openRecording: LibraryEntry.ID? {
        get { defaults.string(forKey: "pad.openRecording") }
        set { defaults.set(newValue, forKey: "pad.openRecording") }
    }

    /// While something is read, the list goes where it would leave the text less than its width: brought back there, it goes again with the next recording.
    func showsList(isRoomy: Bool, isReading: Bool) -> Bool {
        !isReading || isRoomy && wantsList ?? true
    }

    /// Remembered where there is room for both, as on an iPad on its side.
    func chooseList(_ isShown: Bool, isRoomy: Bool) {
        guard isRoomy else { return }
        wantsList = isShown
        defaults.set(isShown, forKey: Self.listKey)
    }

    private static let listKey = "pad.showsListWide"
}
