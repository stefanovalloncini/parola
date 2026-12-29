import AVFoundation
import Foundation
import ParolaCore
import Testing
@testable import Parola
import ParolaTestSupport

@MainActor
@Suite("Where a recording was left")
struct PlaybackPlacesTests {
    private func places(_ name: String = #function) -> PlaybackPlaces {
        let suite = "PlaybackPlacesTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return PlaybackPlaces(defaults: defaults)
    }

    private static let lines = [
        TranscriptSegment(id: 0, start: 0, end: 5, text: "Good morning."),
        TranscriptSegment(id: 1, start: 6, end: 18, text: "The bell on the east wall."),
        TranscriptSegment(id: 2, start: 24, end: 50, text: "And now the lamp room."),
    ]

    @Test("a place is there after a restart, and the end counts as heard")
    func keeps() {
        let suite = "PlaybackPlacesTests.keeps"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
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
