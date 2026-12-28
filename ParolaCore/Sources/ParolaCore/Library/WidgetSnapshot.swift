import Foundation

/// What the Home Screen widgets show. The app writes it into the App Group container; the widget extension only reads it.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    /// How a recording sounds, as a few bars.
    public struct Sound: Codable, Equatable, Sendable {
        /// From 0, a pause, to 255.
        public let heights: [UInt8]
        /// The place in the palette of whoever speaks in each bar, -1 where nobody does; nil where nobody was told apart.
        public let speakers: [Int]?
        /// The recording's kind, whose colour a single voice takes.
        public let kind: String

        public init(heights: [Double], speakers: [Int]?, kind: String) {
            self.heights = heights.map { UInt8((min(max($0, 0), 1) * 255).rounded()) }
            self.speakers = speakers
            self.kind = kind
        }
    }

    public struct Recent: Codable, Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
        public let date: Date
        public let durationSeconds: Double?
        public let summary: String?
        public let sound: Sound?

        public init(id: String, title: String, date: Date, durationSeconds: Double?, summary: String?, sound: Sound? = nil) {
            self.id = id
            self.title = title
            self.date = date
            self.durationSeconds = durationSeconds
            self.summary = summary
            self.sound = sound
        }
    }

    public struct Week: Codable, Equatable, Sendable {
        public let words: Int
        public let minutes: Int
        public let start: Date
        public let end: Date
        /// The minutes of each of its days, for those that have begun.
        public let days: [Int]?

        public init(words: Int, minutes: Int, start: Date, end: Date, days: [Int]? = nil) {
            self.words = words
            self.minutes = minutes
            self.start = start
            self.end = end
            self.days = days
        }
    }

    #if os(iOS)
    public static let appGroupID = Bundle.main.object(forInfoDictionaryKey: DesktopWidgetStore.groupNameKey) as? String ?? "group.app.parola.shared"
    #else
    public static let appGroupID = "group.app.parola.shared"
    #endif
    public static let fileName = "widget-snapshot.json"
    public static let recentLimit = 5

    public var recents: [Recent]
    public var week: Week
    public var liveCaptionsOn: Bool

    public static let empty = WidgetSnapshot(
        recents: [], week: Week(words: 0, minutes: 0, start: .distantPast, end: .distantPast), liveCaptionsOn: false
    )

    public init(recents: [Recent], week: Week, liveCaptionsOn: Bool) {
        self.recents = recents
        self.week = week
        self.liveCaptionsOn = liveCaptionsOn
    }

    /// The snapshot as it reads at `date`: once the stored week is over, its numbers belong to last week and show as zero.
    public func resolved(at date: Date) -> WidgetSnapshot {
        guard date >= week.end else { return self }
        var copy = self
        copy.week = Week(words: 0, minutes: 0, start: week.end, end: week.end)
        return copy
    }

    /// `title` is the name the app shows for an entry, so a widget row reads like the library row it opens.
    public static func make(
        entries: [LibraryEntry],
        liveCaptionsOn: Bool,
        title: (LibraryEntry) -> String,
        sound: (LibraryEntry) -> Sound? = { _ in nil },
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WidgetSnapshot {
        let active = entries.filter { $0.deletedAt == nil }
        let recents = recent(in: entries)
            .map { entry in
                Recent(
                    id: entry.id,
                    title: title(entry),
                    date: entry.createdAt,
                    durationSeconds: entry.durationSeconds,
                    summary: entry.shortSummary.flatMap { $0.isEmpty ? nil : $0 },
                    sound: sound(entry)
                )
            }
        return WidgetSnapshot(
            recents: recents,
            week: week(of: active, now: now, calendar: calendar),
            liveCaptionsOn: liveCaptionsOn
        )
    }

    /// The entries the widgets list, newest first.
    public static func recent(in entries: [LibraryEntry]) -> [LibraryEntry] {
        Array(entries.filter { $0.deletedAt == nil }.sorted { $0.createdAt > $1.createdAt }.prefix(recentLimit))
    }

    /// Words and minutes of the calendar week `now` falls in; minutes come from the same daily buckets the Statistics page draws.
    public static func week(of entries: [LibraryEntry], now: Date, calendar: Calendar) -> Week {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: now) else {
            return Week(words: 0, minutes: 0, start: now, end: now)
        }
        let start = interval.start
        let words = entries.filter { $0.createdAt >= start && $0.createdAt <= now }.reduce(0) { $0 + max(0, $1.wordCount ?? 0) }
        let days = LibraryStatistics.compute(entries: entries, now: now, calendar: calendar).dailyActivity.filter { $0.start >= start }
        let seconds = days.reduce(0) { $0 + $1.audioSeconds }
        return Week(
            words: words, minutes: Int((seconds / 60).rounded()), start: start, end: interval.end,
            days: days.map { Int(($0.audioSeconds / 60).rounded(.up)) }
        )
    }
}

public enum WidgetSnapshotStore {
    public static var containerURL: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSnapshot.appGroupID)
    }

    /// Returns false, and writes nothing, when there is no container (a build signed without the App Group).
    @discardableResult
    public static func write(_ snapshot: WidgetSnapshot, to directory: URL? = containerURL) -> Bool {
        guard let directory else { return false }
        do {
            let data = try JSONEncoder().encode(snapshot)
            try data.write(to: directory.appendingPathComponent(WidgetSnapshot.fileName), options: .atomic)
            return true
        } catch {
            return false
        }
    }

    public static func exists(in directory: URL? = containerURL) -> Bool {
        guard let directory else { return false }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(WidgetSnapshot.fileName).path)
    }

    public static func read(from directory: URL? = containerURL) -> WidgetSnapshot? {
        guard let directory,
              let data = try? Data(contentsOf: directory.appendingPathComponent(WidgetSnapshot.fileName))
        else { return nil }
        return try? JSONDecoder().decode(WidgetSnapshot.self, from: data)
    }
}
