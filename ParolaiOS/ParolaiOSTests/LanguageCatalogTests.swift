import Foundation
import ParolaCore
import Testing
@testable import Parola

@Suite("LanguageCatalog")
struct LanguageCatalogTests {
    private func option(_ code: String) throws -> LanguageOption {
        try #require(LanguageCatalog.all.first { $0.code == code })
    }

    @Test("every language a model knows is listed, by its name and not its code")
    func listsWhatTheModelsKnow() {
        let codes = Set(LanguageCatalog.all.compactMap(\.code))
        #expect(codes.isSuperset(of: WhisperLanguages.codes) && codes.isSuperset(of: ParakeetLanguages.v3))
        #expect(codes.count == LanguageCatalog.all.count)
        let unnamed = LanguageCatalog.all.filter { $0.name.isEmpty || $0.name.lowercased() == $0.code }
        #expect(unnamed.isEmpty, "\(unnamed.map(\.id))")
    }

    @Test("the device's languages come first in its order, then the model's, then the ones another model knows")
    func order() {
        let listed = LanguageCatalog.listed(.only(ParakeetLanguages.v3), preferred: ["ja-JP", "it-IT", "it-CH", "xx"])
        #expect(listed.own.map(\.code) == ["ja", "it"])
        #expect(listed.known.count == 24 && !listed.known.contains { $0.code == "it" })
        #expect(listed.elsewhere.contains { $0.code == "ko" } && !listed.elsewhere.contains { $0.code == "ja" || $0.code == "el" })
        #expect(LanguageCatalog.listed(.all, preferred: ["en"]).elsewhere.isEmpty)
    }

    @Test("a language is found by its name, by what its speakers call it and by its code, whatever the case and the accents")
    func search() throws {
        let greek = try option("el")
        for query in ["", "  \n", greek.name, greek.name.uppercased(), "ελληνικά", "Ελληνικα", " EL "] {
            #expect(LanguageCatalog.matches(greek, query: query), "\(query)")
        }
        #expect(!LanguageCatalog.matches(greek, query: "zzzzz"))
        #expect(!LanguageCatalog.matches(try option("it"), query: "en"))
        #expect(LanguageCatalog.listed(.all, query: "zzzzz").isEmpty)
    }

    @Test("no language chosen is the automatic one")
    func automatic() {
        #expect(LanguageCatalog.label(for: nil) == LanguageCatalog.auto.name)
        #expect(LanguageCatalog.auto.code == nil)
    }
}
