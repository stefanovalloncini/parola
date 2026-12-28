import Foundation

/// How far back the library goes while it is filtered by time.
enum LibrarySpan: String, CaseIterable, Identifiable {
    case today, week, month

    var id: String { rawValue }

    var label: LocalizedStringResource {
        switch self {
        case .today: "Today"
        case .week: "Last 7 Days"
        case .month: "Last 30 Days"
        }
    }

    func start(now: Date = Date(), calendar: Calendar = .current) -> Date {
        switch self {
        case .today: calendar.startOfDay(for: now)
        case .week: calendar.date(byAdding: .day, value: -7, to: now) ?? now
        case .month: calendar.date(byAdding: .day, value: -30, to: now) ?? now
        }
    }
}
