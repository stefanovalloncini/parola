import SwiftUI

/// Beside the page where there is room for both, as on an iPad on its side, and over it everywhere else.
private struct SidePanel<Panel: View>: ViewModifier {
    @Binding var isPresented: Bool
    @ViewBuilder let panel: () -> Panel
    /// The page's width while the panel is closed: one that changed places under someone who types would lose the keyboard.
    @State private var width: CGFloat = 0

    /// Less than this leaves the page beside it too narrow to read.
    private static var leastWidth: CGFloat { 780 }

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { if !isPresented { width = $0 } }
            .sheet(isPresented: Binding(get: { isPresented && !fitsBeside }, set: { isPresented = $0 }), content: panel)
            .inspector(isPresented: Binding(get: { isPresented && fitsBeside }, set: { isPresented = $0 })) {
                // A column out of sight is built all the same, and would start what the panel does as it opens.
                Group { if isPresented && fitsBeside { panel().environment(\.isBesidePage, true) } }
                    .inspectorColumnWidth(min: 320, ideal: 360, max: 460)
            }
    }

    private var fitsBeside: Bool { width >= Self.leastWidth }
}

extension EnvironmentValues {
    /// True in a panel beside the page: the bar above it is the page's, so the panel brings its own heading.
    @Entry var isBesidePage = false
}

extension View {
    func sidePanel(isPresented: Binding<Bool>, @ViewBuilder content: @escaping () -> some View) -> some View {
        modifier(SidePanel(isPresented: isPresented, panel: content))
    }
}
