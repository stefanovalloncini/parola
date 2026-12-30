import Foundation
import SwiftUI
import ParolaCore

enum AppTheme: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: LocalizedStringKey {
        switch self {
        case .system: return "Automatic"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

/// When a recording gets its text.
enum TextTiming: CaseIterable, Identifiable {
    case afterStop
    case whileRecording
    case whenAsked

    var id: Self { self }

    var label: LocalizedStringKey {
        switch self {
        case .afterStop: "After I stop"
        case .whileRecording: "While I record"
        case .whenAsked: "Only when I ask"
        }
    }

    var note: LocalizedStringKey {
        switch self {
        case .afterStop: "Parola only records, then writes the text. This is the safest way for the recording."
        case .whileRecording: "You see the words as they are spoken. The model needs battery and memory meanwhile, and if iOS closes Parola for it, the recording ends there. You keep what was recorded until then."
        case .whenAsked: "Parola saves the audio. Open a recording and tap Transcribe when you want its text."
        }
    }
}

@MainActor
@Observable
final class UserSettings {
    @ObservationIgnored private let defaults: UserDefaults

    var modelName: String { didSet { defaults.set(modelName, forKey: "selectedModel") } }
    private var languageRaw: String { didSet { defaults.set(languageRaw, forKey: "selectedLanguageRaw") } }
    var translate: Bool { didSet { defaults.set(translate, forKey: "translate") } }
    var wordTimestamps: Bool { didSet { defaults.set(wordTimestamps, forKey: "wordTimestamps") } }
    /// Off, a recording saves its sound alone, and is transcribed when somebody asks for it.
    var transcribesRecordings: Bool { didSet { defaults.set(transcribesRecordings, forKey: "transcribesRecordings") } }
    /// Off, no model runs during a recording and its text is written after Stop: iOS closes an app that needs too much memory, and the recording with it.
    var showsLiveText: Bool { didSet { defaults.set(showsLiveText, forKey: "showsLiveText") } }
    /// Takes whose text is still to be written, with how often that was tried.
    var takesWaitingForText: [LibraryEntry.ID: Int] { didSet { defaults.set(takesWaitingForText, forKey: "takesWaitingForText") } }
    /// Named as on the Mac. The speakers are looked for once the text is saved.
    var detectsSpeakers: Bool { didSet { defaults.set(detectsSpeakers, forKey: "diarize") } }
    var recordingsWaitingForSpeakers: [LibraryEntry.ID: SpeakerRequest] {
        didSet { defaults.writeJSON(recordingsWaitingForSpeakers, forKey: "recordingsWaitingForSpeakers") }
    }
    /// Whoever has once looked for speakers, or sent the offer away, knows of them.
    var knowsOfSpeakers: Bool { didSet { defaults.set(knowsOfSpeakers, forKey: "knowsOfSpeakers") } }
    /// What there is to say about a recording's speakers, until its page has shown it.
    var speakerMessages: [LibraryEntry.ID: String] {
        didSet { defaults.writeJSON(speakerMessages, forKey: "speakerMessages") }
    }
    /// The whole recording is read once more after Stop, which corrects the words written while it ran.
    var readsTakesAgain: Bool { didSet { defaults.set(readsTakesAgain, forKey: "readsTakesAgain") } }
    var initialPrompt: String { didSet { defaults.set(initialPrompt, forKey: "initialPrompt") } }
    var onboardingComplete: Bool { didSet { defaults.set(onboardingComplete, forKey: "onboardingComplete") } }
    var offerCrashReports: Bool { didSet { defaults.set(offerCrashReports, forKey: "offerCrashReports") } }
    var appearance: AppTheme { didSet { defaults.set(appearance.rawValue, forKey: "appearance") } }
    /// Playback leaves out the pauses between the lines. This and the speed go by the Mac's names.
    var skipSilences: Bool { didSet { defaults.set(skipSilences, forKey: "skipSilences") } }
    var playbackRate: Float { didSet { defaults.set(playbackRate, forKey: "playbackRate") } }
    var generatesCardMetadata: Bool { didSet { defaults.set(generatesCardMetadata, forKey: "generateCardMetadata") } }

    var textTiming: TextTiming {
        get { !transcribesRecordings ? .whenAsked : showsLiveText ? .whileRecording : .afterStop }
        set {
            transcribesRecordings = newValue != .whenAsked
            if newValue != .whenAsked { showsLiveText = newValue == .whileRecording }
        }
    }

    /// Whether a recording loads a model while it runs.
    var recordsWithModel: Bool { transcribesRecordings && showsLiveText }

    init(defaults: UserDefaults = .standard, memory: UInt64? = ModelCatalog.deviceMemory) {
        self.defaults = defaults
        // Settings restored from another phone's backup can name a model this one has no memory for.
        let stored = defaults.string(forKey: "selectedModel").flatMap { id in
            ModelCatalog.isListed(id, installed: ModelStore.shared.isInstalled(id), memory: memory) ? id : nil
        }
        modelName = stored ?? Self.defaultModelID(memory: memory)
        languageRaw = defaults.string(forKey: "selectedLanguageRaw") ?? ""
        translate = defaults.bool(forKey: "translate")
        wordTimestamps = defaults.object(forKey: "wordTimestamps") == nil ? true : defaults.bool(forKey: "wordTimestamps")
        transcribesRecordings = defaults.object(forKey: "transcribesRecordings") == nil ? true : defaults.bool(forKey: "transcribesRecordings")
        showsLiveText = defaults.bool(forKey: "showsLiveText")
        takesWaitingForText = defaults.dictionary(forKey: "takesWaitingForText") as? [LibraryEntry.ID: Int] ?? [:]
        detectsSpeakers = defaults.bool(forKey: "diarize")
        recordingsWaitingForSpeakers = defaults.readJSON([LibraryEntry.ID: SpeakerRequest].self, forKey: "recordingsWaitingForSpeakers") ?? [:]
        knowsOfSpeakers = defaults.bool(forKey: "knowsOfSpeakers")
        speakerMessages = defaults.readJSON([LibraryEntry.ID: String].self, forKey: "speakerMessages") ?? [:]
        readsTakesAgain = defaults.object(forKey: "readsTakesAgain") == nil ? true : defaults.bool(forKey: "readsTakesAgain")
        initialPrompt = defaults.string(forKey: "initialPrompt") ?? ""
        onboardingComplete = defaults.bool(forKey: "onboardingComplete")
        offerCrashReports = defaults.object(forKey: "offerCrashReports") == nil ? true : defaults.bool(forKey: "offerCrashReports")
        appearance = AppTheme(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .system
        skipSilences = defaults.bool(forKey: "skipSilences")
        let rate = defaults.float(forKey: "playbackRate")
        playbackRate = rate > 0 ? rate : 1
        generatesCardMetadata = defaults.object(forKey: "generateCardMetadata") == nil ? true : defaults.bool(forKey: "generateCardMetadata")
    }

    /// Core's default, as long as it can run a live take: iOS records only through the streaming session. With nothing here yet, Parakeet Ultra where it is the one recommended, else Whisper Small, which gets far fewer words wrong than the smallest one.
    static func defaultModelID(
        configuration: ManagedConfiguration = .shared,
        memory: UInt64? = ModelCatalog.deviceMemory,
        languages: [String] = OnboardingModelChoices.phoneLanguages,
        isInstalled: (String) -> Bool = { ModelStore.shared.isInstalled($0) }
    ) -> String {
        let id = ModelCatalog.defaultModelID(
            for: TranscriptionOptions(), configuration: configuration, isInstalled: isInstalled
        )
        if ModelCatalog.canStream(id: id, for: .take), id != ModelCatalog.fallbackModelID || configuration.defaultModel == id,
           ModelCatalog.isListed(id, installed: isInstalled(id), memory: memory, configuration: configuration) { return id }
        let allowed = configuration.filterAllowed(ModelCatalog.all)
        let hasFirstModel = allowed.contains { $0.id == firstModelID }
        if !(hasFirstModel && isInstalled(firstModelID)), let ultra = OnboardingModelChoices.ultra(in: allowed, memory: memory, languages: languages) {
            return ultra.id
        }
        return hasFirstModel ? firstModelID : ModelCatalog.fallbackModelID
    }

    /// The model a recording runs on: the picked one, or, when that can't record in the chosen language, one already on the phone that can, else the default.
    func takeModel(
        configuration: ManagedConfiguration = .shared,
        isInstalled: (String) -> Bool = { ModelStore.shared.isInstalled($0) }
    ) -> String {
        guard !canRecord(modelName) else { return modelName }
        let allowed = configuration.filterAllowed(ModelCatalog.all)
        let installed = allowed.filter {
            canRecord($0.id) && isInstalled($0.id)
                && ModelCatalog.staticCapabilities(for: $0)?.supportedLanguages.allows(language) == true
        }
        if let here = installed.first(where: { $0.category == .recommended }) ?? installed.first { return here.id }
        let usual = Self.defaultModelID(configuration: configuration, isInstalled: isInstalled)
        return canRecord(usual) ? usual : [Self.firstModelID, ModelCatalog.fallbackModelID].first { id in allowed.contains { $0.id == id } } ?? usual
    }

    /// Parakeet refuses a language it doesn't speak, and the recording with it; Whisper takes any.
    private func canRecord(_ id: String) -> Bool {
        guard ModelCatalog.canStream(id: id, for: .take) else { return false }
        return ModelCatalog.variant(id: id)?.engineID != .parakeet || ModelCatalog.canPreviewTake(id: id, language: language)
    }

    /// What a first start chooses on a phone that isn't offered Parakeet Ultra.
    nonisolated static let firstModelID = "openai_whisper-small"

    func confirmModelChoice() {
        defaults.set(modelName, forKey: "selectedModel")
    }

    var language: String? {
        get { languageRaw.isEmpty ? nil : languageRaw }
        set { languageRaw = newValue ?? "" }
    }

    /// The languages a model is suggested for: the one picked, else the phone's.
    var spokenLanguages: [String] { Self.spokenLanguages(picked: language) }

    static func spokenLanguages(picked language: String?) -> [String] {
        language.map { [$0] } ?? OnboardingModelChoices.phoneLanguages
    }

    /// After another language is picked in the introduction, chooses the usual model for it, unless somebody chose a model that speaks it.
    func followLanguage(from earlier: String?) {
        let wasUsual = modelName == Self.defaultModelID(languages: Self.spokenLanguages(picked: earlier))
        guard wasUsual || !speaksLanguage(modelName) else { return }
        let usual = Self.defaultModelID(languages: spokenLanguages)
        modelName = speaksLanguage(usual) ? usual : Self.firstModelID
    }

    private func speaksLanguage(_ id: String) -> Bool {
        ModelCatalog.staticCapabilities(forID: id)?.supportedLanguages.allows(language) ?? true
    }

    /// What a run is asked for: English while the model knows no other language, whatever `language` says.
    var runLanguage: String? {
        ModelCatalog.staticCapabilities(forID: modelName)?.supportedLanguages.isEnglishOnly == true ? "en" : language
    }
}
