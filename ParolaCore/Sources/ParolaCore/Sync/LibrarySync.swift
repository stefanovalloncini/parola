import Foundation

/// Keeps a library and iCloud in step: what is still to be sent, and what becomes of what arrives. It knows nothing of CloudKit, whose engine calls it.
/// An entry that is only missing here is never taken for a deleted one.
public actor LibrarySync {
    public enum Change: Hashable, Sendable {
        case save(LibraryEntry.ID)
        case delete(LibraryEntry.ID)
    }

    /// A recording both sides changed, waiting for the person to pick one.
    public struct Clash: Sendable, Identifiable {
        public let id: LibraryEntry.ID
        public let here: SyncedRecording
        public let there: SyncedRecording
    }

    /// What is known of one recording. On disk beside the library, never inside it.
    struct Line: Codable, Sendable {
        /// The version iCloud holds as far as this device knows.
        var base: SyncBase?
        /// The mark iCloud gave that version, which the next save has to name.
        var version: Data?
        /// The entry's files as they were last read, what they held, and when that came about.
        var stamp: String?
        var seen: SyncBase?
        var editedAt = Date.distantPast
        var editedOn: String?
        var isErasedHere = false
        /// Another device erased it; it waits in Recently Deleted here and isn't sent again unless it is put back.
        var isErasedThere = false
        var clash: Arrival?
        /// The sound iCloud has of it, and whether the recording there doesn't say so yet.
        var sound: SyncedSound?
        var hasSoundToTell: Bool?
    }

    struct Arrival: Codable, Sendable {
        var recording: SyncedRecording
        var version: Data
        var sound: SyncedSound?
    }

    struct Ledger: Codable, Sendable {
        var lines: [LibraryEntry.ID: Line] = [:]
        /// The engine's own state, kept with what it stands for.
        var engine: Data?
        /// The iCloud account the lines are agreed with.
        var account: String?
        /// Sounds nothing in the library stands for any more, to be taken out of iCloud.
        var strandedSounds: [StrandedSound]?
    }

    public struct StrandedSound: Codable, Hashable, Sendable {
        public let id: LibraryEntry.ID
        public let contentID: UUID?
    }

    private let library: LibraryStore
    private let ledgerURL: URL
    private let device: String?
    private var ledger: Ledger
    private var writeDown: (@Sendable (LibraryEntry.ID) async -> Void)?

    /// Throws when the ledger is there and can't be read: starting without it would ask about every recording again.
    /// `device` is the kind of device this is, for the question about a clash.
    public init(library: LibraryStore, ledgerURL: URL, device: String? = nil) throws {
        self.library = library
        self.ledgerURL = ledgerURL
        self.device = device
        do {
            ledger = try JSONDecoder().decode(Ledger.self, from: Data(contentsOf: ledgerURL))
        } catch CocoaError.fileReadNoSuchFile {
            ledger = Ledger()
        }
    }

    /// `written` is told of every write to the library, this one's own included.
    public func start(written: (@Sendable () -> Void)? = nil) async {
        await library.whenErased { [weak self] id in
            Task {
                await self?.erased(id)
                written?()
            }
        }
        await library.whenWritten(written)
    }

    public func stop() async {
        await library.whenErased(nil)
        await library.whenWritten(nil)
    }

    /// Asked before another device's version comes in, so an app writes down what is still being typed in that entry.
    public func beforeTakingIn(_ handler: (@Sendable (LibraryEntry.ID) async -> Void)?) {
        writeDown = handler
    }

    public var engineState: Data? { ledger.engine }

    public func keep(engineState: Data) throws {
        ledger.engine = engineState
        try save()
    }

    public var account: String? { ledger.account }

    public func keep(account: String) throws {
        ledger.account = account
        try save()
    }

    /// Whether anything of this library is in iCloud as far as this device knows.
    public var hasAgreed: Bool { ledger.lines.values.contains { $0.base != nil } }

    /// What iCloud has and this library doesn't, though nobody erased it here. Empty while the library folder itself is gone.
    public func missing() -> [LibraryEntry.ID] {
        guard FileManager.default.fileExists(atPath: library.libraryURL.path) else { return [] }
        return ledger.lines.filter { $0.value.base != nil && !$0.value.isErasedHere && library.syncStamp(of: $0.key) == nil }.keys.sorted()
    }

    /// For another iCloud account, or an emptied one: nothing is agreed on any more. The library stays as it is.
    public func forget() throws {
        ledger = Ledger()
        try save()
    }

    /// Everything iCloud doesn't have yet.
    public func changes() async throws -> [Change] {
        var changes: [Change] = []
        for entry in await library.list() + library.listDeleted() {
            // One entry that can't be read must not hold up the others.
            guard let line = try? await look(at: entry.id) else { continue }
            guard line.clash == nil, !line.isErasedHere, !(line.isErasedThere && entry.deletedAt != nil) else { continue }
            if line.seen != line.base || line.hasSoundToTell == true { changes.append(.save(entry.id)) }
        }
        changes += ledger.lines.filter(\.value.isErasedHere).keys.sorted().map(Change.delete)
        try save()
        return changes
    }

    /// The version to send, and the mark of the one it follows.
    public func outgoing(_ id: LibraryEntry.ID) async throws -> (recording: SyncedRecording, version: Data?, sound: SyncedSound?) {
        let line = try await look(at: id)
        return (try await library.syncedRecording(of: id, editedAt: line.editedAt, editedOn: line.editedOn), line.version, line.sound)
    }

    public func sent(_ recording: SyncedRecording, sound: SyncedSound? = nil, id: LibraryEntry.ID, version: Data) throws {
        var line = ledger.lines[id] ?? Line()
        line.base = try recording.base
        line.version = version
        line.isErasedThere = false
        if line.sound == sound { line.hasSoundToTell = nil }
        ledger.lines[id] = line
        try save()
    }

    public func deletionSent(_ id: LibraryEntry.ID) throws {
        guard ledger.lines[id]?.isErasedHere == true else { return }
        ledger.lines[id] = nil
        try save()
    }

    /// A version from another device, or the one that stood in the way of a save.
    public func arrived(_ there: SyncedRecording, sound: SyncedSound? = nil, id: LibraryEntry.ID, version: Data) async throws {
        await writeDown?(id)
        var line = ledger.lines[id] ?? Line()
        if line.isErasedHere {
            // Erased here and unchanged there: the deletion is still on its way out.
            guard try there.base.content != line.base?.content else { return }
            line = Line()
        } else if library.syncStamp(of: id) != nil {
            line = try await look(at: id)
        }
        let base = line.base
        let joined = try await library.takeIn(id, editedAt: line.editedAt, editedOn: line.editedOn) { here in
            guard let here else { return .init(stores: there) }
            guard case .joined(let one, let aside) = try SyncJoin.join(base: base, here: here, there: there) else { return .init() }
            return .init(stores: one, keepsAside: aside)
        }
        if let joined {
            line = try agreed(on: there, version: version, holding: joined, sound: sound, id: id)
        } else {
            line.clash = Arrival(recording: there, version: version, sound: sound)
        }
        // Erased while it came in: the deletion stands, now against this version.
        if ledger.lines[id]?.isErasedHere == true {
            line.isErasedHere = true
            line.clash = nil
        }
        ledger.lines[id] = line
        try save()
    }

    /// Another device erased it for good.
    public func deletionArrived(_ id: LibraryEntry.ID) async throws {
        guard let known = ledger.lines[id], !known.isErasedHere, library.syncStamp(of: id) != nil else {
            ledger.lines[id] = nil
            try save()
            return
        }
        var line = try await look(at: id)
        let isUnchanged = line.base != nil && line.seen?.content == line.base?.content
        line.base = nil
        line.version = nil
        line.clash = nil
        // The device that erased it takes the sound out of iCloud. If the recording lives on here, its sound is sent again.
        line.sound = nil
        line.hasSoundToTell = nil
        ledger.lines[id] = line
        if isUnchanged {
            if line.seen?.marks.deletedAt != nil {
                // Off the ledger first: what goes now is no deletion of this device's to send.
                ledger.lines[id] = nil
                try await library.purge(id, onlyIfDeleted: true)
            } else {
                ledger.lines[id]?.isErasedThere = true
                try await library.delete(id)
            }
        }
        try save()
    }

    public func clashes() async -> [Clash] {
        var clashes: [Clash] = []
        for (id, line) in ledger.lines {
            guard let there = line.clash?.recording, let here = try? await library.syncedRecording(of: id, editedAt: line.editedAt, editedOn: line.editedOn) else { continue }
            clashes.append(Clash(id: id, here: here, there: there))
        }
        return clashes.sorted { $0.id > $1.id }
    }

    /// The person's answer. The version not kept goes to Recently Deleted first.
    public func settle(_ id: LibraryEntry.ID, keepsHere: Bool) async throws {
        guard var line = ledger.lines[id], let clash = line.clash else { return }
        let base = line.base
        let there = clash.recording
        let settled = try await library.takeIn(id, editedAt: line.editedAt, editedOn: line.editedOn) { here in
            guard let here else { return .init(stores: there) }
            return .init(
                stores: SyncJoin.settled(base: base, here: here, there: there, keepsHere: keepsHere),
                keepsAside: keepsHere ? there : here
            )
        }
        guard let settled else { return }
        line = try agreed(on: there, version: clash.version, holding: settled, sound: clash.sound, id: id)
        ledger.lines[id] = line
        try save()
    }

    /// Whether the entry still counts as here; the store tells of an erased one a moment later.
    func knows(_ id: LibraryEntry.ID) -> Bool { ledger.lines[id].map { !$0.isErasedHere } ?? false }

    private func agreed(
        on there: SyncedRecording, version: Data, holding held: SyncedRecording, sound: SyncedSound?, id: LibraryEntry.ID
    ) throws -> Line {
        // No stamp: an edit may have landed since, and the next look finds it.
        var line = Line(base: try there.base, version: version, stamp: nil, seen: try held.base, editedAt: held.editedAt, editedOn: held.editedOn)
        // A sound this device has just sent and the other one doesn't know of is still to be told.
        let mine = ledger.lines[id].flatMap { $0.hasSoundToTell == true ? $0.sound : nil }
        line.sound = mine ?? sound
        line.hasSoundToTell = mine == nil || mine == sound ? nil : true
        return line
    }

    // MARK: - Sounds

    /// The entries whose sound iCloud doesn't have, newest first. Only of recordings it has the words of, so a sound is never there alone.
    public func soundsToSend() async -> [LibraryEntry.ID] {
        await library.list().filter { entry in
            guard let line = ledger.lines[entry.id], line.base != nil, line.clash == nil, let own = library.syncedSoundFile(of: entry.id) else { return false }
            return line.sound.map { $0.contentID != own.contentID } ?? true
        }.map(\.id)
    }

    /// Every sound that could be fetched, by its entry.
    public func soundsElsewhere() async -> [LibraryEntry.ID: SyncedSound] {
        Dictionary(uniqueKeysWithValues: await library.list().compactMap { entry in soundElsewhere(for: entry).map { (entry.id, $0) } })
    }

    /// The entries that have no sound here though iCloud does, newest first.
    public func soundsToFetch() async -> [LibraryEntry.ID] {
        await library.list().filter { soundElsewhere(for: $0) != nil }.map(\.id)
    }

    /// The sound to offer for an entry without one. Nil when it was deleted here, or belongs to other words than the entry holds now.
    public func soundElsewhere(for entry: LibraryEntry) -> SyncedSound? {
        guard entry.manifest.audioFilename == nil, entry.manifest.audioDeletedAt == nil, let sound = ledger.lines[entry.id]?.sound, !sound.isRemoved,
              sound.contentID == entry.manifest.contentID else { return nil }
        return sound
    }

    public func soundElsewhere(for id: LibraryEntry.ID) async -> SyncedSound? {
        guard let entry = try? await library.load(id).entry else { return nil }
        return soundElsewhere(for: entry)
    }

    public func soundFile(of id: LibraryEntry.ID) -> (file: URL, contentID: UUID?)? { library.syncedSoundFile(of: id) }

    /// iCloud has the sound: the recording there is to say so, and one it replaces goes.
    public func soundSent(_ sound: SyncedSound, id: LibraryEntry.ID) throws {
        guard var line = ledger.lines[id], !line.isErasedHere else { return try strand(id, contentID: sound.contentID) }
        if let old = line.sound, old.contentID != sound.contentID { addStranded(id, contentID: old.contentID) }
        line.sound = sound
        line.hasSoundToTell = true
        ledger.lines[id] = line
        try save()
    }

    /// Takes a fetched file into the library. False when it isn't wanted there any more.
    public func soundArrived(_ file: URL, _ sound: SyncedSound, id: LibraryEntry.ID) async throws -> Bool {
        try await library.takeIn(sound: file, sound, for: id)
    }

    /// For Delete Audio by hand: the copy in iCloud goes too. The ones on other devices stay.
    public func eraseSound(of id: LibraryEntry.ID) throws {
        guard var line = ledger.lines[id], let sound = line.sound, !sound.isRemoved else { return }
        addStranded(id, contentID: sound.contentID)
        line.sound = sound.removed
        line.hasSoundToTell = true
        ledger.lines[id] = line
        try save()
    }

    public var strandedSounds: [StrandedSound] { ledger.strandedSounds ?? [] }

    public func strandedSoundGone(_ sound: StrandedSound) throws {
        ledger.strandedSounds?.removeAll { $0 == sound }
        try save()
    }

    private func addStranded(_ id: LibraryEntry.ID, contentID: UUID?) {
        let sound = StrandedSound(id: id, contentID: contentID)
        if !strandedSounds.contains(sound) { ledger.strandedSounds = strandedSounds + [sound] }
    }

    private func strand(_ id: LibraryEntry.ID, contentID: UUID?) throws {
        addStranded(id, contentID: contentID)
        try save()
    }

    private func erased(_ id: LibraryEntry.ID) {
        // Never sent, or erased because another device said so: nothing to tell iCloud.
        guard var line = ledger.lines[id] else { return }
        guard line.base != nil else {
            ledger.lines[id] = nil
            try? save()
            return
        }
        line.isErasedHere = true
        line.clash = nil
        if let sound = line.sound { addStranded(id, contentID: sound.contentID) }
        ledger.lines[id] = line
        try? save()
    }

    /// Reads the entry if its files moved since the last look.
    private func look(at id: LibraryEntry.ID) async throws -> Line {
        var line = ledger.lines[id] ?? Line()
        guard let stamp = library.syncStamp(of: id) else { throw LibraryStore.LibraryError.notFound(id) }
        guard line.stamp != stamp.text else { return line }
        let now = try await library.syncedRecording(of: id, editedAt: stamp.date).base
        // What arrived while the file was being read has its own line by now.
        line = ledger.lines[id] ?? line
        if line.seen != now {
            line.seen = now
            line.editedAt = stamp.date
            line.editedOn = device
        }
        line.stamp = stamp.text
        ledger.lines[id] = line
        return line
    }

    private func save() throws {
        try JSONEncoder().encode(ledger).write(to: ledgerURL, options: .atomic)
    }
}
