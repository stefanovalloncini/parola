import ParolaCore
import SwiftUI

struct LanguageOption: Hashable, Identifiable, Sendable {
    /// Nil lets the model find out.
    let code: String?
    let name: String
    /// What its speakers call it, for a search in their own language.
    var ownName = ""

    var id: String { code ?? "auto" }
}

enum LanguageCatalog {
    static let auto = LanguageOption(code: nil, name: String(localized: "language.auto"))

    /// Every language a speech model knows, by its name in the app's language.
    static let all: [LanguageOption] = WhisperLanguages.codes.union(ParakeetLanguages.v3)
        .map { LanguageOption(code: $0, name: label(for: $0), ownName: Locale(identifier: $0).localizedString(forLanguageCode: $0) ?? "") }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

    static func label(for code: String?) -> String {
        guard let code else { return auto.name }
        return LanguageDisplay.name(for: code) ?? code
    }

    static func matches(_ option: LanguageOption, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        return option.name.localizedStandardContains(needle) || option.ownName.localizedStandardContains(needle) || option.code?.lowercased() == needle.lowercased()
    }

    struct Listed: Equatable {
        /// The languages this device is set to, in its order.
        var own: [LanguageOption] = []
        var known: [LanguageOption] = []
        /// What the chosen model doesn't know and another one does.
        var elsewhere: [LanguageOption] = []

        var isEmpty: Bool { own.isEmpty && known.isEmpty && elsewhere.isEmpty }
    }

    static func listed(_ languages: SupportedLanguages, query: String = "", preferred: [String] = Locale.preferredLanguages) -> Listed {
        let codes = preferred.compactMap { Locale(identifier: $0).language.languageCode?.identifier }
        let matching = all.filter { matches($0, query: query) }
        let own = codes.reduce(into: [LanguageOption]()) { found, code in
            if let option = matching.first(where: { $0.code == code }), !found.contains(option) { found.append(option) }
        }
        let others = matching.filter { !own.contains($0) }
        return Listed(own: own, known: others.filter { languages.allows($0.code) }, elsewhere: others.filter { !languages.allows($0.code) })
    }
}

struct LanguagePicker: View {
    @Binding var selection: String?
    /// What the model in use knows; the introduction chooses the model after the language.
    var languages: SupportedLanguages = .all
    @State private var query = ""

    var body: some View {
        let listed = LanguageCatalog.listed(languages, query: query)
        List {
            if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Section { row(LanguageCatalog.auto) }
            }
            if !listed.own.isEmpty {
                Section { ForEach(listed.own) { row($0) } }
            }
            if !listed.known.isEmpty {
                Section("language.section.more") { ForEach(listed.known) { row($0) } }
            }
            if !listed.elsewhere.isEmpty {
                Section {
                    ForEach(listed.elsewhere) { row($0) }
                } header: {
                    Text("With another model")
                }
            }
            if listed.isEmpty {
                ContentUnavailableView.search(text: query)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.insetGrouped)
        .searchable(text: $query, prompt: Text("language.search.prompt"))
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
    }

    private func row(_ option: LanguageOption) -> some View {
        Button {
            selection = option.code
        } label: {
            HStack {
                Text(verbatim: option.name)
                    .foregroundStyle(Color.primary)
                Spacer()
                if option.code == selection {
                    Image(systemName: "checkmark")
                        .foregroundStyle(DS.Color.accentInk)
                }
            }
        }
        .accessibilityAddTraits(option.code == selection ? .isSelected : [])
    }
}
