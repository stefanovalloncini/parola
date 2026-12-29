import Foundation
import ParolaCore

/// The two models the model page shows as cards: the recommended one, then the person's own pick.
enum OnboardingModelChoices {
    /// Parakeet Ultra for someone whose languages it speaks, else the catalog's recommended Whisper, or Whisper Small on a phone that can't run it.
    static func recommended(
        in catalog: [ModelVariant], memory: UInt64? = ModelCatalog.deviceMemory, compactTurboRuns: Bool = ModelCatalog.compactTurboRunsHere,
        languages: [String] = phoneLanguages
    ) -> ModelVariant? {
        ultra(in: catalog, memory: memory, languages: languages) ?? catalog.first {
            $0.category == .recommended && $0.engineID == .whisperKit && $0.runs(withMemory: memory ?? .max)
                && ($0.id == ModelCatalog.compactTurboID ? compactTurboRuns : !ModelCatalog.hiddenUnlessInstalled.contains($0.id))
        } ?? catalog.first { $0.id == UserSettings.firstModelID }
    }

    static func ultra(in catalog: [ModelVariant], memory: UInt64?, languages: [String]) -> ModelVariant? {
        guard languages.allSatisfy({ ModelCatalog.canPreviewTake(id: ModelCatalog.ultraID, language: $0) }) else { return nil }
        return catalog.first { $0.id == ModelCatalog.ultraID && $0.runs(withMemory: memory ?? .max) }
    }

    static var phoneLanguages: [String] {
        Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
    }

    /// Beside the recommended one stands the selection whatever its engine, so the page shows what Continue keeps and opening it changes nothing; with the recommended one selected, the earlier pick, Whisper Small or the smallest one.
    static func cards(
        selected: String, firstRunPick: String, catalog: [ModelVariant], memory: UInt64? = ModelCatalog.deviceMemory,
        languages: [String] = phoneLanguages
    ) -> [ModelVariant] {
        let recommended = recommended(in: catalog, memory: memory, languages: languages)
        let others = [firstRunPick, UserSettings.firstModelID, ModelCatalog.fallbackModelID].filter { id in
            languages.allSatisfy { ModelCatalog.staticCapabilities(forID: id)?.supportedLanguages.allows($0) ?? true }
        }
        let light = ([selected] + others)
            .lazy
            .filter { $0 != recommended?.id }
            .compactMap { id in catalog.first { $0.id == id } }
            .first
        return [recommended, light].compactMap { $0 }
    }

    /// What the model is for, in words that mean something beside the other card.
    static func purpose(of variant: ModelVariant) -> String {
        switch variant.id {
        case ModelCatalog.ultraID: String(localized: "Fast and accurate, in 25 languages")
        case "openai_whisper-base": String(localized: "Small and quick, with more mistakes")
        case ModelCatalog.fallbackModelID: String(localized: "The smallest and quickest, with the most mistakes")
        default: variant.localizedTagline
        }
    }
}
