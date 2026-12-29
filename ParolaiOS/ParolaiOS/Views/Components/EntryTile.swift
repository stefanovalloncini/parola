import ParolaCore
import SwiftUI

extension EntrySourceKind {
    var symbol: String {
        switch self {
        case .meeting: "person.2"
        case .dictation: "keyboard"
        case .audio: "waveform"
        case .video: "film"
        case .web: "link"
        }
    }
}

/// What a recording is, in its kind's colour on a breath of it: the sound beside it is the louder of the two.
struct EntryTile: View {
    nonisolated static let side: CGFloat = 36
    /// Where the words beside it begin, and the line between two rows with them.
    nonisolated static let indent: CGFloat = side + DS.Spacing.regular

    let kind: EntrySourceKind
    var side: CGFloat = Self.side
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let color = DS.KindSound.color(of: kind)
        RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous)
            .fill(color.opacity(scheme == .dark ? 0.22 : 0.13))
            .frame(width: side, height: side)
            .overlay {
                Image(systemName: kind.symbol)
                    .font(.system(size: side * 0.44, weight: .medium))
                    .foregroundStyle(color)
            }
            .accessibilityHidden(true)
    }
}

/// A recording's sign and its words, in a list. In the largest text the sign stands on the first line, not half-way down a tall row.
struct EntryRow<Words: View>: View {
    let kind: EntrySourceKind
    @ViewBuilder let words: Words
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var firstLine: CGFloat = 22

    var body: some View {
        let isLarge = typeSize.isAccessibilitySize
        HStack(alignment: isLarge ? .top : .center, spacing: DS.Spacing.regular) {
            EntryTile(kind: kind)
                .frame(height: isLarge ? max(EntryTile.side, firstLine) : nil)
            VStack(alignment: .leading, spacing: 3) { words }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
