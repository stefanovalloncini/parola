import Foundation
import Testing
@testable import Parola
import ParolaCore

@Suite("Search in Settings")
struct SettingsSearchTests {
    private func found(_ search: String) -> [SettingsRoute] {
        SettingsSidebarCatalog.visibleGroups(features: .all, search: search).flatMap(\.routes)
    }

    @Test("a word for a setting leads to its page", arguments: [
        ("countdown", SettingsRoute.microphone), ("timestamps", .customization), ("serif", .customization), ("clipboard", .dictation),
        ("screen", .dictation), ("mouse button", .shortcuts), ("tips", .general), ("bluetooth", .microphone), ("free space", .localModels),
        ("temperature", .transcriptionDefaults), ("vocabulary", .words), ("html theme", .exportFormats),
    ])
    func wordsLeadToTheirPage(_ search: String, _ route: SettingsRoute) {
        #expect(found(search).contains(route))
    }

    @Test("capitals, accents and the order of the words don't matter")
    func searchIsForgiving() {
        #expect(found("CLIPBOARD").contains(.dictation))
        #expect(found("clïpboard").contains(.dictation))
        #expect(found("shortcut dictation").contains(.dictation))
        #expect(SettingsSearch.folded("Größe") == "grosse")
        #expect(SettingsSearch.folded(" L’Été ") == "l'ete")
    }

    @Test("what people type leads to its page in their language", arguments: [
        ("en", "dark mode", SettingsRoute.customization), ("en", "permissions", .dictation), ("en", "notifications", .general),
        ("en", "near field", .dictation), ("en", "hidden", .dictation),
        ("it", "modalità scura", .customization), ("it", "permessi", .recordMeetings), ("it", "notifiche", .general), ("it", "IA", .aiServices),
        ("es", "modo oscuro", .customization), ("es", "permisos", .dictation), ("es", "almacenamiento", .localModels),
        ("fr", "mode sombre", .customization), ("fr", "autorisations", .microphone), ("fr", "sous titres", .liveCaptions),
        ("de", "Dunkelmodus", .customization), ("de", "Berechtigungen", .shortcuts), ("de", "am feld", .dictation), ("de", "API-Schlüssel", .aiServices),
    ])
    func everyLanguageIsAnswered(_ language: String, _ search: String, _ route: SettingsRoute) throws {
        #expect(try pages(for: search, in: language).contains(route))
    }

    @Test("a page says which of its settings was found, and nothing when it was found by its own name or an everyday word", arguments: [
        ("countdown", SettingsRoute.microphone, ["Countdown"]), ("milliseconds", .customization, ["Show milliseconds"]),
        ("history dictation", .dictation, ["Keep dictation history"]), ("free space", .localModels, ["Free space"]), ("dictation", .dictation, []),
        ("dark mode", .customization, []), ("serif transcripts", .customization, ["Serif font for transcripts"]), ("", .general, []),
    ])
    @MainActor
    func namesWhatItFound(_ search: String, _ route: SettingsRoute, _ names: [String]) {
        #expect(SettingsSidebarCatalog.found(on: route, search: search) == names)
    }

    @Test("it says so in the app's language")
    @MainActor
    func namesInItalian() throws {
        let italian = try #require(Bundle.main.path(forResource: "it", ofType: "lproj").flatMap(Bundle.init(path:)))
        let names = SettingsSidebarCatalog.found(on: .microphone, search: "conto", among: SettingsRoute.microphone.namedSettings(bundle: italian))
        #expect(names == [String(localized: "Countdown", bundle: italian)])
    }

    @Test("two letters count at the start of a word, and the app's name is no word to find")
    func shortWordsStayNarrow() throws {
        for language in ["it", "es", "fr"] {
            let found = try pages(for: "IA", in: language)
            #expect(found.count <= 5, "\(language): \(found)")
        }
        let parole = try pages(for: "parole", in: "it")
        #expect(parole.contains(.words))
        #expect(!parole.contains(.integrations))
    }

    @Test("a plural finds its word, and a word that only begins the same doesn't")
    func formsOfOneWord() {
        #expect(SettingsSearch.isSameWord("permesso", "permessi"))
        #expect(SettingsSearch.isSameWord("berechtigung", "berechtigungen"))
        #expect(SettingsSearch.isSameWord("notification", "notifications"))
        #expect(!SettingsSearch.isSameWord("mode", "model"))
        #expect(!SettingsSearch.isSameWord("term", "terminal"))
    }

    private func pages(for search: String, in language: String) throws -> [SettingsRoute] {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        let terms = SettingsRoute.allCases.map { ($0, $0.searchTerms(bundle: bundle)) }
        for words in SettingsSearch.attempts(for: search) {
            let found = terms.filter { _, known in words.allSatisfy(known.answer) }.map(\.0)
            if !found.isEmpty { return found }
        }
        return []
    }

    @Test("words that stand together on a page keep the others out")
    func wholePhraseComesFirst() {
        #expect(found("delete audio after") == [.general])
        #expect(found("no such setting anywhere").isEmpty)
        #expect(found("").count == SettingsRoute.allCases.count)
    }

    /// The section Dictation and its first row shared an id, and the list kept the section's old rows under every search.
    @Test("no section of the sidebar has the id of a row")
    func sectionsAndRowsHaveIDsOfTheirOwn() {
        let sections = Set(SettingsSidebarCatalog.all.map(\.sectionID))
        #expect(sections.count == SettingsSidebarCatalog.all.count)
        #expect(sections.isDisjoint(with: SettingsRoute.allCases.map(\.rawValue)))
    }

    @Test("the names and the everyday words the search knows are written in every language")
    func catalogHasEveryTerm() throws {
        struct Catalog: Decodable {
            struct Entry: Decodable { var localizations: [String: Localization]? }
            struct Localization: Decodable { var stringUnit: Unit? }
            struct Unit: Decodable { var value: String }
            var strings: [String: Entry]
        }
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "ParolaApp/Resources/Localizable.xcstrings")
        let strings = try JSONDecoder().decode(Catalog.self, from: Data(contentsOf: file)).strings
        func lacks(_ key: String, _ language: String) -> Bool {
            strings[key]?.localizations?[language]?.stringUnit?.value.isEmpty ?? true
        }
        for route in SettingsRoute.allCases {
            for key in route.settingNameKeys {
                let missing = ["it", "es", "fr", "de"].filter { lacks(key, $0) }
                #expect(missing.isEmpty, "\(route.rawValue): \(key)")
            }
            let silent = ["en", "it", "es", "fr", "de"].filter { lacks(route.everydayWordsKey, $0) }
            #expect(silent.isEmpty, "\(route.rawValue)")
        }
    }
}
