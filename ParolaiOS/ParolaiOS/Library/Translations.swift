import Foundation
import Observation
import ParolaCore
import Translation

/// Transcripts put into another language on this device, one at a time. A run goes on when its page closes and lands in the library,
/// where a transcript keeps a translation for each language and shows one.
@MainActor
@Observable
final class Translations {
    struct Run {
        let entryID: LibraryEntry.ID
        let target: String
        fileprivate(set) var done = 0
        fileprivate(set) var total = 0
    }

    private(set) var run: Run?
    /// The transcript as a run, a removal or another language left it, for the page that shows it.
    private(set) var saved: Chats.Saved?
    /// The translation stands where the original line was, not under it.
    var isInPlace: Bool { didSet { defaults.set(isInPlace, forKey: Self.inPlaceKey) } }
    private var hidden: Set<LibraryEntry.ID> = []
    /// Set to show the person why a translation gave nothing.
    @ObservationIgnored var failed: (String) -> Void = { _ in }
    @ObservationIgnored var system = TranslationSystem.device
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private let library: LibraryStore
    @ObservationIgnored private let defaults: UserDefaults

    private static let inPlaceKey = "translationInPlace"
    static let linesAtOnce = 30

    init(library: LibraryStore, defaults: UserDefaults) {
        self.library = library
        self.defaults = defaults
        isInPlace = defaults.bool(forKey: Self.inPlaceKey)
    }

    /// The language to translate from: the transcript's own, or what its words look like when nothing says.
    static func source(of transcript: Transcript) -> String? {
        InstalledPairTranslator.sourceLanguage(of: transcript) ?? TextLanguageGuess.dominantLanguage(of: transcript.segments)
    }

    /// What a page draws with the transcript's lines, nil while it shows the original alone.
    func shown(in transcript: Transcript, of entryID: LibraryEntry.ID) -> ShownTranslation? {
        guard let translation = transcript.translation, !hidden.contains(entryID) else { return nil }
        return ShownTranslation(language: translation.targetLanguage, lines: translation.segments, isInPlace: isInPlace)
    }

    func isHidden(_ entryID: LibraryEntry.ID) -> Bool { hidden.contains(entryID) }

    func setHidden(_ isHidden: Bool, for entryID: LibraryEntry.ID) {
        if isHidden { hidden.insert(entryID) } else { hidden.remove(entryID) }
    }

    /// Translates the lines that have no translation into `target` yet. The pair has to be on the device.
    @discardableResult
    func start(_ entryID: LibraryEntry.ID, into target: String) -> Task<Void, Never>? {
        guard run == nil else { return nil }
        run = Run(entryID: entryID, target: target)
        hidden.remove(entryID)
        let task = Task {
            let time = BackgroundTime(named: "Translation")
            defer { time.end() }
            do {
                try await translate(entryID, into: target)
            } catch {
                if !Task.isCancelled { failed(Self.message(for: error)) }
            }
            // Stop has let go of this run already, and another may be going.
            guard !Task.isCancelled else { return }
            run = nil
            work = nil
        }
        work = task
        return task
    }

    /// Keeps the lines translated so far, unless they would stand in for a whole translation into another language.
    func stop() {
        work?.cancel()
        work = nil
        run = nil
    }

    /// Shows a translation the transcript has already.
    func show(_ language: String, of entryID: LibraryEntry.ID) async {
        await change(entryID) { transcript in
            if let kept = transcript.translation(into: language) { transcript.showTranslation(kept) }
        }
    }

    /// Drops the translation the transcript shows; the one shown before it, if there is one, takes its place.
    func remove(from entryID: LibraryEntry.ID) async {
        await change(entryID) { $0.removeShownTranslation() }
    }

    private func change(_ entryID: LibraryEntry.ID, _ change: @escaping @Sendable (inout Transcript) -> Void) async {
        hidden.remove(entryID)
        do {
            saved = Chats.Saved(entryID: entryID, transcript: try await library.mutateTranscript(for: entryID, reindex: false, change))
        } catch {
            failed(FailureText.message(for: error))
        }
    }

    private func translate(_ entryID: LibraryEntry.ID, into target: String) async throws {
        let transcript = try await library.load(entryID).document.transcript
        guard let source = Self.source(of: transcript) else { throw TranslationSystem.UnknownLanguage() }
        let kept = transcript.translation(into: target)
        let lines = InstalledPairTranslator.lines(of: transcript).filter { kept?.segments[$0.id] == nil }
        if !Task.isCancelled { run?.total = lines.count }
        var translated: [Int: String] = [:]
        var failure: (any Error)?
        if !lines.isEmpty {
            let translator = system.open(source, target)
            do {
                for start in stride(from: 0, to: lines.count, by: Self.linesAtOnce) {
                    try Task.checkCancellation()
                    let end = min(start + Self.linesAtOnce, lines.count)
                    translated.merge(try await translator.translate(Array(lines[start..<end]))) { _, new in new }
                    if !Task.isCancelled { run?.done = end }
                }
            } catch {
                failure = error
            }
        }
        let replacesAnother = transcript.translation != nil && kept == nil
        if failure == nil || (!translated.isEmpty && !replacesAnother) {
            try await land(translated, of: transcript, into: target, for: entryID)
        }
        if let failure { throw failure }
    }

    /// In a task of its own, or a Stop would keep the lines from being saved.
    private func land(_ translated: [Int: String], of sent: Transcript, into target: String, for entryID: LibraryEntry.ID) async throws {
        let sentWords = Self.words(of: sent)
        let landed = try await Task { [library] in
            try await library.mutateTranscript(for: entryID, reindex: false) { stored in
                // A line reworded during the run came back translated from its old words.
                let words = Self.words(of: stored)
                let fresh = translated.filter { id, _ in sentWords[id] != nil && sentWords[id] == words[id] }
                let kept = stored.translation(into: target)
                let lines = (kept?.segments ?? [:]).merging(fresh) { _, new in new }
                guard !lines.isEmpty else { return }
                stored.showTranslation(TranscriptTranslation(
                    targetLanguage: target, segments: lines, createdAt: fresh.isEmpty ? kept?.createdAt ?? Date() : Date(),
                    provider: InstalledPairTranslator.provider
                ))
            }
        }.value
        saved = Chats.Saved(entryID: entryID, transcript: landed)
    }

    private nonisolated static func words(of transcript: Transcript) -> [Int: String] {
        Dictionary(transcript.segments.map { ($0.id, $0.text) }, uniquingKeysWith: { first, _ in first })
    }

    static func message(for error: any Error) -> String {
        switch error {
        case is TranslationSystem.UnknownLanguage, TranslationError.unableToIdentifyLanguage:
            return String(localized: "Parola can't tell which language this transcript is in.")
        case TranslationError.unsupportedLanguagePairing, TranslationError.unsupportedTargetLanguage, TranslationError.unsupportedSourceLanguage:
            return String(localized: "This device can't translate between these languages.")
        case TranslationError.notInstalled:
            return String(localized: "The language isn't on this device yet. Choose it again to download it.")
        default:
            if let known = FailureText.known(error) { return known }
            ParolaLog.error(.library, "a translation failed", [.error: .error(error)])
            return String(localized: "The translation didn't finish. Try again.")
        }
    }
}

/// A translation as the transcript's page draws it.
struct ShownTranslation: Equatable {
    let language: String
    let lines: [Int: String]
    let isInPlace: Bool

    func words(for segment: TranscriptSegment.ID) -> String? {
        guard let words = lines[segment]?.trimmingCharacters(in: .whitespacesAndNewlines), !words.isEmpty else { return nil }
        return words
    }
}

/// The system's translator, or a test's stand-in.
struct TranslationSystem: Sendable {
    struct Target: Identifiable, Hashable, Sendable {
        let code: String
        /// False where the system has to download the language first.
        let isInstalled: Bool
        var id: String { code }
    }

    struct UnknownLanguage: Error {}

    /// What text in a language can be translated into.
    var targets: @Sendable (_ source: String) async -> [Target]
    /// A translator for one run, over a pair that is on the device.
    var open: @Sendable (_ source: String, _ target: String) -> any LineTranslating

    static let device = TranslationSystem(
        targets: { source in
            let codes = Set(await LanguageAvailability().supportedLanguages.compactMap { $0.languageCode?.identifier })
            var found: [Target] = []
            for code in codes where !InstalledPairTranslator.sameLanguage(code, source) {
                switch await InstalledPairTranslator.status(from: source, to: code) {
                case .installed: found.append(Target(code: code, isInstalled: true))
                case .needsDownload: found.append(Target(code: code, isInstalled: false))
                case .unsupported: break
                }
            }
            return found
        },
        open: { source, target in
            SystemLineTranslator(TranslationSession(
                installedSource: Locale.Language(identifier: source), target: Locale.Language(identifier: target)
            ))
        }
    )
}

protocol LineTranslating: Sendable {
    /// The translated text of each line the translator could take, by id.
    func translate(_ lines: [(id: Int, text: String)]) async throws -> [Int: String]
}

final class SystemLineTranslator: LineTranslating {
    // One translator per run, its calls awaited in sequence; `cancel()` is the framework's own way to stop one midway.
    nonisolated(unsafe) private let session: TranslationSession

    init(_ session: TranslationSession) {
        self.session = session
    }

    func translate(_ lines: [(id: Int, text: String)]) async throws -> [Int: String] {
        let requests = lines.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: String($0.id)) }
        return try await withTaskCancellationHandler {
            var translated: [Int: String] = [:]
            for response in try await session.translations(from: requests) {
                if let id = response.clientIdentifier.flatMap(Int.init) { translated[id] = response.targetText }
            }
            return translated
        } onCancel: {
            session.cancel()
        }
    }

    /// Has the system download the pair this session is for, after asking on a sheet of its own.
    func download() async throws {
        try await session.prepareTranslation()
    }
}
