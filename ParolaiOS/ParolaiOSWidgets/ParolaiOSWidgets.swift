import ParolaCore
import SwiftUI
import WidgetKit

@main
struct ParolaWidgetBundle: WidgetBundle {
    var body: some Widget {
        ParolaQuickActionsWidget()
        RecordingLiveActivity()
        RecordControl()
        #if PAROLA_KEYBOARD
        DictateControl()
        #endif
        ParolaWeekWidget()
        ParolaLiveCaptionsControl()
        ParolaOpenLastControl()
    }
}

struct ParolaQuickActionsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.parola.QuickActions", provider: ParolaTimelineProvider()) { entry in
            ParolaWidgetView(entry: entry)
                .tint(Color(BrandPalette.accentInk))
        }
        .configurationDisplayName("Parola")
        .description("Record and see your latest transcripts.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular])
    }
}

struct ParolaWeekWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.parola.Week", provider: ParolaTimelineProvider()) { entry in
            ParolaWeekView(entry: entry)
                .tint(Color(BrandPalette.accentInk))
        }
        .configurationDisplayName("This week")
        .description("The words and minutes you transcribed this week.")
        .supportedFamilies([.systemSmall])
    }
}

struct ParolaWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot
    let recording: WidgetRecordingMode
}

struct ParolaTimelineProvider: TimelineProvider {
    private static let unreadableRetry: TimeInterval = 15 * 60

    func placeholder(in context: Context) -> ParolaWidgetEntry {
        ParolaWidgetEntry(date: Date(), snapshot: .placeholder, recording: .idle)
    }

    func getSnapshot(in context: Context, completion: @escaping (ParolaWidgetEntry) -> Void) {
        let now = Date()
        let snapshot = context.isPreview ? WidgetSnapshot.placeholder : (WidgetSnapshotStore.read() ?? .empty)
        completion(entry(snapshot, at: now, recording: context.isPreview ? .idle : currentRecording()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ParolaWidgetEntry>) -> Void) {
        let now = Date()
        let recording = currentRecording()
        guard let stored = WidgetSnapshotStore.read() else {
            let unreadable = WidgetSnapshotStore.exists()
            let policy: TimelineReloadPolicy = unreadable ? .after(now.addingTimeInterval(Self.unreadableRetry)) : .never
            completion(Timeline(entries: [entry(.empty, at: now, recording: recording)], policy: policy))
            return
        }
        var entries = [entry(stored, at: now, recording: recording)]
        let runningUntil = RecordingShared.runningUntil ?? .distantFuture
        if recording != .idle, runningUntil != .distantFuture { entries.append(entry(stored, at: runningUntil, recording: .idle)) }
        // From midnight on, a recording made today is shown with its date in place of its time; a new week starts at zero.
        let midnight = Calendar.current.dateInterval(of: .day, for: now)?.end
        let nextWeek = Calendar.current.dateInterval(of: .weekOfYear, for: now)?.end
        for date in Set([midnight, nextWeek].compactMap { $0 }) {
            entries.append(entry(stored, at: date, recording: date < runningUntil ? recording : .idle))
        }
        entries.sort { $0.date < $1.date }
        completion(Timeline(entries: entries, policy: nextWeek.map { .after($0) } ?? .never))
    }

    private func currentRecording() -> WidgetRecordingMode {
        WidgetRecordingMode(RecordingShared.snapshot)
    }

    private func entry(_ snapshot: WidgetSnapshot, at date: Date, recording: WidgetRecordingMode) -> ParolaWidgetEntry {
        ParolaWidgetEntry(date: date, snapshot: snapshot.resolved(at: date), recording: recording)
    }
}

extension WidgetSnapshot {
    static let placeholder = WidgetSnapshot(
        recents: [
            Recent(
                id: "placeholder-1",
                title: String(localized: "Team standup"),
                date: Date(),
                durationSeconds: 900,
                summary: String(localized: "Release moved to Thursday."),
                sound: .sample(kind: "meeting", voices: [0, 1, 0, 2, 1])
            ),
            Recent(id: "placeholder-2", title: String(localized: "Voice memo"), date: Date().addingTimeInterval(-86_400), durationSeconds: 120, summary: nil, sound: .sample(kind: "audio")),
            Recent(id: "placeholder-3", title: String(localized: "Interview notes"), date: Date().addingTimeInterval(-172_800), durationSeconds: 2_400, summary: nil, sound: .sample(kind: "audio", voices: [0, 1, 0, 1])),
            Recent(id: "placeholder-4", title: String(localized: "Team standup"), date: Date().addingTimeInterval(-259_200), durationSeconds: 840, summary: nil, sound: .sample(kind: "meeting", voices: [1, 0, 2, 0])),
            Recent(id: "placeholder-5", title: String(localized: "Voice memo"), date: Date().addingTimeInterval(-345_600), durationSeconds: 60, summary: nil, sound: .sample(kind: "audio"))
        ],
        week: Week(
            words: 4_200, minutes: 38, start: Calendar.current.dateInterval(of: .weekOfYear, for: Date())?.start ?? .distantPast, end: .distantFuture,
            days: [6, 14, 0, 11, 7, 0, 0]
        ),
        liveCaptionsOn: false
    )
}

private extension WidgetSnapshot.Sound {
    /// Something like speech for the gallery, the voices taking turns.
    static func sample(kind: String, voices: [Int] = []) -> Self {
        let heights: [Double] = (0..<24).map { bar in
            let quick: Double = abs(sin(Double(bar) * 1.7))
            let slow: Double = abs(sin(Double(bar) * 0.6 + Double(kind.count)))
            return 0.35 + 0.3 * quick + 0.35 * slow
        }
        return Self(heights: heights, speakers: voices.isEmpty ? nil : (0..<24).map { voices[$0 * voices.count / 24] }, kind: kind)
    }
}
