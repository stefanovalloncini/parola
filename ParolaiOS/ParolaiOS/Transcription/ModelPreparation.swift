import Foundation
import ParolaCore

/// Loads a model once after its download, and again after an update of the app or of iOS, so that iOS readies it for the
/// Neural Engine then and not in the first recording, which would wait half a minute for its text.
@MainActor
final class ModelPreparation {
    /// Now and then iOS readies a model for the processor instead, where it is slow and holds over 2 GB; readied again, it comes out right.
    static let mostMemory = 1 << 30
    private static let key = "preparedModels"
    private static let tries = 2

    private let defaults: UserDefaults
    private let version: String
    private let isInstalled: (String) -> Bool
    private let memoryInUse: () -> Int
    private var waiting: [String] = []
    private(set) var task: Task<Void, Never>?
    var isBusy: () -> Bool = { false }
    var load: (String) async -> Void = { _ in }
    var unload: (String) async -> Void = { _ in }

    init(
        defaults: UserDefaults, version: String = ModelPreparation.runningVersion,
        isInstalled: @escaping (String) -> Bool = { ModelStore.shared.isInstalled($0) }, memoryInUse: @escaping () -> Int = ModelPreparation.footprint
    ) {
        self.defaults = defaults
        self.version = version
        self.isInstalled = isInstalled
        self.memoryInUse = memoryInUse
    }

    func prepare(_ models: [String]) {
        for model in models where !waiting.contains(model) && needsPreparing(model) { waiting.append(model) }
        guard task == nil, !waiting.isEmpty else { return }
        task = Task {
            while let model = waiting.first {
                await prepare(model)
                waiting.removeFirst()
            }
            task = nil
        }
    }

    private func needsPreparing(_ model: String) -> Bool {
        prepared[model] != version && ModelCatalog.variant(id: model)?.engineID != .appleSpeech && isInstalled(model)
    }

    private var prepared: [String: String] { defaults.dictionary(forKey: Self.key) as? [String: String] ?? [:] }

    private func prepare(_ model: String) async {
        for _ in 0..<Self.tries {
            // A run loads its model itself, and the list is read again after it.
            guard !isBusy() else { return }
            await load(model)
            guard memoryInUse() > Self.mostMemory else {
                defaults.set(prepared.merging([model: version]) { $1 }, forKey: Self.key)
                return
            }
            ParolaLog.notice(.models, "a model was readied for the processor", [.model: .safe(ModelToken(model))])
            guard !isBusy() else { return }
            await unload(model)
        }
    }

    nonisolated static var runningVersion: String {
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "\(build) \(ProcessInfo.processInfo.operatingSystemVersionString)"
    }

    nonisolated static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return status == KERN_SUCCESS ? Int(info.phys_footprint) : 0
    }
}
