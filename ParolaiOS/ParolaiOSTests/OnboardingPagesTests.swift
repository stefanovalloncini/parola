import Foundation
import SwiftUI
import Testing
import UIKit
@testable import Parola
import ParolaCore

@Suite("Introduction pages")
@MainActor
struct OnboardingPagesTests {
    private let unmanaged = ManagedConfiguration(plistOverride: [:])

    private func offered(installed: Bool) -> [(ModelCategory, [ModelVariant])] {
        let grouped = ModelCatalog.groupedForPicker(configuration: unmanaged, isInstalled: { _ in installed }, added: [])
        return ModelPickScreen.offeredGroups(from: grouped)
    }

    private func appStrings() throws -> [String: [String: [String: Any]]] {
        let app = StringCatalog.all.first { $0.name == "app" }
        return try #require(app).strings()
    }

    @Test("the model page offers only models that can record a take, installed or not", arguments: [false, true])
    func offersRecordableModelsOnly(installed: Bool) {
        let variants = offered(installed: installed).flatMap(\.1)
        let engines = Set(variants.map(\.engineID))
        let ids = variants.map(\.id)
        #expect(!variants.isEmpty)
        #expect(engines == [.whisperKit, .parakeet])
        #expect(!ids.contains("apple-speech-analyzer"))
        #expect(!ids.contains(ModelCatalog.cohereID))
    }

    @Test("both first-run picks are on the model page")
    func firstRunPicksAreOffered() {
        let ids = Set(offered(installed: false).flatMap(\.1).map(\.id))
        let fallback = UserSettings.defaultModelID(configuration: unmanaged, isInstalled: { _ in false })
        #expect(ids.contains(fallback))
        #expect(ids.contains(UserSettings.firstModelID))
    }

    @Test("every heading and tagline on the model page is translated")
    func modelPageCopyIsTranslated() throws {
        let strings = try appStrings()
        let groups = offered(installed: false)
        let keys = groups.map(\.0.displayName) + groups.flatMap(\.1).map(\.tagline)
        var missing: [String] = []
        for key in keys {
            for language in ["it", "es", "fr", "de"] where strings[key]?[language] == nil {
                missing.append("\(language): \(key)")
            }
        }
        #expect(missing.isEmpty, "\(missing)")
    }

    private let tiny = "openai_whisper-tiny"
    private let base = "openai_whisper-base"
    private let small = "openai_whisper-small"
    private let turbo = ModelCatalog.compactTurboID
    private let ultra = ModelCatalog.ultraID

    private func cards(selected: String, firstRunPick: String, memory: UInt64 = 8 << 30) -> [String] {
        OnboardingModelChoices.cards(
            selected: selected, firstRunPick: firstRunPick, catalog: ModelCatalog.all, memory: memory, languages: ["en"]
        ).map(\.id)
    }

    private func recommended(gigabytes: UInt64, newChip: Bool, languages: [String]) -> String? {
        OnboardingModelChoices.recommended(
            in: ModelCatalog.all, memory: gigabytes << 30, compactTurboRuns: newChip, languages: languages
        )?.id
    }

    @Test("Parakeet Ultra is recommended to someone whose languages it speaks, a Whisper to anyone else")
    func recommendedCardRecords() {
        #expect(recommended(gigabytes: 6, newChip: false, languages: ["it", "en"]) == ultra)
        #expect(recommended(gigabytes: 8, newChip: true, languages: ["en"]) == ultra)
        #expect(recommended(gigabytes: 8, newChip: true, languages: ["en", "ja"]) == turbo)
        #expect(recommended(gigabytes: 6, newChip: false, languages: ["ja"]) == small)
        #expect(recommended(gigabytes: 4, newChip: true, languages: ["en"]) == small)
        for id in [ultra, turbo, small] { #expect(ModelCatalog.canStream(id: id, for: .take)) }
    }

    @Test("on a first run, card one is the first-run pick")
    func firstRunCards() {
        let pick = UserSettings.defaultModelID(configuration: unmanaged, memory: 8 << 30, languages: ["en"], isInstalled: { _ in false })
        #expect(pick == ultra)
        #expect(cards(selected: pick, firstRunPick: pick) == [small, ultra])
    }

    @Test("a small phone is recommended Whisper Small, never the model that needs more memory than it has")
    func smallPhoneCards() {
        #expect(cards(selected: small, firstRunPick: small, memory: 4 << 30) == [tiny, small])
    }

    @Test("with the recommended model installed and picked, card one falls back to Whisper Small")
    func installedRecommendedCards() {
        let pick = UserSettings.defaultModelID(configuration: unmanaged, isInstalled: { $0 == ModelCatalog.ultraID })
        #expect(pick == ultra)
        #expect(cards(selected: pick, firstRunPick: pick) == [small, ultra])
    }

    @Test("no card offers a model that doesn't speak the picked language, unless it is the one chosen")
    func cardsSpeakTheLanguage() {
        func cards(selected: String) -> [String] {
            OnboardingModelChoices.cards(
                selected: selected, firstRunPick: ultra, catalog: ModelCatalog.all, memory: 4 << 30, languages: ["ja"]
            ).map(\.id)
        }
        #expect(cards(selected: small) == [tiny, small])
        #expect(cards(selected: ultra) == [ultra, small])
    }

    @Test("a model picked from More models takes card one's place")
    func sheetPickReplacesCardOne() {
        #expect(cards(selected: base, firstRunPick: tiny) == [base, ultra])
        #expect(cards(selected: ultra, firstRunPick: base) == [base, ultra])
    }

    @Test(
        "a replayed pick that can't record stays card one and stays selected",
        arguments: ["apple-speech-analyzer", ModelCatalog.cohereID]
    )
    func unrecordableSelection(pick: String) {
        let shown = cards(selected: pick, firstRunPick: pick)
        #expect(shown == [pick, ultra])
        #expect(shown.first == pick)
    }

    @Test("iPhone offers the Action Button, Control Center and the Lock Screen; iPad only Control Center")
    func recordAnywhereChips() {
        #expect(RecordAnywherePlace.places(for: .phone) == [.actionButton, .controlCenter, .lockScreen])
        #expect(RecordAnywherePlace.places(for: .pad) == [.controlCenter])
    }

    @Test("the welcome page names the device it runs on")
    func welcomeNamesTheDevice() throws {
        #expect(WelcomeScreen.staysOnDevice(for: .phone) == "onboarding.welcome.body.3")
        #expect(WelcomeScreen.staysOnDevice(for: .pad) == "onboarding.welcome.body.3.ipad")
        let iPad = try #require(try appStrings()["onboarding.welcome.body.3.ipad"])
        for language in ["en", "it", "es", "fr", "de"] {
            let text = iPad[language].map(StringCatalog.forms)?["other"] ?? ""
            #expect(text.contains("iPad"), "\(language): \(text)")
        }
    }
}
