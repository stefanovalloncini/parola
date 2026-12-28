import Foundation

/// The library's side of sync: what an entry sends, and the one step in which another device's version comes in.
extension LibraryStore {
    /// What to store of an entry, and a version to keep beside it, in Recently Deleted, before the entry changes.
    struct SyncDecision: Sendable {
        var stores: SyncedRecording?
        var keepsAside: SyncedRecording?
    }

    func whenErased(_ handler: (@Sendable (LibraryEntry.ID) -> Void)?) {
        didErase = handler
    }

    func whenWritten(_ handler: (@Sendable () -> Void)?) {
        didWrite = handler
    }

    /// How often another device's version took the place of the words here since the app started. Read it before the entry is loaded and give it back
    /// with the save (`ContentStamp`): a save made from words that were replaced meanwhile is refused.
    public nonisolated func syncTurn(of id: LibraryEntry.ID) -> Int {
        syncTurns.withLock { $0[id, default: 0] }
    }

    /// For an edit whose words were replaced before it could be saved: it goes to Recently Deleted as a version of its own.
    @discardableResult
    public func keepAside(_ transcript: Transcript, of id: LibraryEntry.ID) throws -> LibraryEntry {
        let manifest = try makeEntry(bundleURL: bundle(id)).manifest
        return try createAside(SyncedRecording(manifest: manifest, transcript: transcript, editedAt: Date()))
    }

    /// Moves whenever something is written to the entry; nil when it isn't here.
    nonisolated func syncStamp(of id: LibraryEntry.ID) -> (text: String, date: Date)? {
        guard let url = try? bundle(id) else { return nil }
        var parts: [String] = []
        var latest = Date.distantPast
        for name in ["manifest.json", "transcript.json"] {
            let file = URL(fileURLWithPath: url.appendingPathComponent(name).path)
            guard let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]), let date = values.contentModificationDate else { return nil }
            parts.append("\(Int(date.timeIntervalSince1970 * 1_000_000))-\(values.fileSize ?? 0)")
            latest = max(latest, date)
        }
        return (parts.joined(separator: "/"), latest)
    }

    func syncedRecording(of id: LibraryEntry.ID, editedAt: Date, editedOn: String? = nil) async throws -> SyncedRecording {
        let bundleURL = try bundle(id)
        guard FileManager.default.fileExists(atPath: bundleURL.path) else { throw LibraryError.notFound(id) }
        let document = try await offActorThrowingIO { try ParolaDocument.read(at: bundleURL) }
        return SyncedRecording(manifest: document.manifest, transcript: document.transcript, editedAt: editedAt, editedOn: editedOn)
    }

    /// Reads the entry, lets `decide` say what becomes of it, and writes that. An edit made meanwhile is read again rather than overwritten.
    /// `decide` gets nil when the entry isn't here. Returns what the entry holds afterwards, nil when it was left as it is.
    func takeIn(
        _ id: LibraryEntry.ID, editedAt: Date, editedOn: String? = nil, _ decide: @Sendable (SyncedRecording?) throws -> SyncDecision
    ) async throws -> SyncedRecording? {
        guard !id.isEmpty, !id.hasPrefix(".") else { throw LibraryError.notFound(id) }
        let bundleURL = try bundle(id)
        await beginMutation(of: id)
        defer { endMutation(of: id) }
        while true {
            guard FileManager.default.fileExists(atPath: bundleURL.path) else {
                guard let new = try decide(nil).stores else { return nil }
                try await create(new, as: id)
                return new
            }
            let stamp = syncStamp(of: id)?.text
            let document = try await offActorThrowingIO { try ParolaDocument.read(at: bundleURL) }
            // From here to the write nothing is suspended, so nobody else writes in between.
            guard stamp != nil, stamp == syncStamp(of: id)?.text else {
                try Task.checkCancellation()
                continue
            }
            let here = SyncedRecording(manifest: document.manifest, transcript: document.transcript, editedAt: editedAt, editedOn: editedOn)
            let decision = try decide(here)
            guard let stored = decision.stores else { return nil }
            // The sound here belongs to the words here: where a trimmed version takes their place, both go to Recently Deleted.
            let leavesSound = document.audioURL != nil && !stored.hasSound(of: document.manifest)
            if let aside = decision.keepsAside, !(leavesSound && aside == here) { try createAside(aside) }
            if leavesSound { try createAside(here, copying: document.audioURL) }
            guard stored != here else { return stored }
            if stored.transcript != here.transcript {
                syncTurns.withLock { $0[id, default: 0] += 1 }
                var transcript = stored.transcript
                transcript.sourceURL = transcript.sourceURL ?? document.transcript.sourceURL
                try ParolaDocument.replaceTranscript(with: transcript, at: bundleURL)
            }
            cachedLoaded.remove(id)
            do {
                try ParolaDocument.updateManifest(at: bundleURL) { $0 = stored.manifest(keepingOwnOf: $0) }
            } catch {
                invalidateListCaches()
                throw error
            }
            if leavesSound { Self.removeMedia(in: bundleURL) }
            await show(try recacheEntry(at: bundleURL), transcript: stored.transcript)
            return stored
        }
    }

    private func create(_ recording: SyncedRecording, as id: LibraryEntry.ID) async throws {
        let bundleURL = try write(recording, as: id)
        await show(try recacheEntry(at: bundleURL), transcript: recording.transcript)
    }

    @discardableResult
    private func createAside(_ recording: SyncedRecording, copying audio: URL? = nil) throws -> LibraryEntry {
        var manifest = recording.manifest
        manifest.deletedAt = Date()
        let aside = SyncedRecording(manifest: manifest, transcript: recording.transcript, editedAt: recording.editedAt)
        return try recacheEntry(at: write(aside, copying: audio, as: uniqueEntryName(at: manifest.createdAt)))
    }

    private func write(_ recording: SyncedRecording, copying audio: URL? = nil, as id: LibraryEntry.ID) throws -> URL {
        let bundleURL = try bundle(id)
        let before = Self.folderStamp(of: libraryURL)
        try ParolaDocument.create(manifest: recording.manifest, transcript: recording.transcript, copying: audio, at: bundleURL)
        bundleNames?.insert(bundleURL.lastPathComponent)
        adoptFolderStamp(ifUnchangedFrom: before)
        return bundleURL
    }

    private func show(_ entry: LibraryEntry, transcript: Transcript) async {
        if entry.deletedAt == nil {
            await indexEntry(entry, transcript: transcript)
        } else {
            await deindexEntry(id: entry.id)
        }
    }
}
