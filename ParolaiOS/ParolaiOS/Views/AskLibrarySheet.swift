import SwiftUI
import ParolaCore

/// Questions about all the recordings at once. Each answer names the lines it comes from, a tap away.
struct AskLibrarySheet: View {
    let close: () -> Void
    let open: (LibraryCitation) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.isBesidePage) private var isBesidePage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let end = "end"

    private var ask: AskLibrary { model.askLibrary }

    var body: some View {
        Group {
            if isBesidePage {
                VStack(spacing: 0) {
                    PanelHead(close: close) {
                        Text("Ask Library").accessibilityAddTraits(.isHeader)
                    } tools: {
                        if !ask.turns.isEmpty {
                            clearButton
                                .labelStyle(.iconOnly)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, height: 44)
                                .contentShape(.rect)
                                .buttonStyle(.plain)
                                .hoverEffect()
                        }
                    }
                    page
                }
            } else {
                NavigationStack {
                    page
                        .navigationTitle("Ask Library")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            if !ask.turns.isEmpty {
                                ToolbarItem(placement: .topBarLeading) { clearButton }
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                Button(role: .close, action: close)
                            }
                        }
                }
            }
        }
        .closesOnEscape(isBesidePage ? nil : close)
        .onChange(of: ask.landed) { _, landed in announce(landed) }
        .onChange(of: model.libraryRevision, initial: true) { _, _ in
            if case .entry(let id) = ask.scope, !model.libraryEntries.contains(where: { $0.id == id }) { ask.scope = .all }
        }
    }

    private var clearButton: some View {
        Button("Clear Conversation", systemImage: "eraser") { ask.clear() }
    }

    private var page: some View {
        Group {
            if ask.turns.isEmpty { start } else { conversation }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaBar(edge: .bottom) { AskLibraryComposer(ask: ask, scopeName: scopeName(ask.scope)).barBackdrop() }
        .scrollEdgeEffectStyle(.hard, for: .bottom)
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
                    suggestions(offered)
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
            let title = model.openings.name(of: meeting)
            found.insert(Suggestion(question: String(localized: "What was decided in “\(title)”?"), symbol: "person.2", scope: .entry(meeting.id)), at: 0)
        }
        found.append(Suggestion(question: String(localized: "What still has to be done?"), symbol: "checklist", scope: ask.scope))
        return found
    }

    /// The ones not asked yet, where the conversation has nothing to go on with.
    private var furtherSuggestions: [Suggestion] {
        guard !ask.isAnswering, ask.turns.count <= 2, let last = ask.turns.last, last.gaveNothing, model.intelligence.note == nil else { return [] }
        let asked = Set(ask.turns.map(\.question))
        return offered.filter { !asked.contains($0.question) }
    }

    private func suggestions(_ offered: [Suggestion]) -> some View {
        VStack(spacing: DS.Spacing.small) {
            ForEach(offered) { suggestion in
                Button {
                    ask.scope = suggestion.scope
                    ask.ask(suggestion.question, reading: .everyRecording)
                } label: {
                    Label { Text(verbatim: suggestion.question).multilineTextAlignment(.leading) } icon: {
                        Image(systemName: suggestion.symbol).foregroundStyle(DS.Color.accentInk).frame(minWidth: 24)
                    }
                    .font(.subheadline)
                    .padding(.horizontal, DS.Spacing.medium)
                    .padding(.vertical, DS.Spacing.small)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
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
                            retry: ask.isAnswering ? nil : { ask.askAgain(turn) },
                            open: { cited in
                                // Beside the recording the answer stays, for its next source.
                                if !isBesidePage { close() }
                                open(cited)
                            }
                        )
                        .id(turn.id)
                    }
                    if !furtherSuggestions.isEmpty { suggestions(furtherSuggestions) }
                    Color.clear.frame(height: 1).id(Self.end)
                }
                .padding([.horizontal, .bottom], DS.Layout.screenMargin)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .contentMargins(.top, DS.Layout.screenMargin, for: .scrollContent)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .onChange(of: ask.turns.last?.id) { _, _ in
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
            // An answer that has come is read from its start; its sources follow under it.
            .onChange(of: ask.landed) { _, landed in
                guard let landed else { return }
                withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(landed, anchor: .top) }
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
            return model.openings.name(of: entry)
        }
    }

    private func announce(_ landed: AskLibrary.Turn.ID?) {
        guard let turn = ask.turns.first(where: { $0.id == landed }) else { return }
        if let smallTalk = turn.smallTalk {
            AccessibilityNotification.Announcement(AskLibraryTurn.words(for: smallTalk)).post()
        } else if let answer = turn.answer {
            AccessibilityNotification.Announcement(ChatMarkdown.spoken(ChatMarkdown.blocks(answer.mentions.drawn(LibraryAnswer.withoutCitations(answer.text))))).post()
        } else if let failure = turn.failure {
            AccessibilityNotification.Announcement(failure).post()
        }
    }
}

private struct AskLibraryTurn: View {
    let turn: AskLibrary.Turn
    let scopeNote: String?
    let isAnswering: Bool
    let retry: (() -> Void)?
    let open: (LibraryCitation) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var copied = false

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
            TurnFailure(reason: failure, retry: retry)
        } else if turn.words.allSatisfy(\.isWhitespace) {
            ChatBubble.thinking
        } else {
            words(NumberedAnswer.blocks(of: turn.words, from: turn.passages, isArriving: isAnswering))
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
            words(NumberedAnswer.blocks(of: answer.text, from: answer.passages))
            notes(on: answer)
            sources(of: answer)
        }
    }

    @ViewBuilder
    private func notes(on answer: LibraryAnswer) -> some View {
        if answer.cutOff || !answer.unsaid.isEmpty || answer.readPartsOf != nil {
            VStack(alignment: .leading, spacing: DS.Spacing.tight) {
                if answer.cutOff { small(Text(verbatim: FailureText.message(for: ReplyCutOff()))) }
                if !answer.unsaid.isEmpty { small(Text("Not in the recordings: \(answer.unsaid.joined(separator: ", "))")) }
                if let count = answer.readPartsOf {
                    small(count == 1 ? Text("Read parts of this recording") : Text("Read parts of \(count) recordings"))
                }
            }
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
            HStack {
                Text("Sources")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                copyButton(answer)
            }
            ForEach(NumberedAnswer.recordings(in: answer)) { source in
                if source.number > 1 { Divider().padding(.leading, typeSize.isAccessibilitySize ? 0 : Self.titleInset) }
                Button { open(source.moments[0]) } label: { row(source) }
                    .buttonStyle(.plain)
                    .disabled(title(of: source.moments[0]) == nil)
                    .accessibilityHint(Text("Open the recording at this line"))
                    .contextMenu {
                        if source.moments.count > 1, title(of: source.moments[0]) != nil {
                            ForEach(source.moments) { moment in
                                Button(ClockTime.string(moment.start), systemImage: "text.line.first.and.arrowtriangle.forward") { open(moment) }
                            }
                        }
                    }
            }
        }
    }

    private func copyButton(_ answer: LibraryAnswer) -> some View {
        Button {
            UIPasteboard.general.string = answer.mentions.drawn(LibraryAnswer.withoutCitations(answer.text))
            copied = true
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(copied ? Text("Copied") : Text("Copy Answer"))
        .task(id: copied) {
            guard copied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            copied = false
        }
    }

    private static let tileSide: CGFloat = 32
    private static let numberWidth: CGFloat = 18
    private static let titleInset = numberWidth + tileSide + DS.Spacing.small + DS.Spacing.regular

    private func row(_ source: NumberedAnswer.Recording) -> some View {
        let first = source.moments[0]
        let entry = entry(of: first)
        return HStack(spacing: DS.Spacing.small) {
            Text(verbatim: String(source.number))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(minWidth: Self.numberWidth, alignment: .leading)
            HStack(spacing: DS.Spacing.regular) {
                EntryTile(kind: entry.map(EntrySourceKind.init(entry:)) ?? .audio, side: Self.tileSide)
                    .opacity(entry == nil ? DS.Opacity.disabled : 1)
                VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                    Text(verbatim: title(of: first) ?? first.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                    Text(verbatim: facts(of: source))
                        .font(.footnote.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
        .padding(.vertical, DS.Spacing.small)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    /// The day, and the moments the answer comes from: the first three, for a recording it uses all over. Its very start alone says nothing.
    private func facts(of source: NumberedAnswer.Recording) -> String {
        let day = AppFormat.dayAndMonth(source.moments[0].createdAt)
        if source.moments.count == 1, source.moments[0].start < 1 { return day }
        let times = source.moments.prefix(3).map { ClockTime.string($0.start) }.joined(separator: ", ")
        let more = source.moments.count > 3 ? "…" : ""
        return "\(day) · \(times)\(more)"
    }

    private func entry(of cited: LibraryCitation) -> LibraryEntry? {
        model.libraryEntries.first { $0.id == cited.entryID }
    }

    /// Nil once the recording is gone.
    private func title(of cited: LibraryCitation) -> String? {
        entry(of: cited).map(model.openings.name)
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
