import SwiftUI
import ParolaCore

struct WordsSettings: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter: RuleFilter = .all
    @State private var added = FindReplaceRule(find: "", replace: "", wholeWord: true)
    @State private var isAdding = false

    private var showsControls: Bool { model.listedWordRules.count >= RuleList.controlsThreshold }

    private var visibleRuleIDs: Set<FindReplaceRule.ID> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return Set(
            model.listedWordRules
                .filter { matches($0, query: trimmed) }
                .map(\.id)
        )
    }

    private func matches(_ rule: FindReplaceRule, query: String) -> Bool {
        guard filter.matches(enabled: rule.enabled, isRegex: rule.regex) else { return false }
        guard !query.isEmpty else { return true }
        return rule.find.localizedCaseInsensitiveContains(query)
            || rule.replace.localizedCaseInsensitiveContains(query)
    }

    var body: some View {
        @Bindable var model = model
        let visible = visibleRuleIDs
        return List {
            Section {
                Button {
                    added = FindReplaceRule(find: "", replace: "", wholeWord: true)
                    isAdding = true
                } label: {
                    Label("Add Word", systemImage: "plus.circle.fill")
                        .foregroundStyle(DS.Color.accentInk)
                }
                if visible.isEmpty && !model.listedWordRules.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach($model.wordRules) { $rule in
                        let id = rule.id
                        if visible.contains(id) {
                            NavigationLink {
                                WordEditor(rule: RuleList.binding(to: rule, in: $model.wordRules)) {
                                    model.wordRules.removeAll { $0.id == id }
                                }
                            } label: {
                                WordSummary(rule: $rule)
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { model.wordRules[$0].id }
                        model.wordRules.removeAll { ids.contains($0.id) }
                    }
                    .onMove { source, destination in
                        model.wordRules.move(fromOffsets: source, toOffset: destination)
                    }
                }
            } footer: {
                if KeyboardSupport.isIncluded {
                    Text("Entries run top to bottom, on dictated text, on transcripts or on both. Dictation entries and starred ones also go to the speech model as vocabulary, so it hears those words right more often. Used counts how many times an entry changed text.")
                } else if model.listedWordRules.isEmpty {
                    Text("Add a word the model gets wrong and how to write it. Parola corrects it in new transcripts.")
                } else {
                    Text("Parola hears the left one and writes the right one in each new transcript, from the top down.")
                }
            }
        }
        .formColors()
        .navigationDestination(isPresented: $isAdding) {
            WordEditor(rule: RuleList.binding(adding: $added, to: $model.wordRules, isBlank: \.isBlank), isNew: true) {
                model.wordRules.removeAll { $0.id == added.id }
            }
        }
        .searchable(when: showsControls, text: $query, prompt: "Search words…")
        .toolbar {
            if !model.listedWordRules.isEmpty {
                ToolbarItem(placement: .topBarTrailing) { EditButton() }
            }
            if showsControls {
                ToolbarItem(placement: .topBarTrailing) { RuleFilterMenu(filter: $filter, includesRegex: true) }
            }
        }
    }
}

extension FindReplaceRule.AppliesTo {
    var label: LocalizedStringResource {
        switch self {
        case .dictation: "Dictation"
        case .transcripts: "Transcripts"
        case .both: "Both"
        }
    }
}

private struct RegexCheck: ViewModifier {
    let rule: FindReplaceRule
    @Binding var error: String?

    func body(content: Content) -> some View {
        content
            .onAppear { error = GlobalFindReplace.validate(rule) }
            .onChange(of: rule.find) { _, _ in error = GlobalFindReplace.validate(rule) }
            .onChange(of: rule.regex) { _, _ in error = GlobalFindReplace.validate(rule) }
    }
}

private extension FindReplaceRule {
    var canEnable: Bool { !find.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    var pair: String { "\(find) → \(replace)" }
    var isBlank: Bool { (find + replace).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
}

private struct WordSummary: View {
    @Binding var rule: FindReplaceRule
    @State private var regexError: String?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var shownError: String? { rule.regex && rule.canEnable ? regexError : nil }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { rule.enabled && rule.canEnable && shownError == nil },
            set: { if rule.canEnable, shownError == nil { rule.enabled = $0 } }
        )
    }

    var body: some View {
        HStack(spacing: DS.Spacing.regular) {
            if KeyboardSupport.isIncluded {
                Button {
                    rule.starred.toggle()
                } label: {
                    Image(systemName: rule.starred ? "star.fill" : "star")
                        .foregroundStyle(rule.starred ? DS.Color.accentInk : Color.secondary)
                        .frame(minWidth: 28, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Starred"))
                .accessibilityAddTraits(rule.starred ? .isSelected : [])
            }
            VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                Text(rule.canEnable ? rule.pair : String(localized: "New word"))
                    .font(.body)
                    .foregroundStyle(enabledBinding.wrappedValue ? Color.primary : Color.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? 4 : 2)
                if KeyboardSupport.isIncluded {
                    Text(rule.appliesTo.label)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Toggle("Use this rule", isOn: enabledBinding)
                .labelsHidden()
                .accessibilityLabel(rule.canEnable ? Text("Use \(rule.pair)") : Text("Use this rule"))
                .disabled(!rule.canEnable || shownError != nil)
        }
        .modifier(RegexCheck(rule: rule, error: $regexError))
    }
}

private struct WordEditor: View {
    private enum Field { case heard, written }

    @Binding var rule: FindReplaceRule
    var isNew = false
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var regexError: String?
    @State private var showsOptions = false
    @FocusState private var focused: Field?

    private var shownError: String? { rule.regex && rule.canEnable ? regexError : nil }

    var body: some View {
        Form {
            Section {
                Group {
                    LabeledContent("Instead of") {
                        TextField("Instead of", text: $rule.find, prompt: Text("the wrong word"))
                            .focused($focused, equals: .heard)
                            .submitLabel(.next)
                            .onSubmit { focused = .written }
                    }
                    LabeledContent("Write") {
                        TextField("Write", text: $rule.replace, prompt: Text("the right word"))
                            .focused($focused, equals: .written)
                    }
                }
                .multilineTextAlignment(.trailing)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                if let shownError {
                    Label(shownError, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .symbolRenderingMode(.multicolor)
                }
            }
            if KeyboardSupport.isIncluded {
                Section {
                    Picker("Applies To", selection: $rule.appliesTo) {
                        ForEach(FindReplaceRule.AppliesTo.allCases, id: \.self) { place in
                            Text(place.label).tag(place)
                        }
                    }
                    Toggle("Starred", isOn: $rule.starred)
                } footer: {
                    Text("Starred words go to the speech model first.")
                }
            }
            Section {
                DisclosureGroup("More Options", isExpanded: $showsOptions) {
                    Toggle("Case-sensitive", isOn: $rule.caseSensitive)
                    Toggle("Whole words", isOn: Binding(get: { rule.wholeWord }, set: { rule.setWholeWord($0) }))
                    Toggle("Regex", isOn: Binding(get: { rule.regex }, set: { rule.setRegex($0) }))
                }
            }
            if rule.hitCount > 0 || rule.source == .learned {
                Section {
                    if rule.hitCount > 0 {
                        LabeledContent("Used") { Text(rule.hitCount, format: .number) }
                        if let lastUsed { Text(lastUsed).foregroundStyle(.secondary) }
                    }
                    if rule.source == .learned {
                        Text("Learned").foregroundStyle(.secondary)
                    }
                }
            }
            if !isNew {
                Section {
                    Button("Remove Word", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
        }
        .onAppear { showsOptions = rule.caseSensitive || rule.regex || !rule.wholeWord }
        .formColors()
        .navigationTitle(isNew ? "New Word" : "Word")
        .navigationBarTitleDisplayMode(.inline)
        .task { if isNew { focused = .heard } }
        .modifier(RegexCheck(rule: rule, error: $regexError))
    }

    private var lastUsed: String? {
        guard let lastHit = rule.lastHit else { return nil }
        return String(localized: "Last used \(lastHit.formatted(date: .abbreviated, time: .shortened))")
    }
}
