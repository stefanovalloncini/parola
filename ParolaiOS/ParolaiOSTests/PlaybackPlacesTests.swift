import Foundation
import ParolaCore
import Testing
@testable import Parola

@MainActor
@Suite("Where a recording was left")
struct PlaybackPlacesTests {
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
        let places = PlaybackPlaces(defaults: temporaryDefaults())
        for number in 0...PlaybackPlaces.limit {
            places.keep(60, of: "\(number)", duration: 600, now: Date(timeIntervalSince1970: Double(number == 7 ? 0 : number + 1)))
        }
        #expect(places["7"] == nil && places["0"] == 60 && places["\(PlaybackPlaces.limit)"] == 60)
    }

    @Test("a trim takes the place along with its words")
    func trims() throws {
        let places = PlaybackPlaces(defaults: temporaryDefaults())
        places.keep(300, of: "talk", duration: 600)
        places.trimmed("talk", by: try #require(TrimPlan(removing: [0..<100, 400..<450], duration: 600, sampleRate: 16_000)))
        #expect(places["talk"] == 200)
    }

    /// A player with a minute and a half of sound, and what it tells.
    @MainActor
    private final class Listener {
        let controller = PlaybackController()
        let places = PlaybackPlaces(defaults: temporaryDefaults())
        private(set) var told: [TimeInterval] = []
        private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-places-\(UUID().uuidString)", isDirectory: true)
        private let audio: URL

        init() async throws {
            audio = try TestAudio.writeWav(samples: 90 * 16_000, named: "talk.wav", in: folder)
            controller.placeOf = { [places] in places[$0] }
            controller.onPlace = { [weak self, places] id, time, duration in
                self?.told.append(time)
                places.keep(time, of: id, duration: duration)
            }
            try await open("talk")
        }

        deinit { try? FileManager.default.removeItem(at: folder) }

        func open(_ id: String) async throws {
            controller.load(audioURL: audio, transcript: Fixtures.makeTranscript(), of: id)
            try await pollUntil { self.controller.duration > 0 }
        }

        func seek(to time: TimeInterval) {
            controller.seek(to: time)
            arrive(at: time)
        }

        func arrive(at time: TimeInterval) {
            controller._completeSeekForTest(generation: controller._latestSeekGenerationForTest, time: time)
        }

        func hear(until time: TimeInterval) {
            while controller.currentTime + 1 < time { tick(at: controller.currentTime + 1) }
            tick(at: time)
        }

        func tick(at time: TimeInterval) { controller._simulateObserverTickForTest(time) }
    }

    @Test("a touch elsewhere, and a few seconds heard there, leave the place where it was and offer it")
    func touchElsewhere() async throws {
        let listener = try await Listener()
        listener.places.keep(40, of: "talk", duration: 90)
        listener.controller.stand(at: 40)
        listener.arrive(at: 40)
        #expect(listener.controller.left == nil)

        listener.seek(to: 5)
        #expect(listener.controller.left == 40)
        listener.controller.play()
        listener.hear(until: 14)
        listener.controller.pause()
        #expect(listener.places["talk"] == 40 && listener.controller.left == 40)
        try await listener.open("another")
        #expect(listener.places["talk"] == 40 && listener.told.isEmpty)
    }

    @Test("ten seconds heard make it the place, and so does a stop after them")
    func tenSecondsHeard() async throws {
        let listener = try await Listener()
        listener.places.keep(40, of: "talk", duration: 90)
        listener.seek(to: 5)
        listener.controller.play()
        listener.hear(until: 15)
        #expect(listener.told == [15] && listener.controller.left == nil)
        listener.hear(until: 18)
        listener.controller.pause()
        #expect(listener.told == [15, 18] && listener.places["talk"] == 18)

        listener.controller.play()
        listener.hear(until: 21)
        listener.seek(to: 60)
        #expect(listener.places["talk"] == 21 && listener.controller.left == 21, "the place that was left, to the second")
        listener.seek(to: 21)
        #expect(listener.controller.left == nil)
    }

    @Test("a player still on its way elsewhere has heard nothing of what lies between")
    func slowSeek() async throws {
        let listener = try await Listener()
        listener.places.keep(40, of: "talk", duration: 90)
        listener.controller.play(from: 5)
        // A long seek is given up on, and the player still says where it was.
        listener.controller._releaseHoldForTest(generation: listener.controller._latestSeekGenerationForTest)
        for time in [40.1, 40.2, 5, 5.1] { listener.tick(at: time) }
        listener.controller.pause()
        #expect(listener.told.isEmpty && listener.places["talk"] == 40 && listener.controller.left == 40)
    }

    @Test("one line played alone is no place, however long it is")
    func whatIsNoPlace() async throws {
        let listener = try await Listener()
        listener.places.keep(40, of: "talk", duration: 90)
        listener.controller.play(from: 5, to: 25)
        listener.arrive(at: 5)
        listener.hear(until: 16)
        listener.hear(until: 26)
        #expect(!listener.controller.isPlaying)
        listener.controller.play()
        listener.hear(until: 30)
        listener.controller.pause()
        #expect(listener.told.isEmpty && listener.places["talk"] == 40)
    }

    @Test("heard to its end a recording has no place, and played again it starts a new one")
    func end() async throws {
        let listener = try await Listener()
        listener.places.keep(40, of: "talk", duration: 90)
        listener.controller.stand(at: 40)
        listener.arrive(at: 40)
        listener.controller.play()
        listener.hear(until: 52)
        listener.hear(until: 90)
        listener.controller.pause()
        #expect(listener.places["talk"] == nil)
        listener.controller.play()
        listener.hear(until: 4)
        listener.controller.pause()
        #expect(listener.places["talk"] == nil && listener.controller.left == nil)
    }
}
