import SwiftUI

/// Holds the focus of a page without fields, for what iOS brings only to where that is: the offer to undo after a shake, and keys.
///
/// The menu bar has most of these keys as well. iPadOS builds it when a key is pressed for the first time, and that press is lost on it.
struct KeyFocus: UIViewRepresentable {
    struct Key {
        /// As `UIKeyCommand` names it.
        let input: String
        var modifiers: UIKeyModifierFlags = []
        let action: () -> Void
    }

    let isActive: Bool
    var undoManager: UndoManager?
    var keys: [Key] = []

    final class Holder: UIView {
        var isActive = false
        var pageUndoManager: UndoManager?
        var keys: [Key] = []
        override var undoManager: UndoManager? { pageUndoManager ?? super.undoManager }
        private let noKeyboard = UIView(frame: .zero)
        override var canBecomeFirstResponder: Bool { isActive }
        /// Without one of its own, a menu opened while this has the focus brings up the keyboard.
        override var inputView: UIView? { noKeyboard }

        override var keyCommands: [UIKeyCommand]? {
            keys.map { key in
                let command = UIKeyCommand(input: key.input, modifierFlags: key.modifiers, action: #selector(pressed))
                // Return would otherwise go to the list beside the page.
                command.wantsPriorityOverSystemBehavior = true
                return command
            }
        }

        @objc private func pressed(_ command: UIKeyCommand) {
            keys.first { $0.input == command.input && $0.modifiers == command.modifierFlags }?.action()
        }

        /// Asked for before it was on screen, it has it now.
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if isActive, window != nil { becomeFirstResponder() }
        }
    }

    func makeUIView(context: Context) -> Holder {
        let holder = Holder()
        holder.inputAssistantItem.leadingBarButtonGroups = []
        holder.inputAssistantItem.trailingBarButtonGroups = []
        return holder
    }

    /// Only a change moves the focus, so a field that has taken it since keeps it.
    func updateUIView(_ holder: Holder, context: Context) {
        holder.pageUndoManager = undoManager
        holder.keys = keys
        guard holder.isActive != isActive else { return }
        holder.isActive = isActive
        Task {
            if holder.isActive { holder.becomeFirstResponder() } else { holder.resignFirstResponder() }
        }
    }
}

extension View {
    /// Escape closes a sheet, also where no field has the keyboard.
    func closesOnEscape(_ close: (() -> Void)?) -> some View {
        background {
            if let close {
                KeyFocus(isActive: true, keys: [.init(input: UIKeyCommand.inputEscape, action: close)])
                Button(action: close) { Color.clear.frame(width: 1, height: 1) }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .accessibilityHidden(true)
            }
        }
    }
}
