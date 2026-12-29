import SwiftUI
import ParolaCore

struct ChatSheet: View {
    let entry: LibraryEntry
    let transcript: Transcript
    let close: () -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isBesidePage) private var isBesidePage

    private var chat: Chat { model.chats[entry.id] }

    var body: some View {
        Group {
            if isBesidePage {
                VStack(spacing: 0) {
                    heading
                    page
                }
            } else {
                NavigationStack {
                    page
                        .navigationTitle("Chat")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(role: .close, action: close)
                            }
                        }
                }
            }
        }
        .task(id: Contents(segments: transcript.segments, lastTurn: transcript.chatHistory?.last?.id, obstacle: model.intelligence.obstacle)) {
            await chat.open(canAnswer: model.intelligence.isOffered)
        }
        .onDisappear { chat.close() }
    }

    private var heading: some View {
        HStack {
            Text("Chat")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Close", systemImage: "xmark", action: close)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .hoverEffect()
        }
        .padding(.leading, DS.Layout.screenMargin)
        .padding(.trailing, DS.Spacing.small)
    }

    private var page: some View {
        Group {
            if let error = chat.obstacle, chat.history.isEmpty, chat.unanswered == nil {
                ContentUnavailableView(
                    "Chat unavailable",
                    systemImage: "exclamationmark.bubble",
                    description: Text(error)
                )
            } else if !chat.isReady, chat.history.isEmpty, !chat.isAnswering, chat.unanswered == nil {
                ProgressView()
            } else {
                messages
                    .safeAreaBar(edge: .bottom) {
                        if chat.isReady || chat.isAnswering { composer.barBackdrop() } else if let obstacle = chat.obstacle { whyNotNow(obstacle) }
                    }
                    .scrollEdgeEffectStyle(.hard, for: .bottom)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What the chat is made from: with other words, or a model that has come or gone, it is made again.
    private struct Contents: Equatable {
        let segments: [TranscriptSegment]
        let lastTurn: ChatMessage.ID?
        let obstacle: LanguageModelFactory.OnDeviceUnavailability?
    }

    private static let end = "end"

    private struct Suggestion: Identifiable {
        let title: String
        let prompt: String
        var id: String { prompt }
    }

    private static var suggestions: [Suggestion] {
        [
            Suggestion(title: String(localized: "Summary"), prompt: String(localized: "Summarize this transcript.")),
            Suggestion(title: String(localized: "Action Items"), prompt: String(localized: "List the action items from this transcript.")),
            Suggestion(title: String(localized: "Key Decisions"), prompt: String(localized: "List the key decisions made in this transcript.")),
        ]
    }

    /// The ones not asked yet, under a chat that is still short.
    private var furtherSuggestions: [Suggestion] {
        guard chat.isReady, !chat.isAnswering, chat.history.count <= 4 else { return [] }
        let asked = Set((chat.history + [chat.unanswered?.question].compactMap(\.self)).filter { $0.role == .user }.map(\.text))
        return Self.suggestions.filter { !asked.contains($0.prompt) }
    }

    @ViewBuilder
    private var messages: some View {
        if chat.history.isEmpty, !chat.isAnswering, chat.unanswered == nil {
            emptyState
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: DS.Spacing.regular) {
                        if transcript.isStaleAfterTrim(.chat) { BeforeTrimNote(part: .chat) }
                        ForEach(chat.history) { msg in
                            ChatBubble(message: msg)
                                .id(msg.id)
                                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                        }
                        if let asked = chat.asked {
                            ChatBubble(message: asked)
                                .transition(.opacity)
                            Group {
                                if ChatBubble.displayText(chat.reply).isEmpty {
                                    ChatBubble.thinking
                                } else {
                                    ChatBubble(message: ChatMessage(id: asked.id, role: .assistant, text: chat.reply))
                                }
                            }
                        } else if let unanswered = chat.unanswered {
                            ChatBubble(message: unanswered.question)
                            TurnFailure(reason: unanswered.reason, retry: chat.isReady ? { chat.askAgain() } : nil)
                        }
                        if !furtherSuggestions.isEmpty {
                            FlowLayout(spacing: DS.Spacing.small) { chips(furtherSuggestions) }
                                .padding(.top, DS.Spacing.tight)
                                .transition(.opacity)
                        }
                        Color.clear.frame(height: 1).id(Self.end)
                    }
                    .padding([.horizontal, .bottom], DS.Layout.screenMargin)
                    .animation(reduceMotion ? DS.Motion.crossfade : DS.Motion.takeEntry, value: chat.history.count)
                }
                .contentMargins(.top, DS.Layout.screenMargin, for: .scrollContent)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
                .onChange(of: [chat.asked?.id, chat.history.last?.id]) { before, _ in
                    withAnimation(reduceMotion ? nil : .default) {
                        // An answer that has come is read from its start.
                        if chat.asked == nil, chat.unanswered == nil, let question = before[0] {
                            proxy.scrollTo(question, anchor: .top)
                        } else {
                            proxy.scrollTo(Self.end, anchor: .bottom)
                        }
                    }
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(systemName: "bubble.left.and.text.bubble.right")
                .font(.system(size: 44))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("Ask anything about this transcript.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, DS.Spacing.regular)
            ViewThatFits(in: .horizontal) {
                HStack(spacing: DS.Spacing.small) { chips(Self.suggestions) }
                VStack(spacing: typeSize.isAccessibilitySize ? DS.Spacing.small : 0) { chips(Self.suggestions) }
            }
            .padding(.top, DS.Spacing.large)
            .padding(.horizontal, DS.Layout.screenMargin)
            Spacer()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private func chips(_ suggestions: [Suggestion]) -> some View {
        ForEach(suggestions) { suggestion in
            FilterChip(title: suggestion.title, isSelected: false) { chat.send(suggestion.prompt) }
        }
    }

    /// In the composer's place under a chat that can be read and not gone on with.
    private func whyNotNow(_ reason: String) -> some View {
        Text(verbatim: reason)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, DS.Layout.screenMargin)
            .padding(.vertical, DS.Spacing.regular)
    }

    private var composer: some View {
        @Bindable var chat = chat
        return HStack(alignment: .bottom, spacing: DS.Spacing.small) {
            TextField("Ask about this transcript…", text: $chat.draft, axis: .vertical)
                .lineLimit(1...5)
                .submitLabel(.send)
                // In a field that grows, the Send key types a line break and submits nothing.
                .onChange(of: chat.draft) { before, now in
                    guard now == before + "\n" else { return }
                    chat.draft = before
                    chat.sendDraft()
                }
            Button { chat.isAnswering ? chat.stop() : chat.sendDraft() } label: {
                Image(systemName: chat.isAnswering ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isSendDisabled ? Color.secondary : DS.Color.onAccent)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isSendDisabled ? Color(.tertiarySystemFill) : DS.Color.accentFill))
            }
            .accessibilityLabel(chat.isAnswering ? Text("Stop") : Text("Send"))
            .disabled(isSendDisabled)
        }
        .padding(.leading, 14)
        .padding(.trailing, DS.Spacing.snug)
        .padding(.vertical, DS.Spacing.snug)
        .background(Capsule(style: .continuous).fill(Color(.secondarySystemFill)))
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.small)
    }

    private var isSendDisabled: Bool {
        !chat.isAnswering && Self.isSendDisabled(input: chat.draft, isSending: false)
    }

    static func isSendDisabled(input: String, isSending: Bool) -> Bool {
        input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending
    }

}

struct ChatBubble: View {
    let message: ChatMessage
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let isUser = message.role == .user
        let blocks = isUser ? [] : ChatMarkdown.blocks(shown)
        let cutNote = message.cutOff == true ? FailureText.message(for: ReplyCutOff()) : nil
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            if shown.isEmpty {
                Text("No response")
                    .italic()
                    .foregroundStyle(.secondary)
            } else if isUser {
                Text(verbatim: shown)
                    .foregroundStyle(DS.Color.onAccent)
            } else {
                ReplyText(blocks: blocks, fillsWidth: false, isSelectable: false)
            }
            if let cutNote {
                Text(verbatim: cutNote)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DS.Spacing.regular)
        .padding(.vertical, 9)
        .background(isUser ? DS.Color.accentFill : Color(uiColor: .secondarySystemBackground))
        .clipShape(RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
        .contextMenu {
            if !shown.isEmpty {
                Button(action: copy) { Label("Copy", systemImage: "doc.on.doc") }
            }
        }
        .frame(maxWidth: .infinity, alignment: isUser ? .trailing : .leading)
        .padding(isUser ? .leading : .trailing, typeSize.isAccessibilitySize ? DS.Spacing.large : 88)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spokenLabel(blocks, cutNote: cutNote))
        .accessibilityActions {
            if !shown.isEmpty { Button("Copy", action: copy) }
        }
    }

    /// The reply as it was written, Markdown marks included.
    private func copy() {
        UIPasteboard.general.string = shown
    }

    static var thinking: some View {
        Image(systemName: "ellipsis")
            .symbolEffect(.variableColor.iterative)
            .foregroundStyle(.secondary)
            .padding(.horizontal, DS.Spacing.regular)
            .padding(.vertical, 9)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DS.Radius.bubble, style: .continuous))
            .accessibilityLabel(Text("Thinking…"))
    }

    private var shown: String { Self.displayText(message.text) }

    private func spokenLabel(_ blocks: [ChatMarkdown.Block], cutNote: String?) -> Text {
        if message.role == .user { return Text("\(String(localized: "You")): \(shown)") }
        let words = shown.isEmpty ? String(localized: "No response") : ChatMarkdown.spoken(blocks)
        return Text("\(String(localized: "Assistant")): \([words, cutNote].compactMap(\.self).joined(separator: "\n"))")
    }

    static func displayText(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
