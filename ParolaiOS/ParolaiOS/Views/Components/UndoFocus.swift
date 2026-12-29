import SwiftUI

/// Holds the focus of a page without fields: iOS offers to undo after a shake only where something has it.
struct UndoFocus: UIViewRepresentable {
    let isActive: Bool
    let undoManager: UndoManager?

    final class Holder: UIView {
        var isActive = false
        var pageUndoManager: UndoManager?
        override var undoManager: UndoManager? { pageUndoManager ?? super.undoManager }
        private let noKeyboard = UIView(frame: .zero)
        override var canBecomeFirstResponder: Bool { isActive }
        /// Without one of its own, a menu opened while this has the focus brings up the keyboard.
        override var inputView: UIView? { noKeyboard }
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
        guard holder.isActive != isActive else { return }
        holder.isActive = isActive
        Task {
            if holder.isActive { holder.becomeFirstResponder() } else { holder.resignFirstResponder() }
        }
    }
}
