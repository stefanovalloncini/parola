import SwiftUI
import ParolaCore

struct PlayerBar: View {
    var audioURL: URL?
    var favoriteTimes: [Double] = []
    var speakerSpans: [SpeakerSpan] = []
    var speakerSlots: [String: Int] = [:]
    var chapters: [Chapter] = []
    /// The pauses Skip Silences leaves out, drawn faintly while it is on.
    var silences: [Range<Double>] = []
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false
    @State private var peaks: LoudnessPeaks?
    @Environment(\.verticalSizeClass) private var vSize

    private var playSide: CGFloat { vSize == .compact ? 40 : 52 }

    private var shownTime: Double { isScrubbing ? scrubValue : playback.currentTime }
    private var isLoading: Bool { playback.duration <= 0 }

    var body: some View {
        Group {
            if vSize == .compact { oneRow } else { twoRows }
        }
        // Any larger and the times run into the buttons.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.top, vSize == .compact ? DS.Spacing.tight : DS.Spacing.small)
        .padding(.bottom, vSize == .compact ? 0 : DS.Spacing.snug)
        .disabled(isLoading)
        .opacity(isLoading ? DS.Opacity.disabled : 1)
        .task(id: audioURL) {
            peaks = nil
            peaks = await model.sounds.peaks(for: audioURL)
        }
    }

    private var twoRows: some View {
        VStack(spacing: DS.Spacing.small) {
            scrubber
            ZStack {
                HStack {
                    elapsed
                    Spacer()
                    remaining
                }
                transport
            }
        }
    }

    /// On its side the phone is low, and the page needs the height for its lines.
    private var oneRow: some View {
        HStack(spacing: DS.Spacing.medium) {
            transport
            elapsed
            scrubber
            remaining
        }
    }

    private var elapsed: some View {
        time(ClockTime.string(shownTime))
    }

    private var remaining: some View {
        time(ClockTime.remaining(duration: playback.duration, elapsed: shownTime))
    }

    private func time(_ text: String) -> some View {
        Text(text)
            .font(.footnote.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var transport: some View {
        HStack(spacing: vSize == .compact ? DS.Spacing.small : 28) {
            skipButton(seconds: -5, symbol: "gobackward.5", label: "Back 5 seconds")
            playButton
            skipButton(seconds: 5, symbol: "goforward.5", label: "Forward 5 seconds")
        }
    }

    private var scrubber: some View {
        LoudnessScrubber(
            peaks: peaks,
            duration: playback.duration,
            time: shownTime,
            favoriteTimes: favoriteTimes,
            spans: speakerSpans,
            slots: speakerSlots,
            chapterTimes: chapters.map(\.start),
            silences: model.settings.skipSilences ? silences : [],
            onScrub: { time in
                if !isScrubbing {
                    isScrubbing = true
                }
                scrubValue = time
            },
            onCommit: { time in
                playback.seek(to: time)
                isScrubbing = false
            }
        )
        .frame(height: 28)
        .overlay(alignment: .bottom) {
            if !speakerSpans.isEmpty, playback.duration > 0 {
                SpeakerBandStrip(spans: speakerSpans, duration: playback.duration, slots: speakerSlots)
                    .equatable()
                    .frame(height: 3)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityValue(Text("\(ClockTime.string(shownTime)) of \(ClockTime.string(playback.duration))"))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: playback.skip(by: 5)
            case .decrement: playback.skip(by: -5)
            @unknown default: break
            }
        }
    }

    private func skipButton(seconds: Double, symbol: String, label: LocalizedStringKey) -> some View {
        Button { playback.skip(by: seconds) } label: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(DS.Color.accentInk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }

    private var playButton: some View {
        Button { playback.toggle() } label: {
            Image(systemName: playback.isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: playSide * 0.42, weight: .semibold))
                .foregroundStyle(DS.Color.onAccent)
                .offset(x: playback.isPlaying ? 0 : 1.5)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: playSide, height: playSide)
                .background(Circle().fill(DS.Color.accentFill))
        }
        .accessibilityLabel(playback.isPlaying ? Text("Pause") : Text("Play"))
    }
}

private struct LoudnessScrubber: View {
    let peaks: LoudnessPeaks?
    let duration: Double
    let time: Double
    let favoriteTimes: [Double]
    let spans: [SpeakerSpan]
    let slots: [String: Int]
    let chapterTimes: [Double]
    let silences: [Range<Double>]
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    @State private var heights: [Double] = []
    /// Who speaks in each bar; nil in a pause, and everywhere when one voice was told apart.
    @State private var speakers: [String?] = []
    /// The bars that lie in a pause nobody hears.
    @State private var skipped: [Bool] = []
    @State private var width: CGFloat = 0

    private static let barWidth: CGFloat = 2
    private static let barGap: CGFloat = 1.5
    private static let tallest: CGFloat = 18
    private static let dot: CGFloat = 2
    private static let tick: CGFloat = 4

    private var ratio: Double { duration > 0 ? min(1, max(0, time / duration)) : 0 }

    var body: some View {
        Canvas { [heights, speakers, skipped, ratio, favoriteRatios, chapterRatios, grey, voices, silence] context, size in
            let middle = size.height / 2
            let count = heights.count
            guard count > 0 else { return }
            let step = size.width / CGFloat(count)
            let playedX = size.width * ratio
            let openings = Set(chapterRatios.map { min(count - 1, Int($0 * Double(count))) })
            // As on the Mac, a chapter opens with a gap: the bar at its start is left out.
            for (index, share) in heights.enumerated() where !openings.contains(index) {
                let x = step * (CGFloat(index) + 0.5)
                let height = share <= 0 ? Self.dot : max(Self.dot + 1, Self.dot + CGFloat(share) * (Self.tallest - Self.dot))
                let rect = CGRect(x: x - Self.barWidth / 2, y: middle - height / 2, width: Self.barWidth, height: height)
                let voice = speakers.indices.contains(index) ? speakers[index].flatMap { voices[$0] } : nil
                context.opacity = skipped.indices.contains(index) && skipped[index] ? 0.35 : 1
                context.fill(
                    Path(roundedRect: rect, cornerRadius: Self.barWidth / 2),
                    with: .color(x <= playedX ? voice?.played ?? silence : voice?.ahead ?? grey)
                )
            }
            context.opacity = 1
            for favorite in favoriteRatios {
                let x = (size.width * favorite).rounded()
                let rect = CGRect(x: x - 1, y: middle - Self.tallest / 2 - Self.tick - 1, width: 2, height: Self.tick)
                context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(.orange))
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { onScrub(time(atX: $0.location.x)) }
                .onEnded { onCommit(time(atX: $0.location.x)) }
        )
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Layout(width: width, duration: duration, peaks: peaks, spans: spans, silences: silences)) {
            heights = Self.heights(peaks: peaks, duration: duration, width: width)
            speakers = SpeakerTimeline.speakers(in: spans, duration: duration, count: heights.count)
            skipped = Self.skipped(silences, duration: duration, count: heights.count)
        }
    }

    private struct Layout: Equatable {
        let width: CGFloat
        let duration: Double
        let peaks: LoudnessPeaks?
        let spans: [SpeakerSpan]
        let silences: [Range<Double>]
    }

    private var voices: [String: (played: Color, ahead: Color)] {
        Set(speakers.compactMap(\.self)).reduce(into: [:]) { voices, speaker in
            let color = DS.speakerColor(for: speaker, slots: slots)
            voices[speaker] = (color, color.opacity(contrast == .increased ? 0.5 : 0.35))
        }
    }

    /// What has been played and is nobody's: the accent when there is one voice, a darker grey between several.
    private var silence: Color {
        spans.isEmpty ? DS.Color.accentFill : Color.primary.opacity(contrast == .increased ? 0.7 : 0.5)
    }

    private var grey: Color {
        Color.primary.opacity(contrast == .increased ? 0.35 : 0.2)
    }

    private var favoriteRatios: [Double] {
        guard duration > 0 else { return [] }
        return favoriteTimes.map { min(1, max(0, $0 / duration)) }
    }

    /// A chapter that starts with the recording needs no mark.
    private var chapterRatios: [Double] {
        guard duration > 0 else { return [] }
        return chapterTimes.map { $0 / duration }.filter { $0 > 0.002 && $0 < 0.998 }
    }

    static func skipped(_ silences: [Range<Double>], duration: Double, count: Int) -> [Bool] {
        guard count > 0, duration > 0, !silences.isEmpty else { return [] }
        let stretch = duration / Double(count)
        return (0..<count).map { index in
            let from = Double(index) * stretch
            return silences.contains { $0.lowerBound <= from && from + stretch <= $0.upperBound }
        }
    }

    private func time(atX x: CGFloat) -> Double {
        guard width > 0, duration > 0 else { return 0 }
        return Double(min(1, max(0, x / width))) * duration
    }

    static func heights(peaks: LoudnessPeaks?, duration: Double, width: CGFloat) -> [Double] {
        let count = max(0, Int((width + barGap) / (barWidth + barGap)))
        guard let peaks, duration > 0 else { return Array(repeating: 0, count: count) }
        return peaks.barHeights(count: count, duration: duration)
    }
}
