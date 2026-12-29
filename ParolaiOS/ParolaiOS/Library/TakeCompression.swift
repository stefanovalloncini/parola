import Foundation
import Observation
import ParolaCore

/// Stores finished takes as AAC, a tenth of their size. A take waits here until its words are done and nobody has it open.
/// Only takes recorded since the app does this come here by themselves: an older one comes when the person asks for it on the Storage page.
@MainActor
@Observable
final class TakeCompression {
    /// For each take, when its smaller file was made, or 0 until then. The samples go later, for whoever still reads them.
    private(set) var waiting: [LibraryEntry.ID: TimeInterval] {
        didSet { defaults.set(waiting, forKey: Self.key) }
    }

    @ObservationIgnored var isBusy: () -> Bool = { false }
    @ObservationIgnored var isOpen: (LibraryEntry.ID) -> Bool = { _ in false }
    @ObservationIgnored var compressed: () -> Void = {}
    @ObservationIgnored var pause = Duration.seconds(10)
    @ObservationIgnored var keepsSamples: TimeInterval = 10 * 60

    private static let key = "takesToCompress"
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?

    init(library: LibraryStore, defaults: UserDefaults) {
        self.library = library
        self.defaults = defaults
        waiting = defaults.dictionary(forKey: Self.key) as? [LibraryEntry.ID: TimeInterval] ?? [:]
    }

    func add(_ id: LibraryEntry.ID) { waiting[id] = 0 }

    /// Goes through the takes once, a moment from now: the end of a run is announced just before it is over.
    @discardableResult
    func run() -> Task<Void, Never>? {
        guard task == nil, !waiting.isEmpty else { return task }
        let started = Task(priority: .utility) {
            try? await Task.sleep(for: pause)
            for id in waiting.keys.sorted() {
                guard !isBusy() else { break }
                if !isOpen(id) { await advance(id) }
            }
            task = nil
        }
        task = started
        return started
    }

    private func advance(_ id: LibraryEntry.ID) async {
        do {
            if let made = waiting[id], made != 0 {
                guard abs(Date.timeIntervalSinceReferenceDate - made) > keepsSamples else { return }
                try await library.removeReplacedAudio(of: id)
                waiting.removeValue(forKey: id)
            } else if try await library.compressAudio(of: id) {
                waiting[id] = Date.timeIntervalSinceReferenceDate
            } else {
                // Made small already, by a pass the app ended in: its samples may still lie beside it.
                try await library.removeReplacedAudio(of: id)
                waiting.removeValue(forKey: id)
            }
            compressed()
        } catch LibraryStore.LibraryError.notFound(_) {
            waiting.removeValue(forKey: id)
        } catch {
            ParolaLog.error(.library, "a take could not be made smaller", [.error: .error(error)])
        }
    }
}
