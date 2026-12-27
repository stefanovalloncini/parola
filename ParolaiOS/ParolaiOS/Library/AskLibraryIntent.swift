import AppIntents
import ParolaCore

/// A question about the recordings, asked by voice or from a shortcut without opening the app.
struct AskLibraryIntent: AppIntent {
    static let title: LocalizedStringResource = "Ask Library"
    static let description = IntentDescription("Answers a question from what was said in your recordings. It needs Apple Intelligence.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Question", requestValueDialog: "What do you want to know?")
    var question: String

    static var parameterSummary: some ParameterSummary {
        Summary("Ask \(\.$question)")
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let library = IntentPerformers.library.withLock({ $0 }) else { throw RecordingIntentError.unavailable }
        let answer: LibraryAnswer
        do {
            answer = try await AskLibrary.session(over: library).ask(question)
        } catch {
            throw Unanswered(reason: FailureText.message(for: error))
        }
        let text = answer.missedPeriod
            ? String(localized: "Nothing was recorded then.")
            : answer.text.isEmpty
                ? String(localized: "No recording holds the words of your question. Try other words.")
                : LibraryAnswer.withoutCitations(answer.text)
        return .result(value: text, dialog: "\(text)")
    }

    private struct Unanswered: Error, CustomLocalizedStringResourceConvertible {
        let reason: String
        var localizedStringResource: LocalizedStringResource { "\(reason)" }
    }
}
