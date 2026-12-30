import Foundation

enum TextInsertionError: LocalizedError, Equatable {
    case accessibilityDenied
    case targetChanged
    case noTextField(inHistory: Bool)
    case menuOpen
    case selectionChanged
    /// What was said into a password field is left nowhere it could be found.
    case passwordNotTyped

    var errorDescription: String? {
        switch self {
        case .accessibilityDenied:
            return String(localized: "Couldn't insert — the text is on the clipboard, press ⌘V.")
        case .targetChanged:
            return String(localized: "Copied: you switched apps")
        case .menuOpen:
            return String(localized: "Copied: a menu was open")
        case .selectionChanged:
            return String(localized: "Copied: the selection changed")
        case .passwordNotTyped:
            return String(localized: "Nothing was typed. Parola keeps no copy of what you say into a password field.")
        case .noTextField(let inHistory):
            return inHistory
                ? String(localized: "No text field to type in. It's on the clipboard and in History.")
                : String(localized: "No text field to type in. It's on the clipboard.")
        }
    }

    /// True for the messages of the cases that leave the text on the clipboard, which the HUD shows as news, not a failure.
    static func leavesTextOnClipboard(_ message: String) -> Bool {
        [TextInsertionError.accessibilityDenied, .targetChanged, .noTextField(inHistory: true), .noTextField(inHistory: false), .menuOpen, .selectionChanged]
            .contains { $0.errorDescription == message }
    }
}
