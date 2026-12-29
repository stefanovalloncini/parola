import SwiftUI

/// A column at the right of a page, where there is room for both. It isn't over the page, which is read and used beside it.
struct BesidePanel<Panel: View>: ViewModifier {
    let isShown: Bool
    /// Told whether there is room, once it is known and each time that changes.
    let tellsFit: (Bool) -> Void
    @ViewBuilder let panel: () -> Panel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Less than this leaves the page beside it too narrow to read.
    private let leastWidth: CGFloat = 780
    private let width: CGFloat = 360

    func body(content: Content) -> some View {
        HStack(spacing: 0) {
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if isShown {
                panel()
                    .environment(\.isBesidePage, true)
                    .frame(width: width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background {
                        Color(.systemBackground)
                            .overlay(alignment: .leading) { Divider() }
                            .ignoresSafeArea(edges: [.vertical, .trailing])
                    }
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tellsFit($0 >= leastWidth) }
    }
}

/// The top of a panel: what is in it, or the choice between several, and the way to close it.
struct PanelHead<Title: View, Tools: View>: View {
    let close: () -> Void
    @ViewBuilder let title: Title
    @ViewBuilder let tools: Tools

    var body: some View {
        HStack(spacing: DS.Spacing.small) {
            title.font(.headline)
            Spacer(minLength: 0)
            tools
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .hoverEffect()
        }
        .padding(.leading, DS.Layout.screenMargin)
        .padding(.trailing, DS.Spacing.small)
        .padding(.vertical, DS.Spacing.tight)
    }
}

extension EnvironmentValues {
    /// True in a panel beside the page: the bar above it is the page's, so the panel brings its own heading.
    @Entry var isBesidePage = false
}
