import SwiftUI

extension View {
    /// A bar at the foot of a page, on the page's own colour: with only the system's fade, the lines scrolling under it show between its controls.
    func barBackdrop() -> some View {
        background {
            Color(.systemBackground)
                .overlay(alignment: .top) { Divider() }
                .ignoresSafeArea(edges: [.bottom, .horizontal])
        }
    }
}
