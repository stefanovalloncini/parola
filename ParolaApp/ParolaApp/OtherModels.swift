import Foundation
import ParolaCore

/// The models an AI run that failed can be asked again with. A pick counts for that one attempt: no task's own model changes.
@MainActor
enum OtherModels {
    struct Option: Identifiable, Hashable {
        let choice: LanguageModelProviderChoice
        let name: String
        var id: LanguageModelProviderChoice { choice }
        var leavesThisMac: Bool { choice.isRemote }
    }

    /// What could answer now, less the model that has just failed: Apple Intelligence while it can, the downloaded models, and every service with the
    /// key it needs. While AI stays on this Mac, or an administrator forbids online services, none of those is in it.
    static func options(in model: AppModel, besides failed: LanguageModelProviderChoice?) -> [Option] {
        let local = model.localModels.installedModels.map { LanguageModelProviderChoice.localModel(id: $0.id) }
        let services = model.visibleAIServices.filter { ($0.hasKey || !$0.wantsKey) && $0.choice != .onDevice }.map(\.choice)
        let ready = (model.isAIAvailable ? [LanguageModelProviderChoice.onDevice] : []) + local + services
        var seen: Set<LanguageModelProviderChoice> = failed.map { [$0] } ?? []
        return ready.filter { seen.insert($0).inserted }.map { Option(choice: $0, name: model.languageModelLabel(for: $0)) }
    }

    /// Refuses a pick made before online services were switched off, or before the notice about them was read.
    static func checkAllowed(_ picked: LanguageModelProviderChoice, in model: AppModel) throws {
        guard picked.isRemote else { return }
        guard model.allowsRemoteAIServices, !model.needsRemoteAIAcknowledgement(for: picked) else { throw CloudLLMError.disabledByPolicy }
    }
}
