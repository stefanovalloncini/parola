import Foundation
import os

/// Audio a run could not decode, so words spoken there are missing: how long it lasts in all, and in how many places.
public struct SkippedAudio: Codable, Hashable, Sendable {
    public var seconds: Double
    public var places: Int
    /// True when all of it is a speech model's doing: the file can be read there, and another run may find the words. nil when the file couldn't be.
    public var lostByModel: Bool?

    public init(seconds: Double, places: Int, lostByModel: Bool? = nil) {
        self.seconds = seconds
        self.places = places
        self.lostByModel = lostByModel
    }

    /// Both together: what the file wouldn't give, and what the engine lost of the rest. nil when neither lost any.
    static func joined(_ one: SkippedAudio?, _ other: SkippedAudio?) -> SkippedAudio? {
        guard let one, let other else { return one ?? other }
        let byModel = one.lostByModel == true && other.lostByModel == true
        return SkippedAudio(seconds: one.seconds + other.seconds, places: one.places + other.places, lostByModel: byModel ? true : nil)
    }
}

/// What an engine gathers of the stretches whose decode failed while the rest of the run went on.
final class LostAudio: Sendable {
    private let lost = OSAllocatedUnfairLock<SkippedAudio?>(initialState: nil)

    var skipped: SkippedAudio? { lost.withLock { $0 } }

    /// Audio that was read and that the engine then made nothing of.
    func add(seconds: Double) {
        add(SkippedAudio(seconds: seconds, places: 1, lostByModel: true))
    }

    private func add(_ skipped: SkippedAudio) {
        guard skipped.seconds > 0 else { return }
        lost.withLock { $0 = SkippedAudio.joined($0, skipped) }
    }

    /// Seconds: a compressed file's length can be an estimate, out by less than this.
    static let lengthSlack = 1.0

    /// A damaged file can read as ended before its end, with no error: the audio between what was `read` and its `length` was never heard.
    func noteShortRead(_ read: Double, of length: Double?) {
        guard let length, length - read > Self.lengthSlack else { return }
        ParolaLog.error(.models, "a file read as ended before its end", [.offset: .seconds(read), .audioSeconds: .seconds(length)])
        add(SkippedAudio(seconds: length - read, places: 1))
    }
}
