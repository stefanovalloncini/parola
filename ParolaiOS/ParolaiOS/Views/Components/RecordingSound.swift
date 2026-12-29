import ParolaCore
import SwiftUI

/// A row's recording in the colours of the people who speak; one voice takes the colour of the recording's kind.
struct RowSound: View {
    let entry: LibraryEntry
    /// Apart from the entry, which compares equal to its older self.
    let key: SoundPictures.Key
    let kind: EntrySourceKind
    /// What is happening to its text; the sound takes its colour as that is written.
    var work: TextStage?
    var barWidth: CGFloat = 2

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: SoundPicture?

    var body: some View {
        let picture = drawn ?? model.sounds.shown(for: key)
        SoundBars(heights: picture?.heights ?? [], colors: picture.map(colors) ?? [], width: barWidth)
            .opacity(picture == nil ? 0 : 1)
            .animation(reduceMotion ? nil : DS.Motion.crossfade, value: picture == nil)
            .task(id: key) { drawn = await model.sounds.picture(for: key, of: entry) ?? drawn }
    }

    private func colors(_ picture: SoundPicture) -> [Color] {
        if let work {
            let written = work == .writing ? model.coordinator.progress.written : 0
            return SoundFill.colors(count: picture.heights.count, part: written, ink: DS.KindSound.ink(of: kind))
        }
        guard picture.speakers.contains(where: { $0 != nil }) else { return picture.heights.map { _ in DS.KindSound.color(of: kind) } }
        let slots = DS.speakerSlots(labels: picture.labels)
        return picture.speakers.map { $0.map { DS.speakerColor(for: $0, slots: slots) } ?? SoundInk.nobody.ahead }
    }
}

/// A line of facts with the recording's sound at its end, where the facts leave it the room.
struct FactsWithSound<Facts: View>: View {
    let entry: LibraryEntry
    let kind: EntrySourceKind
    var work: TextStage?
    @ViewBuilder let facts: Facts
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if let key = SoundPictures.Key(entry) {
            let isLarge = typeSize.isAccessibilitySize
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 0) {
                    facts
                    Spacer(minLength: DS.Spacing.regular)
                    RowSound(entry: entry, key: key, kind: kind, work: work, barWidth: isLarge ? 2.5 : 2)
                        .frame(width: isLarge ? 96 : 72, height: isLarge ? 28 : 20)
                }
                facts
            }
        } else {
            facts
        }
    }
}
