import Foundation
import Observation
import ParolaCore

/// Cuts pieces out of a recording and puts the original back. The library does both by the Mac's rules: the recording as it was goes to Recently Deleted before anything changes, and the sound and what is timed by it change in one step.
@MainActor
@Observable
final class AudioTrims {
    struct Running {
        let entryID: LibraryEntry.ID
        fileprivate let stop = AudioTrim.Stop()
        let started = Date()
        fileprivate(set) var progress = 0.0
    }

    /// A recording that has other sound and text now, for the page that shows it.
    struct Swap: Equatable {
        private let id = UUID()
        let entryID: LibraryEntry.ID
        /// Where the times of before are now; nil when the original came back.
        let plan: TrimPlan?

        static func == (one: Swap, other: Swap) -> Bool { one.id == other.id }
    }

    private(set) var running: Running?
    private(set) var restoring: LibraryEntry.ID?
    private(set) var swapped: Swap?
    @ObservationIgnored let preview = TrimPreview()
    /// Why the recording can't be changed now.
    @ObservationIgnored var blocker: (LibraryEntry.ID) -> String? = { _ in nil }
    /// The library holds the trimmed recording, and the original in Recently Deleted.
    @ObservationIgnored var trimmed: (LibraryStore.TrimOutcome) -> Void = { _ in }
    @ObservationIgnored var restored: (LibraryStore.RestoreOutcome) -> Void = { _ in }
    /// A trim the app was closed in was settled.
    @ObservationIgnored var settledOne: () -> Void = {}
    @ObservationIgnored var freeSpace: @Sendable (URL) -> Int64? = { DiskSpace.freeBytes(at: $0) }
    @ObservationIgnored private var settling: Task<Void, Never>?
    @ObservationIgnored private let library: LibraryStore

    /// What stays free on the device beside the new file, as on the Mac.
    nonisolated static let spareBytes: Int64 = 50_000_000

    init(library: LibraryStore) {
        self.library = library
    }

    func isBusy(_ id: LibraryEntry.ID) -> Bool { running?.entryID == id || restoring == id }

    /// Once at launch: takes back a trim the app was closed in before its last step, and keeps one that had made it.
    func settle() -> Task<Void, Never> {
        let task = Task {
            if await library.finishInterruptedReplacements() { settledOne() }
        }
        settling = task
        return task
    }

    /// Cuts `ranges`, in seconds of the recording as it is.
    func trim(_ id: LibraryEntry.ID, removing ranges: [Range<Double>]) async throws(TrimNotDone) {
        try await begin(id)
        let run = Running(entryID: id)
        running = run
        let time = BackgroundTime(named: "Trim")
        defer {
            running = nil
            time.end()
        }
        do {
            let folder = library.libraryURL
            let outcome = try await ScreenAwake.during { [library, freeSpace] in
                try await library.trim(
                    id, removing: ranges, stop: run.stop,
                    hasRoom: { bytes in freeSpace(folder).map { $0 - bytes >= Self.spareBytes } ?? true },
                    progress: { [weak self, gate = TrimProgressGate()] fraction in
                        guard gate.passes(fraction) else { return }
                        Task { @MainActor in self?.running?.progress = min(1, fraction) }
                    }
                )
            }
            trimmed(outcome)
            swapped = Swap(entryID: id, plan: outcome.plan)
        } catch {
            throw notDone(error)
        }
    }

    /// Ends a trim that hasn't reached its last step; the recording stays as it was.
    func cancel(_ id: LibraryEntry.ID) {
        if running?.entryID == id { running?.stop.stop() }
    }

    /// Puts the recording back as it was before the trim. The trimmed one goes to Recently Deleted.
    func restoreOriginal(of id: LibraryEntry.ID) async throws(TrimNotDone) {
        try await begin(id)
        restoring = id
        let time = BackgroundTime(named: "Restore")
        defer {
            restoring = nil
            time.end()
        }
        do {
            let entry = try await library.load(id).entry
            guard let original = Self.original(of: entry, among: await library.listDeleted()) else { throw TrimRefusal.originalGone }
            restored(try await library.restoreReplacedContent(of: id, from: original.id))
            swapped = Swap(entryID: id, plan: nil)
        } catch {
            throw notDone(error)
        }
    }

    /// The copy in Recently Deleted that holds the recording as it was before its trim, while it is there.
    static func original(of entry: LibraryEntry, among deleted: [LibraryEntry]) -> LibraryEntry? {
        guard let id = entry.trimmed?.originalEntryID else { return nil }
        return deleted.first {
            $0.id == id && $0.replacedBy?.entryID == entry.id && $0.replacedBy?.kind == .beforeTrim && $0.replacedBy?.committed == true
        }
    }

    /// While the original can be restored: when the recording was trimmed, and until when the original is kept.
    static func note(for entry: LibraryEntry, among deleted: [LibraryEntry], bundle: Bundle = .main) -> String? {
        guard let on = entry.trimmed?.at, let gone = original(of: entry, among: deleted)?.deletedAt else { return nil }
        let until = gone.addingTimeInterval(Double(AppModel.trashRetentionDays) * 86_400)
        return String(
            localized: "Trimmed on \(AppFormat.dayAndMonth(on)). The original is in Recently Deleted until \(AppFormat.dayAndMonth(until)).", bundle: bundle
        )
    }

    private func begin(_ id: LibraryEntry.ID) async throws(TrimNotDone) {
        await settling?.value
        if let reason = blocker(id) { throw TrimNotDone(reason: reason) }
        guard running == nil, restoring == nil else { throw TrimNotDone(reason: AppModel.stillWorkingNote()) }
    }

    private func notDone(_ error: any Error) -> TrimNotDone {
        ParolaLog.error(.library, "a recording's audio was not changed", [.error: .error(error)])
        return TrimNotDone(reason: TrimFailure.message(for: error))
    }
}
