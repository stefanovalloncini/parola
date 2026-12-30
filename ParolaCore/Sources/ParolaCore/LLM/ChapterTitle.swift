import Foundation

enum ChapterTitle {
    static func clean(_ value: String) -> String {
        var result = value.trimmingCharacters(in: .whitespaces)
        while let first = result.first, "-—–•\"'*_".contains(first) {
            result = String(result.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        while let last = result.last, "-—–•\"'*_".contains(last) {
            result = String(result.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return opened(result)
    }

    /// The title with a capital first letter, unless its first word is spelled its own way: iPhone, x86, parola.app.
    private static func opened(_ title: String) -> String {
        guard let first = title.unicodeScalars.first, let word = title.split(separator: " ").first,
              word.allSatisfy({ !$0.isUppercase && !$0.isNumber && $0 != "." }) else { return title }
        let isTurkish = first == "i" && title.contains { "ığşİ".contains($0) }
        return (isTurkish ? "İ" : first.properties.titlecaseMapping) + String(title.unicodeScalars.dropFirst())
    }
}
