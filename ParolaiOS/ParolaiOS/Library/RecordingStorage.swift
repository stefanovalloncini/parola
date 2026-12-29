import Foundation
import Observation
import ParolaCore

/// What Parola keeps on this device and how large it is, and two ways to make room: the sound of a recording goes and its text stays,
/// or an old recording is stored as small as the new ones. Neither touches a recording that is in use, or one whose sound is all it holds.
@MainActor
@Observable
final class RecordingStorage {
    struct Item: Identifiable {
        let entry: LibraryEntry
        /// Its own sound, and that of the original a trim left in Recently Deleted.
        let bytes: Int64
        let hasOriginal: Bool

        var id: LibraryEntry.ID { entry.id }
    }

    /// Why a recording's sound has to stay as it is for now.
    enum Hold: Equatable {
        case noWords
        case waitsForText
        case inUse
    }

    struct Totals: Equatable, Sendable {
        var recordings: Int64 = 0
        var recentlyDeleted: Int64 = 0
        var models: Int64 = 0
        var free: Int64?
    }

    /// The recordings that have their sound, the largest first.
    private(set) var items: [Item] = []
    /// Nil until the first reading is done.
    private(set) var totals: Totals?
    private(set) var isDeleting = false
    /// How many recordings of the last Delete kept their sound, because they were in use when their turn came.
    var leftOut = 0

    @ObservationIgnored var entries: () -> (active: [LibraryEntry], deleted: [LibraryEntry]) = { ([], []) }
    @ObservationIgnored var hold: (LibraryEntry) -> Hold? = { _ in .inUse }
    /// Deletes one recording's sound for good and keeps its text; false when it could not.
    @ObservationIgnored var deleteAudio: (LibraryEntry.ID) async -> Bool = { _ in false }
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let compression: TakeCompression
    @ObservationIgnored private let modelsFolder: URL
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var shrinking: Task<Void, Never>?

    init(library: LibraryStore, compression: TakeCompression, modelsFolder: URL = ModelStore.shared.directory) {
        self.library = library
        self.compression = compression
        self.modelsFolder = modelsFolder
    }

    // MARK: Sizes

    @discardableResult
    func measure() -> Task<Void, Never> {
        reading?.cancel()
        let (active, deleted) = entries()
        let task = Task { [library, modelsFolder] in
            let folder = library.libraryURL
            let read = await Task.detached(priority: .userInitiated) {
                let sizes = Dictionary((active + deleted).map { ($0.id, LibraryStore.mediaBytes(in: $0.bundleURL)) }, uniquingKeysWith: { first, _ in first })
                return (sizes: sizes, models: Self.bytes(in: modelsFolder), free: DiskSpace.freeBytes(at: folder))
            }.value
            guard !Task.isCancelled else { return }
            let originals = Dictionary(grouping: deleted.filter { $0.replacedBy != nil && $0.audioDeletedAt == nil }) { $0.replacedBy?.entryID ?? "" }
            items = active.filter(Self.hasSound).map { entry in
                let copies = originals[entry.id] ?? []
                return Item(entry: entry, bytes: ([entry] + copies).reduce(0) { $0 + (read.sizes[$1.id] ?? 0) }, hasOriginal: !copies.isEmpty)
            }
            .filter { $0.bytes > 0 }
            .sorted { ($0.bytes, $1.entry.createdAt) > ($1.bytes, $0.entry.createdAt) }
            totals = Totals(
                recordings: active.reduce(0) { $0 + (read.sizes[$1.id] ?? 0) },
                recentlyDeleted: deleted.reduce(0) { $0 + (read.sizes[$1.id] ?? 0) },
                models: read.models, free: read.free
            )
        }
        reading = task
        return task
    }

    private static func hasSound(_ entry: LibraryEntry) -> Bool { entry.audioDeletedAt == nil && AppModel.hasStoredAudio(entry) }

    nonisolated private static func bytes(in folder: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .fileSizeKey]
        guard let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: Array(keys)) else { return 0 }
        return files.reduce(0) { total, file in
            let values = try? (file as? URL)?.resourceValues(forKeys: keys)
            return total + Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
    }

    // MARK: Deleting sound

    /// Asks again before each one: since the question, a recording may have been opened, or its text begun.
    @discardableResult
    func deleteAudio(of ids: Set<LibraryEntry.ID>) -> Task<Void, Never>? {
        guard !isDeleting, !ids.isEmpty else { return nil }
        isDeleting = true
        leftOut = 0
        return Task {
            for id in ids.sorted() {
                guard let entry = entries().active.first(where: { $0.id == id }), Self.hasSound(entry) else { continue }
                if hold(entry) != nil { leftOut += 1 } else { _ = await deleteAudio(id) }
            }
            isDeleting = false
            // There may be room now for the copies that had none.
            compression.run()
            await measure().value
        }
    }

    // MARK: Old recordings

    /// Recorded here and still stored as plain samples, about ten times the size new recordings get.
    var large: [Item] {
        items.filter { Self.isPlainTake($0.entry) && compression.waiting[$0.id] == nil && hold($0.entry) == nil }
    }

    /// Recordings on their way to a smaller file.
    var beingMadeSmaller: Int { items.count { compression.waiting[$0.id] == 0 } }

    var lacksRoom: Bool { compression.lacksRoom }

    /// A file somebody brought in stays the file they brought in.
    private static func isPlainTake(_ entry: LibraryEntry) -> Bool {
        entry.manifest.source == .microphone && entry.manifest.audioFilename?.lowercased().hasSuffix(".wav") == true
    }

    /// Hands the old recordings to the one who makes new ones small, with its rules: a copy is made and compared, it takes the place of
    /// the samples only while nobody uses the recording, and the samples go some minutes later. What is left over goes on at the next start.
    @discardableResult
    func makeSmaller(_ ids: [LibraryEntry.ID]) -> Task<Void, Never>? {
        let allowed = Set(large.map(\.id)).intersection(ids)
        guard !allowed.isEmpty else { return shrinking }
        for id in allowed { compression.add(id) }
        shrinking?.cancel()
        let task = Task { [compression] in
            var (before, left) = (Int.max, allowed.count)
            // On a full device the files deleted in one round make room for the copies of the next.
            while left > 0, left < before {
                before = left
                // One that is under way has its list already.
                await compression.run()?.value
                await compression.run()?.value
                await measure().value
                try? await Task.sleep(for: .seconds(compression.keepsSamples + 5))
                guard !Task.isCancelled else { return }
                await compression.run()?.value
                await measure().value
                left = allowed.count { compression.waiting[$0] != nil }
            }
        }
        shrinking = task
        return task
    }
}
