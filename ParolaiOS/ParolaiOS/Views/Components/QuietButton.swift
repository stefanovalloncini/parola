import SwiftUI

/// The app's buttons with a word come in two sizes: as wide as the page's text for what the page is for, and this one for everything that stands in a line.
struct QuietButtonStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button(role: configuration.role, action: configuration.trigger) {
            // With the system's own margins it is 34 points high.
            configuration.label.font(.subheadline.weight(.medium)).frame(minHeight: 20)
        }
        .buttonStyle(.bordered)
        .controlSize(.regular)
        // The accent made for a fill under white is too dark as text on a gray button at night.
        .tint(DS.Color.accentInk)
    }
}

struct PageButtonStyle: PrimitiveButtonStyle {
    enum Rank { case first, second, destructive }

    let rank: Rank

    func makeBody(configuration: Configuration) -> some View {
        let button = Button(role: configuration.role, action: configuration.trigger) {
            configuration.label.font(.headline).multilineTextAlignment(.center).frame(maxWidth: .infinity)
        }
        .buttonBorderShape(.capsule)
        .controlSize(.large)
        switch rank {
        case .first: button.buttonStyle(.borderedProminent)
        case .second: button.buttonStyle(.bordered).tint(DS.Color.accentInk)
        case .destructive: button.buttonStyle(.bordered).tint(.red)
        }
    }
}

extension View {
    func quietButton(_ shape: ButtonBorderShape = .capsule) -> some View {
        buttonBorderShape(shape).buttonStyle(QuietButtonStyle())
    }

    func pageButton(_ rank: PageButtonStyle.Rank = .first) -> some View {
        buttonStyle(PageButtonStyle(rank: rank))
    }
}

/// Ends a page from its bar and keeps what was done there.
struct ConfirmButton: View {
    let title: LocalizedStringKey
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    init(_ title: LocalizedStringKey, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(role: .confirm, action: action) {
            // The bar writes black on the fill at night, and every other fill has white.
            Text(title).foregroundStyle(DS.Color.onAccent.opacity(isEnabled ? 1 : 0.5))
        }
    }
}
