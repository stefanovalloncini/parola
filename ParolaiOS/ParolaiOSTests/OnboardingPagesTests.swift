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

    @Test("on a first run, card one is the first-run pick, which is the recommended model")
    func firstRunCards() {
        let pick = UserSettings.defaultModelID(configuration: unmanaged, memory: 8 << 30, languages: ["en"], isInstalled: { _ in false })
        #expect(pick == ultra)
        #expect(cards(selected: pick, firstRunPick: pick) == [ultra, small])
    }

    @Test("a small phone is recommended Whisper Small, never the model that needs more memory than it has")
    func smallPhoneCards() {
        #expect(cards(selected: small, firstRunPick: small, memory: 4 << 30) == [small, tiny])
    }

    @Test("with the recommended model installed and picked, card two falls back to Whisper Small")
    func installedRecommendedCards() {
        let pick = UserSettings.defaultModelID(configuration: unmanaged, isInstalled: { $0 == ModelCatalog.ultraID })
        #expect(pick == ultra)
        #expect(cards(selected: pick, firstRunPick: pick) == [ultra, small])
    }

    @Test("no card offers a model that doesn't speak the picked language, unless it is the one chosen")
    func cardsSpeakTheLanguage() {
        func cards(selected: String) -> [String] {
            OnboardingModelChoices.cards(
                selected: selected, firstRunPick: ultra, catalog: ModelCatalog.all, memory: 4 << 30, languages: ["ja"]
            ).map(\.id)
        }
        #expect(cards(selected: small) == [small, tiny])
        #expect(cards(selected: ultra) == [small, ultra])
    }

    @Test("a model picked from More models takes card two's place")
    func sheetPickReplacesCardTwo() {
        #expect(cards(selected: base, firstRunPick: tiny) == [ultra, base])
        #expect(cards(selected: ultra, firstRunPick: base) == [ultra, base])
    }

    @Test(
        "a replayed pick that can't record stays on the page",
        arguments: ["apple-speech-analyzer", ModelCatalog.cohereID]
    )
    func unrecordableSelection(pick: String) {
        let shown = cards(selected: pick, firstRunPick: pick)
        #expect(shown == [ultra, pick])
    }

    @Test("the Action Button is offered only on an iPhone that has one, since the 15 Pro; iPad has only Control Center")
    func recordAnywhereChips() {
        for model in ["iPhone16,1", "iPhone17,5", "iPhone18,3"] {
            #expect(RecordAnywherePlace.places(for: .phone, model: model) == [.actionButton, .controlCenter, .lockScreen], "\(model)")
        }
        for model in ["iPhone13,4", "iPhone15,5", "iPhone", ""] {
            #expect(RecordAnywherePlace.places(for: .phone, model: model) == [.controlCenter, .lockScreen], "\(model)")
        }
        #expect(RecordAnywherePlace.places(for: .pad, model: "iPad16,3") == [.controlCenter])
    }

    @Test("a trip to Settings goes on from the page that led there")
    func resumes() throws {
        let defaults = try #require(UserDefaults(suiteName: "onboarding-\(UUID().uuidString)"))
        #expect(OnboardingStep.opening(from: defaults) == .welcome)
        defaults.set(OnboardingStep.microphone.rawValue, forKey: OnboardingStep.resumeKey)
        #expect(OnboardingStep.opening(from: defaults) == .microphone)
        defaults.set(9, forKey: OnboardingStep.resumeKey)
        #expect(OnboardingStep.opening(from: defaults) == .welcome)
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
