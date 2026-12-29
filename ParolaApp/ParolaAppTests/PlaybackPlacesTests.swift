import AVFoundation
import Foundation
import ParolaCore
import Testing
@testable import Parola
import ParolaTestSupport

@MainActor
@Suite("Where a recording was left")
struct PlaybackPlacesTests {
    private func places() -> PlaybackPlaces { PlaybackPlaces(defaults: temporaryDefaults()) }

    private static let lines = [
        TranscriptSegment(id: 0, start: 0, end: 5, text: "Good morning."),
        TranscriptSegment(id: 1, start: 6, end: 18, text: "The bell on the east wall."),
        TranscriptSegment(id: 2, start: 24, end: 50, text: "And now the lamp room."),
    ]

    @Test("a place is there after a restart, and the end counts as heard")
    func keeps() {
        let defaults = temporaryDefaults()
        let places = PlaybackPlaces(defaults: defaults)
        places.keep(751, of: "lecture", duration: 4325)
        #expect(PlaybackPlaces(defaults: defaults)["lecture"] == 751)
        places.keep(4300, of: "lecture", duration: 4325)
        #expect(PlaybackPlaces(defaults: defaults)["lecture"] == nil)
    }

    @Test("of more than two hundred, the one left longest ago goes")
    func newest() {
        let places = places()
        for number in 0...PlaybackPlaces.limit {
            places.keep(60, of: "\(number)", duration: 600, now: Date(timeIntervalSince1970: Double(number == 7 ? 0 : number + 1)))
        }
        #expect(places["7"] == nil && places["0"] == 60 && places["\(PlaybackPlaces.limit)"] == 60)
    }

    @Test("a trim takes the place along with its words")
    func trims() throws {
        let places = places()
        places.keep(300, of: "talk", duration: 600)
        places.trimmed("talk", by: try #require(TrimPlan(removing: [0..<100, 400..<450], duration: 600, sampleRate: 16_000)))
        #expect(places["talk"] == 200)
    }

    @Test("a recording somebody moved in opens again with its player there, and one only opened or searched tells nothing")
    func tells() async throws {
        let audio = try TrimEntryTests.wav(seconds: 60)
        defer { try? FileManager.default.removeItem(at: audio) }
        let playback = TranscriptPlayback()
        playback.playableCopy = { _ in nil }
        playback.places = places()
        playback.segments = Self.lines

        playback.install(url: audio, of: "first")
        await waitUntil { playback.player?.currentItem?.status == .readyToPlay }
        playback.stand(at: 7)
        playback.install(url: audio, of: "second")
        #expect(playback.places?["first"] == nil)
        await waitUntil { playback.player?.currentItem?.status == .readyToPlay }
        playback.seek(to: 20)
        #expect(playback.places?["second"] == 20)

        playback.tearDown()
        playback.resetPosition()
        #expect(playback.lineID == nil)
        playback.install(url: audio, of: "second")
        #expect(playback.currentTime == 20 && playback.standsWhereLeft)
        // In the pause after a line, the line before it is where the page goes on.
        #expect(playback.currentSegmentID == nil && playback.lineID == 1)
        playback.goOn()
        #expect(!playback.standsWhereLeft && playback.currentTime == 20)
        playback.tearDown()
        #expect(playback.places?["second"] == 20)
    }

    @Test("the line a recording was left at is no command's target until somebody goes there: Delete then changes nothing")
    func unseenLineIsNoTarget() async throws {
        let audio = try TrimEntryTests.wav(seconds: 60)
        defer { try? FileManager.default.removeItem(at: audio) }
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("places-target"))
        let words = Transcript(segments: Self.lines, language: "en", modelName: "stub", durationSeconds: 60)
        let entry = try await model.library.add(transcript: words, audioSource: audio, title: "Lamp room")
        await model.refreshLibraryAndWait()
        model.playback.places?.keep(25, of: entry.id, duration: 60)

        func open() async throws {
            _ = try await model.openEntry(entry.id)
            await waitUntil { model.player?.currentItem?.status == .readyToPlay }
            // What the player reports as it loads.
            model.playback.tick(to: 25)
        }
        try await open()
        #expect(model.playback.standsWhereLeft && model.playback.lineID == 2)
        #expect(model.currentSegmentID == nil && model.currentWordID == nil)
        #expect(!model.hasCurrentSegment && model.focusedSegmentIDForCommands == nil && model.favoriteTargetSegmentID == nil)
        model.deleteFocusedSegment()
        model.splitFocusedSegment()
        model.mergeFocusedSegmentWithNext()
        model.editFocusedSegment()
        #expect(model.transcript?.segments == Self.lines && model.pendingSegmentEditID == nil)

        model.playback.goOn()
        #expect(model.currentSegmentID == 2 && model.focusedSegmentIDForCommands == 2)

        model.clearLoadedEntry()
        try await open()
        #expect(model.currentSegmentID == nil)
        model.player?.isMuted = true
        model.playback.play()
        #expect(model.currentSegmentID == 2 && !model.playback.standsWhereLeft)
        model.playback.pauseIfPlaying()
    }

    @Test("a file played from a copy goes on where the recording was left")
    func throughACopy() async throws {
        let audio = try TrimEntryTests.wav(seconds: 60), copy = try TrimEntryTests.wav(seconds: 60)
        defer { [audio, copy].forEach { try? FileManager.default.removeItem(at: $0) } }
        let playback = TranscriptPlayback()
        playback.playableCopy = { _ in copy }
        playback.places = places()
        playback.places?.keep(20, of: "talk", duration: 60)
        playback.segments = Self.lines
        playback.install(url: audio, of: "talk")
        await waitUntil { playback.playingCopy != nil && playback.player?.currentItem?.status == .readyToPlay }
        await waitUntil { abs((playback.player?.currentTime().seconds ?? 0) - 20) < 0.1 }
        #expect(playback.playingCopy != nil)
        #expect(abs((playback.player?.currentTime().seconds ?? 0) - 20) < 0.1)
        #expect(playback.currentTime == 20 && playback.standsWhereLeft)
    }

    @Test("a trim of the open recording, and its undo, leave no place from the other length")
    func trimWhileOpen() async throws {
        let audio = try TrimEntryTests.wav(seconds: 60)
        defer { try? FileManager.default.removeItem(at: audio) }
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("places-trim-open"))
        let words = Transcript(segments: Self.lines, language: "en", modelName: "stub", durationSeconds: 60)
        let entry = try await model.library.add(transcript: words, audioSource: audio, title: "Lamp room")
        await model.refreshLibraryAndWait()
        let places = try #require(model.playback.places)
        places.keep(25, of: entry.id, duration: 60)
        _ = try await model.openEntry(entry.id)
        await waitUntil { model.player?.currentItem?.status == .readyToPlay }

        _ = try await model.trimAudio(of: entry.id, removing: [6..<18])
        #expect(places[entry.id] == 13 && model.currentTimeSeconds == 13)
        // Nobody went there yet, so it still waits.
        #expect(model.playback.standsWhereLeft && model.currentSegmentID == nil)

        await waitUntil { model.player?.currentItem?.status == .readyToPlay }
        model.player?.isMuted = true
        model.playback.play()
        #expect(await model.restoreOriginal(of: entry.id))
        #expect(places[entry.id] == nil && model.currentTimeSeconds == 0 && !model.playback.hasPlace)
        model.clearLoadedEntry()
        #expect(places[entry.id] == nil)
    }

    @Test("a recording trimmed in the library goes on at the same words, and its original starts from the top")
    func trimInTheLibrary() async throws {
        let audio = try TrimEntryTests.wav(seconds: 60)
        defer { try? FileManager.default.removeItem(at: audio) }
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("places-trim"))
        let words = Transcript(segments: Self.lines, language: "en", modelName: "stub", durationSeconds: 60)
        let entry = try await model.library.add(transcript: words, audioSource: audio, title: "Lamp room")
        await model.refreshLibraryAndWait()
        let places = try #require(model.playback.places)
        places.keep(25, of: entry.id, duration: 60)

        _ = try await model.trimAudio(of: entry.id, removing: [6..<18])
        #expect(places[entry.id] == 13)
        _ = try await model.openEntry(entry.id)
        #expect(model.currentTimeSeconds == 13 && model.playback.standsWhereLeft)

        #expect(await model.restoreOriginal(of: entry.id))
        #expect(places[entry.id] == nil)
        #expect(model.currentTimeSeconds == 0 && !model.playback.hasPlace)
    }

    @Test("Find puts an untouched player at its match, and leaves one that waits where the recording was left")
    func find() async throws {
        let playback = TranscriptPlayback()
        playback.playableCopy = { _ in nil }
        playback.places = places()
        playback.segments = Self.lines
        let audio = URL(fileURLWithPath: "/tmp/PlaybackPlacesTests.m4a")
        playback.install(url: audio, of: "talk")
        playback.select(2)
        #expect(playback.currentTime == 24 && playback.currentSegmentID == 2)

        playback.places?.keep(8, of: "talk", duration: 60)
        playback.resetPosition()
        playback.install(url: audio, of: "talk")
        playback.select(2)
        #expect(playback.currentTime == 8 && playback.currentSegmentID == 2 && playback.lineID == 1)
    }

    @Test("the capsule shows for a line off the page: scrolled away from while it plays, or waiting")
    func capsule() {
        let page = CGSize(width: 600, height: 400), below = CGRect(x: 0, y: 900, width: 600, height: 20), onPage = CGRect(x: 0, y: 90, width: 600, height: 20)
        func shows(hasPlace: Bool = true, plays: Bool, follows: Bool = true, atEnd: Bool = false, _ line: CGRect?) -> Bool {
            ReadingFollowRules.goOnShows(hasPlace: hasPlace, isPlaying: plays, isFollowing: follows, isAtEnd: atEnd, sentence: line, viewport: page)
        }
        #expect(shows(plays: false, below) && shows(plays: false, nil))
        #expect(shows(plays: true, follows: false, below) && !shows(plays: true, below))
        #expect(!shows(plays: false, onPage) && !shows(plays: true, follows: false, onPage))
        #expect(!shows(hasPlace: false, plays: false, nil) && !shows(plays: false, atEnd: true, below))
    }
}
