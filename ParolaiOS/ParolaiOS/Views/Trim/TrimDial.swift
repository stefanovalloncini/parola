import SwiftUI
import ParolaCore

/// Twenty seconds around the chosen edge. The edge stands still in the middle and the sound is drawn along under it, so a finger's width is less than a second.
struct TrimDial: View {
    @Binding var draft: TrimDraft
    let edge: TrimDraft.Edge
    let sound: TrimSound
    let paint: TrimPaint
    let removed: [Range<Double>]
    let playhead: TrimPlayhead
    let grabbed: () -> Void
    @State private var width: CGFloat = 0
    @State private var held: (from: Double, taken: CGFloat)?

    static let height: CGFloat = 64
    static let seconds = 20.0
    /// How long one bar is.
    nonisolated static let grain = 0.2
    nonisolated private static let bar: CGFloat = 2.5

    var body: some View {
        let time = draft.time(of: edge) ?? 0
        Canvas { [sound, removed, paint] context, size in
            guard sound.step > 0 else { return }
            let scale = size.width / Self.seconds, middle = size.height / 2
            let first = max(0, Int((time - Self.seconds / 2) / sound.step)), last = min(sound.heights.count - 1, Int((time + Self.seconds / 2) / sound.step) + 1)
            guard first <= last else { return }
            for index in first...last {
                let at = (Double(index) + 0.5) * sound.step
                let height = max(Self.bar, CGFloat(sound.heights[index]) * (size.height - 14))
                let rect = CGRect(x: size.width / 2 + (at - time) * scale - Self.bar / 2, y: middle - height / 2, width: Self.bar, height: height)
                let isKept = !removed.contains { $0.contains(at) }
                context.fill(Path(roundedRect: rect, cornerRadius: Self.bar / 2), with: .color(paint.color(sound.speaker(index), isKept: isKept)))
            }
        }
        .frame(height: Self.height)
        .overlay { Capsule().fill(DS.Color.accentFill).frame(width: 3) }
        .overlay(alignment: .leading) {
            TrimPlayheadLine(playhead: playhead, x: { abs($0 - time) <= Self.seconds / 2 ? width * (0.5 + ($0 - time) / Self.seconds) : nil })
        }
        .background(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous).fill(Color(.tertiarySystemFill)))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    if held == nil {
                        held = (time, value.translation.width)
                        grabbed()
                    }
                    guard let held, width > 0 else { return }
                    draft.set(edge, to: held.from - Double((value.translation.width - held.taken) / width) * Self.seconds, snapping: false)
                }
                .onEnded { _ in held = nil }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityHidden(true)
    }
}
