import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("AppModel model list")
@MainActor
struct AppModelModelsTests {
    private func makeModel() throws -> AppModel {
        let defaults = temporaryDefaults()
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("parola-appmodel-models-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        return AppModel(libraryURL: tmp, defaults: defaults)
    }

    @Test("refreshModelList mirrors the catalog as every picker lists it")
    func mirrorsListedCatalog() async throws {
        let model = try makeModel()
        model.refreshModelList()
        await model.modelListTask?.value
        #expect(model.availableModels.isEmpty == false)
        #expect(Set(model.availableModels) == Set(ModelStore.shared.listedCatalog()))
        #expect(
            !model.availableModels.contains { $0.name == "nvidia_parakeet-tdt-0.6b-v2" && !$0.isInstalled },
            "the earlier Parakeet is offered only once installed"
        )
    }

    @Test("Ultra and Cohere are offered with 6 GB or more, and Parakeet v3 only without the memory for Ultra or once installed", arguments: [3.7, 5.7, 7.45])
    func newerModelsNeedMemory(gigabytes: Double) {
        func listed(installed: Set<String> = []) -> Set<String> {
            Set(ModelCatalog.listedVariants(
                configuration: ManagedConfiguration(plistOverride: [:]), isInstalled: { installed.contains($0) },
                memory: UInt64(gigabytes * Double(1 << 30)), added: []
            ).map(\.id))
        }
        let v3 = "nvidia_parakeet-tdt-0.6b-v3"
        #expect(listed().contains(ModelCatalog.ultraID) == (gigabytes > 5))
        #expect(listed().contains(ModelCatalog.cohereID) == (gigabytes > 5))
        #expect(listed().contains(v3) == (gigabytes < 5))
        #expect(listed(installed: [v3, ModelCatalog.cohereID]).isSuperset(of: [v3, ModelCatalog.cohereID]))
    }

    @Test("a phone is offered no full-size large Whisper, and the compact Turbo with 6 GB or more")
    func smallPhoneList() {
        func listed(_ gigabytes: Double) -> Set<String> {
            Set(ModelCatalog.listedVariants(
                configuration: ManagedConfiguration(plistOverride: [:]), isInstalled: { _ in false },
                memory: UInt64(gigabytes * Double(1 << 30)), added: []
            ).map(\.id))
        }
        let large: Set = ["openai_whisper-large-v3_turbo", "openai_whisper-large-v3", "distil-whisper_distil-large-v3"]
        for gigabytes in [3.7, 5.7, 7.45, 11.2] {
            #expect(listed(gigabytes).isDisjoint(with: large), "their makers list them for no iPhone")
            #expect(listed(gigabytes).contains(UserSettings.firstModelID))
            #expect(listed(gigabytes).contains(ModelCatalog.compactTurboID) == (gigabytes > 5))
        }
    }

    @Test("an unknown selected model falls back to the default")
    func coercesUnknownSelection() async throws {
        let model = try makeModel()
        model.settings.modelName = "not-a-real-model"
        model.refreshModelList()
        await model.modelListTask?.value
        #expect(model.availableModels.contains { $0.name == model.settings.modelName })
        #expect(model.settings.modelName == UserSettings.defaultModelID())
    }

    @Test("a selected model that exists in the catalog is left unchanged")
    func keepsKnownSelection() async throws {
        let model = try makeModel()
        let known = try #require(ModelStore.shared.catalog().first?.name)
        model.settings.modelName = known
        model.refreshModelList()
        await model.modelListTask?.value
        #expect(model.settings.modelName == known)
    }

    @Test("the chosen model is missing while it is neither here nor on its way, and not when its files only need a repair")
    func lacksTheChosenModel() throws {
        func info(_ name: String, installed: Bool) -> ModelInfo { ModelInfo(name: name, label: name, approximateSizeBytes: nil, isMultilingual: true, isInstalled: installed) }
        let model = try makeModel(), id = UserSettings.firstModelID
        model.settings.modelName = id
        model.availableModels = []
        #expect(!model.lacksChosenModel, "the list isn't read yet")
        model.availableModels = [info(id, installed: true)]
        #expect(!model.lacksChosenModel)

        model.availableModels = [info(id, installed: false)]
        #expect(model.lacksChosenModel)
        model.incompleteModels[id] = IncompleteModel(reason: .interrupted, heldBytes: 1)
        #expect(model.lacksChosenModel)
        model.incompleteModels[id] = IncompleteModel(reason: .interrupted, heldBytes: 1, isComing: true)
        #expect(!model.lacksChosenModel)
        model.incompleteModels[id] = IncompleteModel(reason: .damaged, heldBytes: 1)
        #expect(!model.lacksChosenModel)
    }

    @Test("a refresh superseded by a newer one never installs its list")
    func supersededRefreshDropped() async throws {
        let model = try makeModel()
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("parola-superseded-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let other = ModelStore(modelsDirectory: root)
        let weights = other.installedURL(for: "openai_whisper-tiny").appendingPathComponent("weights.bin")
        try FileManager.default.createDirectory(at: weights.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("weights".utf8).write(to: weights)
        let full = ModelStore.shared.listedCatalog()
        let stale = other.scan()
        try #require(stale.listedCatalog != full)
        model.refreshModelList {
            Thread.sleep(forTimeInterval: 0.1)
            return stale
        }
        model.refreshModelList()
        await model.modelListTask?.value
        try await Task.sleep(for: .milliseconds(300))
        #expect(Set(model.availableModels) == Set(full))
    }
}
