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
    private var listChoices: [Bool: Bool]
    /// Whether a recording's notes or its summary open beside its text. Off once somebody closes that panel.
    var showsPanel: Bool { didSet { defaults.set(showsPanel, forKey: "pad.showsPanel") } }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        var choices: [Bool: Bool] = [:]
        for isRoomy in [true, false] { choices[isRoomy] = defaults.object(forKey: Self.listKey(isRoomy)) as? Bool }
        listChoices = choices
        showsPanel = defaults.object(forKey: "pad.showsPanel") as? Bool ?? true
    }

    var openRecording: LibraryEntry.ID? {
        get { defaults.string(forKey: "pad.openRecording") }
        set { defaults.set(newValue, forKey: "pad.openRecording") }
    }

    /// While something is read, the list goes where it would leave the text less than its width, unless somebody wanted it there.
    func showsList(isRoomy: Bool, isReading: Bool) -> Bool {
        !isReading || listChoices[isRoomy] ?? isRoomy
    }

    /// Remembered for windows of this width only: on its side an iPad has room for both.
    func chooseList(_ isShown: Bool, isRoomy: Bool) {
        listChoices[isRoomy] = isShown
        defaults.set(isShown, forKey: Self.listKey(isRoomy))
    }

    private static func listKey(_ isRoomy: Bool) -> String { isRoomy ? "pad.showsListWide" : "pad.showsListUpright" }
}
