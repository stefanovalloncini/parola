import SwiftUI
import Testing
@testable import Parola
import ParolaCore

@Suite("A sound that fills as its text is written")
@MainActor
struct SoundFillTests {
    @Test("the colour goes as far as the part, from none of the bars to all", arguments: [(0.0, 0), (0.24, 2), (0.5, 5), (1.0, 10)])
    func fills(part: Double, bars: Int) {
        let colors = SoundFill.colors(count: 10, part: part, ink: .audio)
        #expect(colors.count == 10 && colors.filter { $0 == SoundInk.audio.full }.count == bars)
        #expect(Array(colors.prefix(bars)) == Array(repeating: SoundInk.audio.full, count: bars))
        #expect(SoundFill.colors(count: 0, part: part, ink: .audio).isEmpty)
    }

    @Test("the part written never goes back: not when the reading ends, nor in the checks after it")
    func written() {
        let progress = FileRunProgress()
        #expect(progress.written == 0)
        progress.enter(.preparingAudio)
        #expect(progress.written == 0)
        progress.enter(.transcribing)
        progress.read(0.4)
        #expect(progress.written == 0.4)
        progress.enter(.checkingSignOffs)
        #expect(progress.written == 1)
        progress.enter(.checkingLanguages)
        #expect(progress.written == 1)
        progress.clear()
        #expect(progress.written == 0)
    }

    @Test("nothing is being written while somebody is asked about the model, and a recording told to wait does", .timeLimit(.minutes(1)))
    func asked() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("parola-asked-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let gate = CellularDownloadGate(path: MeteredPath(), isInstalled: { _ in false })
        let model = AppModel(libraryURL: folder, defaults: temporaryDefaults(), downloadGate: gate)
        gate.fetchOnWiFi = { _ in }
        let audio = try TestAudio.writeWav(samples: 16_000, named: "\(UUID().uuidString).wav")
        let id = try await model.library.add(transcript: Transcript(segments: [], language: "auto", modelName: ""), audioSource: audio, source: .microphone).id
        async let run = model.coordinator.transcribeEntry(id, audio: audio, replacing: model.library.edits(of: id))
        try await pollUntil { gate.pending != nil }
        #expect(model.coordinator.transcribingEntryID == id)
        #expect(model.writingEntryID == nil && model.textWork(on: id) == nil)
        gate.reply(.onWiFi)
        _ = try await run
        #expect(model.textWork(on: id) == .waiting)
    }
}
