import SwiftUI
import ParolaCore

struct PlayerBar: View {
    var audioURL: URL?
    var kind = EntrySourceKind.audio
    var favoriteTimes: [Double] = []
    var speakerSpans: [SpeakerSpan] = []
    var speakerSlots: [String: Int] = [:]
    var chapters: [Chapter] = []
    /// The pauses Skip Silences leaves out, drawn faintly while it is on.
    var silences: [Range<Double>] = []
    /// Told when a finger takes the line and when it lets go.
    var onHold: (Bool) -> Void = { _ in }
    /// Off where the page draws the sound itself, with its times.
    var showsSound = true
    /// Whether the player has this page's audio, and not still that of the page before. Until then the bar stands there with what the library knows.
    var isReady = true
    var expected = Expected(time: 0, duration: 0)
    /// Whether the page is too low for two rows, whatever the device.
    var isLow = false
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback
    @State private var scrubValue: Double = 0
    @State private var isScrubbing = false
    @State private var peaks: LoudnessPeaks?
    @State private var isLate = false
    /// Play was tapped before the sound was there.
    @State private var playsOnceReady = false
    @Environment(\.verticalSizeClass) private var vSize

    private var isOneRow: Bool { vSize == .compact || isLow }
    private var playSide: CGFloat { isOneRow ? 40 : 52 }

    struct Expected: Equatable {
        let time: Double
        let duration: Double
    }

    /// Later than this the bar says that it is still waiting.
    private static let patience: Duration = .milliseconds(500)

    private var isLoading: Bool { !isReady || playback.duration <= 0 }
    private var isPlaying: Bool { isReady && playback.isPlaying }
    private var duration: Double { isLoading ? expected.duration : playback.duration }
    private var shownTime: Double { isScrubbing ? scrubValue : isReady ? playback.currentTime : expected.time }

    var body: some View {
        Group {
            if isOneRow { oneRow } else if showsSound { twoRows } else { transport.frame(maxWidth: .infinity) }
        }
        // Any larger and the times run into the buttons.
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.top, isOneRow ? 0 : DS.Spacing.small)
        .padding(.bottom, isOneRow ? 0 : DS.Spacing.snug)
        .disabled(isLoading && isLate)
        .opacity(isLoading && isLate ? DS.Opacity.disabled : 1)
        .task(id: isLoading) {
            isLate = false
            guard isLoading else { return }
            isLate = (try? await Task.sleep(for: Self.patience)) != nil
        }
        .onChange(of: isLoading) { _, isLoading in
            guard !isLoading, playsOnceReady else { return }
            playsOnceReady = false
            playback.play()
        }
        .onChange(of: isScrubbing) { _, isHeld in onHold(isHeld) }
        .task(id: audioURL) {
            peaks = nil
            let found = await model.sounds.peaks(for: audioURL, again: SoundPictures.patience)
            if !Task.isCancelled { peaks = found }
        }
    }

    private var twoRows: some View {
        VStack(spacing: 0) {
            VStack(spacing: DS.Spacing.hair) {
                scrubber
                HStack {
                    elapsed
                    Spacer()
                    remaining
                }
            }
            .modifier(scrubbing)
            ZStack {
                transport
                speed.frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    /// On its side the phone is low, and the page needs the height for its lines.
    private var oneRow: some View {
        HStack(spacing: DS.Spacing.medium) {
            transport
            elapsed
            scrubber
                .frame(height: 44)
                .modifier(scrubbing)
            remaining
            speed
        }
    }

    private var elapsed: some View {
        time(ClockTime.string(shownTime))
    }

    private var remaining: some View {
        time(ClockTime.remaining(duration: duration, elapsed: shownTime))
    }

    private func time(_ text: String) -> some View {
        Text(text)
            .font(isOneRow ? .footnote.monospacedDigit() : .caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }

    private var transport: some View {
        HStack(spacing: isOneRow ? DS.Spacing.small : 28) {
            skipButton(seconds: -5, symbol: "gobackward.5", label: "Back 5 seconds")
            playButton
            skipButton(seconds: 5, symbol: "goforward.5", label: "Forward 5 seconds")
        }
    }

    private var speed: some View {
        Menu {
            PlaybackSpeedPicker()
        } label: {
            Text(TranscriptDetailView.rateLabel(playback.rate))
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(playback.rate == 1 ? Color.primary : DS.Color.accentInk)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .menuOrder(.fixed)
        .accessibilityLabel(Text("Playback Speed"))
        .accessibilityValue(Text(TranscriptDetailView.rateLabel(playback.rate)))
    }

    private var scrubber: some View {
        LoudnessScrubber(
            // Its colours come with the text, and grey bars would turn into them.
            peaks: isReady ? peaks : nil,
            duration: duration,
            time: shownTime,
            isHeld: isScrubbing,
            favoriteTimes: favoriteTimes,
            spans: speakerSpans,
            slots: speakerSlots,
            ink: DS.KindSound.ink(of: kind),
            chapterTimes: chapters.map(\.start),
            silences: model.settings.skipSilences ? silences : []
        )
        .frame(height: LoudnessScrubber.height)
        .overlay(alignment: .bottom) {
            if !speakerSpans.isEmpty, duration > 0 {
                SpeakerBandStrip(spans: speakerSpans, duration: duration, slots: speakerSlots)
                    .equatable()
                    .frame(height: 3)
            }
        }
        .accessibilityElement()
        .accessibilityLabel(Text("Playback position"))
        .accessibilityValue(Text("\(ClockTime.string(shownTime)) of \(ClockTime.string(duration))"))
        .accessibilityAdjustableAction { direction in
            guard !isLoading else { return }
            switch direction {
            case .increment: playback.skip(by: 5)
            case .decrement: playback.skip(by: -5)
            @unknown default: break
            }
        }
    }

    private var scrubbing: ScrubbingFinger {
        ScrubbingFinger(
            time: shownTime, duration: duration, isHeld: isScrubbing, slots: speakerSlots,
            onScrub: { time in
                guard !isLoading else { return }
                if !isScrubbing { isScrubbing = true }
                scrubValue = time
            },
            onCommit: { time in
                guard !isLoading else { return }
                playback.seek(to: time)
                isScrubbing = false
            },
            onLift: { isScrubbing = false }
        )
    }

    private func skipButton(seconds: Double, symbol: String, label: LocalizedStringKey) -> some View {
        Button { if !isLoading { playback.skip(by: seconds) } } label: {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(DS.Color.accentInk)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(Text(label))
    }

    private var playButton: some View {
        let isPlaying = isPlaying || playsOnceReady && !isLate
        return Button { isLoading ? playsOnceReady.toggle() : playback.toggle() } label: {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: playSide * 0.42, weight: .semibold))
                .foregroundStyle(DS.Color.onAccent)
                .offset(x: isPlaying ? 0 : 1.5)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: playSide, height: playSide)
                .background(Circle().fill(DS.Color.accentFill))
        }
        .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
    }
}

/// The player's line under a finger: it takes the finger over its whole height, and over the finger stands what is said there.
private struct ScrubbingFinger: ViewModifier {
    let time: Double
    let duration: Double
    let isHeld: Bool
    let slots: [String: Int]
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    /// Also where the system took the finger away, as an alert does; the drag then never ends.
    let onLift: () -> Void
    @GestureState private var isDown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var width: CGFloat = 0
    @State private var showsCard = false

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($isDown) { _, isDown, _ in isDown = true }
                    .onChanged { onScrub(time(atX: $0.location.x)) }
                    .onEnded { onCommit(time(atX: $0.location.x)) }
            )
            .onChange(of: isDown) { _, isDown in if !isDown { onLift() } }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .overlay(alignment: .top) {
                // Of no height, so that the card stands on the bar's upper edge.
                Color.clear.frame(height: 0).overlay(alignment: .bottomLeading) {
                    if showsCard, isHeld, duration > 0, width > 0 {
                        LineUnderFinger(time: time, slots: slots)
                            .frame(width: cardWidth, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.bottom, DS.Spacing.medium)
                            .offset(x: min(max(0, width * time / duration - cardWidth / 2), width - cardWidth))
                            .allowsHitTesting(false)
                            .transition(.opacity)
                    }
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsCard && isHeld)
            // A tap goes to its place without a card that flashes.
            .task(id: isHeld) {
                showsCard = false
                guard isHeld, (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
                showsCard = true
            }
    }

    private var cardWidth: CGFloat { min(width, 272) }

    private func time(atX x: CGFloat) -> Double {
        guard width > 0, duration > 0 else { return 0 }
        return Double(min(1, max(0, x / width))) * duration
    }
}

/// The time under the finger, who speaks there, and how the line begins.
private struct LineUnderFinger: View {
    let time: Double
    let slots: [String: Int]
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        let line = playback.index.flatMap { PageFollowing.nearest(to: time, in: $0.segments) }
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            HStack(spacing: DS.Spacing.small) {
                Text(ClockTime.string(time)).monospacedDigit()
                if slots.count > 1, let speaker = TranscriptDetailView.speakerLabel(for: line?.speaker) {
                    Text(verbatim: SpeakerWords.app.drawn(speaker))
                        .foregroundStyle(DS.speakerColor(for: speaker, slots: slots))
                        .lineLimit(1)
                }
            }
            .font(.subheadline.weight(.semibold))
            if let line {
                // The card keeps its height as the finger moves over it.
                Text(verbatim: TranscriptDetailView.displayText(line.text))
                    .font(.subheadline)
                    .lineLimit(2, reservesSpace: true)
            }
        }
        .padding(DS.Spacing.regular)
        .frame(maxWidth: .infinity, alignment: .leading)
        .floatingGround(in: .rect(cornerRadius: DS.Radius.bubble, style: .continuous))
        .accessibilityHidden(true)
    }
}

private struct LoudnessScrubber: View {
    let peaks: LoudnessPeaks?
    let duration: Double
    let time: Double
    let isHeld: Bool
    let favoriteTimes: [Double]
    let spans: [SpeakerSpan]
    let slots: [String: Int]
    /// The recording's own, for a sound with one voice.
    let ink: SoundInk
    let chapterTimes: [Double]
    let silences: [Range<Double>]

    @State private var line = SoundLine()
    @State private var width: CGFloat = 0

    private static let barWidth: CGFloat = 2
    private static let barGap: CGFloat = 1.5
    private static let tallest: CGFloat = 24
    private static let star: CGFloat = 7
    /// The stars over the bars, the bars, and the band of the speakers under them.
    static let height = star + 2 + tallest + 5

    private var ratio: Double { duration > 0 ? min(1, max(0, time / duration)) : 0 }

    var body: some View {
        Canvas { [line, ratio, isHeld, favoriteRatios, chapterRatios, voices, others = spans.isEmpty ? ink : .nobody] context, size in
            let middle = Self.star + 2 + Self.tallest / 2
            let count = line.heights.count
            guard count > 0 else { return }
            let step = size.width / CGFloat(count)
            let playedX = size.width * ratio
            let openings = Set(chapterRatios.map { min(count - 1, Int($0 * Double(count))) })
            // As on the Mac, a chapter opens with a gap: the bar at its start is left out.
            for (index, share) in line.heights.enumerated() where !openings.contains(index) {
                let x = step * (CGFloat(index) + 0.5)
                let height = SoundBars.height(of: share, width: Self.barWidth, full: Self.tallest)
                let rect = CGRect(x: x - Self.barWidth / 2, y: middle - height / 2, width: Self.barWidth, height: height)
                let ink = line.speakers.indices.contains(index) ? line.speakers[index].flatMap { voices[$0] } ?? others : others
                context.opacity = line.skipped.indices.contains(index) && line.skipped[index] ? 0.35 : 1
                context.fill(Path(roundedRect: rect, cornerRadius: Self.barWidth / 2), with: .color(x <= playedX ? ink.full : ink.ahead))
            }
            context.opacity = 1
            if !favoriteRatios.isEmpty {
                let star = context.resolve(Text(Image(systemName: "star.fill")).font(.system(size: Self.star)).foregroundStyle(DS.Color.accentInk))
                for favorite in favoriteRatios {
                    context.draw(star, at: CGPoint(x: min(max(Self.star / 2, size.width * favorite), size.width - Self.star / 2), y: Self.star / 2 + 0.5))
                }
            }
            let stands: CGFloat = isHeld ? 3 : 2
            let playhead = CGRect(x: min(max(0, playedX - stands / 2), size.width - stands), y: middle - Self.tallest / 2 - 2, width: stands, height: Self.tallest + 4)
            context.fill(Path(roundedRect: playhead, cornerRadius: stands / 2), with: .color(.primary))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: Layout(count: count, duration: duration, peaks: peaks, spans: spans, silences: silences)) {
            if line.heights.count != count { line = SoundLine(heights: Array(repeating: 0, count: count)) }
            guard count > 0, duration > 0 else { return }
            let drawn = await Task.detached(priority: .userInitiated) { [peaks, duration, spans, silences, count] in
                SoundLine(peaks: peaks, duration: duration, spans: spans, silences: silences, count: count)
            }.value
            if !Task.isCancelled { line = drawn }
        }
    }

    private var count: Int { max(0, Int((width + Self.barGap) / (Self.barWidth + Self.barGap))) }

    private struct Layout: Equatable {
        let count: Int
        let duration: Double
        let peaks: LoudnessPeaks?
        let spans: [SpeakerSpan]
        let silences: [Range<Double>]
    }

    private var voices: [String: SoundInk] {
        Set(line.speakers.compactMap(\.self)).reduce(into: [:]) { $0[$1] = DS.speakerInk(for: $1, slots: slots) }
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
}

/// The player's line, bar by bar. Going through an hour of sound is too much for a frame, so it is done once for each width.
nonisolated private struct SoundLine: Sendable {
    var heights: [Double] = []
    /// Who speaks in each bar; nil in a pause, and everywhere when one voice was told apart.
    var speakers: [String?] = []
    /// The bars that lie in a pause nobody hears.
    var skipped: [Bool] = []
}

nonisolated extension SoundLine {
    init(peaks: LoudnessPeaks?, duration: Double, spans: [SpeakerSpan], silences: [Range<Double>], count: Int) {
        heights = peaks.map { SoundPicture.heights(of: $0, duration: duration, count: count) } ?? Array(repeating: 0, count: count)
        speakers = SpeakerTimeline.speakers(in: spans, duration: duration, count: count)
        guard !silences.isEmpty else { return }
        let stretch = duration / Double(count)
        skipped = (0..<count).map { index in
            let from = Double(index) * stretch
            return silences.contains { $0.lowerBound <= from && from + stretch <= $0.upperBound }
        }
    }
}
