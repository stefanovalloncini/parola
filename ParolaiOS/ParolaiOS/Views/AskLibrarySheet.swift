import SwiftUI
import ParolaCore

/// Questions about all the recordings at once. Each answer names the lines it comes from, a tap away.
struct AskLibrarySheet: View {
    let open: (LibraryCitation) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let end = "end"

    private var ask: AskLibrary { model.askLibrary }

    var body: some View {
        NavigationStack {
            Group {
                if ask.turns.isEmpty { start } else { conversation }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaBar(edge: .bottom) { AskLibraryComposer(ask: ask, scopeName: scopeName(ask.scope)).barBackdrop() }
            .scrollEdgeEffectStyle(.hard, for: .bottom)
            .navigationTitle("Ask Library")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !ask.turns.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Clear Conversation", systemImage: "eraser") { ask.clear() }
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .onChange(of: ask.landed) { _, landed in announce(landed) }
        .onChange(of: model.libraryRevision, initial: true) { _, _ in
            if case .entry(let id) = ask.scope, !model.libraryEntries.contains(where: { $0.id == id }) { ask.scope = .all }
        }
    }

    // MARK: - Before the first question

    private var start: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.regular) {
                Image(systemName: "sparkles")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("Ask anything about your recordings. The answer comes from what was said in them, with a link to each line.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
                if let obstacle = model.intelligence.note {
                    Text(verbatim: obstacle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                } else {
                    suggestions
                        .padding(.top, DS.Spacing.small)
                }
            }
            .padding(.horizontal, DS.Layout.screenMargin)
            .padding(.top, DS.Spacing.large)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private struct Suggestion: Identifiable {
        let question: String
        let symbol: String
        let scope: AskLibrary.Scope
        var id: String { question }
    }

    private var offered: [Suggestion] {
        var found = [Suggestion(question: String(localized: "What are my latest recordings about?"), symbol: "waveform", scope: ask.scope)]
        if ask.scope == .all, let meeting = model.libraryEntries.filter({ $0.category == .meeting }).max(by: { $0.createdAt < $1.createdAt }) {
            let title = LibraryEntryDisplay.listTitle(for: meeting, showsAITitle: .unlessNamed)
            found.insert(Suggestion(question: String(localized: "What was decided in “\(title)”?"), symbol: "person.2", scope: .entry(meeting.id)), at: 0)
        }
        found.append(Suggestion(question: String(localized: "What still has to be done?"), symbol: "checklist", scope: ask.scope))
        return found
    }

    private var suggestions: some View {
        VStack(spacing: DS.Spacing.small) {
            ForEach(offered) { suggestion in
                Button {
                    ask.scope = suggestion.scope
                    ask.ask(suggestion.question, reading: .everyRecording)
                } label: {
                    Label { Text(verbatim: suggestion.question).multilineTextAlignment(.leading) } icon: {
                        Image(systemName: suggestion.symbol).foregroundStyle(DS.Color.accentInk).frame(width: 24)
                    }
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, DS.Spacing.medium)
                    .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - Questions and answers

    private var conversation: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.large) {
                    ForEach(Array(ask.turns.enumerated()), id: \.element.id) { index, turn in
                        AskLibraryTurn(
                            turn: turn, scopeNote: note(at: index), isAnswering: ask.isAnswering && turn.id == ask.turns.last?.id,
                            open: { cited in
                                dismiss()
                                open(cited)
                            }
                        )
                    }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding(DS.Layout.screenMargin)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .onChange(of: ask.turns.last?.id) { _, _ in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
            // The recordings under an answer come all at once, below the fold.
            .onChange(of: ask.landed) { _, _ in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
        }
    }

    /// Said once, where it changes.
    private func note(at index: Int) -> String? {
        let scope = ask.turns[index].scope
        return scope == (index == 0 ? .all : ask.turns[index - 1].scope) ? nil : scopeName(scope)
    }

    private func scopeName(_ scope: AskLibrary.Scope) -> String {
        switch scope {
        case .all: return String(localized: "Whole Library")
        case .lastDays(let days): return String(localized: "Last \(days) Days")
        case .entry(let id):
            guard let entry = model.libraryEntries.first(where: { $0.id == id }) else { return String(localized: "Whole Library") }
            return LibraryEntryDisplay.listTitle(for: entry, showsAITitle: .unlessNamed)
        }
    }

    private func announce(_ landed: AskLibrary.Turn.ID?) {
        guard let turn = ask.turns.first(where: { $0.id == landed }) else { return }
        if let smallTalk = turn.smallTalk {
            AccessibilityNotification.Announcement(AskLibraryTurn.words(for: smallTalk)).post()
        } else if let answer = turn.answer {
            AccessibilityNotification.Announcement(ChatMarkdown.spoken(ChatMarkdown.blocks(LibraryAnswer.withoutCitations(answer.text)))).post()
        } else if let failure = turn.failure {
            AccessibilityNotification.Announcement(failure).post()
        }
    }
}

private struct AskLibraryTurn: View {
    let turn: AskLibrary.Turn
    let scopeNote: String?
    let isAnswering: Bool
    let open: (LibraryCitation) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.regular) {
            VStack(alignment: .trailing, spacing: DS.Spacing.tight) {
                if let scopeNote {
                    Text(verbatim: scopeNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                ChatBubble(message: ChatMessage(id: turn.id, role: .user, text: turn.question))
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            reply
        }
    }

    @ViewBuilder
    private var reply: some View {
        if let smallTalk = turn.smallTalk {
            Text(verbatim: Self.words(for: smallTalk))
        } else if let answer = turn.answer {
            finished(answer)
        } else if let failure = turn.failure {
            Label { Text(verbatim: failure) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
        } else if turn.words.allSatisfy(\.isWhitespace) {
            ChatBubble.thinking
        } else {
            words(AskCitationLinks.blocks(of: turn.words, from: turn.passages))
        }
    }

    @ViewBuilder
    private func finished(_ answer: LibraryAnswer) -> some View {
        if answer.foundNothing {
            (answer.missedPeriod
                ? Text("Nothing was recorded then.")
                : Text("No recording in this scope holds the words of your question. Try other words, or a wider scope."))
                .foregroundStyle(.secondary)
        } else if answer.text.isEmpty {
            Text("No response").foregroundStyle(.secondary)
        } else {
            words(AskCitationLinks.blocks(of: answer))
            if answer.cutOff { small(Text(verbatim: FailureText.message(for: ReplyCutOff()))) }
            if !answer.unsaid.isEmpty { small(Text("Not in the recordings: \(answer.unsaid.joined(separator: ", "))")) }
            if let count = answer.readPartsOf {
                small(count == 1 ? Text("Read parts of this recording") : Text("Read parts of \(count) recordings"))
            }
            sources(of: answer)
        }
    }

    private func small(_ text: Text) -> some View {
        text.font(.footnote).foregroundStyle(.secondary)
    }

    private func words(_ blocks: [ChatMarkdown.Block]) -> some View {
        ReplyText(blocks: blocks)
            .tint(DS.Color.accentInk)
            .environment(\.openURL, OpenURLAction { url in
                guard let cited = AskCitationLinks.citation(for: url, in: turn.passages.isEmpty ? turn.answer?.passages ?? [] : turn.passages) else {
                    return .systemAction
                }
                if title(of: cited) != nil { open(cited) }
                return .handled
            })
    }

    private func sources(of answer: LibraryAnswer) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(AskSource.all(in: answer)) { source in
                Divider()
                Button { open(source.first) } label: { row(source) }
                    .buttonStyle(.plain)
                    .disabled(title(of: source.first) == nil)
                    .accessibilityHint(Text("Open the recording at this line"))
            }
        }
        .contextMenu {
            Button { UIPasteboard.general.string = LibraryAnswer.withoutCitations(answer.text) } label: { Label("Copy Answer", systemImage: "doc.on.doc") }
        }
    }

    private func row(_ source: AskSource) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.small) {
            Text(verbatim: source.numbers.map(String.init).joined(separator: ", "))
                .foregroundStyle(DS.Color.accentInk)
            Text(verbatim: title(of: source.first) ?? source.first.title)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: ClockTime.string(source.first.start))
                .foregroundStyle(.secondary)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .font(.subheadline.monospacedDigit())
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// Nil once the recording is gone.
    private func title(of cited: LibraryCitation) -> String? {
        model.libraryEntries.first { $0.id == cited.entryID }.map { LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) }
    }

    /// What Parola says when nothing was asked.
    static func words(for smallTalk: SmallTalk) -> String {
        switch smallTalk {
        case .greeting: String(localized: "Hello! What would you like to know from your recordings?")
        case .thanks: String(localized: "You're welcome!")
        case .help: String(localized: "Ask anything about your recordings. The answer comes from what was said in them, with a link to each line.")
        }
    }
}

private struct AskLibraryComposer: View {
    @Bindable var ask: AskLibrary
    let scopeName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Menu {
                Picker("Recordings", selection: $ask.scope) {
                    if case .entry = ask.scope { Text(verbatim: scopeName).tag(ask.scope) }
                    Text("Whole Library").tag(AskLibrary.Scope.all)
                    ForEach(AskLibrary.dayRanges, id: \.self) { Text("Last \($0) Days").tag(AskLibrary.Scope.lastDays($0)) }
                }
            } label: {
                HStack(spacing: DS.Spacing.tight) {
                    Text(verbatim: scopeName).lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .font(.footnote.weight(.medium))
                .foregroundStyle(Color(.secondaryLabel))
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Recordings"))
            .accessibilityValue(Text(verbatim: scopeName))
            .padding(.leading, DS.Spacing.regular)
            field
        }
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.bottom, DS.Spacing.small)
        .frame(maxWidth: 680)
    }

    private var isSendDisabled: Bool { !ask.isAnswering && ask.draft.allSatisfy(\.isWhitespace) }

    private var field: some View {
        HStack(alignment: .bottom, spacing: DS.Spacing.small) {
            TextField("Ask about your recordings", text: $ask.draft, axis: .vertical)
                .lineLimit(1...5)
                .submitLabel(.send)
                // In a field that grows, the Send key types a line break and submits nothing.
                .onChange(of: ask.draft) { before, now in
                    guard now == before + "\n" else { return }
                    ask.draft = before
                    ask.sendDraft()
                }
            Button { ask.isAnswering ? ask.stop() : ask.sendDraft() } label: {
                Image(systemName: ask.isAnswering ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isSendDisabled ? Color.secondary : DS.Color.onAccent)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isSendDisabled ? Color(.tertiarySystemFill) : DS.Color.accentFill))
            }
            .accessibilityLabel(ask.isAnswering ? Text("Stop") : Text("Send"))
            .disabled(isSendDisabled)
        }
        .padding(.leading, 14)
        .padding(.trailing, DS.Spacing.snug)
        .padding(.vertical, DS.Spacing.snug)
        .background(Capsule(style: .continuous).fill(Color(.secondarySystemFill)))
    }
}
