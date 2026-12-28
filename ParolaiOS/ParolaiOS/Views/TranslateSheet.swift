import SwiftUI
import ParolaCore
import Translation

/// The languages a transcript can go into. One the system doesn't have yet is downloaded here, before the translation starts.
struct TranslateSheet: View {
    let entryID: LibraryEntry.ID
    let transcript: Transcript
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var targets: [TranslationSystem.Target]?
    @State private var download: TranslationSession.Configuration?
    @State private var downloading: String?
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Group {
                if let targets, !targets.isEmpty {
                    list(targets)
                } else if targets != nil {
                    ContentUnavailableView {
                        Label("Can't Translate", systemImage: "translate")
                    } description: {
                        if let language = LanguageDisplay.midSentenceName(for: Translations.source(of: transcript)) {
                            Text("This device has no translation from \(language).")
                        } else {
                            Text("Parola can't tell which language this transcript is in.")
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("Translate To")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .task {
            guard let source = Translations.source(of: transcript) else {
                targets = []
                return
            }
            targets = await model.translations.system.targets(source)
        }
        .translationTask(download) { session in await finishDownload(SystemLineTranslator(session)) }
    }

    private func list(_ targets: [TranslationSystem.Target]) -> some View {
        let named = targets.map { (target: $0, name: LanguageDisplay.name(for: $0.code) ?? $0.code) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let own = Set(Locale.preferredLanguages.compactMap { Locale(identifier: $0).language.languageCode?.identifier })
        let nearest = named.filter { own.contains($0.target.code) }
        return Form {
            if let note = busyNote ?? failure {
                Section {
                    Label { Text(verbatim: note) } icon: {
                        Image(systemName: busyNote == nil ? "exclamationmark.triangle.fill" : "hourglass")
                            .foregroundStyle(busyNote == nil ? Color.orange : Color.secondary)
                    }
                    .font(.subheadline)
                }
            }
            if !nearest.isEmpty {
                Section { ForEach(nearest, id: \.target) { row($0.target, name: $0.name) } }
            }
            Section {
                ForEach(named.filter { !own.contains($0.target.code) }, id: \.target) { row($0.target, name: $0.name) }
            } footer: {
                if targets.allSatisfy(\.isInstalled) {
                    Text("The system translates on this device.")
                } else {
                    Text("The system translates on this device. It downloads a language with an arrow first.")
                }
            }
        }
        .formColors()
        .disabled(busyNote != nil || downloading != nil)
    }

    private func row(_ target: TranslationSystem.Target, name: String) -> some View {
        Button { choose(target) } label: {
            HStack {
                Text(verbatim: name).foregroundStyle(Color.primary)
                Spacer(minLength: DS.Spacing.small)
                if downloading == target.code {
                    ProgressView()
                } else if transcript.translation?.targetLanguage == target.code {
                    Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(DS.Color.accentInk)
                } else if !target.isInstalled {
                    Image(systemName: "arrow.down.circle")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(Text("Downloads first"))
                }
            }
            .contentShape(Rectangle())
        }
        .accessibilityAddTraits(transcript.translation?.targetLanguage == target.code ? .isSelected : [])
    }

    /// One transcript is translated at a time.
    private var busyNote: String? {
        guard let run = model.translations.run else { return nil }
        let entry = model.libraryEntries.first { $0.id == run.entryID }
        let title = entry.map { LibraryEntryDisplay.listTitle(for: $0, showsAITitle: .unlessNamed) } ?? ""
        return String(localized: "“\(title)” is being translated. This one can start when it's done.")
    }

    private func choose(_ target: TranslationSystem.Target) {
        failure = nil
        guard !target.isInstalled else {
            start(target.code)
            return
        }
        downloading = target.code
        let source = Translations.source(of: transcript).map { Locale.Language(identifier: $0) }
        if download?.target == Locale.Language(identifier: target.code) {
            download?.invalidate()
        } else {
            download = TranslationSession.Configuration(source: source, target: Locale.Language(identifier: target.code))
        }
    }

    private func finishDownload(_ translator: SystemLineTranslator) async {
        guard let code = downloading else { return }
        do {
            try await translator.download()
            downloading = nil
            start(code)
        } catch {
            downloading = nil
            guard (error as? CocoaError)?.code != .userCancelled, !Task.isCancelled else { return }
            failure = Translations.message(for: error)
        }
    }

    private func start(_ code: String) {
        model.translations.start(entryID, into: code)
        dismiss()
    }
}
