import SwiftUI

extension View {
    /// A form's tint colours its links and menus, which in dark mode need the lighter green, and its switches, which need the darker one behind white.
    func formColors() -> some View {
        tint(DS.Color.accentInk)
            .toggleStyle(SwitchToggleStyle(tint: DS.Color.accentFill))
    }
}
