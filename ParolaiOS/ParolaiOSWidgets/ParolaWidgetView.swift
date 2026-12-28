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
            .widgetURL(family == .accessoryCircular || entry.recording != .idle ? nil : snapshot.recents.first.map { ParolaWidgetLink.open($0.id) })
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
                lengthCaption(latest, font: .caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Text("No transcripts yet").font(.headline).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: "waveform").font(.headline).foregroundStyle(.tint).widgetAccentable()
            Spacer(minLength: 4)
            if let latest = snapshot.recents.first { row(latest, lines: 2) } else { nothingYet }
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
                Label("Parola", systemImage: "waveform").font(.headline).foregroundStyle(.tint).widgetAccentable()
                Spacer()
                recordButton(side: 48)
            }
            if snapshot.recents.isEmpty {
                nothingYet.frame(maxWidth: .infinity, maxHeight: .infinity)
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

    private func row(_ recent: WidgetSnapshot.Recent, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(recent.title).font(.subheadline.weight(.semibold)).lineLimit(lines).privacySensitive()
            Text(ParolaWidgetFormat.detail(date: recent.date, seconds: recent.durationSeconds, now: entry.date))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .minimumScaleFactor(0.85)
    }

    private func lengthCaption(_ recent: WidgetSnapshot.Recent, font: Font) -> some View {
        Text(ParolaWidgetFormat.length(recent.durationSeconds)).font(font)
    }

    private func recordButton(side: CGFloat? = nil) -> some View {
        ParolaRedButton(intent: StartRecordingIntent(), title: Text("Record"), symbol: "mic.fill", side: side)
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
                .font(.system(.title, design: .rounded).weight(.bold))
                .minimumScaleFactor(0.6)
                .lineLimit(1)
            Text("words").font(.caption).foregroundStyle(.secondary)
            Text("\(snapshot.week.minutes) min")
                .font(.subheadline.weight(.semibold))
                .minimumScaleFactor(0.7)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum ParolaWidgetLink {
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
