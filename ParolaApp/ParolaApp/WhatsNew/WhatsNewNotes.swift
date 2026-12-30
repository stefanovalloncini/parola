import Foundation
import ParolaCore

/// One thing a version brought: a sign, a few words and a sentence.
struct WhatsNewLine: Identifiable, Sendable {
    let symbol: String
    let title: LocalizedStringResource
    let text: LocalizedStringResource
    /// The line shows in a build that has any of these; a line that names none always shows.
    var features: Set<ParolaFeature> = []

    var id: String { title.key }
}

/// What a version tells, on one page.
struct WhatsNewPage: Identifiable, Sendable {
    let version: String
    let lines: [WhatsNewLine]

    var id: String { version }

    /// The page without the lines this build has no feature for; nil when none is left.
    func kept(for features: FeatureSet) -> WhatsNewPage? {
        let kept = lines.filter { $0.features.isEmpty || $0.features.contains(where: features.isEnabled) }
        return kept.isEmpty ? nil : WhatsNewPage(version: version, lines: kept)
    }
}

/// The lines of every version that has some, three to five each. `scripts/bump.sh` cuts no minor or major version without its own.
enum WhatsNewNotes {
    static let pages = [
        WhatsNewPage(version: "1.3.0", lines: [
            WhatsNewLine(
                symbol: "record.circle",
                title: "Records first",
                text: "Parola writes the text after you stop, so a speech model can no longer cut a recording short. To see the words while you record, turn it on in Settings."
            ),
            WhatsNewLine(
                symbol: "waveform",
                title: "Your recordings, drawn by their sound",
                text: "In the library and the player, in the colors of the people who speak. The library opens on your recordings."
            ),
            WhatsNewLine(
                symbol: "text.cursor",
                title: "Dictation at the cursor",
                text: "A small sign stands where you type and moves with your voice. Point at it to stop or cancel. It is the Near field style in Settings, Dictation.",
                features: [.dictation]
            ),
            WhatsNewLine(
                symbol: "arrow.triangle.branch",
                title: "Try another model",
                text: "When a summary or a prompt fails, run it once with another model you have set up.",
                features: [.ai]
            ),
            WhatsNewLine(
                symbol: "magnifyingglass",
                title: "Search that finds more",
                text: "\"esame\" finds \"l'esame\", with any apostrophe. Words are counted in Japanese, Chinese and Thai."
            ),
        ]),
        WhatsNewPage(version: "1.2.0", lines: [
            WhatsNewLine(
                symbol: "bubble.left.and.bubble.right",
                title: "Quicker answers in Chat",
                text: "With Apple Intelligence, Chat answers sooner about recordings of up to 20 minutes.",
                features: [.ai]
            ),
            WhatsNewLine(
                symbol: "quote.opening",
                title: "Fewer refusals",
                text: "Chat, prompts and dictation cleanup no longer stop at a quoted insult or threat, as in a witness statement.",
                features: [.ai]
            ),
            WhatsNewLine(
                symbol: DS.Symbol.speechModel,
                title: "Parakeet Ultra for more people",
                text: "Parola now suggests it on every Mac if it speaks your languages. It made fewer mistakes than Whisper Turbo in our tests."
            ),
            WhatsNewLine(
                symbol: "arrow.triangle.2.circlepath",
                title: "OpenAI services keep working",
                text: "OpenAI switches GPT-4o mini off on 14 January 2027. Services that used it now use GPT-6 Luna.",
                features: [.ai]
            ),
        ]),
        WhatsNewPage(version: "1.1.0", lines: [
            WhatsNewLine(
                symbol: "bubble.left.and.text.bubble.right",
                title: "Ask Library",
                text: "Ask a question across your recordings, and each answer cites the lines it comes from.",
                features: [.ai]
            ),
            WhatsNewLine(
                symbol: "character.cursor.ibeam",
                title: "Edit by voice",
                text: "Select text in any app, hold Shift with the dictation shortcut and say what to change.",
                features: [.dictation]
            ),
            WhatsNewLine(
                symbol: "note.text",
                title: "Notes while you record",
                text: "Open Notes during a recording, and each line keeps the time you began it.",
                features: [.micRecording, .meetings]
            ),
            WhatsNewLine(
                symbol: "waveform",
                title: "Transcripts open at once",
                text: "With Whisper the first lines come within seconds, and the text stays on the same page."
            ),
            WhatsNewLine(
                symbol: DS.Symbol.speechModel,
                title: "Two new speech models",
                text: "Settings ▸ Local Models has Cohere Transcribe 2.0 Nano, the most accurate in our tests on Italian and distant voices, and Parakeet TDT Ultra, the fastest."
            ),
        ]),
    ]
}
