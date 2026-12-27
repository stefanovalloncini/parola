import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("Readying a model before its first recording")
@MainActor
struct ModelPreparationTests {
    private final class Phone {
        var loads: [String] = []
        var unloads: [String] = []
        /// What the app holds after each load, the last one again for any more.
        var memory: [Int]
        var isBusy = false
        init(memory: [Int] = [80 << 20]) { self.memory = memory }
    }

    private func preparation(_ phone: Phone, defaults: UserDefaults, version: String = "1", installed: Set<String> = [ModelCatalog.ultraID, ModelCatalog.cohereID]) -> ModelPreparation {
        let preparation = ModelPreparation(
            defaults: defaults, version: version, isInstalled: { installed.contains($0) },
            memoryInUse: { phone.memory[min(phone.loads.count, phone.memory.count) - 1] }
        )
        preparation.isBusy = { phone.isBusy }
        preparation.load = { phone.loads.append($0) }
        preparation.unload = { phone.unloads.append($0) }
        return preparation
    }

    @Test("a model is readied once, and again after an update")
    func oncePerVersion() async {
        let defaults = temporaryDefaults(), phone = Phone()
        let first = preparation(phone, defaults: defaults)
        first.prepare([ModelCatalog.ultraID, ModelCatalog.cohereID, ModelCatalog.ultraID, "openai_whisper-small"])
        await first.task?.value
        #expect(phone.loads == [ModelCatalog.ultraID, ModelCatalog.cohereID])
        #expect(phone.unloads.isEmpty)
        first.prepare([ModelCatalog.ultraID])
        #expect(first.task == nil)
        let updated = preparation(phone, defaults: defaults, version: "2")
        updated.prepare([ModelCatalog.ultraID])
        await updated.task?.value
        #expect(phone.loads.count == 3)
    }

    @Test("a model that came out for the processor is readied again, and at the next start if that fails too", arguments: [true, false])
    func secondTry(secondIsRight: Bool) async {
        let defaults = temporaryDefaults(), phone = Phone(memory: [2 << 30, secondIsRight ? 80 << 20 : 2 << 30])
        let preparation = preparation(phone, defaults: defaults)
        preparation.prepare([ModelCatalog.ultraID])
        await preparation.task?.value
        #expect(phone.loads.count == 2)
        #expect(phone.unloads.count == (secondIsRight ? 1 : 2))
        preparation.prepare([ModelCatalog.ultraID])
        #expect((preparation.task == nil) == secondIsRight)
        await preparation.task?.value
    }

    @Test("nothing is readied while a recording runs")
    func busy() async {
        let phone = Phone()
        phone.isBusy = true
        let preparation = preparation(phone, defaults: temporaryDefaults())
        preparation.prepare([ModelCatalog.ultraID])
        await preparation.task?.value
        #expect(phone.loads.isEmpty)
        phone.isBusy = false
        preparation.prepare([ModelCatalog.ultraID])
        await preparation.task?.value
        #expect(phone.loads == [ModelCatalog.ultraID])
    }
}
