import CoreML
import Foundation
import Testing
@testable import ParolaCore

@Suite("Whispers too large for the Neural Engine of an M1, M2 or M3")
struct NeuralEngineLimitTests {
    @Test("the limit holds for those chips, from macOS 27 on", arguments: [
        ("Apple M1", 27, true), ("Apple M2 Pro", 27, true), ("Apple M3 Ultra", 28, true),
        ("Apple M3", 26, false), ("Apple M4", 27, false), ("Apple M5 Max", 27, false), ("Apple M10", 27, false), ("", 27, false),
    ])
    func whereItApplies(chip: String, version: Int, applies: Bool) {
        #expect(NeuralEngineLimit.applies(chip: chip, macOS: version) == applies)
    }

    @Test("only the part that is too large leaves the Neural Engine")
    func onlyTheLargePart() throws {
        let turbo = try #require(NeuralEngineLimit.options(encoderBytes: 1_270_000_000, decoderBytes: 340_000_000))
        #expect(turbo.audioEncoderCompute == .cpuAndGPU)
        #expect(turbo.textDecoderCompute == .cpuAndNeuralEngine)
        let large = try #require(NeuralEngineLimit.options(encoderBytes: 1_270_000_000, decoderBytes: 1_810_000_000))
        #expect(large.textDecoderCompute == .cpuAndGPU)
        #expect(NeuralEngineLimit.options(encoderBytes: 430_000_000, decoderBytes: 200_000_000) == nil)
    }

    @Test("a part is weighed by its file, and one that isn't there weighs nothing")
    func weights() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("limit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let encoder = folder.appendingPathComponent("AudioEncoder.mlmodelc/weights")
        try FileManager.default.createDirectory(at: encoder, withIntermediateDirectories: true)
        try Data(count: 1_234).write(to: encoder.appendingPathComponent("weight.bin"))
        #expect(NeuralEngineLimit.weight(of: "AudioEncoder", in: folder) == 1_234)
        #expect(NeuralEngineLimit.weight(of: "TextDecoder", in: folder) == 0)
    }
}
