import Foundation
import Testing
@testable import Parola

@Suite("Acknowledgements")
struct AcknowledgementsTests {
    @Test("the page breaks the lines anew and loses no word of a licence")
    func words() throws {
        let url = try #require(Bundle.main.url(forResource: "Acknowledgements", withExtension: "txt"))
        let text = try String(contentsOf: url, encoding: .utf8)
        let page = Acknowledgements(text)
        func words(_ text: String) -> [Substring] { text.split(whereSeparator: \.isWhitespace).filter { !$0.allSatisfy { $0 == "-" } } }
        let shown = page.opening + "\n" + page.projects.map { ([$0.name] + $0.facts + $0.licence).joined(separator: "\n") }.joined(separator: "\n")
        #expect(words(shown) == Array(words(text).dropFirst()))
        #expect(page.projects.map(\.name).contains("WhisperKit") && page.projects.count >= 9)
        #expect(page.projects[0].licence.contains { $0.contains("to any person obtaining a copy of this software") })
    }
}
