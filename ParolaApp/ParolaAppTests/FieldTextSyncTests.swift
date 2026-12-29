import AppKit
import SwiftUI
import Testing
@testable import Parola
import ParolaCore
import ParolaTestSupport

/// Words that a text expander or another tool sets through Accessibility while the cursor isn't in the field.
@MainActor
@Suite("Text set in the question field from outside")
struct FieldTextSyncTests {
    @Observable
    final class Drafts {
        var texts = ["", "The other recording's draft"]
        var open = 0
    }

    private struct Page: View {
        @Bindable var drafts: Drafts
        @FocusState private var focused: Bool

        var body: some View {
            let open = drafts.open
            ChatComposer(
                input: Binding(get: { drafts.texts[open] }, set: { drafts.texts[open] = $0 }),
                isReplying: false, isWaiting: false, hasFailed: false, isSendDisabled: false, focused: $focused, onSend: {}, onStop: {}
            ) { EmptyView() }
        }
    }

    /// A conversation taller than its page: the answer's text runs on behind the question field.
    private struct LongChat: View {
        let drafts: Drafts

        var body: some View {
            VStack(spacing: 0) {
                ScrollView {
                    Text(verbatim: String(repeating: "They agreed on the square and the band. ", count: 200)).textSelection(.enabled)
                }
                Page(drafts: drafts)
            }
        }
    }

    private func field(in view: NSView) -> NSTextField? {
        ((view as? NSTextField).flatMap { $0.isEditable ? $0 : nil }) ?? view.subviews.lazy.compactMap(field(in:)).first
    }

    @Test("a long answer above the field isn't taken for it")
    func longAnswer() async throws {
        let drafts = Drafts()
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("field-text-long"))
        let hosted = HostedWindow(LongChat(drafts: drafts).environment(model), width: 420, height: 320)
        defer { hosted.close() }
        let field = try #require(field(in: hosted.host))
        await settle(for: .milliseconds(50))
        field.cell?.setAccessibilityValue("Who brings the tables?")
        await waitUntil(timeoutMs: 5000) { drafts.texts[0] == "Who brings the tables?" }
        #expect(drafts.texts[0] == "Who brings the tables?")
    }

    @Test("they reach the draft every time, and never the draft of another recording")
    func reachesTheDraft() async throws {
        let drafts = Drafts()
        let model = AppModel(skipBootstrap: true, defaults: temporaryDefaults(), libraryURL: makeTempLibraryURL("field-text"))
        let hosted = HostedWindow(Page(drafts: drafts).environment(model), width: 700, height: 120)
        defer { hosted.close() }
        let field = try #require(field(in: hosted.host))
        for words in ["What did they agree on?", "And what is still open?"] {
            await settle(for: .milliseconds(50))
            field.cell?.setAccessibilityValue(words)
            await waitUntil(timeoutMs: 5000) { drafts.texts[0] == words }
        }
        drafts.texts[0] = ""
        await waitUntil(timeoutMs: 5000) { field.stringValue.isEmpty }
        field.cell?.setAccessibilityValue("Once more")
        await waitUntil(timeoutMs: 5000) { drafts.texts[0] == "Once more" }

        drafts.open = 1
        await waitUntil(timeoutMs: 5000) { field.stringValue == "The other recording's draft" }
        await settle()
        #expect(drafts.texts == ["Once more", "The other recording's draft"])
    }
}
