import SwiftUI
import ParolaCore

/// Where a line is cut: the words before and after, without the space between them.
struct LineCut: Hashable {
    let head: String
    let tail: String

    /// A tap puts the cursor right after a word, so the full stop or comma that follows it stays with that word.
    init?(_ text: String, at cursor: String.Index) {
        var index = cursor
        if index > text.startIndex, !text[text.index(before: index)].isWhitespace {
            index = text[index...].firstIndex { !$0.closesWords } ?? text.endIndex
        }
        head = text[..<index].trimmingCharacters(in: .whitespacesAndNewlines)
        tail = text[index...].trimmingCharacters(in: .whitespacesAndNewlines)
        if head.isEmpty || tail.isEmpty { return nil }
    }
}

private extension Character {
    var closesWords: Bool {
        guard let category = unicodeScalars.first?.properties.generalCategory else { return false }
        return [.otherPunctuation, .closePunctuation, .finalPunctuation].contains(category) && !"¿¡".contains(self)
    }
}

/// The two lines a cut makes, to listen to them and to say who speaks the second.
struct SplitLinePage: View {
    let line: TranscriptSegment
    let cut: LineCut
    /// The speakers of the transcript.
    let speakers: [String]
    /// The name is nil when the second line stays with the first one's speaker. False leaves the page open.
    let split: (_ name: String?) async -> Bool
    let done: () -> Void
    @Environment(AppModel.self) private var model
    @State private var name: String
    /// A speaker of the transcript that was tapped.
    @State private var tapped: String?
    @State private var recent: [String] = []
    @State private var isSaving = false
    @FocusState private var nameFocused: Bool

    init(line: TranscriptSegment, cut: LineCut, speakers: [String], split: @escaping (_ name: String?) async -> Bool, done: @escaping () -> Void) {
        self.line = line
        self.cut = cut
        self.speakers = speakers
        self.split = split
        self.done = done
        _name = State(initialValue: line.speaker.map(SpeakerWords.field) ?? "")
    }

    var body: some View {
        let parts = [line].split(at: 0, head: cut.head, tail: cut.tail)?.segments ?? []
        Form {
            if let first = parts.first {
                Section {
                    Text(verbatim: first.text)
                } header: {
                    LineHeader(line: first, speaker: TranscriptDetailView.speakerLabel(for: line.speaker), color: color(of: line.speaker ?? ""))
                }
            }
            if let second = parts.last {
                Section {
                    Text(verbatim: second.text)
                    HStack(spacing: DS.Spacing.regular) {
                        SpeakerBadge(name: SpeakerWords.app.drawn(secondSpeaker), color: color(of: secondSpeaker))
                        TextField("Name", text: $name, prompt: Text(verbatim: line.speaker.map(SpeakerWords.app.placeholder) ?? String(localized: "Name")))
                            .focused($nameFocused)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.words)
                            .submitLabel(.done)
                    }
                } header: {
                    LineHeader(line: second, speaker: nil, color: .primary)
                }
            }
            let others = speakers.filter { $0 != secondSpeaker }
            if !others.isEmpty {
                Section("Speakers in this transcript") { NameChips(names: others, pick: pick) }
            }
            if !recent.isEmpty {
                Section("Recent") { NameChips(names: recent, pick: pick) }
            }
        }
        .formColors()
        .navigationTitle("Split Line")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                ConfirmButton("Split", action: save)
                    .disabled(isSaving)
            }
        }
        .task {
            recent = await model.peopleStore.suggestions(limit: 8).map(\.name).filter { !speakers.contains($0) }
        }
    }

    /// Who says the second line: the speaker that was tapped while the field still says so, the one a typed name reads like, or a new name.
    /// Of a voice nobody named, an empty field means the line stays theirs.
    private var secondSpeaker: String {
        if let tapped, SpeakerWords.app.drawn(tapped) == name { return tapped }
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.isEmpty else { return SpeakerWords.app.label(typed: typed, among: speakers) }
        return line.speaker.flatMap { SpeakerWords.isDetected($0) ? $0 : nil } ?? ""
    }

    private func color(of name: String) -> Color {
        DS.speakerColor(for: name, slots: DS.speakerSlots(labels: speakers))
    }

    private func pick(_ name: String) {
        self.name = SpeakerWords.app.drawn(name)
        tapped = name
        nameFocused = false
    }

    private func save() {
        guard !isSaving else { return }
        isSaving = true
        let name = secondSpeaker.isEmpty || secondSpeaker == line.speaker ? nil : secondSpeaker
        Task {
            if await split(name) { done() }
            isSaving = false
        }
    }
}

/// Who says a line and when, over its words, with a button that plays only that line.
struct LineHeader: View {
    let line: TranscriptSegment
    /// Nil where the page names nobody.
    let speaker: String?
    let color: Color
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        // Large text, or a long word for Play, would leave no room for the name.
        ViewThatFits(in: .horizontal) {
            row(namesPlay: true)
            row(namesPlay: false)
        }
        .font(.subheadline)
        .textCase(nil)
    }

    private func row(namesPlay: Bool) -> some View {
        HStack(spacing: DS.Spacing.small) {
            if let speaker {
                Text(verbatim: SpeakerWords.app.drawn(speaker))
                    .fontWeight(.semibold)
                    .foregroundStyle(color)
                    .lineLimit(1)
            }
            Text(verbatim: TranscriptDetailView.segmentTimecode(line.start))
                .monospacedDigit()
            Spacer(minLength: DS.Spacing.small)
            if playback.hasAudio { playButton(isNamed: namesPlay) }
        }
    }

    /// Two of these can share a page, and only the line that is heard offers Pause.
    private var isPlaying: Bool {
        playback.isPlaying && playback.currentTime >= line.start && playback.currentTime < line.end
    }

    private func playButton(isNamed: Bool) -> some View {
        let isPlaying = isPlaying
        return Button {
            isPlaying ? playback.pause() : playback.play(from: line.start, to: line.end)
        } label: {
            // Both stand in it, so the button keeps its width.
            ZStack {
                playFace("Play", symbol: "play.fill", isNamed: isNamed).opacity(isPlaying ? 0 : 1)
                playFace("Pause", symbol: "pause.fill", isNamed: isNamed).opacity(isPlaying ? 1 : 0)
            }
            .fixedSize()
        }
        .quietButton()
        .accessibilityLabel(isPlaying ? Text("Pause") : Text("Play"))
    }

    @ViewBuilder
    private func playFace(_ title: LocalizedStringKey, symbol: String, isNamed: Bool) -> some View {
        if isNamed {
            // A form gives a label's sign a column of its own.
            HStack(spacing: DS.Spacing.snug) {
                Image(systemName: symbol)
                Text(title)
            }
        } else {
            Image(systemName: symbol)
        }
    }
}
