import Foundation
import ParolaCore

/// Where each recording was left, for the player to go on from there. The places are in the settings: in the recording, each one would count as an edit of it.
@MainActor
final class PlaybackPlaces {
    static let limit = 200
    /// Left this close to its end, a recording starts from the top again.
    static let ending: TimeInterval = 30

    private struct Place: Codable {
        let time: TimeInterval
        let leftAt: Date
    }

    private static let key = "playbackPlaces"
    private let defaults: UserDefaults
    private var places: [LibraryEntry.ID: Place]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        places = defaults.readJSON([LibraryEntry.ID: Place].self, forKey: Self.key) ?? [:]
    }

    subscript(id: LibraryEntry.ID) -> TimeInterval? { places[id]?.time }

    func keep(_ time: TimeInterval, of id: LibraryEntry.ID, duration: TimeInterval, now: Date = Date()) {
        guard time >= 1, time < duration - Self.ending else { return forget(id) }
        places[id] = Place(time: time, leftAt: now)
        if places.count > Self.limit, let oldest = places.min(by: { $0.value.leftAt < $1.value.leftAt }) { places[oldest.key] = nil }
        save()
    }

    func forget(_ id: LibraryEntry.ID) {
        guard places.removeValue(forKey: id) != nil else { return }
        save()
    }

    /// After a trim the same words are at another time.
    func trimmed(_ id: LibraryEntry.ID, by plan: TrimPlan) {
        guard let place = places[id] else { return }
        keep(plan.time(of: place.time), of: id, duration: plan.keptDuration, now: place.leftAt)
    }

    private func save() { defaults.writeJSON(places, forKey: Self.key) }
}
