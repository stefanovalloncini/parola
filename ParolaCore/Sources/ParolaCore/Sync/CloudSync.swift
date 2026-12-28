import CloudKit
import Foundation

/// The library in the person's own iCloud. Apple's engine decides when to send and fetch and tries again after a failure; ``LibrarySync`` decides what.
public actor CloudSync: CKSyncEngineDelegate {
    /// Why nothing goes back and forth until the person has a say. The library here stays whole in every case.
    public enum Pause: Equatable, Sendable {
        case signedOut
        case otherAccount
        /// The recordings in iCloud were deleted, from its settings or another device.
        case emptied
        case full
    }

    public private(set) var pause: Pause?
    /// Recordings a newer Parola wrote, or that came damaged. They stay in iCloud as they are.
    public private(set) var unreadable: Set<LibraryEntry.ID> = []

    private let sync: LibrarySync
    private let database: CKDatabase
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-sync-\(UUID().uuidString)", isDirectory: true)
    private let changed: @Sendable () -> Void
    private var engine: CKSyncEngine?
    private var underway: [LibraryEntry.ID: SyncedRecording] = [:]

    /// `changed` is told when the library, the clashes or the pause may read differently.
    public init(sync: LibrarySync, database: CKDatabase, changed: @escaping @Sendable () -> Void) {
        self.sync = sync
        self.database = database
        self.changed = changed
    }

    /// `automatically` off, nothing is sent or fetched but by ``syncNow()``.
    public func start(automatically: Bool = true) async throws {
        await sync.start()
        let state = await sync.engineState.flatMap { try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: $0) }
        var configuration = CKSyncEngine.Configuration(database: database, stateSerialization: state, delegate: self)
        configuration.automaticallySync = automatically
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        if state == nil { engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedRecord.zoneID))]) }
        await libraryChanged()
        await fetchMissing()
    }

    public func stop() async {
        await engine?.cancelOperations()
        engine = nil
        await sync.stop()
        try? FileManager.default.removeItem(at: folder)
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

    // MARK: - CKSyncEngineDelegate

    public func nextRecordZoneChangeBatch(
        _ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine
    ) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard pause == nil else { return nil }
        let pending = syncEngine.state.pendingRecordZoneChanges.filter { context.options.scope.contains($0) }
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: pending) { recordID in
            if let record = await self.outgoing(recordID.recordName) { return record }
            syncEngine.state.remove(pendingRecordZoneChanges: [.saveRecord(recordID)])
            return nil
        }
    }

    public func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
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
            changed()
        case .sentRecordZoneChanges(let sent):
            await took(sent)
        case .sentDatabaseChanges, .willFetchChanges, .willFetchRecordZoneChanges, .didFetchRecordZoneChanges, .didFetchChanges,
             .willSendChanges, .didSendChanges:
            break
        @unknown default:
            break
        }
    }

    // MARK: -

    private func outgoing(_ id: LibraryEntry.ID) async -> CKRecord? {
        guard let out = try? await sync.outgoing(id),
              let record = try? SyncedRecord.record(for: out.recording, id: id, version: out.version, folder: folder) else { return nil }
        underway[id] = out.recording
        return record
    }

    private func take(_ record: CKRecord) async {
        let id = record.recordID.recordName
        do {
            try await sync.arrived(SyncedRecord.recording(from: record), id: id, version: SyncedRecord.version(of: record))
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
            guard let recording = underway.removeValue(forKey: id) else { continue }
            try? await sync.sent(recording, id: id, version: SyncedRecord.version(of: record))
        }
        for id in sent.deletedRecordIDs { try? await sync.deletionSent(id.recordName) }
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
