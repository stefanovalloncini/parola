import Foundation
import Observation
import ParolaCore

/// What sync reads and calls on the rest of the app, each an existing member of `AppModel`.
@MainActor
protocol ICloudHost: AnyObject {
    var selectedEntryID: LibraryEntry.ID? { get }
    var pendingTranscriptSaveTask: Task<Void, Never>? { get }
    var exportNotice: ExportNotice? { get set }
    @discardableResult
    func flushPendingTranscriptSave() async -> Bool
    func cancelAndDrainPendingTranscriptSave() -> UnsavedTranscript?
    func installStoredTranscript(_ stored: Transcript, keepingUndo: Bool)
    func refreshLibrary()
}

extension AppModel: ICloudHost {}

/// Sync on the Mac: the switches and the state are ``ICloudSync``'s, and this keeps the open transcript out of its way.
/// The open transcript is saved whole, so an edit must never be saved over words another device sent since it was read.
@MainActor
@Observable
final class ICloudController {
    /// Nil in a build that isn't signed for iCloud.
    let sync: ICloudSync?
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private weak var host: (any ICloudHost)?
    /// How often sync had replaced an entry's words when it was last read for the page.
    @ObservationIgnored private var readTurns: [LibraryEntry.ID: Int] = [:]
    @ObservationIgnored private var lastKept: Transcript?

    init(library: LibraryStore, sync: ICloudSync?) {
        self.library = library
        self.sync = sync
    }

    static func make(for bootstrap: AppBootstrap, library: LibraryStore, defaults: UserDefaults) -> ICloudController {
        guard bootstrap.mode == .normal, let container = ICloudSync.container else { return ICloudController(library: library, sync: nil) }
        return ICloudController(library: library, sync: ICloudSync(
            library: library, defaults: defaults,
            ledgerURL: URL.applicationSupportDirectory.appending(path: "Parola/Sync/ledger.json"), device: "Mac", soundsHere: .all,
            connect: ICloudSync.connecting(to: container)
        ))
    }

    func connect(to host: any ICloudHost) {
        self.host = host
        sync?.writeDown = { [weak self] id in
            guard let host = self?.host, host.selectedEntryID == id else { return }
            await host.flushPendingTranscriptSave()
        }
        sync?.libraryArrived = { [weak self] in
            self?.host?.refreshLibrary()
            Task { await self?.readOpenEntryAgain() }
        }
    }

    /// Called right before an entry is read for the page.
    func willRead(_ id: LibraryEntry.ID) {
        readTurns[id] = library.syncTurn(of: id)
    }

    /// Goes with a save, for the library to refuse one made from words that were replaced since. An entry that was never read here was made here.
    func readTurn(of id: LibraryEntry.ID) -> Int { readTurns[id, default: 0] }

    /// Shows what another device sent of the open entry. An edit that wasn't saved in time goes to Recently Deleted.
    func readOpenEntryAgain() async {
        while let host, let id = host.selectedEntryID, library.syncTurn(of: id) != readTurn(of: id) {
            if let unsaved = host.cancelAndDrainPendingTranscriptSave() { await keepAside(unsaved.transcript, of: id) }
            let turn = library.syncTurn(of: id)
            guard let loaded = try? await library.load(id), host.selectedEntryID == id else { return }
            // Something was typed while it was read.
            guard host.pendingTranscriptSaveTask == nil else { continue }
            readTurns[id] = turn
            host.installStoredTranscript(loaded.document.transcript, keepingUndo: false)
        }
    }

    /// A save the library refused because of sync. False when the refusal had another reason.
    func keepIfReplaced(_ transcript: Transcript?, of id: LibraryEntry.ID) -> Bool {
        guard let transcript, library.syncTurn(of: id) != readTurn(of: id) else { return false }
        Task {
            await keepAside(transcript, of: id)
            await readOpenEntryAgain()
        }
        return true
    }

    private func keepAside(_ transcript: Transcript, of id: LibraryEntry.ID) async {
        // The page and the save that was waiting can both hand over the same edit.
        guard lastKept != transcript else { return }
        lastKept = transcript
        do {
            try await library.keepAside(transcript, of: id)
            host?.exportNotice = ExportNotice(
                message: String(localized: "This recording was changed on another device while you were writing. Your version is in Recently Deleted."),
                failures: [], folder: nil, tone: .info
            )
            host?.refreshLibrary()
        } catch {
            lastKept = nil
            ParolaLog.error(.library, "an edit replaced by sync could not be kept", [.error: .error(error)])
        }
    }
}
