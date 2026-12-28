import SwiftUI

/// Something the library is narrowed to, until it is tapped away.
struct FilterTag<Icon: View>: View {
    let title: Text
    let clear: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        Button(action: clear) {
            HStack(spacing: DS.Spacing.snug) {
                icon
                title
                    .lineLimit(1)
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, DS.Spacing.regular)
            .frame(minHeight: DS.Layout.chipHeight)
            .background(Capsule(style: .continuous).fill(DS.Color.accentInk.opacity(0.14)))
            .frame(minHeight: DS.Layout.chipTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.highlight)
        .accessibilityHint(Text("Removes this filter"))
    }
}
