import ParolaCore
import SwiftUI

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
