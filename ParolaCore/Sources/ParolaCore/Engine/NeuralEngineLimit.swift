import CoreML
import Foundation
@preconcurrency import WhisperKit

/// From macOS 27 on, an M1, M2 or M3 asked for the Neural Engine runs a model part of over 1 GB on the processor without saying so
/// (FB26029651, https://github.com/argmaxinc/argmax-oss-swift/releases/tag/v1.2.0). Such a part goes to the GPU.
enum NeuralEngineLimit {
    static let largestPart = 1_000_000_000

    static func applies(chip: String, macOS version: Int) -> Bool {
        version >= 27 && ["Apple M1", "Apple M2", "Apple M3"].contains { chip == $0 || chip.hasPrefix($0 + " ") }
    }

    /// Nil when every part of the Whisper in `folder` fits, so WhisperKit's own choice stands.
    static func options(forModelIn folder: URL) -> ModelComputeOptions? {
        #if os(macOS)
        guard applies(chip: thisChip, macOS: ProcessInfo.processInfo.operatingSystemVersion.majorVersion) else { return nil }
        return options(encoderBytes: weight(of: "AudioEncoder", in: folder), decoderBytes: weight(of: "TextDecoder", in: folder))
        #else
        return nil
        #endif
    }

    static func options(encoderBytes: Int, decoderBytes: Int) -> ModelComputeOptions? {
        guard max(encoderBytes, decoderBytes) > largestPart else { return nil }
        return ModelComputeOptions(
            audioEncoderCompute: encoderBytes > largestPart ? .cpuAndGPU : .cpuAndNeuralEngine,
            textDecoderCompute: decoderBytes > largestPart ? .cpuAndGPU : .cpuAndNeuralEngine
        )
    }

    static func weight(of part: String, in folder: URL) -> Int {
        let file = folder.appendingPathComponent("\(part).mlmodelc/weights/weight.bin")
        return (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
    }

    #if os(macOS)
    private static let thisChip: String = {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0 else { return "" }
        var name = [UInt8](repeating: 0, count: size)
        guard sysctlbyname("machdep.cpu.brand_string", &name, &size, nil, 0) == 0 else { return "" }
        return String(decoding: name.prefix { $0 != 0 }, as: UTF8.self)
    }()
    #endif
}
