import ParolaCore
import SwiftUI

/// A recording drawn by its own sound: a bar for each stretch of it, a dot where it is quiet.
struct SoundBars: View {
    let heights: [Double]
    let colors: [Color]
    let width: CGFloat

    var body: some View {
        Canvas { [heights, colors, width] context, size in
            guard !heights.isEmpty, heights.count == colors.count else { return }
            let step = size.width / CGFloat(heights.count)
            for (index, share) in heights.enumerated() {
                let height = share <= 0 ? width : max(width, CGFloat(share) * size.height)
                let rect = CGRect(x: step * (CGFloat(index) + 0.5) - width / 2, y: (size.height - height) / 2, width: width, height: height)
                context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(colors[index]))
            }
        }
        .accessibilityHidden(true)
    }
}

/// A row's recording in the colours of the people who speak; one voice takes the colour of the recording's kind.
struct RowSound: View {
    let entry: LibraryEntry
    /// Apart from the entry, which compares equal to its older self.
    let key: SoundPictures.Key
    let kind: EntrySourceKind

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: SoundPicture?

    var body: some View {
        let picture = drawn ?? model.sounds.shown(for: key)
        SoundBars(heights: picture?.heights ?? [], colors: picture.map(colors) ?? [], width: 2)
            .opacity(picture == nil ? 0 : 1)
            .animation(reduceMotion ? nil : DS.Motion.crossfade, value: picture == nil)
            .task(id: key) { drawn = await model.sounds.picture(for: key, of: entry) ?? drawn }
    }

    private func colors(_ picture: SoundPicture) -> [Color] {
        guard picture.speakers.contains(where: { $0 != nil }) else { return picture.heights.map { _ in DS.KindTile.foot(of: kind) } }
        let slots = DS.speakerSlots(labels: picture.labels)
        return picture.speakers.map { $0.map { DS.speakerColor(for: $0, slots: slots) } ?? Color.primary.opacity(0.2) }
    }
}

/// The sound of a recording without text, as wide as its page.
struct PageSound: View {
    let media: URL
    let kind: EntrySourceKind

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var peaks: LoudnessPeaks?
    @State private var bars = 0

    nonisolated private static let barWidth: CGFloat = 3
    nonisolated private static let gap: CGFloat = 2

    var body: some View {
        SoundBars(heights: heights, colors: Array(repeating: DS.KindTile.foot(of: kind), count: bars), width: Self.barWidth)
            .opacity(peaks == nil ? 0 : 1)
            .animation(reduceMotion ? nil : DS.Motion.crossfade, value: peaks == nil)
            .onGeometryChange(for: Int.self) { Int(($0.size.width + Self.gap) / (Self.barWidth + Self.gap)) } action: { bars = $0 }
            .task(id: media) { peaks = await model.sounds.peaks(for: media) }
    }

    private var heights: [Double] {
        peaks.map { $0.barHeights(count: bars, duration: Double($0.levels.count) * LoudnessPeaks.secondsPerLevel) } ?? []
    }
}
