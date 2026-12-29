import Foundation

/// The words a person reads for the voices speaker detection tells apart, such as "Voce 1" where the transcript holds "Speaker 1".
/// A stored label says who somebody is. These words are only drawn, and never take its place in a comparison, a key or anything saved.
public struct SpeakerWords: Hashable, Sendable {
    /// What a numbered voice is called, with `%lld` where its number goes.
    public let numbered: String
    /// What a voice is called that detection couldn't tell apart.
    public let unknown: String

    public init(numbered: String, unknown: String) {
        self.numbered = numbered
        self.unknown = unknown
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

    /// The task with the owner it opens with drawn, as in "Speaker 2: send the notes".
    public func drawnOwner(of task: String) -> String {
        guard let colon = task.firstRange(of: ": ") else { return task }
        return drawn(String(task[..<colon.lowerBound])) + task[colon.lowerBound...]
    }

    /// The stored label a typed name stands for: the one of `labels` it spells, or the voice among them that is drawn that way.
    /// Any other name comes back as typed.
    public func label(typed name: String, among labels: [String]) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !labels.contains(trimmed) else { return trimmed }
        let typed = Person.normalizedName(trimmed)
        return labels.first { Self.isDetected($0) && Person.normalizedName(drawn($0)) == typed } ?? trimmed
    }

    private static func number(in label: String) -> Substring? {
        guard label.hasPrefix("Speaker ") else { return nil }
        let number = label.dropFirst("Speaker ".count)
        guard !number.isEmpty, number.first != "0", number.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return number
    }
}
