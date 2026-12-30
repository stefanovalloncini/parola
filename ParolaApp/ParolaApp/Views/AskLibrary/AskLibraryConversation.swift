import AppKit
import SwiftUI
import ParolaCore

/// The questions and answers so far, in the reading column.
struct AskLibraryConversation: View {
    let ask: AskLibraryModel

    private static let end = "end"

    @Environment(AppModel.self) private var model
    @Environment(\.transcriptTextStep) private var textStep
    @State private var columnWidth: CGFloat = 0

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(ask.turns.enumerated()), id: \.element.id) { index, turn in
                        AskLibraryTurnView(
                            turn: turn,
                            arriving: ask.arriving?.turnID == turn.id ? ask.arriving : nil,
                            scopeNote: scopeNote(at: index),
                            questionWidth: columnWidth > 0 ? columnWidth * 0.75 : .infinity
                        )
                        .id(turn.id)
                        .padding(.top, index == 0 ? DS.Layout.pageTop : DS.Spacing.xlarge)
                    }
                    Color.clear
                        .frame(height: DS.Spacing.medium)
                        .id(Self.end)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { columnWidth = $0 }
                .readingColumnFrame(textStep)
            }
            .headerBandSource()
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onAppear { proxy.scrollTo(Self.end, anchor: .bottom) }
            .onChange(of: ask.arriving == nil) { _, ended in if ended { announceAnswer() } }
            .onChange(of: ask.turns.last?.id) { _, _ in
                if ask.turns.last?.smallTalk != nil { announceAnswer() }
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(Self.end, anchor: .bottom) }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// An answer asked for from another app is said by the dictation pill.
    private func announceAnswer() {
        guard model.appIsActive(), let turn = ask.turns.last else { return }
        if let smallTalk = turn.smallTalk {
            announce(AskLibraryModel.words(for: smallTalk))
        } else if let answer = turn.answer {
            announce(ChatMarkdown.spoken(ChatMarkdown.blocks(answer.mentions.drawn(LibraryAnswer.withoutCitations(answer.text)))))
        } else if let failure = turn.failure {
            announce(failure.message, priority: .high)
        }
    }

    /// Said once, where it changes: a question over the same recordings as the one before needs no note.
    private func scopeNote(at index: Int) -> String? {
        let turn = ask.turns[index]
        if turn.isAboutSelection { return turn.scopeName }
        return turn.scope == (index == 0 ? .all : ask.turns[index - 1].scope) ? nil : turn.scopeName
    }
}

/// One question and what came back.
struct AskLibraryTurnView: View {
    let turn: AskLibraryModel.Turn
    /// Set while this turn's answer is being written.
    let arriving: AskLibraryModel.Arriving?
    var scopeNote: String?
    var questionWidth: CGFloat = .infinity
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Layout.turnGap) {
            VStack(alignment: .trailing, spacing: DS.Spacing.snug) {
                if let scopeNote {
                    Text(verbatim: scopeNote)
                        .font(DS.Font.caption)
                        .foregroundStyle(DS.Color.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .accessibilityLabel(turn.isAboutSelection ? Text(verbatim: scopeNote) : Text("Recordings: \(scopeNote)"))
                }
                ChatBubble(message: ChatMessage(id: turn.id, role: .user, text: turn.question), maxUserWidth: questionWidth)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            if let smallTalk = turn.smallTalk {
                AskSmallTalkReply(ask: model.askLibrary, turn: turn, smallTalk: smallTalk)
            } else if let answer = turn.answer {
                if answer.foundNothing, !turn.isAboutSelection {
                    (answer.missedPeriod
                        ? Text("Nothing was recorded then.")
                        : Text("No recording in this scope holds the words of your question. Try other words, or a wider scope."))
                        .font(DS.Font.body)
                        .foregroundStyle(DS.Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    AskLibraryAnswerView(answer: answer, isAboutSelection: turn.isAboutSelection)
                }
            } else if let failure = turn.failure {
                ChatTurnFailure(failure: failure)
            } else if let arriving {
                ArrivingAnswer(arriving: arriving)
            }
        }
    }
}

/// The reply to a message that asked nothing, with questions to ask instead while it is the last word.
private struct AskSmallTalkReply: View {
    let ask: AskLibraryModel
    let turn: AskLibraryModel.Turn
    let smallTalk: SmallTalk

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            Text(verbatim: AskLibraryModel.words(for: smallTalk))
                .font(DS.Font.body)
                .foregroundStyle(DS.Color.primaryText)
                .fixedSize(horizontal: false, vertical: true)
                .axLeaf("Label.SmallTalk")
            if smallTalk != .thanks, ask.turns.last?.id == turn.id {
                AskSuggestionRows(ask: ask) {}
                    .padding(.horizontal, -DS.Spacing.small)
                    .opacity(ask.draftIsTyped ? 0 : 1)
                    .disabled(ask.draftIsTyped)
                    .accessibilityHidden(true, isEnabled: ask.draftIsTyped)
                    .rowStateAnimation(ask.draftIsTyped)
            }
        }
    }
}

/// The words so far, with each [n] a link from the moment it is complete.
private struct ArrivingAnswer: View {
    let arriving: AskLibraryModel.Arriving

    var body: some View {
        if arriving.live.replyID == nil {
            ChatThinkingIndicator(isActive: true)
                .accessibilityElement()
                .accessibilityLabel("Answering")
        } else {
            let passages = arriving.passages
            let shown = AskCitationLinks.shownNumbers(in: arriving.live.shown, from: passages)
            let mentions = SpeakerMentions(of: LibraryAnswer.speakers(citedIn: arriving.live.shown, from: passages))
            ChatReplyText(blocks: arriving.live.display.map { block in
                block.map { words, _ in mentions.drawn(AskCitationLinks.linking(passages, in: words, shown: shown)) }
            })
            .opensCitations(of: passages)
        }
    }
}

/// A finished answer, then the recordings it cites and Copy.
struct AskLibraryAnswerView: View {
    let answer: LibraryAnswer
    /// It answers a question about text another app showed, not about the library.
    var isAboutSelection = false

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.medium) {
            if answer.text.isEmpty {
                Text("No response")
                    .font(DS.Font.body)
                    .foregroundStyle(DS.Color.secondaryText)
            } else {
                ChatReplyText(blocks: AskCitationLinks.blocks(of: answer))
                    .opensCitations(of: answer.passages)
                if answer.cutOff {
                    Text(verbatim: FailureText.message(for: ReplyCutOff()))
                        .font(DS.Font.secondary)
                        .foregroundStyle(DS.Color.secondaryText)
                }
                if !answer.unsaid.isEmpty, !isAboutSelection {
                    Text("Not in the recordings: \(DictationEditText.list(answer.unsaid))")
                        .font(DS.Font.secondary)
                        .foregroundStyle(DS.Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                        .axLeaf("Label.Unsaid")
                }
                if let count = answer.readPartsOf {
                    (count == 1 ? Text("Read parts of this recording") : Text("Read parts of \(count) recordings"))
                        .font(DS.Font.secondary)
                        .foregroundStyle(DS.Color.secondaryText)
                        .axLeaf("Label.ReadParts")
                }
                VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                    ForEach(AskSource.all(in: answer)) { AskSourceRow(source: $0) }
                    CopyAnswerButton(answer: answer, isAboutSelection: isAboutSelection)
                        .padding(.top, DS.Spacing.hair)
                }
                .padding(.horizontal, -DS.Spacing.snug)
            }
        }
    }
}

private struct AskSourceRow: View {
    @Environment(AppModel.self) private var model
    let source: AskSource

    var body: some View {
        let title = model.citedTitle(source.first)
        let day = AppFormat.day(source.first.createdAt)
        let time = Timecode.format(source.first.start)
        Button { model.openCitation(source.first) } label: {
            HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.small) {
                Text(verbatim: source.numbers.map(String.init).joined(separator: ", "))
                    .foregroundStyle(DS.Color.secondaryText)
                    .fixedSize()
                Text(verbatim: title)
                    .foregroundStyle(DS.Color.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: day)
                    .foregroundStyle(DS.Color.secondaryText)
                    .fixedSize()
                Spacer(minLength: DS.Spacing.small)
                Text(verbatim: time)
                    .foregroundStyle(DS.Color.secondaryText)
                    .fixedSize()
            }
            .font(DS.Font.secondaryDigits)
            .padding(.horizontal, DS.Spacing.snug)
            .padding(.vertical, DS.Spacing.tight)
        }
        .buttonStyle(QuietButtonStyle(reach: .zero))
        .help("Open the recording at this line")
        .accessibilityLabel(Text(verbatim: "\(title), \(day), \(time)"))
        .axLeaf("Button.Source.\(source.numbers[0])")
    }
}

private struct CopyAnswerButton: View {
    let answer: LibraryAnswer
    let isAboutSelection: Bool
    @Environment(AppModel.self) private var model
    @State private var copied = false
    @State private var reset: Task<Void, Never>?

    var body: some View {
        Button {
            let text = AskLibraryModel.copyText(answer, title: model.citedTitle)
            // An answer about text another app showed goes back as it came.
            var copy: Task<Bool, Never>?
            if isAboutSelection { TranscriptPasteboard.write(text) } else { copy = PersonalDataHider.copy(text, from: model) }
            reset?.cancel()
            reset = Task { [copy] in
                guard await copy?.value ?? true, !Task.isCancelled else { return }
                copied = true
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(DS.Font.secondary)
                .foregroundStyle(DS.Color.secondaryText)
        }
        .buttonStyle(GlyphButtonStyle())
        .help("Copy Answer")
        .accessibilityLabel(copied ? "Copied" : "Copy Answer")
        .axLeaf("Button.CopyAnswer")
    }
}

private struct OpensCitations: ViewModifier {
    let passages: [LibraryPassage]
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            guard let citation = AskCitationLinks.citation(for: url, in: passages) else { return .systemAction }
            model.openCitation(citation)
            return .handled
        })
    }
}

private extension View {
    func opensCitations(of passages: [LibraryPassage]) -> some View {
        modifier(OpensCitations(passages: passages))
    }
}
