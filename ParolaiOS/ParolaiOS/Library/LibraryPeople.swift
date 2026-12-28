import Foundation
import Observation
import ParolaCore

/// Who speaks in each recording, by the names given to them, and the person the library is filtered by.
@MainActor
@Observable
final class LibraryPeople {
    /// Whose recordings the library shows; nil shows everyone's.
    var filter: String?
    /// Everyone with a name in the library's recordings, in reading order.
    private(set) var known: [String] = []
    /// Goes up when a recording's names change.
    private(set) var revision = 0
    @ObservationIgnored private var speakers: [LibraryEntry.ID: Speakers] = [:] {
        didSet { if speakers != oldValue { publish() } }
    }
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var hasReadStore = false
    @ObservationIgnored private let store: URL

    private struct Speakers: Codable, Equatable, Sendable {
        /// When the recording last changed, which is when its names are read again.
        let updated: Date?
        let names: [String]
    }

    private struct Unread: Sendable {
        let id: LibraryEntry.ID
        let updated: Date?
        let bundle: URL
    }

    /// The names are kept beside the library, so that a launch doesn't read every transcript again.
    init(libraryURL: URL) {
        store = libraryURL.appending(path: ".speakers/names.json")
    }

    /// Reads the recordings that are new or have changed, a few at a time. The filter goes with its person's last recording.
    @discardableResult
    func libraryChanged(active: [LibraryEntry]) -> Task<Void, Never> {
        let earlier = reading
        earlier?.cancel()
        let task = Task(priority: .utility) {
            await earlier?.value
            if !hasReadStore {
                speakers = await Self.stored(at: store)
                hasReadStore = true
            }
            guard !Task.isCancelled else { return }
            let before = speakers
            let listed = Set(active.map(\.id))
            speakers = speakers.filter { listed.contains($0.key) }
            var unread = active
                .filter { entry in speakers[entry.id].map { $0.updated != entry.updatedAt } ?? true }
                .map { Unread(id: $0.id, updated: $0.updatedAt, bundle: $0.bundleURL) }
            while !unread.isEmpty, !Task.isCancelled {
                let batch = Array(unread.prefix(20))
                unread.removeFirst(batch.count)
                let found = await Self.read(batch)
                speakers = speakers.merging(found) { _, new in new }
            }
            if speakers != before { await Self.write(speakers, to: store) }
        }
        reading = task
        return task
    }

    func isHeard(_ name: String, in id: LibraryEntry.ID) -> Bool {
        LibraryLabel.contains(name, in: speakers[id]?.names ?? [])
    }

    private func publish() {
        let names = LibraryLabel.known(in: speakers.values.map(\.names))
        if names != known { known = names }
        if let filter { self.filter = names.first { LibraryLabel.contains($0, in: [filter]) } }
        revision &+= 1
    }

    /// Not a voice's number: "Speaker 2" is another person in every recording.
    nonisolated static func isGiven(_ label: String) -> Bool {
        let name = label.trimmingCharacters(in: .whitespacesAndNewlines)
        return !name.isEmpty && name != "Unknown" && name.wholeMatch(of: #/speaker[ _]?\d+/#.ignoresCase()) == nil
    }

    /// A transcript that can't be read, as while the iPhone is locked, is left out and read again later.
    nonisolated private static func read(_ batch: [Unread]) async -> [LibraryEntry.ID: Speakers] {
        await Task.detached(priority: .utility) {
            var found: [LibraryEntry.ID: Speakers] = [:]
            for entry in batch {
                guard let data = try? Data(contentsOf: entry.bundle.appending(path: "transcript.json")),
                      let lines = try? JSONDecoder().decode(Lines.self, from: data) else { continue }
                let names = LibraryLabel.distinct(lines.segments.compactMap(\.speaker).filter(isGiven))
                found[entry.id] = Speakers(updated: entry.updated, names: names)
            }
            return found
        }.value
    }

    nonisolated private static func stored(at store: URL) async -> [LibraryEntry.ID: Speakers] {
        await Task.detached(priority: .utility) {
            (try? Data(contentsOf: store)).flatMap { try? JSONDecoder().decode([LibraryEntry.ID: Speakers].self, from: $0) } ?? [:]
        }.value
    }

    nonisolated private static func write(_ speakers: [LibraryEntry.ID: Speakers], to store: URL) async {
        await Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: store.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(speakers).write(to: store, options: .atomic)
        }.value
    }

    /// Only the names, so that an hour's words aren't kept for them.
    private struct Lines: Decodable {
        struct Line: Decodable {
            let speaker: String?
        }

        let segments: [Line]
    }
}
