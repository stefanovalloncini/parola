import Foundation
import Observation
import ParolaCore

/// What a recording is called wherever the app names it: by its own name, else by its first words, else "Voice recording".
@MainActor
@Observable
final class Openings {
    /// Goes up when the first words were read again, so that a list sorted by name can follow.
    private(set) var revision = 0
    @ObservationIgnored private var words: [LibraryEntry.ID: String] = [:]
    /// The search index forgets a recording once it is deleted; these are read from the recordings themselves.
    @ObservationIgnored private var deletedWords: [LibraryEntry.ID: String] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private let library: LibraryStore

    private nonisolated static let longest = 60
    /// "Okay." alone names nothing.
    private nonisolated static let shortest = 12

    init(library: LibraryStore) {
        self.library = library
    }

    func libraryChanged(active: [LibraryEntry], deleted: [LibraryEntry] = []) {
        let gone = deleted.filter { Self.ownName(of: $0) == nil && deletedWords[$0.id] == nil }.map(\.id)
        guard !gone.isEmpty || active.contains(where: { Self.ownName(of: $0) == nil }) else { return }
        reading?.cancel()
        let known = generation
        reading = Task(priority: .utility) { [weak self, library] in
            if let read = await library.excerpts(after: known) {
                let words = await Task.detached(priority: .utility) { read.byEntry.compactMapValues(Self.firstWords) }.value
                guard !Task.isCancelled else { return }
                self?.take(words, of: read.generation)
            }
            for id in gone {
                guard let transcript = try? await library.load(id).document.transcript, !Task.isCancelled else { continue }
                self?.keep(Self.firstWords(of: transcript) ?? "", ofDeleted: id)
            }
        }
    }

    func name(of entry: LibraryEntry) -> String {
        _ = revision
        return Self.ownName(of: entry) ?? words[entry.id] ?? deletedWords[entry.id].flatMap { $0.isEmpty ? nil : $0 } ?? Self.nameless
    }

    /// The same name where the words are at hand.
    static func name(of entry: LibraryEntry, saying transcript: Transcript) -> String {
        ownName(of: entry) ?? firstWords(of: transcript) ?? nameless
    }

    /// Nil where nobody and nothing has named the recording: what is stored then is a date, and the date stands beside every name. One brought back after a crash says so in its title.
    static func ownName(of entry: LibraryEntry) -> String? {
        LibraryEntryDisplay.isUnnamed(entry) && !InflightRecovery.isRecovered(entry) ? nil : LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed)
    }

    /// For the places others see too, like the Lock Screen: without the first words.
    static func publicName(of entry: LibraryEntry) -> String { ownName(of: entry) ?? nameless }

    /// The first sentence, or as much of it as a name can hold.
    nonisolated static func firstWords(of text: String) -> String? {
        guard let head = LibrarySearchIndex.excerpt(from: text, maxLength: longest) else { return nil }
        var name = head
        head.enumerateSubstrings(in: head.startIndex..., options: [.bySentences, .substringNotRequired]) { _, sentence, _, stop in
            name = head[..<sentence.upperBound].trimmingCharacters(in: .whitespaces)
            stop = name.count >= shortest
        }
        while let last = name.last, ".。,".contains(last) { name.removeLast() }
        return name.isEmpty ? nil : name
    }

    /// For a file, whose name goes on with a dot of its own.
    nonisolated static func whole(_ name: String) -> String { name.hasSuffix("…") ? String(name.dropLast()) : name }

    nonisolated static func firstWords(of transcript: Transcript) -> String? {
        firstWords(of: transcript.segments.lazy.map(\.text).filter { !$0.allSatisfy(\.isWhitespace) }.prefix(20).joined(separator: " "))
    }

    private static var nameless: String { String(localized: "Voice recording") }

    private func take(_ words: [LibraryEntry.ID: String], of generation: Int) {
        self.generation = generation
        guard words != self.words else { return }
        self.words = words
        revision += 1
    }

    private func keep(_ name: String, ofDeleted id: LibraryEntry.ID) {
        deletedWords[id] = name
        if !name.isEmpty { revision += 1 }
    }
}
