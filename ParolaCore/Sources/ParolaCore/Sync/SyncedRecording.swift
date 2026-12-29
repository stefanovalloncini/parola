import CryptoKit
import Foundation

/// One recording as the user's other devices get it: everything but its sound and what belongs to this device alone.
public struct SyncedRecording: Codable, Equatable, Sendable {
    public private(set) var manifest: ParolaDocument.Manifest
    public private(set) var transcript: Transcript
    /// When it was last changed on the device this version comes from.
    public private(set) var editedAt: Date
    /// The kind of device it was changed on, for the question about a clash: "Mac", "iPhone", "iPad".
    public private(set) var editedOn: String?

    public init(manifest: ParolaDocument.Manifest, transcript: Transcript, editedAt: Date, editedOn: String? = nil) {
        var sent = manifest
        sent.audioFilename = nil
        sent.audioDeletedAt = nil
        sent.transcriptionFailure = nil
        sent.lastOpenedAt = nil
        sent.previousTranscript = nil
        sent.replacedBy = nil
        sent.speakerCandidates = nil
        sent.speakerNameSuggestions = nil
        sent.deliveries = []
        self.manifest = sent
        self.transcript = transcript
        if transcript.sourceURL?.isFileURL == true { self.transcript.sourceURL = nil }
        self.editedAt = editedAt
        self.editedOn = editedOn
    }

    /// The manifest to store on a device that holds the recording already: what belongs to that device alone stays as it is, but for the sound of a version that was trimmed since.
    public func manifest(keepingOwnOf own: ParolaDocument.Manifest) -> ParolaDocument.Manifest {
        var stored = manifest
        if hasSound(of: own) {
            stored.audioFilename = own.audioFilename
            stored.audioDeletedAt = own.audioDeletedAt
            stored.previousTranscript = own.previousTranscript
        }
        // Why this device couldn't write a text, until one comes from another.
        stored.transcriptionFailure = manifest.modelName.isEmpty ? own.transcriptionFailure : nil
        stored.lastOpenedAt = own.lastOpenedAt
        stored.replacedBy = own.replacedBy
        stored.speakerCandidates = own.speakerCandidates
        stored.speakerNameSuggestions = own.speakerNameSuggestions
        stored.deliveries = own.deliveries
        return stored
    }

    /// Whether the times in it are those of the other version's sound. A trim gives an entry another sound under the same name.
    func hasSound(of other: ParolaDocument.Manifest) -> Bool { manifest.contentID == other.contentID }

    /// What the next join measures both sides against, once they hold this version.
    public var base: SyncBase {
        get throws { SyncBase(content: try contentDigest, marks: marks) }
    }

    /// Stands for the words and everything somebody wrote about them. A field nobody sorted into `SyncMarks` counts as written,
    /// so a clash over it is asked about rather than settled in silence.
    var contentDigest: String {
        get throws {
            var written = self
            written.marks = SyncMarks()
            written.manifest.updatedAt = nil
            written.editedAt = .distantPast
            written.editedOn = nil
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            return SHA256.hash(data: try encoder.encode(written)).map { String(format: "%02x", $0) }.joined()
        }
    }

    var marks: SyncMarks {
        get {
            SyncMarks(
                pinned: manifest.pinned, folderID: manifest.folderID, category: manifest.category, labels: manifest.labels,
                favorites: manifest.favoriteSegments.sorted(), flags: manifest.flags,
                card: .init(title: manifest.aiTitle, summary: manifest.shortSummary), deletedAt: manifest.deletedAt
            )
        }
        set {
            manifest.pinned = newValue.pinned
            manifest.folderID = newValue.folderID
            manifest.category = newValue.category
            manifest.labels = newValue.labels
            manifest.favoriteSegments = newValue.favorites
            manifest.flags = newValue.flags
            manifest.aiTitle = newValue.card.title
            manifest.shortSummary = newValue.card.summary
            manifest.deletedAt = newValue.deletedAt
        }
    }

    /// As the later of the two edits left it.
    fileprivate func edited(like one: SyncedRecording, or other: SyncedRecording) -> SyncedRecording {
        var copy = self
        let later = other.editedAt >= one.editedAt ? other : one
        copy.editedAt = later.editedAt
        copy.editedOn = later.editedOn
        return copy
    }
}

/// The small things about a recording, which two devices may both change without a question.
struct SyncMarks: Codable, Equatable, Sendable {
    /// Written by the model, on each device for itself, so title and line go together.
    struct Card: Codable, Equatable, Sendable {
        var title: String?
        var summary: String?
    }

    var pinned = false
    var folderID: UUID?
    var category = EntryCategory.transcription
    var labels: [String] = []
    var favorites: [Int] = []
    var flags: [EntryFlag]?
    var card = Card()
    var deletedAt: Date?
}

/// The version of a recording that this device and iCloud last agreed on, as far as a join needs it.
public struct SyncBase: Codable, Equatable, Sendable {
    let content: String
    let marks: SyncMarks
}

/// What becomes of a recording that two devices hold.
public enum SyncJoin: Equatable, Sendable {
    /// The version both get. `aside` is the other one when words were changed on both sides and a deletion decided: it is kept in Recently Deleted.
    case joined(SyncedRecording, aside: SyncedRecording?)
    /// Both changed what is written in it: the person picks one.
    case clash

    /// `base` is nil when the two never agreed on a version, as in the first sync of a library that was copied by hand.
    public static func join(base: SyncBase?, here: SyncedRecording, there: SyncedRecording) throws -> SyncJoin {
        let digests = (here: try here.contentDigest, there: try there.contentDigest)
        let changed = (here: digests.here != base?.content, there: digests.there != base?.content)
        let deleted = (here: here.manifest.deletedAt != nil, there: there.manifest.deletedAt != nil)

        // Somebody went on writing in what the other device deleted: it lives, whatever else happened to the deleted one.
        if deleted.here != deleted.there, digests.here != digests.there || base == nil {
            let living = deleted.here ? there : here
            if deleted.here ? changed.there : changed.here {
                let other = deleted.here ? here : there
                let otherChanged = base != nil && (deleted.here ? changed.here : changed.there)
                return .joined(living.edited(like: here, or: there), aside: digests.here != digests.there && otherChanged ? other : nil)
            }
        }

        let keepsHere: Bool
        if digests.here == digests.there {
            keepsHere = !Self.thereWins(here, there)
        } else if !changed.here || !changed.there {
            keepsHere = changed.here
        } else if deleted.here, deleted.there {
            keepsHere = !Self.thereWins(here, there)
        } else {
            return .clash
        }
        let bothWrote = digests.here != digests.there && changed.here && changed.there
        return .joined(
            settled(base: base, here: here, there: there, keepsHere: keepsHere), aside: bothWrote ? (keepsHere ? there : here) : nil
        )
    }

    /// The version both get once it is clear whose words stay, by the rules or by the person's answer: the small things still come from both.
    public static func settled(base: SyncBase?, here: SyncedRecording, there: SyncedRecording, keepsHere: Bool) -> SyncedRecording {
        var joined = keepsHere ? here : there
        // A favorite is the number of a line: one from other words would mark the wrong line.
        let sameLines = here.transcript.segments.map(\.id) == there.transcript.segments.map(\.id)
        let favorites = joined.marks.favorites
        joined.marks = .joining(
            base: base?.marks ?? SyncMarks(), here: here.marks, there: there.marks, thereWins: thereWins(here, there)
        )
        if !sameLines { joined.marks.favorites = favorites }
        return joined.edited(like: here, or: there)
    }

    /// The later edit wins. At the same moment it is the one in iCloud, or two devices would go on correcting each other.
    private static func thereWins(_ here: SyncedRecording, _ there: SyncedRecording) -> Bool {
        there.editedAt >= here.editedAt
    }
}

extension SyncMarks {
    static func joining(base: SyncMarks, here: SyncMarks, there: SyncMarks, thereWins: Bool) -> SyncMarks {
        /// The side that changed, or the later one when both did.
        func one<Value: Equatable>(_ value: KeyPath<SyncMarks, Value>) -> Value {
            let (before, mine, theirs) = (base[keyPath: value], here[keyPath: value], there[keyPath: value])
            if mine == before { return theirs }
            if theirs == before { return mine }
            return thereWins ? theirs : mine
        }
        /// What either side added is in, what either side took out is gone. The order doesn't depend on the side that works it out.
        func all<Item: Comparable, Key: Hashable & Comparable>(_ items: KeyPath<SyncMarks, [Item]>, by key: (Item) -> Key) -> [Item] {
            let (before, mine, theirs) = (base[keyPath: items], here[keyPath: items], there[keyPath: items])
            if mine == before || mine == theirs { return theirs }
            if theirs == before { return mine }
            let (old, kept) = (Set(before.map(key)), Set(mine.map(key)).intersection(theirs.map(key)))
            let added = Dictionary((mine + theirs).filter { !old.contains(key($0)) }.map { (key($0), $0) }, uniquingKeysWith: min)
            return before.filter { kept.contains(key($0)) } + added.sorted { $0.key < $1.key }.map(\.value)
        }
        return SyncMarks(
            pinned: one(\.pinned), folderID: one(\.folderID), category: one(\.category),
            labels: all(\.labels, by: LibraryLabel.normalizedName), favorites: all(\.favorites, by: { $0 }).sorted(),
            flags: one(\.flags), card: one(\.card), deletedAt: one(\.deletedAt)
        )
    }
}
