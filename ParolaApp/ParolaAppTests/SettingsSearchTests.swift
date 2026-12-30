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
