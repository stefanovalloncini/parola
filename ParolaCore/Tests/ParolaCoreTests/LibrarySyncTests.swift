import AVFoundation
import Foundation
import Testing
@testable import ParolaCore

/// Two libraries on disk and a stand-in for iCloud that refuses a save made against an older version, as CloudKit does.
@Suite("Two libraries in step")
struct LibrarySyncTests {
    private final class Cloud {
        struct Stored { var data: Data; var version: Int; var sound: SyncedSound? }
        var sounds: [LibrarySync.StrandedSound: Data] = [:]
        enum Event { case saved(LibraryEntry.ID), erased(LibraryEntry.ID) }
        var records: [LibraryEntry.ID: Stored] = [:]
        var log: [Event] = []
        private var versions = 0

        func save(_ data: Data, sound: SyncedSound?, id: LibraryEntry.ID, after version: Data?) -> Data? {
            guard version == records[id].map({ Self.mark($0.version) }) else { return nil }
            versions += 1
            records[id] = Stored(data: data, version: versions, sound: sound)
            log.append(.saved(id))
            return Self.mark(versions)
        }

        func erase(_ id: LibraryEntry.ID) {
            if records.removeValue(forKey: id) != nil { log.append(.erased(id)) }
        }

        static func mark(_ version: Int) -> Data { Data("\(version)".utf8) }
    }

    private final class Device {
        let library: LibraryStore
        let sync: LibrarySync
        let root: URL
        var read = 0
        let fetchesSounds: Bool

        init(fetchesSounds: Bool = true) async throws {
            self.fetchesSounds = fetchesSounds
            root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-sync-\(UUID().uuidString)", isDirectory: true)
            let folder = root.appendingPathComponent("Library", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            library = LibraryStore(libraryURL: folder)
            sync = try LibrarySync(library: library, ledgerURL: root.appendingPathComponent("sync.json"))
            await sync.start()
        }

        deinit { try? FileManager.default.removeItem(at: root) }

        func fetch(_ cloud: Cloud) async throws {
            while read < cloud.log.count {
                let event = cloud.log[read]
                read += 1
                switch event {
                case .saved(let id):
                    if let stored = cloud.records[id] { try await take(stored, id: id) }
                case .erased(let id):
                    if cloud.records[id] == nil { try await sync.deletionArrived(id) }
                }
            }
        }

        private func take(_ stored: Cloud.Stored, id: LibraryEntry.ID) async throws {
            try await sync.arrived(LibrarySyncTests.decode(stored.data), sound: stored.sound, id: id, version: Cloud.mark(stored.version))
        }

        func send(_ cloud: Cloud) async throws {
            for change in try await sync.changes() {
                switch change {
                case .save(let id):
                    let out = try await sync.outgoing(id)
                    let data = try LibrarySyncTests.encode(out.recording)
                    if let version = cloud.save(data, sound: out.sound, id: id, after: out.version) {
                        try await sync.sent(out.recording, sound: out.sound, id: id, version: version)
                    } else if let stored = cloud.records[id] {
                        try await take(stored, id: id)
                    } else {
                        // Erased there: the event says so on the next fetch.
                    }
                case .delete(let id):
                    cloud.erase(id)
                    try await sync.deletionSent(id)
                }
            }
        }

        func step(_ cloud: Cloud) async throws {
            try await fetch(cloud)
            try await send(cloud)
            for id in await sync.soundsToSend() {
                guard let own = await sync.soundFile(of: id) else { continue }
                let data = try Data(contentsOf: own.file)
                cloud.sounds[.init(id: id, contentID: own.contentID)] = data
                try await sync.soundSent(SyncedSound(contentID: own.contentID, bytes: data.count, fileExtension: own.file.pathExtension), id: id)
            }
            if fetchesSounds {
                for id in await sync.soundsToFetch() {
                    guard let entry = try? await library.load(id).entry, let sound = await sync.soundElsewhere(for: entry),
                          let data = cloud.sounds[.init(id: id, contentID: sound.contentID)] else { continue }
                    let file = root.appendingPathComponent(UUID().uuidString)
                    try data.write(to: file)
                    #expect(try await sync.soundArrived(file, sound, id: id))
                }
            }
            for sound in await sync.strandedSounds {
                cloud.sounds[sound] = nil
                try await sync.strandedSoundGone(sound)
            }
        }

        func sound(of id: LibraryEntry.ID) async throws -> Data? {
            try await library.load(id).document.audioURL.map { try Data(contentsOf: $0) }
        }

        func add(_ text: String, sound: Data) async throws -> LibraryEntry.ID {
            let file = root.appendingPathComponent("\(UUID().uuidString).wav")
            try sound.write(to: file)
            return try await library.add(transcript: LibrarySyncTests.words(text), audioSource: file, source: .microphone).id
        }

        /// Everything on this device, in the library and in Recently Deleted.
        func texts() async throws -> [LibraryEntry.ID: (text: String, isDeleted: Bool, labels: Set<String>)] {
            var all: [LibraryEntry.ID: (text: String, isDeleted: Bool, labels: Set<String>)] = [:]
            for entry in await library.list() + library.listDeleted() {
                all[entry.id] = (try await library.load(entry.id).document.transcript.text, entry.deletedAt != nil, Set(entry.labels))
            }
            return all
        }

        func add(_ text: String) async throws -> LibraryEntry.ID {
            try await library.add(transcript: LibrarySyncTests.words(text), audioSource: nil, source: .microphone).id
        }

        func erase(_ id: LibraryEntry.ID) async throws {
            try await library.purge(id)
            for _ in 0..<200 where await sync.knows(id) { try await Task.sleep(for: .milliseconds(1)) }
        }
    }

    private static func words(_ text: String) -> Transcript {
        Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 2, text: text)], language: "en", modelName: "base")
    }

    private static func encode(_ recording: SyncedRecording) throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try encoder.encode(recording)
    }

    private static func decode(_ data: Data) throws -> SyncedRecording {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(SyncedRecording.self, from: data)
    }

    private static func settleDown(_ devices: [Device], _ cloud: Cloud) async throws {
        for _ in 0..<4 { for device in devices { try await device.step(cloud) } }
    }

    private static func expectSame(_ one: Device, _ other: Device, _ cloud: Cloud) async throws {
        let (a, b) = (try await one.texts(), try await other.texts())
        #expect(Set(a.keys) == Set(b.keys))
        for (id, mine) in a {
            let theirs = try #require(b[id])
            #expect(mine == theirs, "\(id)")
        }
        #expect(Set(cloud.records.keys) == Set(a.keys))
        for device in [one, other] { #expect(try await device.sync.changes().isEmpty) }
    }

    @Test("a recording made on one device is on the other, with its later edits, and nothing goes back and forth")
    func travels() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(), try await Device())
        let id = try await phone.add("Buy the bread.")
        try await Self.settleDown([phone, mac], cloud)
        try await mac.library.updateTranscript(Self.words("Buy the red."), for: id)
        try await phone.library.setLabels(["Food"], for: id)
        try await Self.settleDown([phone, mac], cloud)
        try await Self.expectSame(phone, mac, cloud)
        #expect(try await phone.texts()[id]?.text == "Buy the red.")
        #expect(try await mac.texts()[id]?.labels == ["Food"])
        let sent = cloud.log.count
        try await Self.settleDown([phone, mac], cloud)
        #expect(cloud.log.count == sent)
    }

    @Test("a clash waits for the answer, and the version not kept is in Recently Deleted on both", arguments: [true, false])
    func clash(keepsHere: Bool) async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(), try await Device())
        let id = try await phone.add("Buy the bread.")
        try await Self.settleDown([phone, mac], cloud)
        try await phone.library.updateTranscript(Self.words("From the phone."), for: id)
        try await mac.library.updateTranscript(Self.words("From the Mac."), for: id)
        try await phone.step(cloud)
        try await mac.step(cloud)
        let clash = try #require(await mac.sync.clashes().first)
        #expect(clash.here.transcript.text == "From the Mac." && clash.there.transcript.text == "From the phone.")
        #expect(try await mac.texts()[id]?.text == "From the Mac.", "nothing changes before the answer")

        try await mac.sync.settle(id, keepsHere: keepsHere)
        try await Self.settleDown([phone, mac], cloud)
        try await Self.expectSame(phone, mac, cloud)
        let all = try await phone.texts()
        #expect(all[id]?.text == (keepsHere ? "From the Mac." : "From the phone."))
        #expect(all.values.contains { $0.isDeleted && $0.text == (keepsHere ? "From the phone." : "From the Mac.") })
        #expect(await mac.sync.clashes().isEmpty)
    }

    @Test("erasing for good reaches the other device's Recently Deleted, not further")
    func erasing() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(), try await Device())
        let id = try await phone.add("Buy the bread.")
        try await Self.settleDown([phone, mac], cloud)
        try await phone.erase(id)
        try await Self.settleDown([phone, mac], cloud)
        #expect(try await mac.texts()[id]?.isDeleted == true)
        #expect(cloud.records.isEmpty, "what was erased is not sent again")
        try await mac.library.restore(id)
        try await Self.settleDown([phone, mac], cloud)
        try await Self.expectSame(phone, mac, cloud)
        #expect(try await phone.texts()[id]?.isDeleted == false, "put back on the Mac, it is back on both")
    }

    @Test("a library that has gone missing erases nothing in iCloud or on the other device")
    func missingLibrary() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(), try await Device())
        for index in 0..<3 { _ = try await phone.add("Recording \(index).") }
        try await Self.settleDown([phone, mac], cloud)
        let folder = mac.library.libraryURL
        try FileManager.default.removeItem(at: folder)
        await mac.library.dropCaches()
        try await Self.settleDown([phone, mac], cloud)
        #expect(cloud.records.count == 3)
        #expect(try await phone.texts().count == 3)
    }

    @Test("a take's sound follows its words; a phone is only told of it, and Delete Audio by hand empties iCloud but no other device")
    func sounds() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(fetchesSounds: false), try await Device())
        let (take, talk) = (Data(repeating: 1, count: 900), Data(repeating: 2, count: 700))
        let onPhone = try await phone.add("From the phone.", sound: take)
        let onMac = try await mac.add("From the Mac.", sound: talk)
        try await Self.settleDown([phone, mac], cloud)
        #expect(try await mac.sound(of: onPhone) == take)
        #expect(try await phone.sound(of: onMac) == nil)
        let entry = try await phone.library.load(onMac).entry
        #expect(await phone.sync.soundElsewhere(for: entry)?.bytes == 700)

        try await phone.library.deleteAudio(of: onPhone)
        try await phone.sync.eraseSound(of: onPhone)
        try await Self.settleDown([phone, mac], cloud)
        #expect(cloud.sounds.keys.map(\.id) == [onMac])
        #expect(try await mac.sound(of: onPhone) == take)
        #expect(await phone.sync.soundsToFetch() == [onMac], "what was deleted here is not offered again")
        try await mac.erase(onMac)
        try await Self.settleDown([phone, mac], cloud)
        #expect(cloud.sounds.isEmpty)
    }

    @Test("a take made smaller after it was sent isn't sent again, and nothing changes elsewhere")
    func soundMadeSmaller() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(fetchesSounds: false), try await Device())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("parola-smaller-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: file) }
        do {
            let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1))
            let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 80_000))
            buffer.frameLength = 80_000
            for i in 0..<80_000 { try #require(buffer.floatChannelData)[0][i] = 0.3 * sin(Float(i) * 0.05) }
            try AVAudioFile(forWriting: file, settings: format.settings).write(from: buffer)
        }
        let samples = try Data(contentsOf: file)
        let take = try await phone.add("From the phone.", sound: samples)
        try await Self.settleDown([phone, mac], cloud)

        #expect(try await phone.library.compressAudio(of: take))
        #expect(await phone.sync.soundsToSend().isEmpty)
        #expect(try await phone.sync.changes().isEmpty)
        try await phone.library.removeReplacedAudio(of: take)
        try await Self.settleDown([phone, mac], cloud)
        #expect(try await mac.sound(of: take) == samples)
        #expect(try await phone.library.load(take).document.audioURL?.lastPathComponent == "audio.m4a")
    }

    @Test("an edit typed while another device's words come in never overwrites them: it is asked about, or kept in Recently Deleted")
    func typedMeanwhile() async throws {
        let (cloud, phone, mac) = (Cloud(), try await Device(), try await Device())
        let id = try await phone.add("Buy the bread.")
        try await Self.settleDown([phone, mac], cloud)
        // Written down in time: both changed, so the person is asked.
        let library = mac.library
        await mac.sync.beforeTakingIn { [library] taken in try? await library.updateTranscript(Self.words("Typed on the Mac."), for: taken) }
        try await phone.library.updateTranscript(Self.words("From the phone."), for: id)
        try await phone.step(cloud)
        try await mac.fetch(cloud)
        #expect(await mac.sync.clashes().map(\.here.transcript.text) == ["Typed on the Mac."])
        await mac.sync.beforeTakingIn(nil)
        try await mac.sync.settle(id, keepsHere: false)

        // Too late: the page was loaded before, and its save comes after.
        let page = ContentStamp(nil, syncTurn: library.syncTurn(of: id))
        try await phone.library.updateTranscript(Self.words("From the phone again."), for: id)
        try await phone.step(cloud)
        try await mac.fetch(cloud)
        let late = Self.words("Typed too late.")
        await #expect(throws: LibraryStore.LibraryError.self) { try await library.updateTranscript(late, for: id, expectingContent: page) }
        try await library.keepAside(late, of: id)
        let all = try await mac.texts()
        #expect(all[id]?.text == "From the phone again.")
        #expect(all.values.contains { $0.isDeleted && $0.text == "Typed too late." })
        let now = ContentStamp(nil, syncTurn: library.syncTurn(of: id))
        try await library.updateTranscript(Self.words("Typed in the new words."), for: id, expectingContent: now)
    }

    @Test("a version trimmed on the other device takes over, and the whole sound goes to Recently Deleted with its words")
    func trimmedElsewhere() async throws {
        let device = try await Device()
        let audio = device.root.appendingPathComponent("take.wav")
        try Data(repeating: 7, count: 4000).write(to: audio)
        let entry = try await device.library.add(transcript: Self.words("Hello. The part that stays."), audioSource: audio, source: .microphone)
        let trimmed = try await device.library.takeIn(entry.id, editedAt: Date()) { here in
            var manifest = try #require(here).manifest
            manifest.contentID = UUID()
            return .init(stores: SyncedRecording(manifest: manifest, transcript: Self.words("The part that stays."), editedAt: Date()))
        }
        #expect(trimmed != nil)
        let now = try await device.library.load(entry.id)
        #expect(now.document.transcript.text == "The part that stays." && now.document.audioURL == nil)
        let kept = try #require(await device.library.listDeleted().first)
        let whole = try await device.library.load(kept.id).document
        #expect(whole.transcript.text == "Hello. The part that stays.")
        #expect(try Data(contentsOf: #require(whole.audioURL)).count == 4000)
    }

    @Test("two devices used at random end up the same, and no words are lost but the ones erased by hand", arguments: 0..<20)
    func random(seed: UInt64) async throws {
        var random = Seeded(state: seed &+ 7)
        let (cloud, one, two) = (Cloud(), try await Device(), try await Device())
        let devices = [one, two]
        var written: [String: LibraryEntry.ID] = [:]
        var replaced = Set<String>()
        var sounds: [LibraryEntry.ID: Data] = [:]
        for turn in 0..<40 {
            let device = devices.randomElement(using: &random)!
            let ids = try await device.texts()
            let some = ids.keys.sorted().randomElement(using: &random)
            switch Int.random(in: 0...9, using: &random) {
            case 0, 1:
                let text = "New \(turn)."
                let id = Bool.random(using: &random) ? try await device.add(text) : try await device.add(text, sound: Data(text.utf8))
                written[text] = id
                if try await device.sound(of: id) != nil { sounds[id] = Data(text.utf8) }
            case 2, 3:
                guard let some, ids[some]?.isDeleted == false else { continue }
                replaced.insert(ids[some]!.text)
                written["Edit \(turn)."] = some
                try await device.library.updateTranscript(Self.words("Edit \(turn)."), for: some)
            case 4: if let some { try await device.library.setLabels(Array(ids[some]!.labels) + ["L\(turn)"], for: some) }
            case 5: if let some, ids[some]?.isDeleted == false { try await device.library.delete(some) }
            case 6: if let some, ids[some]?.isDeleted == true { try await device.library.restore(some) }
            default:
                try await device.step(cloud)
                for clash in await device.sync.clashes() {
                    try await device.sync.settle(clash.id, keepsHere: Bool.random(using: &random))
                }
            }
        }
        for _ in 0..<6 {
            try await Self.settleDown(devices, cloud)
            for device in devices { for clash in await device.sync.clashes() { try await device.sync.settle(clash.id, keepsHere: true) } }
        }
        try await Self.expectSame(one, two, cloud)
        let left = Set(try await one.texts().values.map(\.text))
        for text in written.keys where !replaced.contains(text) { #expect(left.contains(text), "\(text) is gone") }
        for device in devices {
            for entry in await device.library.list() { #expect(try await device.sound(of: entry.id) == sounds[entry.id], "the sound of \(entry.id)") }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state ^ (state >> 31)) &* 0x9E37_79B9_7F4A_7C15
        }
    }
}
