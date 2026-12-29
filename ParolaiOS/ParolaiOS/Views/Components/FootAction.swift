import SwiftUI

/// One of the signs at the foot of a list whose recordings are being picked.
struct FootAction: View {
    let title: LocalizedStringKey
    let symbol: String
    var role: ButtonRole?
    var waits = false
    let run: () -> Void

    var body: some View {
        Button(role: role, action: run) {
            VStack(spacing: DS.Spacing.tight) {
                Image(systemName: symbol)
                    .font(.system(size: 20))
                    .opacity(waits ? 0 : 1)
                    .overlay { if waits { ProgressView() } }
                    .frame(height: 26)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .frame(maxWidth: .infinity, minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(FootButtonStyle())
        .hoverEffect(.highlight)
        .accessibilityShowsLargeContentViewer { Label(title, systemImage: symbol) }
    }
}

private struct FootButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(configuration.role == .destructive ? Color.red : DS.Color.accentInk)
            .opacity(!isEnabled ? DS.Opacity.disabled : configuration.isPressed ? 0.6 : 1)
    }
}
