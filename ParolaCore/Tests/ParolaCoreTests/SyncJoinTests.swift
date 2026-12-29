import Foundation
import Testing
@testable import ParolaCore

@Suite("Joining two versions of a recording")
struct SyncJoinTests {
    private static let start = Date(timeIntervalSince1970: 1_800_000_000)

    private static func recording(_ words: String = "Buy the bread.", at minutes: Double = 0, _ edit: (inout ParolaDocument.Manifest) -> Void = { _ in }) -> SyncedRecording {
        var manifest = ParolaDocument.Manifest(createdAt: start, originalAudioName: "take.m4a", modelName: "base", language: "en")
        edit(&manifest)
        let transcript = Transcript(segments: [TranscriptSegment(id: 0, start: 0, end: 2, text: words)], language: "en", modelName: "base")
        return SyncedRecording(manifest: manifest, transcript: transcript, editedAt: start.addingTimeInterval(minutes * 60))
    }

    private static func joined(_ base: SyncedRecording?, _ here: SyncedRecording, _ there: SyncedRecording) throws -> SyncedRecording? {
        guard case .joined(let one, _) = try SyncJoin.join(base: base?.base, here: here, there: there) else { return nil }
        return one
    }

    @Test("the side that changed goes in by itself, also when the other device's clock runs ahead")
    func oneSideChanged() throws {
        let base = Self.recording(at: 500)
        let corrected = Self.recording("Buy the red.", at: 1)
        #expect(try Self.joined(base, corrected, base)?.transcript == corrected.transcript)
        #expect(try Self.joined(base, base, corrected)?.transcript == corrected.transcript)
    }

    @Test("words, a title or a note changed on both sides are asked about, never settled")
    func bothWrote() throws {
        let base = Self.recording()
        let words = Self.recording("Buy the red.", at: 1)
        let title = Self.recording(at: 2) { $0.title = "Shopping" }
        let note = Self.recording(at: 3) { $0.segmentNotes = ["0": "ask Anna"] }
        for (here, there) in [(words, title), (title, note), (note, words)] {
            #expect(try SyncJoin.join(base: base.base, here: here, there: there) == .clash)
        }
        #expect(try SyncJoin.join(base: nil, here: base, there: words) == .clash, "two versions that never agreed")
        #expect(try Self.joined(base, words, words) != nil, "the same change on both sides is no clash")
    }

    @Test("a pin, a folder and labels from both sides come together, with the words of the side that wrote")
    func marksJoin() throws {
        let folder = UUID()
        let base = Self.recording { $0.labels = ["Work", "Old"] }
        let here = Self.recording("Buy the red.", at: 1) { $0.labels = ["Work", "Old", "Food"]; $0.pinned = true }
        let there = Self.recording(at: 2) { $0.labels = ["work", "Home"]; $0.folderID = folder }
        let one = try #require(try Self.joined(base, here, there))
        #expect(one.manifest.labels == ["Work", "Food", "Home"], "\"work\" is the same label")
        #expect(one.manifest.pinned && one.manifest.folderID == folder)
        #expect(one.transcript == here.transcript)
    }

    @Test("a deletion arrives, but not over what somebody wrote meanwhile")
    func deletion() throws {
        let base = Self.recording()
        let deleted = Self.recording(at: 5) { $0.deletedAt = Self.start.addingTimeInterval(300) }
        let written = Self.recording("Buy the red.", at: 1)
        #expect(try Self.joined(base, base, deleted)?.manifest.deletedAt != nil)
        #expect(try Self.joined(deleted, deleted, base)?.manifest.deletedAt == nil, "put back on the other device")
        for one in [try Self.joined(base, written, deleted), try Self.joined(base, deleted, written)] {
            #expect(one?.manifest.deletedAt == nil && one?.transcript == written.transcript)
        }
        #expect(try Self.joined(nil, base, deleted)?.manifest.deletedAt == nil, "never agreed on before, so it lives")
    }

    @Test("words changed on both sides are kept aside where a deletion decides between them")
    func deletedAndWritten() throws {
        let base = Self.recording()
        let deleted = Self.recording("Gone soon.", at: 5) { $0.deletedAt = Self.start.addingTimeInterval(300) }
        let deletedToo = Self.recording("Gone too.", at: 6) { $0.deletedAt = Self.start.addingTimeInterval(360) }
        let written = Self.recording("Buy the red.", at: 1)
        for (here, there, kept, aside) in [(deleted, written, written, deleted), (written, deleted, written, deleted), (deleted, deletedToo, deletedToo, deleted)] {
            guard case .joined(let one, let other) = try SyncJoin.join(base: base.base, here: here, there: there) else {
                Issue.record("asked about a deleted recording")
                continue
            }
            #expect(one.transcript == kept.transcript && other?.transcript == aside.transcript)
        }
    }

    @Test("deleted on both devices, the words that changed stay, however late the other one was touched")
    func deletedOnBoth() throws {
        let base = Self.recording()
        let touched = Self.recording(at: 9) { $0.deletedAt = Self.start.addingTimeInterval(540) }
        let written = Self.recording("Buy the red.", at: 1) { $0.deletedAt = Self.start.addingTimeInterval(60) }
        #expect(try Self.joined(base, touched, written)?.transcript == written.transcript)
        #expect(try Self.joined(base, written, touched)?.transcript == written.transcript)
    }

    @Test("favorites stay with the lines they were set on")
    func favorites() throws {
        let base = Self.recording()
        let starred = Self.recording(at: 1) { $0.favoriteSegments = [0] }
        #expect(try Self.joined(base, starred, base)?.manifest.favoriteSegments == [0])
        var newLines = Self.recording("Again, in two lines.", at: 2)
        newLines = SyncedRecording(
            manifest: newLines.manifest,
            transcript: Transcript(segments: [4, 5].map { TranscriptSegment(id: $0, start: 0, end: 1, text: "line") }, language: "en", modelName: "small"),
            editedAt: newLines.editedAt
        )
        #expect(try Self.joined(base, starred, newLines)?.manifest.favoriteSegments == [])
    }

    @Test("what belongs to one device is not sent, and is still there after another device's version comes in")
    func ownThingsStay() throws {
        var own = ParolaDocument.Manifest(originalAudioName: "take.m4a", modelName: "base", language: "en")
        own.audioFilename = "audio.m4a"
        own.lastOpenedAt = Self.start
        var transcript = Transcript(segments: [], language: "en", modelName: "base")
        transcript.sourceURL = URL(fileURLWithPath: "/Users/someone/take.m4a")
        let sent = SyncedRecording(manifest: own, transcript: transcript, editedAt: Self.start)
        #expect(sent.manifest.audioFilename == nil && sent.manifest.lastOpenedAt == nil && sent.transcript.sourceURL == nil)
        let stored = Self.recording().manifest(keepingOwnOf: own)
        #expect(stored.audioFilename == "audio.m4a" && stored.lastOpenedAt == Self.start)
    }

    @Test("why a device couldn't write a text stays there, is no reason to ask, and goes once a text comes from another")
    func failureStaysHome() throws {
        let failed = Self.recording { $0.modelName = ""; $0.transcriptionFailure = "No room for the model." }
        let plain = Self.recording { $0.modelName = "" }
        #expect(failed == plain)
        var own = plain.manifest
        own.transcriptionFailure = "No room for the model."
        #expect(plain.manifest(keepingOwnOf: own).transcriptionFailure == "No room for the model.")
        #expect(Self.recording { $0.modelName = "tiny" }.manifest(keepingOwnOf: own).transcriptionFailure == nil)
    }

    @Test("two devices that edit at random agree in the end, and every line written is in a version somebody was shown", arguments: 0..<40)
    func devicesAgree(seed: UInt64) throws {
        var random = Seeded(state: seed &+ 1)
        var cloud = Self.recording()
        var devices = [(mine: cloud, base: try cloud.base), (mine: cloud, base: try cloud.base)]
        var clock = 1.0
        var latest = "Buy the bread."
        var labels = Set<String>()
        func sync(_ index: Int) throws {
            var one: SyncedRecording
            switch try SyncJoin.join(base: devices[index].base, here: devices[index].mine, there: cloud) {
            case .joined(let version, _): one = version
            case .clash:
                let texts = [devices[index].mine, cloud].map(\.transcript.text)
                #expect(texts.contains(latest), "the newest words are in one of the two versions to pick from")
                one = SyncJoin.settled(base: devices[index].base, here: devices[index].mine, there: cloud, keepsHere: Bool.random(using: &random))
                latest = one.transcript.text
            }
            cloud = one
            devices[index] = (one, try one.base)
        }
        for _ in 0..<30 {
            clock += 1
            let index = Int.random(in: 0...1, using: &random)
            switch Int.random(in: 0...4, using: &random) {
            case 0:
                latest = "Version \(clock)."
                let old = devices[index].mine.manifest.labels
                devices[index].mine = Self.recording(latest, at: clock) { $0.labels = old }
                try sync(index)
            case 1:
                let (text, old, new) = (devices[index].mine.transcript.text, devices[index].mine.manifest.labels, "L\(Int(clock))")
                devices[index].mine = Self.recording(text, at: clock) { $0.labels = old + [new] }
                labels.insert(new)
            default: try sync(index)
            }
        }
        for index in [0, 1, 0] { try sync(index) }
        #expect(devices[0].mine == cloud && devices[1].mine == cloud)
        #expect(cloud.transcript.text == latest)
        #expect(Set(cloud.manifest.labels) == labels && cloud.manifest.labels.count == labels.count)
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state ^ (state >> 31)) &* 0x9E37_79B9_7F4A_7C15
        }
    }
}
