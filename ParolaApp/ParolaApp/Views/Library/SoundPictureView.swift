import ParolaCore
import SwiftUI

/// A recording drawn by its own sound, in the colours of who speaks; one voice takes the colour of the recording's kind.
struct SoundPictureView: View {
    let entry: LibraryEntry
    /// Apart from the entry, which compares equal to its older self.
    let updated: Date?
    let kind: EntrySourceKind
    var size = SoundPicture.Size.card
    var onAccent = false

    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var loaded: SoundPicture?

    var body: some View {
        let picture = loaded ?? model?.loudness.pictures.shown(for: entry, size: size)
        Bars(count: size.bars, heights: picture?.heights ?? [], colors: colors(picture), quiet: quiet)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: picture == nil)
            .task(id: updated) { loaded = await model?.loudness.pictures.picture(for: entry, size: size) }
            .accessibilityHidden(true)
    }

    private var quiet: Color { onAccent ? DS.Color.onAccent.opacity(0.45) : DS.Color.primaryText.opacity(0.18) }

    private func colors(_ picture: SoundPicture?) -> [Color] {
        guard let picture else { return [] }
        if onAccent { return picture.heights.map { _ in DS.Color.onAccent } }
        guard picture.labels.count > 1 else { return picture.heights.map { _ in kind.tileFill.color } }
        let indices = SpeakerColorSlots.indices(
            labels: picture.labels,
            assigned: entry.speakerAssignments.compactMapValues { model?.peopleController.person(id: $0)?.colorIndex }
        )
        return picture.speakers.map { speaker in
            speaker.map { DS.speakerColor(for: $0, colorIndex: indices[$0]) } ?? quiet
        }
    }

    private struct Bars: View, Equatable {
        let count: Int
        let heights: [Double]
        let colors: [Color]
        let quiet: Color

        var body: some View {
            Canvas { [count, heights, colors, quiet] context, size in
                let pitch = size.width / CGFloat(count)
                let width = max(1.5, pitch * 0.58)
                for bar in 0..<count {
                    let share = heights.indices.contains(bar) ? heights[bar] : 0
                    let height = share <= 0 ? width : max(width, CGFloat(share) * size.height)
                    let rect = CGRect(x: (CGFloat(bar) + 0.5) * pitch - width / 2, y: (size.height - height) / 2, width: width, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: width / 2), with: .color(colors.indices.contains(bar) ? colors[bar] : quiet))
                }
            }
        }
    }
}
