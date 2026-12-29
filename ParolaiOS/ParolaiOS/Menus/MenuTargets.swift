import Observation
import ParolaCore
import SwiftUI
import UIKit

/// What the menu bar and the keys act on. The pages in front say what can be done to them, and a menu sends it there.
@MainActor
@Observable
final class MenuTargets {
    /// An open recording's page, as far as the menus show it.
    struct Page: Equatable {
        let entryID: LibraryEntry.ID
        var hasWords = false
        var hasSound = false
        var hasSpeakers = false
        var canEdit = false
        /// A line is a field on the page now.
        var isCorrecting = false
        /// Whether a line is marked, for what is done to one line.
        var hasLine = false
        var offersSummary = false
        var offersChat = false
        /// Nil where there is no room for one.
        var showsPanel: Bool?
        var isFinding = false
        var hasMatches = false
        var undoTitle: String?
        var redoTitle: String?
        /// Something else is open over the page.
        var isCovered = false
    }

    enum Action: Equatable {
        case importFiles, settings, recentlyDeleted, searchLibrary, askLibrary
        case undo, redo
        case find, nextMatch, previousMatch
        case show(TranscriptPart), chat, panel
        case nextLine, previousLine, editLine, favorite
        case rename, labels, speakers, trim, copy, copyStamped, delete
    }

    struct Request: Equatable {
        let action: Action
        fileprivate let number: Int
    }

    /// Nil while no recording is open.
    var page: Page?
    /// While recordings are picked in the list, Select All and Delete mean those.
    var isPicking = false
    /// The last thing a menu asked for. Whoever knows it does it.
    private(set) var request: Request?
    /// Whether what is typed goes into a field: then Space is a space.
    private(set) var isTyping = false
    @ObservationIgnored private var sent = 0
    @ObservationIgnored private var watches: [any NSObjectProtocol] = []

    init(center: NotificationCenter = .default) {
        let changes = [
            UITextField.textDidBeginEditingNotification, UITextField.textDidEndEditingNotification,
            UITextView.textDidBeginEditingNotification, UITextView.textDidEndEditingNotification,
        ]
        watches = changes.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // The keyboard changes hands after this is told.
                Task { @MainActor in self?.lookWhoTypes() }
            }
        }
    }

    /// Only for what is on screen: a page under a sheet or a question is left alone.
    func send(_ action: Action) {
        guard UIApplication.shared.sheetsOpen == 0 else { return }
        sent += 1
        request = Request(action: action, number: sent)
    }

    /// Keys without ⌘ ask this once more as they are pressed.
    func lookWhoTypes() {
        let now = UIResponder.inUse is any UITextInput
        if now != isTyping { isTyping = now }
    }
}

/// Tells the menus which recording is open, and does what they ask of it.
struct MenuPage: ViewModifier {
    let page: MenuTargets.Page?
    let act: (MenuTargets.Action) -> Void
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content
            .onChange(of: page, initial: true) { before, now in
                guard now != nil || model.menu.page?.entryID == before?.entryID else { return }
                model.menu.page = now
                // What `SystemMenus` puts there is asked for only then.
                UIMenuSystem.main.setNeedsRebuild()
            }
            .onChange(of: model.menu.request) { _, request in if let request { act(request.action) } }
            .onDisappear { if let page, model.menu.page?.entryID == page.entryID { model.menu.page = nil } }
    }
}

extension UIApplication {
    /// How many sheets and questions lie over one another.
    var sheetsOpen: Int {
        let window = connectedScenes.lazy.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        var count = 0, top = window?.rootViewController?.presentedViewController
        while let next = top {
            count += 1
            top = next.presentedViewController
        }
        return count
    }
}

extension UIResponder {
    private static weak var found: UIResponder?

    /// What has the keyboard.
    static var inUse: UIResponder? {
        found = nil
        UIApplication.shared.sendAction(#selector(tellInUse), to: nil, from: nil, for: nil)
        return found
    }

    @objc private func tellInUse() { UIResponder.found = self }
}
