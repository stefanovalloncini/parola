import Foundation
import ParolaCore

/// How the search in Settings compares what someone types with what a page holds: neither capitals, accents nor hyphens count.
enum SettingsSearch {
    static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .replacingOccurrences(of: "ß", with: "ss")
            .replacingOccurrences(of: "’", with: "'")
            .replacingOccurrences(of: "-", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// What a page is found by: first the words as they were typed, then, for a search that finds nothing that way, each word on its own.
    static func attempts(for search: String) -> [[String]] {
        let query = folded(search)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        return words.count > 1 ? [[query], words] : [[query]]
    }

    /// What a page is found by, folded.
    struct Terms {
        private let texts: [String]
        private let words: Set<String>

        init(_ terms: [String]) {
            texts = terms.map(SettingsSearch.folded)
            // The app's name stands in most texts, and "parole" is its plural.
            words = Set(texts.flatMap { $0.split { !$0.isLetter && !$0.isNumber }.map(String.init) }).subtracting(["parola"])
        }

        /// One or two letters stand inside nearly every text, so they count at the start of a word alone.
        func answer(_ search: String) -> Bool {
            if search.count <= 2 { return words.contains { $0.hasPrefix(search) } }
            return texts.contains { $0.contains(search) } || words.contains { SettingsSearch.isSameWord($0, search) }
        }
    }

    /// What plurals and other forms end in, in the five languages, without accents.
    private static let endings: Set<Substring> = ["", "a", "e", "i", "o", "s", "n", "x", "es", "en", "er", "he", "hi", "nen"]

    /// Two forms of one word: "permesso" and "permessi", "Berechtigung" and "Berechtigungen".
    static func isSameWord(_ one: String, _ other: String) -> Bool {
        let stem = one.commonPrefix(with: other).count
        return stem >= 4 && endings.contains(one.dropFirst(stem)) && endings.contains(other.dropFirst(stem))
    }
}

extension SettingsRoute {
    /// Words people use for what is on the page, in the language Parola speaks, with commas between them.
    var everydayWordsKey: String { "Settings.Search.\(rawValue)" }

    func everydayWords(bundle: Bundle = .main) -> [String] {
        String(localized: String.LocalizationValue(everydayWordsKey), bundle: bundle).split(separator: ",").map(String.init)
    }

    /// The settings on the page by the names its rows give them, as the string catalog spells them.
    var settingNameKeys: [String] {
        switch self {
        case .general:
            [
                "Open at login", "Show Parola in", "When a file was already transcribed", "When you open several files", "Play a sound",
                "Show a notification", "Highlight the word being spoken", "Double-click a word to play from it",
                "Always open transcripts in a new window", "Generate an AI title and summary", "Show the AI title",
                "Show the AI summary instead of the first lines", "Show titles in widgets", "Write your own instructions", "Title instructions",
                "Summary instructions", "Saved audio", "Keep only the transcript", "Delete audio after", "Show tips", "Tips you've seen",
            ]
        case .customization:
            [
                "Theme and colors", "Appearance", "Light", "Dark", "Theme", "Custom colors", "Serif font for transcripts", "Show timestamps", "Show milliseconds",
                "Monospaced timestamps", "Video captions", "Caption size", "Show speaker names",
            ]
        case .watchedFolders: []
        case .recordMeetings:
            [
                "Detect calls", "Record without asking", "Stop when the call ends", "Record only the meeting app's audio",
                "Record my microphone in meetings", "Show a live transcript while recording", "Live text model",
                "Name meetings after the calendar event", "Suggest speaker names from the calendar", "Show upcoming meetings from Calendar",
                "Using the microphone now", "Screen & System Audio Recording", "System Audio Recording Only",
            ]
        case .shortcuts:
            [
                "Dictation shortcut", "Dictation mouse button", "Edit by voice", "Ask by voice", "Dictate and translate", "Cancel dictation key",
                "Scratchpad shortcut", "Recording shortcut", "Live Captions shortcut", "Pause recording shortcut", "Add flag shortcut",
                "Mute microphone shortcut", "Accessibility", "Quick Actions", "In the sidebar", "On the Library page",
            ]
        case .microphone:
            [
                "Microphones", "Input level", "Transcribe recordings", "Show the words while you record", "Countdown",
                "Mute your Mac's sound while recording", "Pause music and videos", "Stop by itself after", "Show the recording in the menu bar",
                "Show a floating recording pill when Parola is in the background", "Flag names",
            ]
        case .liveCaptions: ["Listen to", "Live captions", "Live text model", "Translate to", "Style", "Cinema", "Compact", "Subtle", "Size", "Opacity"]
        case .dictation:
            [
                "Enable dictation", "Accessibility", "Dictation shortcut", "How the shortcut works", "Play sounds", "Indicator style",
                "Near field", "Overlay", "Notch", "Minimal", "Hidden",
                "Model and language", "Transcribe while you speak", "Use the keyboard's language", "Cleanup style", "Strip self-corrections",
                "Spoken punctuation", "Press Return after inserting", "Send by saying “send”", "Use text around the cursor",
                "Also send to online services", "Include selected text", "Include clipboard", "Include what's on screen",
                "Different settings for some apps", "Keep dictation history", "Keep for", "Keep audio", "Indicator opacity",
                "Wait before pasting",
            ]
        case .snippets: []
        case .words: ["Use in dictation", "Learn from my fixes", "Vocabulary for Whisper"]
        case .localModels: ["Models folder", "Free space", "Speaker detection", "Keep models loaded", "Run live text and dictation on"]
        case .transcriptionDefaults:
            [
                "Default model", "Default language", "Detect speakers", "Microphone recordings", "App and system audio recordings",
                "Word timestamps", "Names and terms", "Remove hesitations", "Join sentences", "Remove repeated lines", "Remove leading dashes",
                "Maximum segment length", "Pause when app is hidden", "Cut long recordings at pauses", "Temperature", "Words to choose from",
            ]
        case .translation:
            [
                "Translate new transcripts", "Translate into", "Translate with", "Show translations side by side", "By spoken language",
                "Translate to English by default",
            ]
        case .readAloud: ["Voices", "Personal Voice", "Read in a voice you made", "Speed", "Downloaded voices"]
        case .people:
            [
                "Show most used people in the sidebar", "Suggest names from the conversation", "Detect speakers", "Voice Recognition",
                "Recognize people by voice", "Learned voices",
            ]
        case .ignoredSegments: []
        case .exportFormats:
            [
                "Subtitle line length", "Markdown timestamps", "Plain text timestamps", "HTML theme", "Hide personal data", "What to hide",
                "Words to always hide",
            ]
        case .batchExport: ["Queue"]
        case .autoExport: ["Auto-Export folder", "Also export the recording", "Also export a Parola document", "Also export the AI summary"]
        case .sendTo, .integrations: []
        case .aiServices:
            [
                "Keep AI on this Mac", "Hide personal data from online services", "Your services", "Which AI does what", "Summary",
                "Titles and card summaries", "Chat", "Transcript menu prompts", "Dictation cleanup", "Translation", "Library questions",
            ]
        case .prompts: ["Custom prompts", "Built-in prompts"]
        case .automation:
            [
                "Connect a program", "Set it up by hand", "Keep transcripts in the Library", "Control of this app", "MCP automation bridge",
                "Recording and files", "New places online", "Deleting for good", "Links that start recording", "Terminal command", "Command line",
            ]
        case .updates: ["Check automatically", "Install updates automatically", "Check now", "New versions"]
        case .advanced: ["Settings file", "All settings", "Diagnostics log"]
        }
    }

    /// The settings on the page as its rows spell them, each with what it is found by.
    func namedSettings(bundle: Bundle = .main) -> [(name: String, terms: SettingsSearch.Terms)] {
        settingNameKeys.map { String(localized: String.LocalizationValue($0), bundle: bundle) }.map { ($0, SettingsSearch.Terms([$0])) }
    }

    func searchTerms(bundle: Bundle = .main) -> SettingsSearch.Terms {
        let names = ([titleKey, summaryKey] + settingNameKeys).map { String(localized: String.LocalizationValue($0), bundle: bundle) }
        return SettingsSearch.Terms(names + extraSearchKeywords + (paneScope?.searchKeywords ?? []) + everydayWords(bundle: bundle))
    }
}
