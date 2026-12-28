import CloudKit
import Foundation
import Observation
import ParolaCore
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Sync with the person's iCloud as the apps show it: the switches, how it stands, and the recordings that wait for an answer.
@MainActor
@Observable
final class ICloudSync {
    enum Standing: Equatable {
        case off
        case working
        case upToDate(Date)
        case stopped(CloudSync.Pause)
        case failed(String)
    }

    private(set) var isOn: Bool
    private(set) var carriesSounds: Bool
    private(set) var standing = Standing.off
    private(set) var clashes: [LibrarySync.Clash] = []
    /// The sounds that are in iCloud and not on this device.
    private(set) var soundsElsewhere: [LibraryEntry.ID: SyncedSound] = [:]
    private(set) var soundsOnTheWay: Set<LibraryEntry.ID> = []

    /// Told when recordings came in, so the lists read the library again.
    @ObservationIgnored var libraryArrived: () -> Void = {}
    /// Writes down what is still being typed in an entry, before another device's version of it comes in.
    @ObservationIgnored var writeDown: @MainActor (LibraryEntry.ID) async -> Void = { _ in }
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let ledgerURL: URL
    @ObservationIgnored private let device: String
    @ObservationIgnored private let soundsHere: CloudSync.Sounds
    @ObservationIgnored private let connect: (LibrarySync, @escaping @Sendable () -> Void) -> any LibraryCloud
    @ObservationIgnored private var sync: LibrarySync?
    @ObservationIgnored private var cloud: (any LibraryCloud)?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    private static let lookEvery = Duration.seconds(5 * 60)

    static let onKey = "syncsWithICloud"
    static let soundsKey = "syncsSounds"

    /// The container this build may use, which only a build signed for iCloud names. Asking for one without that right ends the app.
    nonisolated static var container: String? {
        (Bundle.main.object(forInfoDictionaryKey: "ParolaCloudContainer") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// `soundsHere` is what this kind of device does with sounds once they are synced.
    init(
        library: LibraryStore, defaults: UserDefaults, ledgerURL: URL, device: String, soundsHere: CloudSync.Sounds,
        connect: @escaping (LibrarySync, @escaping @Sendable () -> Void) -> any LibraryCloud
    ) {
        self.library = library
        self.defaults = defaults
        self.ledgerURL = ledgerURL
        self.device = device
        self.soundsHere = soundsHere
        self.connect = connect
        isOn = defaults.bool(forKey: Self.onKey)
        carriesSounds = defaults.bool(forKey: Self.soundsKey)
    }

    static func connecting(to container: String) -> (LibrarySync, @escaping @Sendable () -> Void) -> any LibraryCloud {
        { CloudSync(sync: $0, database: CKContainer(identifier: container).privateCloudDatabase, changed: $1) }
    }

    func startIfOn() async {
        guard isOn, cloud == nil else { return }
        standing = .working
        do {
            try FileManager.default.createDirectory(at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let sync = try LibrarySync(library: library, ledgerURL: ledgerURL, device: device)
            let cloud = connect(sync) { [weak self] in
                Task { @MainActor in self?.read() }
            }
            await sync.beforeTakingIn { [weak self] id in await self?.writeDownFirst(id) }
            self.sync = sync
            self.cloud = cloud
            await cloud.setSounds(carriesSounds ? soundsHere : .off)
            try await cloud.start(automatically: true)
            Self.askToBeTold()
            lookNowAndThen()
            await readNow()
        } catch {
            standing = .failed(FailureText.message(for: error))
        }
    }

    /// iCloud's messages reach only an app that asked for them. They are never shown, so the person isn't asked.
    private static func askToBeTold() {
        guard container != nil else { return }
        #if os(macOS)
        NSApplication.shared.registerForRemoteNotifications()
        #else
        UIApplication.shared.registerForRemoteNotifications()
        #endif
    }

    private func lookNowAndThen() {
        looking?.cancel()
        looking = Task { [weak self] in
            while (try? await Task.sleep(for: Self.lookEvery)) != nil { await self?.look() }
        }
    }

    /// For the app coming to the front, too.
    func look() async { await cloud?.look() }

    func turnOn() async {
        isOn = true
        defaults.set(true, forKey: Self.onKey)
        await startIfOn()
    }

    /// Everything stays on this device. The copy in iCloud goes only when asked for, and then for every device.
    func turnOff(deletingCopy: Bool) async throws {
        if deletingCopy { try await cloud?.deleteCopy() } else { await cloud?.stop() }
        isOn = false
        defaults.set(false, forKey: Self.onKey)
        cloud = nil
        sync = nil
        reading?.cancel()
        looking?.cancel()
        standing = .off
        clashes = []
        soundsElsewhere = [:]
    }

    func setCarriesSounds(_ carries: Bool) async {
        carriesSounds = carries
        defaults.set(carries, forKey: Self.soundsKey)
        await cloud?.setSounds(carries ? soundsHere : .off)
        read()
    }

    func startAgain() async {
        standing = .working
        do {
            try await cloud?.startAgain()
            await readNow()
        } catch {
            standing = .failed(FailureText.message(for: error))
        }
    }

    func settle(_ clash: LibrarySync.Clash, keepsHere: Bool) async throws {
        try await sync?.settle(clash.id, keepsHere: keepsHere)
        clashes.removeAll { $0.id == clash.id }
        libraryArrived()
        // Keeping the version that is here writes nothing to the library, which would have told iCloud.
        await cloud?.libraryChanged()
    }

    func fetchSound(of id: LibraryEntry.ID) async throws {
        guard let cloud, soundsOnTheWay.insert(id).inserted else { return }
        defer { soundsOnTheWay.remove(id) }
        if try await cloud.fetchSound(of: id) {
            soundsElsewhere[id] = nil
            libraryArrived()
        }
    }

    /// For Delete Audio by hand.
    func soundDeleted(of id: LibraryEntry.ID) {
        guard let sync, let cloud else { return }
        Task {
            try? await sync.eraseSound(of: id)
            await cloud.moveSounds()
            await cloud.libraryChanged()
        }
    }

    private func writeDownFirst(_ id: LibraryEntry.ID) async { await writeDown(id) }

    private func read() {
        reading?.cancel()
        reading = Task {
            // Events come in bunches while a library arrives.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await readNow()
            libraryArrived()
        }
    }

    private func readNow() async {
        guard let sync, let cloud else { return }
        let (pause, last) = (await cloud.pause, await cloud.lastExchange)
        let (clashes, sounds) = (await sync.clashes(), await sync.soundsElsewhere())
        guard self.cloud != nil else { return }
        self.clashes = clashes
        soundsElsewhere = carriesSounds ? sounds : [:]
        standing = pause.map(Standing.stopped) ?? last.map(Standing.upToDate) ?? .working
    }
}
