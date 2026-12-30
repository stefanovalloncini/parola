import SwiftUI
import ParolaCore

struct SettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppModel.self) private var model
    @State private var confirmingReset = false
    @State private var width: CGFloat = 0
    /// Set where it opens at the page that frees some room.
    @Binding var showsStorage: Bool

    /// In a page as wide as an iPad's, a row's name and its value would stand too far apart to be read as one.
    private static let widestRow: CGFloat = 600
    private var isWide: Bool { PadLayout.isPad && width > Self.widestRow + 80 }

    var body: some View {
        NavigationStack {
            formBody
            .navigationTitle("settings.title")
            // Over rows in the middle a large title would stand alone at the edge.
            .navigationBarTitleDisplayMode(isWide ? .inline : .automatic)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
            .navigationDestination(isPresented: $showsStorage) { storage }
        }
        .closesOnEscape { dismiss() }
        .contentMargins(.horizontal, isWide ? (width - Self.widestRow) / 2 : nil, for: .scrollContent)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private var formBody: some View {
        Form {
            recordingsSection
            transcriptionSection
            if supportsInitialPrompt {
                vocabularySection
            }
            afterwardsSection
            iCloudSection
            appSection
            aboutSection
        }
        .formColors()
        .task { await model.storage.measure().value }
    }

    private var recordingsSection: some View {
        @Bindable var settings = model.settings
        return Section {
            Picker("When to Write the Text", selection: $settings.textTiming) {
                ForEach(TextTiming.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            if settings.textTiming == .whileRecording {
                Toggle("Read it again after Stop", isOn: $settings.readsTakesAgain)
            }
        } header: {
            Text("When to Write the Text")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Spacing.small) {
                Text(settings.textTiming.note)
                if settings.textTiming == .whileRecording { liveNotes }
            }
        }
        .animation(.default, value: settings.textTiming)
    }

    @ViewBuilder
    private var liveNotes: some View {
        let settings = model.settings
        if settings.readsTakesAgain {
            Text(ModelCatalog.variant(id: settings.modelName)?.engineID == .parakeet
                ? "Read again as a whole, a recording has fewer mistakes. With this model that is quick."
                : "Read again as a whole, a recording has fewer mistakes. A long one takes a few minutes, and Low Power Mode leaves it out.")
        }
        if let recordingModel {
            Text("\(AppModel.modelLabel(settings.modelName)) can't write while you record, so \(AppModel.modelLabel(recordingModel)) does.")
        }
    }

    private var transcriptionSection: some View {
        @Bindable var settings = model.settings
        return Section {
            NavigationLink {
                ModelManagerView()
                    .environment(model)
            } label: {
                LabeledContent {
                    Text(verbatim: AppModel.modelLabel(settings.modelName))
                } label: {
                    SettingsRowLabel(title: "settings.model", symbol: "waveform", tint: Self.speech)
                }
            }
            .onChange(of: settings.modelName) {
                if !supportsTranslate { settings.translate = false }
                model.prepareChosenModel()
            }
            if isEnglishOnlyModel {
                LabeledContent {
                    Text("English")
                } label: {
                    SettingsRowLabel(title: "settings.language", symbol: "globe", tint: Self.speech)
                }
            } else {
                NavigationLink {
                    LanguagePicker(selection: $settings.language, languages: capabilities.supportedLanguages)
                        .navigationTitle(Text("language.choose"))
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    LabeledContent {
                        Text(verbatim: LanguageCatalog.label(for: settings.language))
                    } label: {
                        SettingsRowLabel(title: "settings.language", symbol: "globe", tint: Self.speech)
                    }
                }
            }
            ForEach(modelsForTheLanguage) { variant in
                Button { settings.modelName = variant.id } label: {
                    LabeledContent {
                        if !isInstalled(variant.id) { Text(AppFormat.byteSize(variant.sizeBytes)) }
                    } label: {
                        Text("Use \(variant.displayName)").foregroundStyle(DS.Color.accentInk)
                    }
                }
            }
            if supportsTranslate {
                Toggle(isOn: $settings.translate) {
                    SettingsRowLabel(title: "settings.translate", symbol: "character.bubble", tint: Self.speech)
                }
            }
            Toggle(isOn: $settings.detectsSpeakers) {
                SettingsRowLabel(title: "Detect speakers", symbol: "person.2", tint: Self.speech)
            }
            .onChange(of: settings.detectsSpeakers) { model.coordinator.speakers.settingChanged() }
            Toggle(isOn: $settings.wordTimestamps) {
                SettingsRowLabel(title: "Mark each word in playback", symbol: "text.word.spacing", tint: Self.speech)
            }
        } header: {
            Text("Transcription")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Spacing.small) {
                if model.lacksChosenModel {
                    Text("\(AppModel.modelLabel(settings.modelName)) isn't downloaded yet. Tap Model to download it.")
                }
                if isEnglishOnlyModel {
                    Text("This model is English-only. Pick a multilingual model to transcribe other languages.")
                } else if let language = settings.language, !capabilities.supportedLanguages.allows(language) {
                    Text("\(AppModel.modelLabel(settings.modelName)) can't transcribe \(LanguageDisplay.midSentenceName(for: language) ?? language). Pick another model.")
                }
                if supportsTranslate, settings.translate {
                    Text("Whisper then writes English instead of the language spoken. To keep both, choose Translate… in the menu of a transcript.")
                }
                if settings.detectsSpeakers {
                    Text("Once the text is saved, Parola splits it by who is speaking, so you can name each one. A recording with one voice stays as it is, and so does one longer than \(SpeakerRuns.hours(model.coordinator.speakers.longestSeconds)).")
                } else {
                    Text("Detect speakers splits the text by who is speaking.")
                }
            }
        }
        .animation(.default, value: settings.detectsSpeakers)
        .animation(.default, value: settings.translate)
    }

    private var appSection: some View {
        @Bindable var settings = model.settings
        return Section {
            Picker(selection: $settings.appearance) {
                ForEach(AppTheme.allCases) { theme in
                    Text(theme.label).tag(theme)
                }
            } label: {
                SettingsRowLabel(title: "Appearance", symbol: "circle.lefthalf.filled", tint: Self.plain)
            }
            NavigationLink {
                storage
            } label: {
                LabeledContent {
                    if let used = model.storage.totals.map({ $0.recordings + $0.recentlyDeleted + $0.models }) {
                        Text(verbatim: AppFormat.byteSize(used))
                    }
                } label: {
                    SettingsRowLabel(title: "Storage", symbol: "internaldrive", tint: Self.plain)
                }
            }
            Toggle(isOn: $settings.offerCrashReports) {
                SettingsRowLabel(title: "Offer crash reports", symbol: "ladybug", tint: Self.plain)
            }
        } header: {
            Text("App")
        } footer: {
            Text("After a crash, Parola asks before sharing anything.")
        }
    }

    private var storage: some View {
        StorageView()
            .environment(model)
            .navigationTitle("Storage")
            .navigationBarTitleDisplayMode(.inline)
    }

    private static let speech = DS.KindTile.foot(of: .audio)
    private static let writing = DS.Color.accentFill
    private static let plain = Color(.systemGray)

    private var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    private var vocabularySection: some View {
        @Bindable var settings = model.settings
        return Section {
            TextField(
                "settings.vocabulary.placeholder",
                text: $settings.initialPrompt,
                axis: .vertical
            )
            .lineLimit(2...5)
        } header: {
            Text("settings.vocabulary.title")
        } footer: {
            Text("Whisper hears these names and terms better when they stand here. What any model gets wrong goes in Words, below.")
        }
    }

    /// How many of the person's own entries are at work; nothing at all where they have made none.
    @ViewBuilder
    private func count(_ own: [Bool]) -> some View {
        let on = own.count { $0 }
        if !own.isEmpty { on == 0 ? Text("Off") : Text(verbatim: AppFormat.integer(on)) }
    }

    private var afterwardsSection: some View {
        @Bindable var settings = model.settings
        return Section {
            NavigationLink {
                WordsSettings()
                    .environment(model)
                    .navigationTitle("Words")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent {
                    count(model.listedWordRules.map(\.enabled))
                } label: {
                    SettingsRowLabel(
                        title: "Words", symbol: "character.book.closed",
                        tint: Self.writing
                    )
                }
            }
            NavigationLink {
                IgnoredSegmentsSettings()
                    .environment(model)
                    .navigationTitle("Ignored Phrases")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent {
                    count(model.ignoredSegmentRules.filter { !SuggestedIgnoredPhrases.defaults.contains($0.pattern) }.map(\.enabled))
                } label: {
                    SettingsRowLabel(
                        title: "Ignored Phrases", symbol: "text.badge.minus",
                        tint: Self.writing
                    )
                }
            }
            if KeyboardSupport.isIncluded {
                NavigationLink {
                    SnippetSettings()
                        .environment(model)
                        .navigationTitle("Snippets")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    LabeledContent {
                        count(model.snippets.map(\.enabled))
                    } label: {
                        SettingsRowLabel(
                            title: "Snippets", symbol: "text.badge.plus",
                            tint: DS.KindTile.foot(of: .audio)
                        )
                    }
                }
            }
            NavigationLink {
                AutoExportSettings()
                    .environment(model)
                    .navigationTitle("Auto-Export")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                LabeledContent {
                    count(model.autoExportRules.map(\.enabled))
                } label: {
                    SettingsRowLabel(title: "Auto-Export", symbol: "arrow.up.doc", tint: Self.writing)
                }
            }
            if model.intelligence.isOffered {
                Toggle(isOn: $settings.generatesCardMetadata) {
                    SettingsRowLabel(title: "Titles and summaries", symbol: "sparkles", tint: Self.writing)
                }
            }
        } header: {
            Text("After Transcribing")
        } footer: {
            if model.intelligence.isOffered {
                if let note = model.intelligence.note {
                    Text(verbatim: note)
                } else {
                    Text("Apple Intelligence gives each transcript a short title and a one-line summary, on this device.")
                }
            }
        }
    }

    @ViewBuilder
    private var iCloudSection: some View {
        if let sync = model.iCloud {
            Section {
                NavigationLink {
                    ICloudSettings(sync: sync)
                } label: {
                    LabeledContent {
                        sync.isOn ? Text("On") : Text("Off")
                    } label: {
                        SettingsRowLabel(title: "Sync with iCloud", symbol: "icloud", tint: DS.Color.accentFill)
                    }
                }
            }
        }
    }

    private var aboutSection: some View {
        Section {
            HStack(spacing: 14) {
                BrandMarkView(side: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Parola")
                        .font(.headline)
                    Text("Version \(appVersion)")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)

            Link(destination: SupportLinks.privacy) {
                SettingsRowLabel(title: "Privacy Policy", symbol: "hand.raised", tint: Self.plain)
            }
            NavigationLink {
                AcknowledgementsView()
                    .navigationTitle("Acknowledgements")
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                SettingsRowLabel(title: "Acknowledgements", symbol: "heart", tint: Self.plain)
            }
            Button { confirmingReset = true } label: {
                SettingsRowLabel(title: "settings.showWelcomeAgain", symbol: "arrow.counterclockwise", tint: Self.plain)
            }
            // It takes the place of every page, the bar of a running recording with them.
            .disabled(model.coordinator.takePhase.isBusy)
            .confirmationDialog(
                Text("settings.showWelcomeAgain.confirm"),
                isPresented: $confirmingReset,
                titleVisibility: .visible
            ) {
                Button("Show Now", role: .none) {
                    model.settings.onboardingComplete = false
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Parola shows them right away.")
            }
        } header: {
            Text("About")
        } footer: {
            VStack(alignment: .leading, spacing: DS.Spacing.small) {
                Text(isPad ? "Your recordings and transcripts are kept on this iPad. Deleting Parola deletes them too." : "Your recordings and transcripts are kept on this iPhone. Deleting Parola deletes them too.")
                if !model.intelligence.isOffered {
                    Text(isPad ? "Summaries, prompts and chat need Apple Intelligence, which this iPad doesn't have." : "Summaries, prompts and chat need Apple Intelligence, which this iPhone doesn't have.")
                }
            }
        }
    }

    private var appVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }

    private var capabilities: EngineCapabilities {
        ModelCatalog.staticCapabilities(forID: model.settings.modelName)
            ?? .whisperKitDefaults
    }

    private var isEnglishOnlyModel: Bool {
        capabilities.supportedLanguages.isEnglishOnly
    }

    /// The model recordings run on when the picked one can't.
    private var recordingModel: String? {
        let id = model.settings.takeModel(isInstalled: isInstalled)
        return id == model.settings.modelName ? nil : id
    }

    /// Models that know the chosen language when the picked one doesn't; an English-only model keeps the choice made before it.
    private var modelsForTheLanguage: [ModelVariant] {
        guard let language = model.settings.language else { return [] }
        return ModelCatalog.dictationVariants(
            insteadOf: model.settings.modelName, language: language, isInstalled: isInstalled
        )
        .filter { variant in model.availableModels.contains { $0.name == variant.id } }
    }

    private func isInstalled(_ id: String) -> Bool {
        model.availableModels.contains { $0.name == id && $0.isInstalled }
    }

    private var supportsTranslate: Bool { capabilities.supportsTranslate }
    private var supportsInitialPrompt: Bool { capabilities.supportsInitialPrompt }
}

private struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let tint: Color

    @Environment(\.dynamicTypeSize) private var typeSize

    /// The largest letters need the whole width. `Color.primary` by name: inside a button the plain style is the button's tint.
    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                Text(title)
            } else {
                Label {
                    Text(title)
                } icon: {
                    Image(systemName: symbol)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(RoundedRectangle(cornerRadius: DS.Radius.settingsTile, style: .continuous).fill(tint))
                }
            }
        }
        .foregroundStyle(Color.primary)
    }
}
