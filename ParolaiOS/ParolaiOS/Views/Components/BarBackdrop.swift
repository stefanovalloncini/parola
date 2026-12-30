import SwiftUI

extension View {
    /// A bar at the foot of a page, on the page's own colour: with only the system's fade, the lines scrolling under it show between its controls.
    func barBackdrop(_ ground: UIColor = .systemBackground) -> some View {
        background {
            Color(ground)
                .overlay(alignment: .top) { Divider() }
                // Beside an iPad's list the page's own column ends at the list, and the line would come out on its other side.
                .ignoresSafeArea(edges: PadLayout.isPad ? .bottom : [.bottom, .horizontal])
        }
    }

    /// Something small that floats over the lines of a page. On glass their words would run into its own.
    func floatingGround(in shape: some InsettableShape) -> some View {
        background { shape.fill(Color(.tertiarySystemBackground)).shadow(color: .black.opacity(0.16), radius: 10, y: 3) }
            .overlay { shape.strokeBorder(Color.primary.opacity(0.08)) }
    }
}
