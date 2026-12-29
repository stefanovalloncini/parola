import AppIntents
import ParolaCore
import SwiftUI
import WidgetKit

struct ParolaWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ParolaWidgetEntry

    private var snapshot: WidgetSnapshot { entry.snapshot }

    var body: some View {
        content
            .widgetURL(entry.recording != .idle ? ParolaWidgetLink.recording : family == .accessoryCircular ? nil : snapshot.recents.first.map { ParolaWidgetLink.open($0.id) })
            .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private var content: some View {
        if entry.recording != .idle {
            ParolaRecordingView(mode: entry.recording)
        } else {
            idleContent
        }
    }

    @ViewBuilder
    private var idleContent: some View {
        switch family {
        case .accessoryCircular:
            circular
        case .accessoryRectangular:
            rectangular
        case .systemLarge:
            large
        case .systemMedium:
            medium
        default:
            small
        }
    }

    // MARK: - Lock Screen

    private var circular: some View {
        Button(intent: StartRecordingIntent()) {
            ZStack {
                AccessoryWidgetBackground()
                Label("Record", systemImage: "mic.fill").labelStyle(.iconOnly).widgetAccentable()
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var rectangular: some View {
        if let latest = snapshot.recents.first {
            VStack(alignment: .leading, spacing: 2) {
                Text(latest.title).font(.headline).lineLimit(2).privacySensitive().widgetAccentable()
                HStack(spacing: 8) {
                    Text(ParolaWidgetFormat.length(latest.durationSeconds)).font(.caption).fixedSize()
                    if let sound = latest.sound { WidgetSound(sound: sound).frame(height: 12) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No transcripts yet").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let sound = snapshot.recents.first?.sound {
                WidgetSound(sound: sound, width: 2.5).frame(height: 22)
            } else if snapshot.recents.isEmpty {
                WidgetSound.atRest.frame(height: 22)
            } else {
                Image(systemName: "waveform").font(.headline).foregroundStyle(.tint).widgetAccentable()
            }
            Spacer(minLength: 4)
            if let latest = snapshot.recents.first { row(latest, lines: 2, showsSound: false) } else { nothingYet }
            Spacer(minLength: 8)
            recordButton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var medium: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                if snapshot.recents.isEmpty { nothingYet } else { rows(2, lines: 1) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            recordButton(side: 68)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    ParolaMark(side: 34)
                    Text(verbatim: "Parola").font(.headline).foregroundStyle(.tint)
                }
                .widgetAccentable()
                Spacer()
                recordButton(side: 48)
            }
            if snapshot.recents.isEmpty {
                VStack(spacing: 12) {
                    WidgetSound.atRest.frame(height: 22)
                    nothingYet
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 0) { rows(WidgetSnapshot.recentLimit, lines: 1) }
                    .frame(maxHeight: .infinity, alignment: .top)
            }
        }
    }

    // MARK: - Pieces

    private var nothingYet: some View {
        Text("No transcripts yet").font(.subheadline).foregroundStyle(.secondary)
    }

    private func rows(_ count: Int, lines: Int) -> some View {
        ForEach(snapshot.recents.prefix(count)) { recent in
            if recent.id != snapshot.recents.first?.id { Divider() }
            Link(destination: ParolaWidgetLink.open(recent.id)) {
                row(recent, lines: lines)
                    .frame(maxWidth: .infinity, maxHeight: 60, alignment: .leading)
                    .contentShape(.rect)
            }
        }
    }

    private func row(_ recent: WidgetSnapshot.Recent, lines: Int, showsSound: Bool = true) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(recent.title).font(.subheadline.weight(.semibold)).lineLimit(lines).privacySensitive()
            HStack(spacing: 8) {
                Text(ParolaWidgetFormat.detail(date: recent.date, seconds: recent.durationSeconds, now: entry.date))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if showsSound, let sound = recent.sound { WidgetSound(sound: sound).frame(width: 72, height: 14) }
            }
        }
        .minimumScaleFactor(0.85)
    }

    private func recordButton(side: CGFloat? = nil) -> some View {
        ParolaRedButton(intent: StartRecordingIntent(), title: Text("Record"), symbol: "mic.fill", side: side)
    }
}

/// The app's own sign, without its tile.
private struct ParolaMark: View {
    let side: CGFloat

    var body: some View {
        let layout = BrandMark.Layout(side: side, mark: .pennino)
        Canvas { context, size in
            let middle = CGPoint(x: size.width / 2, y: size.height / 2)
            for (index, fraction) in BrandMark.barFractions.enumerated() where index != BrandMark.centerIndex {
                let height = layout.barHeight(fraction)
                let bar = CGRect(x: middle.x + layout.centerOffset(of: index) - layout.barWidth / 2, y: middle.y - height / 2, width: layout.barWidth, height: height)
                context.fill(Path(roundedRect: bar, cornerRadius: layout.barWidth / 2), with: .color(Color(BrandPalette.accent)))
            }
            let nib = BrandMark.nibPath(in: layout.nibFrame.offsetBy(dx: middle.x, dy: middle.y))
            context.fill(Path(nib), with: .color(Color(BrandPalette.Pair(light: BrandPalette.nib, dark: BrandPalette.nib))))
        }
        .frame(width: layout.width, height: layout.height)
        .accessibilityHidden(true)
    }
}

/// The red button that starts or stops a recording: a circle `side` wide, or a capsule with its title as wide as the widget.
struct ParolaRedButton<Action: AppIntent>: View {
    @Environment(\.widgetRenderingMode) private var renderingMode
    let intent: Action
    let title: Text
    let symbol: String
    var side: CGFloat?

    var body: some View {
        Button(intent: intent) {
            if let side {
                Image(systemName: symbol)
                    .font(.system(size: side * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .widgetAccentable()
                    .frame(width: side, height: side)
                    .background(fill, in: .circle)
                    .contentShape(.circle)
            } else {
                HStack(spacing: 6) {
                    Image(systemName: symbol)
                    title
                }
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(.white)
                    .widgetAccentable()
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(fill, in: .capsule)
                    .contentShape(.capsule)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// The clear and tinted Home Screens paint every color white, so there the fill is see-through, or it would hide what is on it.
    private var fill: Color {
        renderingMode == .fullColor ? Color(BrandPalette.recordingFill) : .white.opacity(0.25)
    }
}

extension Color {
    init(_ pair: BrandPalette.Pair) {
        self.init(uiColor: UIColor { traits in
            let shade = traits.userInterfaceStyle == .dark ? pair.dark : pair.light
            return UIColor(red: shade.r, green: shade.g, blue: shade.b, alpha: shade.a)
        })
    }
}

struct ParolaWeekView: View {
    let entry: ParolaWidgetEntry

    private var snapshot: WidgetSnapshot { entry.snapshot }

    var body: some View {
        Group {
            if entry.recording != .idle {
                ParolaRecordingView(mode: entry.recording)
            } else {
                content
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("This week", systemImage: "chart.bar.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .widgetAccentable()
            Spacer(minLength: 0)
            Text(snapshot.week.words, format: .number)
                .font(.title.weight(.semibold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("\(Text("words")) · \(Text("\(snapshot.week.minutes) min"))")
                .font(.caption)
                .foregroundStyle(.secondary)
                .minimumScaleFactor(0.7)
                .lineLimit(1)
            Spacer(minLength: 4)
            WeekBars(week: snapshot.week, now: entry.date).frame(height: 40)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// How much was recorded on each day of the week, today's in full colour.
private struct WeekBars: View {
    let week: WidgetSnapshot.Week
    let now: Date

    var body: some View {
        let calendar = Calendar.current
        let days = (0..<7).map { day in week.days.flatMap { $0.indices.contains(day) ? $0[day] : nil } ?? 0 }
        let most = max(days.max() ?? 0, 1)
        let today = calendar.dateComponents([.day], from: week.start, to: now).day ?? 0
        HStack(alignment: .bottom, spacing: 0) {
            ForEach(0..<7, id: \.self) { day in
                VStack(spacing: 3) {
                    GeometryReader { space in
                        Capsule()
                            .fill(days[day] == 0 ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.tint.opacity(day == today ? 1 : 0.45)))
                            .frame(height: days[day] == 0 ? 5 : max(5, space.size.height * CGFloat(days[day]) / CGFloat(most)))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .frame(width: 5)
                    Text(Self.initial(of: day, in: calendar))
                        .font(.system(size: 9, weight: day == today ? .bold : .regular))
                        .foregroundStyle(day == today ? .primary : .secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }

    private static func initial(of day: Int, in calendar: Calendar) -> String {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        return names[(calendar.firstWeekday - 1 + day) % names.count]
    }
}

/// A recording drawn by its own sound, as in the library.
struct WidgetSound: View {
    let sound: WidgetSnapshot.Sound
    var width: CGFloat = 2

    static var atRest: some View {
        SoundBars(heights: Array(repeating: 0, count: 24), colors: Array(repeating: .secondary.opacity(0.5), count: 24), width: 2.5)
    }

    var body: some View {
        SoundBars(heights: sound.heights.map { Double($0) / 255 }, colors: colors, width: width).widgetAccentable()
    }

    private var colors: [Color] {
        guard let speakers = sound.speakers, speakers.contains(where: { $0 >= 0 }) else { return sound.heights.map { _ in kind.full } }
        return speakers.map { $0 < 0 ? SoundInk.nobody.ahead : SoundInk.speaker($0).full }
    }

    private var kind: SoundInk {
        switch sound.kind {
        case "meeting": .meeting
        case "video": .video
        case "web": .web
        case "dictation": .dictation
        default: .audio
        }
    }
}

enum ParolaWidgetLink {
    /// The page of the recording that runs.
    static let recording = URL(string: "parola://recording")

    static func open(_ id: String) -> URL {
        var components = URLComponents()
        components.scheme = AppIdentity.urlScheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "entry", value: id)]
        return components.url ?? URL(string: "\(AppIdentity.urlScheme)://open")!
    }
}

enum ParolaWidgetFormat {
    static func detail(date: Date, seconds: Double?, now: Date) -> String {
        let isToday = Calendar.current.isDate(date, inSameDayAs: now)
        let when = isToday ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.day().month(.abbreviated))
        let length = length(seconds)
        return length.isEmpty ? when : "\(when) · \(length)"
    }

    /// As the library writes it. The units read the same in every language of the app.
    static func length(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "" }
        let whole = max(1, Int(seconds))
        guard whole >= 60 else { return "\(whole) s" }
        let hours = whole / 3600
        let minutes = whole % 3600 / 60
        guard hours > 0 else { return "\(minutes) min" }
        return minutes == 0 ? "\(hours) h" : "\(hours) h \(minutes) min"
    }
}
