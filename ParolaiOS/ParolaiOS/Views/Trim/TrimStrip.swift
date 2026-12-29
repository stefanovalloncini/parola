import SwiftUI
import ParolaCore

/// The whole recording with a handle at each end and two for every cut. A handle is taken from anywhere near it, and stops between two words.
struct TrimStrip: View {
    @Binding var draft: TrimDraft
    @Binding var selected: TrimDraft.Edge
    let peaks: LoudnessPeaks?
    let spans: [SpeakerSpan]
    let paint: TrimPaint
    /// What goes, with cuts that overlap as one.
    let removed: [Range<Double>]
    let chapters: [Double]
    let playhead: TrimPlayhead
    let grabbed: () -> Void
    @State private var sound = TrimSound.none
    @State private var width: CGFloat = 0
    @State private var held: Held?

    private struct Held {
        let edge: TrimDraft.Edge
        let from: Double
        /// How far the finger had gone when it took the edge.
        let taken: CGFloat
    }

    static let height: CGFloat = 116
    private static let handle: CGFloat = 16
    private static let reach: CGFloat = 40
    nonisolated private static let bar: CGFloat = 2
    nonisolated private static let gap: CGFloat = 1.5

    /// The width the sound has between the two outer handles at rest.
    private var span: CGFloat { max(1, width - 2 * Self.handle) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            picture
            frame
            ForEach(draft.cuts) { cut in
                cutHandle(.cutFrom(cut.id))
                cutHandle(.cutTo(cut.id))
            }
            TrimPlayheadLine(playhead: playhead, x: { x($0) })
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.height)
        .contentShape(Rectangle())
        .gesture(drag)
        .simultaneousGesture(SpatialTapGesture().onEnded { if let near = edge(near: $0.location.x) { selected = near } })
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Layout(width: width, peaks: peaks)) {
            guard let peaks, width > 0 else { return }
            let count = max(1, Int((span + Self.gap) / (Self.bar + Self.gap)))
            let drawn = await Task.detached(priority: .userInitiated) { [spans, duration = draft.duration] in
                TrimSound(heights: SoundPicture.heights(of: peaks, duration: duration, count: count), spans: spans, duration: duration)
            }.value
            if !Task.isCancelled { sound = drawn }
        }
        // The rows under it say and change the same times.
        .accessibilityHidden(true)
    }

    private struct Layout: Equatable {
        let width: CGFloat
        let peaks: LoudnessPeaks?
    }

    private func x(_ time: Double) -> CGFloat {
        guard draft.duration > 0 else { return Self.handle }
        return Self.handle + CGFloat(min(max(0, time / draft.duration), 1)) * span
    }

    private var picture: some View {
        Canvas { [sound, removed, paint, chapters, duration = draft.duration] context, size in
            let inner = size.width - 2 * Self.handle, middle = size.height / 2, tallest = size.height - 36
            for (index, share) in sound.heights.enumerated() {
                let time = (Double(index) + 0.5) * sound.step
                let height = SoundBars.height(of: share, width: Self.bar, full: tallest)
                let rect = CGRect(x: Self.handle + CGFloat(time / sound.duration) * inner - Self.bar / 2, y: middle - height / 2, width: Self.bar, height: height)
                let isKept = !removed.contains { $0.contains(time) }
                context.fill(Path(roundedRect: rect, cornerRadius: Self.bar / 2), with: .color(paint.color(sound.speaker(index), isKept: isKept)))
            }
            for chapter in chapters where duration > 0 && chapter > 0 {
                let x = Self.handle + CGFloat(chapter / duration) * inner
                context.fill(Path(CGRect(x: x - 0.5, y: size.height - 11, width: 1, height: 6)), with: .color(.secondary))
            }
        }
        .allowsHitTesting(false)
    }

    /// Around what stays, from the start's handle to the end's.
    private var frame: some View {
        let left = x(draft.start) - Self.handle, right = x(draft.end) + Self.handle
        return ZStack {
            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                .strokeBorder(DS.Color.accentFill, lineWidth: 2)
            HStack {
                outerHandle(.start)
                Spacer(minLength: 0)
                outerHandle(.end)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous))
        .frame(width: max(2 * Self.handle, right - left), height: Self.height)
        .offset(x: left)
        .allowsHitTesting(false)
    }

    private func outerHandle(_ edge: TrimDraft.Edge) -> some View {
        Rectangle()
            .fill(DS.Color.accentFill)
            .overlay { Capsule().fill(DS.Color.onAccent.opacity(edge == selected ? 1 : 0.6)).frame(width: 3, height: edge == selected ? 40 : 22) }
            .frame(width: Self.handle)
    }

    private func cutHandle(_ edge: TrimDraft.Edge) -> some View {
        let isSelected = edge == selected
        return ZStack {
            Capsule().fill(DS.Color.accentFill).frame(width: 2)
            Capsule().fill(DS.Color.accentFill).frame(width: isSelected ? 10 : 7, height: isSelected ? 40 : 22)
        }
        .frame(width: 10, height: Self.height)
        .offset(x: x(draft.time(of: edge) ?? 0) - 5)
        .zIndex(isSelected ? 1 : 0)
        .allowsHitTesting(false)
    }

    private var drag: some Gesture {
        // Up and down, the finger moves the page.
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                if held == nil {
                    guard let near = edge(near: value.startLocation.x) else { return }
                    let edge = narrowed(near, by: value.translation.width)
                    guard let time = draft.time(of: edge) else { return }
                    held = Held(edge: edge, from: time, taken: value.translation.width)
                    selected = edge
                    grabbed()
                }
                guard let held else { return }
                let moved = Double((value.translation.width - held.taken) / span) * draft.duration
                if moved != 0 { draft.set(held.edge, to: held.from + moved, snapping: true) }
            }
            .onEnded { _ in held = nil }
    }

    /// The two edges of a short cut lie under one finger: the way it goes says which one it takes.
    private func narrowed(_ edge: TrimDraft.Edge, by distance: CGFloat) -> TrimDraft.Edge {
        guard case .cutFrom(let id) = edge.opening, let from = draft.time(of: .cutFrom(id)), let to = draft.time(of: .cutTo(id)),
              x(to) - x(from) < Self.reach / 2 else { return edge }
        return distance < 0 ? .cutFrom(id) : .cutTo(id)
    }

    /// The one that is chosen comes first where several are near, as two edges of a short cut are.
    private func edge(near place: CGFloat) -> TrimDraft.Edge? {
        let edges = draft.cuts.flatMap { [TrimDraft.Edge.cutFrom($0.id), .cutTo($0.id)] } + [.start, .end]
        let distances = edges.map { edge -> (edge: TrimDraft.Edge, distance: CGFloat) in
            let at = x(draft.time(of: edge) ?? 0) + (edge == .start ? -Self.handle / 2 : edge == .end ? Self.handle / 2 : 0)
            return (edge, abs(at - place))
        }.filter { $0.distance <= Self.reach }
        return distances.first { $0.edge == selected }?.edge ?? distances.min { $0.distance < $1.distance }?.edge
    }
}

private extension TrimDraft.Edge {
    /// The edge a cut begins with; the start and the end are their own.
    var opening: Self {
        if case .cutTo(let id) = self { .cutFrom(id) } else { self }
    }
}
