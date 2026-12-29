import AppKit
import ApplicationServices
import Foundation
import os
import Testing
@testable import Parola
import ParolaCore
import ParolaDictation
import ParolaTestSupport

/// What becomes of a take into a password field, from the field's answer to the last place its words could stay.
@MainActor
@Suite("Dictating a password", .serialized)
struct DictationPasswordTests {
    private struct SaysRecorder: DictationRecorder {
        func start() async throws {}
        func stopAndTranscribe() async throws -> String { "hunter two send" }
    }

    private struct LiveRecorder: DictationRecorder {
        let words: AsyncStream<String>
        func start() async throws {}
        func stopAndTranscribe() async throws -> String { "anna hunter two" }
        func partials() async -> AsyncStream<String> { words }
    }

    private struct Spy: TextInserter {
        let texts = OSAllocatedUnfairLock(initialState: [String]())
        func insert(_ text: String) async throws { texts.withLock { $0.append(text) } }
    }

    private func makeModel(_ service: AIServiceConfig? = nil) -> AppModel {
        let model = AppModel(bootstrap: AppBootstrap(
            mode: .test, library: makeTempLibraryURL("password"), defaultsOverride: temporaryDefaults(), sideEffects: [],
            filePicker: SystemFilePicker(), enabledFeaturesOverride: Set(ParolaFeature.allCases),
            apiKeyStore: InMemoryAPIKeyStore(keys: [.openAI: "sk-test"])
        ))
        model.settings.dictationPerAppOverridesJSON = "{}"
        if let service {
            model.acknowledgeRemoteAI()
            model.setAIServices(model.aiServices + [service])
            model.setLanguageModel(service.choice, for: .dictationCleanup)
        }
        return model
    }

    private let online = AIServiceConfig(kind: .openAI, name: "OpenAI", endpoint: nil, model: "gpt-6-luna")

    /// Everything that changes a dictation's words, switched on.
    private func dressUp(_ model: AppModel) {
        model.settings.dictationCleanupPromptID = Prompt.dictationBuiltIns[0].id.uuidString
        model.ruleLists.wordRules = [FindReplaceRule(find: "hunter", replace: "Hunter", appliesTo: .dictation)]
        model.ruleLists.snippets = [Snippet(trigger: "two", replacement: "anna@example.com")]
        model.settings.dictationEndWordSends = true
        model.settings.dictationPressesReturn = true
    }

    private func withMocks<T: Sendable>(_ body: @MainActor () async throws -> T) async throws -> T {
        try await MockLanguageModelStore.shared.withLease {
            await MockLanguageModelStore.shared.clear()
            await MockLanguageModelStore.shared.install(provider: .openAI, response: MockLanguageModelResponse(text: "Hunter two, send."))
            await MockLanguageModelStore.shared.install(provider: .foundation, response: MockLanguageModelResponse(text: "Hunter two, send."))
            do {
                let value = try await body()
                await MockLanguageModelStore.shared.clear()
                return value
            } catch {
                await MockLanguageModelStore.shared.clear()
                throw error
            }
        }
    }

    // MARK: - What the field says

    private func secrecy(secureInput: Bool = false, _ answers: @escaping (String) -> AccessibilityQuestions.Answer) -> DictationFieldSecrecy {
        FocusedFieldLocator.secrecy(secureInputIsOn: secureInput, isTrusted: true, asking: AccessibilityQuestions { _, attribute, _ in answers(attribute) })
    }

    @Test("secure input, a password field and an app that doesn't answer are told from a field that is none")
    func fieldAnswers() {
        let element = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        func field(_ error: AXError, _ subrole: String?) -> (String) -> AccessibilityQuestions.Answer {
            { $0 == kAXFocusedUIElementAttribute ? (.success, element) : (error, subrole as CFString?) }
        }
        #expect(secrecy(secureInput: true) { _ in Issue.record("nobody needs asking"); return (.cannotComplete, nil) } == .secure)
        #expect(secrecy(field(.success, kAXSecureTextFieldSubrole)) == .secure)
        #expect(secrecy(field(.cannotComplete, nil)) == .unknown)
        #expect(secrecy { _ in (.cannotComplete, nil) } == .unknown)
        #expect(secrecy(field(.attributeUnsupported, nil)) == .open)
        #expect(secrecy { _ in (.noValue, nil) } == .open, "an app that names no focus")
    }

    // MARK: - What a take into it is bound to

    @Test("no clean-up, word list, snippet, send word, Return or translation touches it, and it is typed, not pasted")
    func boundAsHeard() async throws {
        let model = makeModel(online)
        dressUp(model)
        for language in [nil, "it"] as [String?] {
            let bind = try #require(model.dictationPipelineConfiguration(translatingInto: language).bind)
            let binding = bind(DictationTarget(processID: 1, bundleID: "com.apple.Safari", secrecy: .secure))
            #expect(await binding.postProcessor.processReporting("hunter two send") == ProcessedText(text: "hunter two send"))
            #expect(binding.translatesInto == nil)
            let inserter = try #require(binding.inserter as? TargetedTextInserter)
            #expect(inserter.textAsInserted("hunter two send") == "hunter two send")
            #expect(inserter.send == DictationSend())
            #expect(!inserter.leavesCopy)
            let typed = try #require(inserter.base as? KeystrokeTextInserter)
            #expect(!typed.leavesCopy)
        }
        #expect(model.ruleLists.wordRuleHits.drain().isEmpty)
    }

    @Test("a field that may be one keeps the words from an online service, and lets a model on this Mac have them")
    func maybePassword() async throws {
        let (away, open, here) = try await withMocks { () -> (ProcessedText, ProcessedText, ProcessedText) in
            @MainActor func processed(_ model: AppModel, _ secrecy: DictationFieldSecrecy) async throws -> ProcessedText {
                model.settings.dictationCleanupPromptID = Prompt.dictationBuiltIns[0].id.uuidString
                let bind = try #require(model.dictationPipelineConfiguration().bind)
                return await bind(DictationTarget(processID: 1, secrecy: secrecy)).postProcessor.processReporting("hunter two send")
            }
            let model = makeModel(online)
            return (try await processed(model, .unknown), try await processed(model, .open), try await processed(makeModel(), .unknown))
        }
        #expect(!away.cleanedUp)
        #expect(away.cleanupFailure == .maybePassword)
        #expect(open.cleanedUp, "the same service gets an ordinary field's words")
        #expect(here.cleanedUp)
    }

    @Test("an edit in such a field asks no online service")
    func maybePasswordEdit() async throws {
        let request = DictationEditRequest(instruction: "shorter", selection: "a long sentence to shorten")
        let (away, open) = try await withMocks {
            let model = makeModel(online)
            return (await model.dictationEditRunner(staysOnMac: true)(request), await model.dictationEditRunner()(request))
        }
        #expect(away == .refused(DictationEditText.failed(.maybePassword)))
        #expect(open != away)
    }

    // MARK: - Where the words could stay

    @Test("what can't be typed is left on no clipboard", arguments: ["switched", "refused", "denied"])
    func noCopy(_ why: String) async {
        let pasteboard = NSPasteboard(name: NSPasteboard.Name("password-test-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setString("earlier clip", forType: .string)
        let count = pasteboard.changeCount
        var inserter = TargetedTextInserter(
            base: KeystrokeTextInserter(trustCheck: { false }, pasteboardName: pasteboard.name, leavesCopy: false),
            target: DictationTarget(processID: 41, secrecy: .secure), pasteboardName: pasteboard.name, leavesCopy: false
        )
        inserter.frontmostProcessID = { why == "switched" ? 42 : 41 }
        inserter.focusRefusesText = { _ in why == "refused" }
        await #expect(throws: TextInsertionError.passwordNotTyped) { try await inserter.insert("hunter two") }
        #expect(pasteboard.changeCount == count)
        #expect(!TextInsertionError.leavesTextOnClipboard(TextInsertionError.passwordNotTyped.errorDescription ?? ""))
    }

    @Test("a take whose app nobody could name still goes in")
    func unnamedApp() async throws {
        let typed = Spy()
        var inserter = TargetedTextInserter(base: typed, target: DictationTarget(processID: 0, secrecy: .unknown))
        inserter.frontmostProcessID = { 41 }
        try await inserter.insert("a long mail")
        #expect(typed.texts.withLock { $0 } == ["a long mail"])
    }

    @Test("a whole take leaves no record and no held text, and the next one into an ordinary field is kept")
    func wholeTake() async {
        let model = makeModel()
        dressUp(model)
        let typed = Spy(), field = OSAllocatedUnfairLock(initialState: DictationFieldSecrecy.secure)
        let controller = model.dictationController
        controller.recorderFactory = { _ in SaysRecorder() }
        controller.inserterFactory = { typed }
        controller.fieldSecrecy = { field.withLock { $0 } }
        model.settings.dictationEnabled = true

        controller.simulatePress()
        #expect(await waitUntil { model.dictationState == .listening })
        controller.simulateRelease()
        #expect(await waitUntil { typed.texts.withLock { $0 } == ["hunter two send"] && model.dictationState == .idle })
        #expect(controller.lastRecordID == nil)

        controller.simulatePress()
        #expect(await waitUntil { model.dictationState == .listening })
        await controller.holdTake()?.value
        #expect(await waitUntil { if case .failed = model.dictationState { true } else { false } })
        #expect(controller.heldText == nil)
        #expect(model.dictationHistory.records.isEmpty)
        #expect(typed.texts.withLock { $0.count } == 1)

        field.withLock { $0 = .open }
        controller.simulatePress()
        #expect(await waitUntil { model.dictationState == .listening })
        controller.simulateRelease()
        #expect(await waitUntil { model.dictationHistory.records.count == 1 })
        model.abortDictation()
    }

    @Test("a take that moves into a password field shows no more words, not even in the field after it")
    func wordsOnTheWay() async {
        let model = makeModel(), isPassword = OSAllocatedUnfairLock(initialState: false)
        model.secureInputIsOn = { isPassword.withLock { $0 } }
        let controller = model.dictationController, words = AsyncStream<String>.makeStream()
        controller.recorderFactory = { _ in LiveRecorder(words: words.stream) }
        controller.inserterFactory = { Spy() }
        controller.fieldSecrecy = { .open }
        model.settings.dictationEnabled = true
        controller.simulatePress()
        #expect(await waitUntil { model.dictationState == .listening })
        words.continuation.yield("anna")
        #expect(await waitUntil { controller.partialText == "anna" })
        isPassword.withLock { $0 = true }
        words.continuation.yield("anna hunter")
        #expect(await waitUntil { controller.partialText.isEmpty })
        isPassword.withLock { $0 = false }
        words.continuation.yield("anna hunter two")
        await settle()
        #expect(controller.partialText.isEmpty)
        words.continuation.finish()
        model.abortDictation()
    }

    @Test("a crash brings back a dictation's sound, never one that began in a password field")
    func crashLeavesNothing() throws {
        let model = makeModel()
        model.secureInputIsOn = { true }
        #expect(model.pressedPipelineConfiguration().beganInPasswordField)
        #expect(!model.pressedPipelineConfiguration().keepsAudio)

        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("password-scratch-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let then = Date().addingTimeInterval(-3600)
        let files = try [RecordingScratch.dictationPrefix, RecordingScratch.privatePrefix].map { prefix in
            let url = folder.appendingPathComponent("\(prefix)-1.wav")
            try Data(count: 40_000).write(to: url)
            return (url: url, modified: then)
        }
        let found = AppModel.interruptedDictations(in: files, inUse: [], now: Date())
        #expect(found.offered.map(\.url) == [files[0].url])
        #expect(found.empty == [files[1].url])
    }

    @Test("the speech of a dictation is always written on this Mac")
    func speechStaysHere() async {
        let recorder = MicDictationRecorder(model: "openai_whisper-tiny", language: "en")
        #expect(await recorder.transcriptionOptions().cloud == nil)
    }
}
