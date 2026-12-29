import UIKit

/// The items whose keys the system's own Open and Find have. SwiftUI leaves a whole menu out when one of its keys is taken, and gets the menu bar before these can go: so Parola's take their place here.
final class SystemMenus: UIResponder, UIApplicationDelegate {
    static weak var model: AppModel?

    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == .main, let model = Self.model else { return }
        let page = model.menuPage, isInFront = model.isPageInFront, hasRecordings = !model.libraryEntries.isEmpty
        builder.remove(menu: .open)
        builder.insertChild(group([
            item("Import Files…", "o", .command, .importFiles, isOn: isInFront),
        ]), atStartOfMenu: .file)
        builder.remove(menu: .find)
        var find = [
            item("Find…", "f", .command, .find, isOn: page?.hasWords == true),
            item("Find Next", "g", .command, .nextMatch, isOn: page?.hasMatches == true),
            item("Find Previous", "g", [.command, .shift], .previousMatch, isOn: page?.hasMatches == true),
            item("Search Library", "f", [.command, .alternate], .searchLibrary, isOn: isInFront && hasRecordings),
        ]
        if model.intelligence.isOffered { find.append(item("Ask Library…", "a", [.command, .shift], .askLibrary, isOn: isInFront && hasRecordings)) }
        builder.insertSibling(group(find), afterMenu: .standardEdit)
    }

    private func group(_ items: [UIKeyCommand]) -> UIMenu { UIMenu(options: .displayInline, children: items) }

    private func item(_ title: String.LocalizationValue, _ key: String, _ modifiers: UIKeyModifierFlags, _ action: MenuTargets.Action, isOn: Bool) -> UIKeyCommand {
        UIKeyCommand(
            title: String(localized: title), action: #selector(UIApplication.pickFromSystemMenu), input: key, modifierFlags: modifiers,
            propertyList: action.name, attributes: isOn ? [] : .disabled
        )
    }
}

private extension MenuTargets.Action {
    static let named: [String: Self] = [
        "import": .importFiles, "find": .find, "next": .nextMatch, "previous": .previousMatch, "search": .searchLibrary, "ask": .askLibrary,
    ]

    var name: String? { Self.named.first { $0.value == self }?.key }
}

extension UIApplication {
    /// The end of every chain of responders, whatever has the keyboard.
    @objc fileprivate func pickFromSystemMenu(_ command: UICommand) {
        (command.propertyList as? String).flatMap { MenuTargets.Action.named[$0] }.map { SystemMenus.model?.menu.send($0) }
    }
}
