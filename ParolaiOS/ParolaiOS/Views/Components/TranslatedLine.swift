import SwiftUI
import ParolaCore

extension EnvironmentValues {
    /// Set while the page shows its transcript with a translation.
    @Entry var shownTranslation: ShownTranslation?
}

/// A line of a transcript with its translation under it, or in its place. A line without one stays as it is.
struct TranslatedLine<Original: View>: View {
    let segment: TranscriptSegment
    /// Find looks through the original, so its lines show while it is open.
    let isFinding: Bool
    @ViewBuilder let original: Original
    @Environment(\.shownTranslation) private var translation
    @Environment(PlaybackController.self) private var playback

    var body: some View {
        if let translation, let words = translation.words(for: segment.id) {
            let isAlone = translation.isInPlace && !isFinding
            VStack(alignment: .leading, spacing: DS.Spacing.small) {
                if !isAlone { original }
                if playback.hasAudio {
                    text(words, in: translation.language, isAlone: isAlone).onTapGesture { playback.seek(to: segment.start) }
                } else {
                    text(words, in: translation.language, isAlone: isAlone)
                }
            }
        } else {
            original
        }
    }

    private func text(_ words: String, in language: String, isAlone: Bool) -> some View {
        let language = Locale.Language(identifier: language)
        return Text(verbatim: words)
            .font(.body)
            .lineSpacing(DS.Spacing.transcriptLeading)
            .foregroundStyle(isAlone ? Color.primary : Color.secondary)
            .typesettingLanguage(language)
            .frame(maxWidth: .infinity, alignment: .leading)
            .environment(\.layoutDirection, language.characterDirection == .rightToLeft ? .rightToLeft : .leftToRight)
    }
}

/// Under a translated transcript's title: the language it is in, and a way back to the words as they were spoken.
struct TranslationNote: View {
    let entryID: LibraryEntry.ID
    let translation: TranscriptTranslation?
    @Environment(AppModel.self) private var model

    var body: some View {
        if let translation {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.small) { line(translation) }
                VStack(alignment: .leading, spacing: 0) { line(translation) }
            }
            .font(.footnote)
            // A finger's height to tap, a line's height to look at.
            .padding(.vertical, -DS.Spacing.regular)
            .padding(.top, DS.Spacing.tight)
        }
    }

    @ViewBuilder
    private func line(_ translation: TranscriptTranslation) -> some View {
        let isHidden = model.translations.isHidden(entryID)
        Text("Translated into \(LanguageDisplay.midSentenceName(for: translation.targetLanguage) ?? translation.targetLanguage)")
            .foregroundStyle(.secondary)
        Button { model.translations.setHidden(!isHidden, for: entryID) } label: {
            Group {
                if isHidden {
                    Text("Show Translation")
                } else if model.translations.isInPlace {
                    Text("Show Original")
                } else {
                    Text("Hide Translation")
                }
            }
            .foregroundStyle(DS.Color.accentInk)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
    }
}

/// Translate, and what can be done with a translation, in the page's menu.
struct TranslationMenu: View {
    let entryID: LibraryEntry.ID
    let transcript: Transcript
    let choose: () -> Void
    @Environment(AppModel.self) private var model

    private enum Look { case both, translation, original }

    var body: some View {
        if let shown = transcript.translation {
            Menu {
                Picker("Show", selection: look) {
                    Text("Both").tag(Look.both)
                    Text("Translation Only").tag(Look.translation)
                    Text("Original Only").tag(Look.original)
                }
                .pickerStyle(.inline)
                .labelsHidden()
                if transcript.translations.count > 1 {
                    Picker("Language", selection: language(shown)) {
                        ForEach(transcript.translations.map(\.targetLanguage).sorted(), id: \.self) { code in
                            Text(verbatim: LanguageDisplay.name(for: code) ?? code).tag(code)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Divider()
                Button("Copy Translation", systemImage: "doc.on.doc") { UIPasteboard.general.string = Self.text(of: shown, in: transcript) }
                translate
                Button("Remove", systemImage: "trash", role: .destructive) {
                    Task { await model.translations.remove(from: entryID) }
                }
            } label: {
                Label("Translation", systemImage: "translate")
            }
        } else {
            translate
        }
    }

    private var translate: some View {
        Button("Translate…", systemImage: "translate", action: choose)
    }

    private var look: Binding<Look> {
        Binding {
            model.translations.isHidden(entryID) ? .original : model.translations.isInPlace ? .translation : .both
        } set: { look in
            if look != .original { model.translations.isInPlace = look == .translation }
            model.translations.setHidden(look == .original, for: entryID)
        }
    }

    private func language(_ shown: TranscriptTranslation) -> Binding<String> {
        Binding { shown.targetLanguage } set: { code in
            Task { await model.translations.show(code, of: entryID) }
        }
    }

    /// The transcript's text as Copy Transcript writes it, in the other language; a line without a translation keeps its own words.
    static func text(of translation: TranscriptTranslation, in transcript: Transcript) -> String {
        var translated = transcript
        translated.segments = transcript.segments.map { segment in
            guard let words = translation.segments[segment.id] else { return segment }
            var segment = segment
            segment.text = words
            segment.words = nil
            return segment
        }
        return TranscriptParagraphRule.plainText(of: translated, speakerWords: .app)
    }
}

/// How far a translation is, for the capsule over its page.
struct TranslationProgress: View {
    let run: Translations.Run

    var body: some View {
        if run.total == 0 {
            Text("Preparing the translation…")
        } else {
            Text("Translating into \(LanguageDisplay.midSentenceName(for: run.target) ?? run.target) · \(run.done) of \(run.total)")
        }
    }
}
