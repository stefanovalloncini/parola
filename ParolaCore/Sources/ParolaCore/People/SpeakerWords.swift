import Foundation

/// The words a person reads for the voices speaker detection tells apart, such as "Voce 1" where the transcript holds "Speaker 1".
/// A stored label says who somebody is. These words are only drawn, and never take its place in a comparison, a key or anything saved.
public struct SpeakerWords: Hashable, Sendable {
    /// What a numbered voice is called, with `%lld` where its number goes.
    public let numbered: String
    /// What a voice is called that detection couldn't tell apart.
    public let unknown: String
    /// The language they are in, whose articles ``SpeakerMentions`` fits to them.
    public let language: String

    public init(numbered: String, unknown: String, language: String = "en") {
        self.numbered = numbered
        self.unknown = unknown
        self.language = language
    }

    /// Whether detection made this label and numbered the voice. "Speaker Mike" and "Speaker 01" are names somebody gave.
    public static func isNumbered(_ label: String) -> Bool { number(in: label) != nil }

    /// Whether detection made this label, and nobody named the voice.
    public static func isDetected(_ label: String) -> Bool { isNumbered(label) || label == VoiceMatcher.unknownSpeaker }

    /// What a person reads for a stored label. A name comes back as it is.
    public func drawn(_ label: String) -> String {
        if let number = Self.number(in: label) { return numbered.replacingOccurrences(of: "%lld", with: number) }
        return label == VoiceMatcher.unknownSpeaker ? unknown : label
    }

    /// The stored label a typed name stands for: the one of `labels` it spells, or a numbered voice's, whether that number is among them or not.
    /// Any other name comes back as typed.
    public func label(typed name: String, among labels: [String]) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labels.contains(trimmed) else { return trimmed }
        let typed = Person.normalizedName(trimmed)
        if let label = Self.label(typed: typed, as: numbered) ?? Self.label(typed: typed, as: "Speaker %lld") { return label }
        let isUnknown = labels.contains(VoiceMatcher.unknownSpeaker) && typed == Person.normalizedName(unknown)
        return isUnknown ? VoiceMatcher.unknownSpeaker : trimmed
    }

    private static func label(typed name: String, as numbered: String) -> String? {
        let parts = Person.normalizedName(numbered).components(separatedBy: "%lld")
        guard parts.count == 2, name.count > parts[0].count + parts[1].count, name.hasPrefix(parts[0]), name.hasSuffix(parts[1]) else { return nil }
        let label = "Speaker " + name.dropFirst(parts[0].count).dropLast(parts[1].count)
        return isNumbered(label) ? label : nil
    }

    private static func number(in label: String) -> Substring? {
        guard label.hasPrefix("Speaker ") else { return nil }
        let number = label.dropFirst("Speaker ".count)
        guard !number.isEmpty, number.first != "0", number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return number
    }
}
