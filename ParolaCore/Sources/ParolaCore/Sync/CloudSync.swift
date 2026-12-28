import CloudKit
import Foundation

/// Where a library is kept in step with, as the apps use it.
public protocol LibraryCloud: Sendable {
    var pause: CloudSync.Pause? { get async }
    var lastExchange: Date? { get async }
    func start(automatically: Bool) async throws
    func stop() async
    func libraryChanged() async
    func look() async
    func startAgain() async throws
    func deleteCopy() async throws
    func setSounds(_ sounds: CloudSync.Sounds) async
    func moveSounds() async
    func fetchSound(of id: LibraryEntry.ID) async throws -> Bool
}

/// The library in the person's own iCloud. Apple's engine decides when to send and fetch and tries again after a failure; ``LibrarySync`` decides what.
public actor CloudSync: CKSyncEngineDelegate, LibraryCloud {
    /// Why nothing goes back and forth until the person has a say. The library here stays whole in every case.
    public enum Pause: Equatable, Sendable {
        case signedOut
        case otherAccount
        /// The recordings in iCloud were deleted, from its settings or another device.
        case emptied
        case full
    }

    public enum Sounds: Equatable, Sendable {
        case off
        /// This device sends its sounds and fetches one when asked, as an iPhone does, which couldn't hold them all.
        case onRequest
        case all
    }

    public private(set) var pause: Pause?
    public private(set) var sounds = Sounds.off
    /// When iCloud and this library last had nothing left to tell each other.
    public private(set) var lastExchange: Date?
    /// Recordings a newer Parola wrote, or that came damaged. They stay in iCloud as they are.
    public private(set) var unreadable: Set<LibraryEntry.ID> = []

    private let sync: LibrarySync
    private let database: CKDatabase
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-sync-\(UUID().uuidString)", isDirectory: true)
    private let changed: @Sendable () -> Void
    private var engine: CKSyncEngine?
    private var underway: [LibraryEntry.ID: (recording: SyncedRecording, sound: SyncedSound?)] = [:]
    private var soundsUnderway: Task<Void, Never>?
    private var hasSoundZone = false
    private var isAutomatic = true
    private var written: Task<Void, Never>?
    private var lookedUntil: CKServerChangeToken?

    /// `changed` is told when the library, the clashes or the pause may read differently.
    public init(sync: LibrarySync, database: CKDatabase, changed: @escaping @Sendable () -> Void) {
        self.sync = sync
        self.database = database
        self.changed = changed
    }

    /// `automatically` off, nothing is sent or fetched but by ``syncNow()``.
    public func start(automatically: Bool = true) async throws {
        isAutomatic = automatically
        await sync.start { [weak self] in
            Task { await self?.libraryWritten() }
        }
        await makeEngine(automatically: automatically)
        await libraryChanged()
        await fetchMissing()
    }

    /// Goes on from what the last engine wrote down.
    @discardableResult
    private func makeEngine(automatically: Bool) async -> CKSyncEngine {
        let state = await sync.engineState.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        var configuration = CKSyncEngine.Configuration(database: database, stateSerialization: state, delegate: self)
        configuration.automaticallySync = automatically
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        if state == nil { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedRecord.zoneID))]) }
        return engine
    }

    /// After a stop, on the person's word. Nothing counts as agreed on any more, so everything here goes to iCloud and what is there comes in, unless iCloud was only full.
    public func startAgain() async throws {
        guard let reason = pause else { return }
        pause = nil
        if reason != .full, reason != .signedOut {
            let automatically = isAutomatic
            await engine?.cancelOperations()
            engine = nil
            hasSoundZone = false
            try await sync.forget()
            try await start(automatically: automatically)
        }
        await libraryChanged()
        moveSounds()
        changed()
    }

    /// Takes everything of this library out of iCloud. The other devices keep what they have and stop.
    public func deleteCopy() async throws {
        await stop()
        for zoneID in [SyncedRecord.zoneID, SyncedRecord.soundZoneID] {
            do {
                try await database.deleteRecordZone(withID: zoneID)
            } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
                // Gone already.
            }
        }
        try await sync.forget()
    }

    public func stop() async {
        soundsUnderway?.cancel()
        await soundsUnderway?.value
        await engine?.cancelOperations()
        engine = nil
        await sync.stop()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Writes come in bunches, so they wait for each other for a moment.
    private func libraryWritten() {
        guard isAutomatic, written == nil else { return }
        written = Task {
            try? await Task.sleep(for: .seconds(1))
            written = nil
            await libraryChanged()
            moveSounds()
        }
    }

    /// Something was written to the library: what is new goes on the engine's list.
    public func libraryChanged() async {
        guard let engine, pause == nil, let changes = try? await sync.changes() else { return }
        engine.state.add(pendingRecordZoneChanges: changes.map { change in
            switch change {
            case .save(let id): .saveRecord(SyncedRecord.recordID(for: id))
            case .delete(let id): .deleteRecord(SyncedRecord.recordID(for: id))
            }
        })
    }

    public func syncNow() async throws {
        guard let engine, pause == nil else { return }
        await libraryChanged()
        try await engine.fetchChanges()
        do {
            try await engine.sendChanges()
        } catch let error as CKError where error.code == .partialFailure {
            // What stood in the way of single records came as an event and is dealt with there.
        }
    }

    /// Asks iCloud whether something changed. It sends word by itself, but the system may let that wait or lose it, and an engine that
    /// syncs automatically fetches nothing it hasn't had word of. One that doesn't fetches when told to, so it takes over for that long.
    public func look() async {
        guard let engine, isAutomatic, pause == nil, soundsUnderway == nil, engine.state.pendingRecordZoneChanges.isEmpty else { return }
        do {
            var changed = false
            var more = true
            while more {
                let news = try await database.databaseChanges(since: lookedUntil)
                changed = changed || news.modifications.contains { $0.zoneID == SyncedRecord.zoneID } || !news.deletions.isEmpty
                lookedUntil = news.changeToken
                more = news.moreComing
            }
            guard changed, self.engine === engine, engine.state.pendingRecordZoneChanges.isEmpty else { return }
            await engine.cancelOperations()
            let fetching = await makeEngine(automatically: false)
            let outcome: Result<Void, any Error>
            do { outcome = .success(try await fetching.fetchChanges()) } catch { outcome = .failure(error) }
            if self.engine === fetching { await makeEngine(automatically: true) }
            try outcome.get()
        } catch let error as CKError where error.code == .changeTokenExpired {
            lookedUntil = nil
        } catch {
            ParolaLog.notice(.library, "looking for changes in iCloud failed", [.error: .error(error)])
        }
    }

    // MARK: - Sounds

    public func setSounds(_ sounds: Sounds) {
        self.sounds = sounds
        moveSounds()
    }

    /// Sends the sounds iCloud doesn't have and fetches the ones wanted here, one after another. What fails is tried again at the next change.
    public func moveSounds() {
        guard sounds != .off, pause == nil, engine != nil, soundsUnderway == nil else { return }
        soundsUnderway = Task {
            await clearStrandedSounds()
            for id in await sync.soundsToSend() where await !sendSound(of: id) { break }
            if sounds == .all {
                for id in await sync.soundsToFetch() where !Task.isCancelled { _ = try? await fetchSound(of: id) }
            }
            soundsUnderway = nil
            await libraryChanged()
        }
    }

    /// Waits for the sounds on their way now.
    public func soundsSettled() async { await soundsUnderway?.value }

    /// Fetches one sound into the library. False when it isn't wanted there any more.
    public func fetchSound(of id: LibraryEntry.ID) async throws -> Bool {
        guard let sound = await sync.soundElsewhere(for: id) else { return false }
        let record = try await database.record(for: SyncedRecord.soundRecordID(for: id, contentID: sound.contentID))
        guard let file = (record["file"] as? CKAsset)?.fileURL else { throw SyncedRecord.Unreadable(reason: .damaged) }
        // CloudKit keeps its download and may clear it at any time, so the library gets a copy.
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: copy) }
        try FileManager.default.copyItem(at: file, to: copy)
        let isIn = try await sync.soundArrived(copy, sound, id: id)
        if isIn { changed() }
        return isIn
    }

    /// False when there is no point in trying the next one now.
    private func sendSound(of id: LibraryEntry.ID) async -> Bool {
        guard !Task.isCancelled, let own = await sync.soundFile(of: id) else { return !Task.isCancelled }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let packed = try await SoundPacking.pack(own.file, into: folder)
            defer { try? FileManager.default.removeItem(at: packed) }
            if !hasSoundZone {
                _ = try await database.save(CKRecordZone(zoneID: SyncedRecord.soundZoneID))
                hasSoundZone = true
            }
            let record = SyncedRecord.soundRecord(for: id, contentID: own.contentID, file: packed)
            let (saved, _) = try await database.modifyRecords(saving: [record], deleting: [], savePolicy: .allKeys)
            _ = try saved[record.recordID]?.get()
            let bytes = (try? FileManager.default.attributesOfItem(atPath: packed.path)[.size] as? Int) ?? 0
            try await sync.soundSent(SyncedSound(contentID: own.contentID, bytes: bytes, fileExtension: packed.pathExtension), id: id)
            await libraryChanged()
            changed()
            return true
        } catch let error as CKError {
            if error.code == .quotaExceeded { hold(.full) }
            if error.code == .zoneNotFound || error.code == .userDeletedZone { hasSoundZone = false }
            return false
        } catch {
            // One file that can't be read doesn't hold up the others.
            ParolaLog.error(.library, "a sound could not be sent", [.error: .error(error)])
            return !Task.isCancelled
        }
    }

    private func clearStrandedSounds() async {
        for sound in await sync.strandedSounds {
            do {
                let recordID = SyncedRecord.soundRecordID(for: sound.id, contentID: sound.contentID)
                let (_, deleted) = try await database.modifyRecords(saving: [], deleting: [recordID])
                _ = try deleted[recordID]?.get()
            } catch let error as CKError where [.unknownItem, .zoneNotFound, .userDeletedZone].contains(error.code) {
                // Gone already.
            } catch {
                continue
            }
            try? await sync.strandedSoundGone(sound)
        }
    }

    // MARK: - CKSyncEngineDelegate

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard pause == nil, syncEngine === engine else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            if let record = await self.outgoing(recordID.recordName) { return record }
            syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            return nil
        }
    }

    public func nextFetchChangesOptions(
        _ context: CKSyncEngine.FetchChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.FetchChangesOptions {
        var options = context.options
        if case .all = options.scope { options.scope = .allExcluding([SyncedRecord.soundZoneID]) }
        return options
    }

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        // One that was replaced may still have something to say, and its state is an old one.
        guard syncEngine === engine else { return }
        switch event {
        case .stateUpdate(let update):
            if let state = try? JSONEncoder().encode(update.stateSerialization) { try? await sync.keep(engineState: state) }
        case .accountChange(let change):
            await accountChanged(change.changeType)
        case .fetchedDatabaseChanges(let changes):
            // A device new to iCloud also hears of a copy that was deleted before its time.
            if changes.deletions.contains(where: { $0.zoneID == SyncedRecord.zoneID }), await sync.hasAgreed { hold(.emptied) }
        case .fetchedRecordZoneChanges(let changes):
            for modification in changes.modifications { await take(modification.record) }
            for deletion in changes.deletions { try? await sync.deletionArrived(deletion.recordID.recordName) }
            await libraryChanged()
            moveSounds()
            changed()
        case .sentRecordZoneChanges(let sent):
            await took(sent)
        case .didFetchChanges, .didSendChanges:
            if pause == nil, syncEngine.state.pendingRecordZoneChanges.isEmpty {
                lastExchange = Date()
                changed()
            }
        case .sentDatabaseChanges, .willFetchChanges, .willFetchRecordZoneChanges, .didFetchRecordZoneChanges, .willSendChanges:
            break
        @unknown default:
            break
        }
    }

    // MARK: -

    private func outgoing(_ id: LibraryEntry.ID) async -> CKRecord? {
        guard let out = try? await sync.outgoing(id),
              let record = try? SyncedRecord.record(for: out.recording, sound: out.sound, id: id, version: out.version, folder: folder) else { return nil }
        underway[id] = (out.recording, out.sound)
        return record
    }

    private func take(_ record: CKRecord) async {
        let id = record.recordID.recordName
        do {
            try await sync.arrived(
                SyncedRecord.recording(from: record), sound: SyncedRecord.sound(from: record), id: id, version: SyncedRecord.version(of: record)
            )
            unreadable.remove(id)
        } catch is SyncedRecord.Unreadable {
            unreadable.insert(id)
        } catch {
            ParolaLog.error(.library, "a synced recording could not be stored", [.error: .error(error)])
        }
    }

    private func took(_ sent: CKSyncEngine.Event.SentRecordZoneChanges) async {
        for record in sent.savedRecords {
            let id = record.recordID.recordName
            removeFile(of: record)
            guard let out = underway.removeValue(forKey: id) else { continue }
            try? await sync.sent(out.recording, sound: out.sound, id: id, version: SyncedRecord.version(of: record))
        }
        for id in sent.deletedRecordIDs { try? await sync.deletionSent(id.recordName) }
        if !sent.savedRecords.isEmpty || !sent.deletedRecordIDs.isEmpty { moveSounds() }
        for (id, error) in sent.failedRecordDeletes where error.code == .unknownItem { try? await sync.deletionSent(id.recordName) }
        for failure in sent.failedRecordSaves {
            let id = failure.record.recordID.recordName
            underway[id] = nil
            removeFile(of: failure.record)
            switch failure.error.code {
            case .serverRecordChanged:
                // The error names the version in the way, but its words aren't downloaded with it.
                if let record = try? await database.record(for: failure.record.recordID) { await take(record) }
            case .unknownItem:
                try? await sync.deletionArrived(id)
            case .zoneNotFound, .userDeletedZone:
                hold(.emptied)
            case .quotaExceeded:
                hold(.full)
            default:
                // Without a network and the like the engine tries again by itself.
                break
            }
        }
        await libraryChanged()
        changed()
    }

    private func accountChanged(_ change: CKSyncEngine.Event.AccountChange.ChangeType) async {
        switch change {
        case .signIn(let user), .switchAccounts(_, let user):
            let known = await sync.account
            guard known == nil || known == user.recordName else { return hold(.otherAccount) }
            try? await sync.keep(account: user.recordName)
            if pause == .signedOut { pause = nil }
            // The engine starts from nothing after a change of account.
            engine?.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedRecord.zoneID))])
            await libraryChanged()
        case .signOut:
            hold(.signedOut)
        @unknown default:
            break
        }
        changed()
    }

    private func fetchMissing() async {
        for id in await sync.missing() {
            if let record = try? await database.record(for: SyncedRecord.recordID(for: id)) { await take(record) }
        }
    }

    private func hold(_ reason: Pause) {
        pause = reason
        changed()
    }

    private func removeFile(of record: CKRecord) {
        guard let file = (record["words"] as? CKAsset)?.fileURL, file.path.hasPrefix(folder.path) else { return }
        try? FileManager.default.removeItem(at: file)
    }
}
