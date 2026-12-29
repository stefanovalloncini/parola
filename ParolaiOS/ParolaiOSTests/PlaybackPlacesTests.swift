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

    @Test("only a recording somebody played or moved tells its place, also when another takes its player")
    func tells() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-places-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let audio = try TestAudio.writeWav(samples: 32_000, named: "talk.wav", in: folder)
        let controller = PlaybackController()
        var told: [String: TimeInterval] = [:]
        controller.onPlace = { id, time, _ in told[id] = time }
        controller.load(audioURL: audio, transcript: Fixtures.makeTranscript(), of: "first")
        try await pollUntil { controller.duration > 0 }
        controller.stand(at: 0.5)
        controller.load(audioURL: audio, transcript: Fixtures.makeTranscript(), of: "second")
        #expect(told.isEmpty)
        try await pollUntil { controller.duration > 0 }
        controller.seek(to: 0.3)
        controller._simulateObserverTickForTest(0.3)
        controller.load(audioURL: nil, transcript: Fixtures.makeTranscript(), of: "third")
        #expect(told == ["second": 0.3])
    }
}
