import Foundation
import Testing
import ParolaCore
@testable import Parola
import ParolaTestSupport

@MainActor
@Suite("Another model for one attempt", .serialized)
struct OtherModelsTests {
    private func makeModel(managed: [String: Any]? = nil) -> AppModel {
        let defaults = temporaryDefaults()
        if let managed { defaults.set(managed, forKey: "com.apple.configuration.managed") }
        let model = AppModel(bootstrap: AppBootstrap(
            mode: .test, library: makeTempLibraryURL("other-models"), defaultsOverride: defaults, sideEffects: [], filePicker: SystemFilePicker(),
            enabledFeaturesOverride: Set(ParolaFeature.allCases), apiKeyStore: InMemoryAPIKeyStore(keys: [.openAI: "sk-test"])
        ))
        model.transcript = Transcript(
            segments: [TranscriptSegment(id: 0, start: 0, end: 4, text: "we ship the patch on Friday")], language: "en", modelName: "stub"
        )
        model.phase = .ready
        return model
    }

    private let ollama = AIServiceConfig(kind: .ollama, name: "Ollama", endpoint: URL(string: "http://127.0.0.1:11434")!, model: "llama3.2:3b")
    private let openAI = AIServiceConfig(kind: .openAI, name: "OpenAI", model: "gpt-4o-mini", hasKey: true)
    private let groq = AIServiceConfig(kind: .groq, name: "Groq", model: "llama-3.3-70b")

    /// The model for prompts fails, every other one answers with its own name.
    private func withModels<T: Sendable>(_ body: @MainActor () async throws -> T) async throws -> T {
        try await MockLanguageModelStore.shared.withLease {
            let store = MockLanguageModelStore.shared
            await store.clear()
            await store.install(provider: .foundation, response: MockLanguageModelResponse(
                failure: MockLanguageModelFailure(code: .modelError, message: "too long")
            ))
            await store.install(provider: .ollama, response: MockLanguageModelResponse(text: "- from ollama"))
            await store.install(provider: .openAI, response: MockLanguageModelResponse(text: "- from openai"))
            let result: Result<T, any Error>
            do { result = .success(try await body()) } catch { result = .failure(error) }
            await store.clear()
            return try result.get()
        }
    }

    @Test("the menu holds what could answer, without the model that failed and without a service that has no key")
    func options() {
        let model = makeModel()
        model.setAIServices([ollama, openAI, groq])
        model.aiUnavailableReason = nil
        #expect(OtherModels.options(in: model, besides: .onDevice).map(\.choice) == [ollama.choice, openAI.choice])
        #expect(OtherModels.options(in: model, besides: ollama.choice).map(\.choice) == [.onDevice, openAI.choice])
        #expect(OtherModels.options(in: model, besides: .onDevice).map(\.leavesThisMac) == [false, true])
        model.aiUnavailableReason = "Apple Intelligence is off."
        #expect(OtherModels.options(in: model, besides: ollama.choice).map(\.choice) == [openAI.choice])
        #expect(OtherModels.options(in: makeModel(), besides: .onDevice).isEmpty)
    }

    @Test("no online service is offered, or asked, while AI stays on this Mac or an administrator forbids it")
    func onlineIsForbidden() async throws {
        let managed = makeModel(managed: ["disableCloudLLM": true])
        managed.setAIServices([ollama, openAI])
        #expect(OtherModels.options(in: managed, besides: .onDevice).map(\.choice) == [ollama.choice])

        let kept = makeModel()
        kept.setAIServices([ollama, openAI])
        kept.settings.userPrivacyMode = true
        #expect(OtherModels.options(in: kept, besides: .onDevice).map(\.choice) == [ollama.choice])
        kept.acknowledgeRemoteAI()
        #expect(throws: CloudLLMError.self) { try OtherModels.checkAllowed(openAI.choice, in: kept) }

        let unread = makeModel()
        #expect(throws: CloudLLMError.self) { try OtherModels.checkAllowed(openAI.choice, in: unread) }
        unread.acknowledgeRemoteAI()
        #expect(throws: Never.self) { try OtherModels.checkAllowed(openAI.choice, in: unread) }
    }

    @Test("a prompt that failed says why, and runs on the model picked for it with no setting changed")
    func promptRunsOnce() async throws {
        try await withModels {
            let model = makeModel()
            model.setAIServices([ollama])
            model.runPrompt(try #require(Prompt.builtIns.first))
            let refused = await waitUntil(timeoutMs: 5000) { model.promptOutput?.failure != nil }
            #expect(refused)
            let failed = try #require(model.promptOutput)
            #expect(failed.failure?.asked == .onDevice)
            #expect(failed.failure?.message.contains("Prompt failed") == false)

            model.run(try #require(failed.job), with: ollama.choice)
            let answered = await waitUntil(timeoutMs: 5000) { model.promptOutput?.text == "- from ollama" }
            #expect(answered)
            #expect(model.languageModelSelection == .onDevice)
        }
    }

    @Test("a summary, chapters and tasks run on it too, and the summary names the one that wrote it")
    func otherJobsRunOnce() async throws {
        try await withModels {
            let model = makeModel()
            model.setAIServices([ollama])
            model.summariseTranscript()
            let summaryFailed = await waitUntil(timeoutMs: 5000) { model.summaryError != nil }
            #expect(summaryFailed)
            #expect(model.summaryError?.asked == .onDevice)
            model.summariseTranscript(with: ollama.choice)
            let summarised = await waitUntil(timeoutMs: 5000) { model.transcript?.summary != nil }
            #expect(summarised)
            #expect(model.transcript?.summary?.provider == "Ollama · llama3.2:3b")
            #expect(model.summaryError == nil)

            model.extractActionItems()
            let tasksFailed = await waitUntil(timeoutMs: 5000) { model.actionItemsError?.asked == .onDevice }
            #expect(tasksFailed)
            model.extractActionItems(with: ollama.choice)
            let tasksFound = await waitUntil(timeoutMs: 5000) { model.actionItems.map(\.task) == ["from ollama"] }
            #expect(tasksFound)

            model.extractSmartChapters()
            let chaptersFailed = await waitUntil(timeoutMs: 5000) { model.chaptersError?.asked == .onDevice }
            #expect(chaptersFailed)
            model.extractSmartChapters(with: ollama.choice)
            let chaptersRead = await waitUntil(timeoutMs: 5000) { model.chaptersError == nil && !model.isExtractingChapters }
            #expect(chaptersRead)
            #expect(model.languageModelSelection == .onDevice)
        }
    }
}
