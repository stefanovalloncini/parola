import Foundation
@testable import Parola
import ParolaCore
import Testing

/// iCloud as the test says it stands.
private actor StandInCloud: LibraryCloud {
    var pause: CloudSync.Pause?
    var lastExchange: Date?
    private(set) var calls: [String] = []
    private var changed: @Sendable () -> Void = {}

    func set(pause: CloudSync.Pause?, last: Date?) {
        self.pause = pause
        lastExchange = last
        changed()
    }

    func whenChanged(_ handler: @escaping @Sendable () -> Void) { changed = handler }
    func start(automatically: Bool) async throws { calls.append("start") }
    func stop() async { calls.append("stop") }
    func libraryChanged() async { calls.append("library changed") }
    func look() async {}
    func startAgain() async throws {
        calls.append("start again")
        pause = nil
    }
    func deleteCopy() async throws { calls.append("delete copy") }
    func setSounds(_ sounds: CloudSync.Sounds) async { calls.append("sounds \(sounds)") }
    func moveSounds() async {}
    func fetchSound(of id: LibraryEntry.ID) async throws -> Bool { true }
}

@Suite("Sync as the app shows it")
@MainActor
struct ICloudSyncTests {
    private func make(defaults: UserDefaults = temporaryDefaults()) -> (ICloudSync, StandInCloud, LibraryStore, URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-icloud-\(UUID().uuidString)", isDirectory: true)
        let library = LibraryStore(libraryURL: root.appendingPathComponent("Library", isDirectory: true))
        let cloud = StandInCloud()
        let sync = ICloudSync(
            library: library, defaults: defaults, ledgerURL: root.appendingPathComponent("Sync/ledger.json"), device: "iPhone", soundsHere: .onRequest
        ) { _, changed in
            Task { await cloud.whenChanged(changed) }
            return cloud
        }
        return (sync, cloud, library, root)
    }

    @Test("off until switched on, then on again at the next launch; switching off leaves iCloud alone unless its copy is to go", arguments: [false, true])
    func switches(deletes: Bool) async throws {
        let defaults = temporaryDefaults()
        let (sync, cloud, _, root) = make(defaults: defaults)
        defer { try? FileManager.default.removeItem(at: root) }
        await sync.startIfOn()
        #expect(!sync.isOn && sync.standing == .off)
        #expect(await cloud.calls.isEmpty)
        await sync.turnOn()
        #expect(sync.standing == .working)
        #expect(await cloud.calls == ["sounds off", "start"], "audio has a switch of its own")
        #expect(make(defaults: defaults).0.isOn)
        try await sync.turnOff(deletingCopy: deletes)
        #expect(await cloud.calls.last == (deletes ? "delete copy" : "stop"))
        #expect(!sync.isOn && sync.standing == .off)
        #expect(!make(defaults: defaults).0.isOn)
    }

    @Test("a stop is shown with its reason until the person starts it again")
    func stops() async throws {
        let (sync, cloud, _, root) = make()
        defer { try? FileManager.default.removeItem(at: root) }
        var reads = 0
        sync.libraryArrived = { reads += 1 }
        await sync.turnOn()
        let now = Date()
        await cloud.set(pause: nil, last: now)
        try await pollUntil { sync.standing == .upToDate(now) }
        #expect(reads > 0)
        await cloud.set(pause: .emptied, last: now)
        try await pollUntil { sync.standing == .stopped(.emptied) }
        await sync.startAgain()
        #expect(sync.standing == .upToDate(now))
        #expect(await cloud.calls.last == "start again")
    }
}
