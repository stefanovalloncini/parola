import SwiftUI
import ParolaCore

struct SpeakersSheet: View {
    let entryID: LibraryEntry.ID
    let transcript: Transcript
    /// The page's own, so that names typed here stay when the sheet turns into a panel or the other way round.
    @Binding var drafts: SpeakerNameDrafts
    /// Whose lines alone the page shows. Nil where the page can't be seen.
    var heard: Binding<String?>?
    let edits: LineEdits?
    let close: () -> Void
    let onApply: (Transcript) -> Void
    @Environment(AppModel.self) private var model
    @Environment(PlaybackController.self) private var playback
    @Environment(\.isBesidePage) private var isBesidePage
    @Environment(\.dynamicTypeSize) private var typeSize
    /// Whose voice was asked for last.
    @State private var played: String?
    @State private var spokenSeconds: [String: Double] = [:]
    @State private var suggestions: [Person] = []
    @State private var isApplying: Bool = false
    @FocusState private var focused: String?

    static let noSpeakersHint = String(localized: "This transcript has no speakers.")

    var body: some View {
        Group {
            if isBesidePage {
                form.safeAreaBar(edge: .bottom) {
                    HStack(spacing: DS.Spacing.small) {
                        Button("Cancel", role: .cancel, action: close).quietButton()
                        Spacer(minLength: 0)
                        // Outside a bar the confirming button has no fill of its own.
                        Button(action: apply) { Text("Apply").fontWeight(.semibold) }.quietButton().disabled(isUnchanged)
                    }
                    .padding(.horizontal, DS.Layout.screenMargin)
                    .padding(.vertical, DS.Spacing.regular)
                }
            } else {
                NavigationStack {
                    form
                        .navigationTitle("Speakers")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button("Cancel", role: .cancel, action: close)
                            }
                            ToolbarItem(placement: .topBarTrailing) {
                                ConfirmButton("Apply", action: apply).disabled(isUnchanged)
                            }
                        }
                }
            }
        }
        .task {
            spokenSeconds = Dictionary(uniqueKeysWithValues: SpeakerStats.compute(for: transcript).map { ($0.speaker, $0.durationSeconds) })
            suggestions = await model.peopleStore.suggestions(limit: 8)
        }
        .onDisappear { if played != nil, playback.playsOneLine { playback.pause() } }
    }

    private var isUnchanged: Bool { isApplying || drafts.renames.isEmpty || blocker != nil }

    private var blocker: String? { model.namingBlocker(for: entryID) }

    private var form: some View {
        Form {
            Section {
                if transcript.uniqueSpeakers.isEmpty {
                    Text(Self.noSpeakersHint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(transcript.uniqueSpeakers, id: \.self) { speaker in
                        speakerRow(speaker)
                    }
                }
            } header: {
                Text("Speakers in this transcript")
            } footer: {
                if let blocker {
                    Text(verbatim: blocker)
                } else if transcript.uniqueSpeakers.count > 1 {
                    Text("Tap a name to change it. If one person is listed twice, the arrows make them one.")
                } else if !transcript.uniqueSpeakers.isEmpty {
                    Text("Tap a name to change it.")
                }
            }
            if !suggestions.isEmpty, focused != nil {
                Section {
                    NameChips(names: suggestions.map(\.name), pick: applySuggestion)
                } header: {
                    Text("Recent")
                }
            }
        }
        .tint(DS.Color.accentInk)
    }

    /// Beside the page a tap leaves only this person's lines on it, to hear who it is.
    @ViewBuilder
    private func badge(of speaker: String, _ outcome: (name: String, speaker: String)) -> some View {
        let badge = SpeakerBadge(name: SpeakerWords.app.drawn(outcome.name), color: DS.speakerColor(for: outcome.speaker, slots: DS.speakerSlots(labels: transcript.uniqueSpeakers)))
        if let heard {
            let isHeard = heard.wrappedValue == speaker
            Button { heard.wrappedValue = isHeard ? nil : speaker } label: {
                badge
                    .overlay { Circle().strokeBorder(DS.Color.accentInk, lineWidth: isHeard ? 2 : 0) }
                    .frame(width: 44, height: 44)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .hoverEffect()
            .padding(.horizontal, -DS.Spacing.small)
            .accessibilityLabel(Text("Only \(SpeakerWords.app.drawn(outcome.name))"))
            .accessibilityAddTraits(isHeard ? .isSelected : [])
        } else {
            badge
        }
    }

    private func speakerRow(_ speaker: String) -> some View {
        let outcome = drafts.outcome(of: speaker)
        let isMerged = drafts.merged.contains(speaker)
        // Beside the largest text the buttons would leave no room for the name.
        let sides = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: DS.Spacing.regular))
        return HStack(spacing: DS.Spacing.regular) {
            badge(of: speaker, (outcome.name, outcome.speaker))
            sides {
                VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                    if isMerged {
                        Text(verbatim: SpeakerWords.app.drawn(speaker))
                        Text("Will merge into \(SpeakerWords.app.drawn(outcome.name))")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        TextField(
                            "Name", text: Binding(get: { drafts.field(of: speaker) }, set: { drafts.rename(speaker, to: $0) }),
                            prompt: Text(verbatim: SpeakerWords.app.placeholder(for: speaker)).foregroundStyle(.secondary)
                        )
                            .font(.body)
                            .focused($focused, equals: speaker)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.words)
                        details(of: speaker)
                        if let other = drafts.other(whoIs: speaker, among: transcript.uniqueSpeakers) {
                            Text("Will merge into \(SpeakerWords.app.drawn(other))")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: DS.Spacing.regular) {
                    if playback.hasAudio, !model.coordinator.hasTake { voiceButton(speaker) }
                    if isMerged {
                        Button("Keep Separate") { drafts.keepSeparate(speaker) }
                            .font(.subheadline)
                            .buttonStyle(.borderless)
                            .accessibilityLabel(Text("Keep \(SpeakerWords.app.drawn(speaker)) separate"))
                    } else {
                        mergeMenu(speaker)
                    }
                }
            }
        }
        .listRowBackground(focused == speaker ? DS.Color.selectionWash : nil)
    }

    /// The longest line somebody says is the one to know them by.
    private func voiceButton(_ speaker: String) -> some View {
        let isPlaying = played == speaker && playback.playsOneLine
        return Button {
            if isPlaying { return playback.pause() }
            guard let line = transcript.segments.filter({ $0.speaker == speaker }).max(by: { $0.duration < $1.duration }) else { return }
            played = speaker
            playback.play(from: line.start, to: line.end)
        } label: {
            Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .hoverEffect(.highlight)
        .padding(.trailing, -DS.Spacing.small)
        .accessibilityLabel(isPlaying ? Text("Stop") : Text("Hear \(SpeakerWords.app.drawn(drafts.name(of: speaker)))"))
    }

    /// The label a new name replaces, and how long the speaker talks.
    private func details(of speaker: String) -> some View {
        HStack(spacing: DS.Spacing.small) {
            if drafts.name(of: speaker) != speaker { Text(verbatim: SpeakerWords.app.drawn(speaker)) }
            if let seconds = spokenSeconds[speaker] {
                Text(verbatim: ClockTime.string(seconds.rounded()))
                    .monospacedDigit()
                    .accessibilityLabel(Text("Speaking time"))
                    .accessibilityValue(Text(verbatim: ClockTime.string(seconds.rounded())))
            }
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
    }

    @ViewBuilder
    private func mergeMenu(_ speaker: String) -> some View {
        let others = transcript.uniqueSpeakers.filter { $0 != speaker && !drafts.merged.contains($0) }
        if !others.isEmpty {
            Menu {
                Section("Merge Into…") {
                    ForEach(others, id: \.self) { other in
                        Button(SpeakerWords.app.drawn(drafts.outcome(of: other).name)) {
                            if focused == speaker { focused = nil }
                            drafts.merge(speaker, into: other)
                        }
                    }
                }
            } label: {
                Image(systemName: "arrow.triangle.merge")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .hoverEffect(.highlight)
            .accessibilityLabel(Text("Merge \(SpeakerWords.app.drawn(speaker)) into…"))
        }
    }

    private func applySuggestion(_ name: String) {
        guard let focused else { return }
        drafts.rename(focused, to: name)
    }

    private func apply() {
        isApplying = true
        Task {
            let updated = await model.applySpeakerRenames(drafts.renames, on: transcript, entryID: entryID, by: edits)
            isApplying = false
            onApply(updated)
            close()
        }
    }
}

extension SpeakerNameDrafts {
    /// The name of somebody else who becomes one with `speaker` through the name typed for them.
    func other(whoIs speaker: String, among speakers: [String], words: SpeakerWords = .app) -> String? {
        guard renames[speaker] != nil else { return nil }
        let own = outcome(of: speaker)
        return speakers.lazy.map { outcome(of: $0) }.first {
            $0.speaker != own.speaker && Person.normalizedName(words.drawn($0.name)) == Person.normalizedName(words.drawn(own.name))
        }?.name
    }
}

struct SpeakerBadge: View {
    let name: String
    let color: Color

    var body: some View {
        Circle()
            .fill(color.opacity(0.18))
            .frame(width: 28, height: 28)
            .overlay {
                Text(Self.initials(of: name))
                    .font(.footnote.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.large)
                    .foregroundStyle(color)
            }
            .accessibilityHidden(true)
    }

    static func initials(of name: String) -> String {
        let letters = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first)
        return String(letters).uppercased()
    }
}

/// Names to tap instead of typing one, as a form's section shows them.
/// A voice nobody named reads in the app's words, and is picked by its label.
struct NameChips: View {
    let names: [String]
    let pick: (String) -> Void

    var body: some View {
        FlowLayout(spacing: DS.Spacing.small, lineSpacing: DS.Layout.chipLineSpacing) {
            ForEach(names, id: \.self) { name in
                FilterChip(title: SpeakerWords.app.drawn(name), isSelected: false) { pick(name) }
            }
        }
        .listRowBackground(Color.clear)
        .listRowInsets(EdgeInsets())
    }
}
