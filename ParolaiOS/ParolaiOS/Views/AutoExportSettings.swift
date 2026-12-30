import SwiftUI
import ParolaCore

struct AutoExportSettings: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter: RuleFilter = .all
    @State private var added = AutoExportRule(sourceExtensions: [], presetIDs: [])
    @State private var isAdding = false

    private var showsControls: Bool { model.autoExportRules.count >= RuleList.controlsThreshold }

    var body: some View {
        @Bindable var model = model
        return List {
            Section {
                Button {
                    added = AutoExportRule(sourceExtensions: [], presetIDs: [])
                    isAdding = true
                } label: {
                    Label("Add Rule", systemImage: "plus.circle.fill")
                        .foregroundStyle(DS.Color.accentInk)
                }
                if filteredRuleIDs.isEmpty, !model.autoExportRules.isEmpty {
                    ContentUnavailableView.search(text: query)
                        .listRowBackground(Color.clear)
                } else {
                    ForEach($model.autoExportRules) { $rule in
                        let id = rule.id
                        if filteredRuleIDs.contains(id) {
                            NavigationLink {
                                AutoExportRuleEditor(rule: RuleList.binding(to: rule, in: $model.autoExportRules)) {
                                    model.autoExportRules.removeAll { $0.id == id }
                                }
                            } label: {
                                HStack(spacing: DS.Spacing.regular) {
                                    Text(Self.summary(for: rule))
                                        .font(.body)
                                        .foregroundStyle(rule.enabled ? Color.primary : Color.secondary)
                                    Spacer(minLength: 0)
                                    Toggle("Use this rule", isOn: $rule.enabled).labelsHidden()
                                        .accessibilityLabel(Text("Use \(Self.summary(for: rule))"))
                                }
                            }
                        }
                    }
                    .onDelete { offsets in
                        let ids = offsets.map { model.autoExportRules[$0].id }
                        model.autoExportRules.removeAll { ids.contains($0.id) }
                    }
                }
            } header: {
                Text("Rules")
            } footer: {
                Text("Auto-export writes extra files to Parola’s Exports folder in the Files app when a transcription finishes.")
            }
        }
        .formColors()
        .navigationDestination(isPresented: $isAdding) {
            AutoExportRuleEditor(
                rule: RuleList.binding(adding: $added, to: $model.autoExportRules) { $0.sourceExtensions.isEmpty && $0.presetIDs.isEmpty },
                isNew: true
            ) {
                model.autoExportRules.removeAll { $0.id == added.id }
            }
        }
        .searchable(when: showsControls, text: $query, prompt: "Search extensions or formats")
        .toolbar {
            if showsControls {
                ToolbarItem(placement: .topBarTrailing) { RuleFilterMenu(filter: $filter) }
            }
        }
    }

    static func summary(for rule: AutoExportRule) -> String {
        let exts = rule.sourceExtensions.sorted().joined(separator: ", ")
        let names = presetNames(for: rule)
        let left = exts.isEmpty ? String(localized: "any") : exts
        let right = names.isEmpty ? String(localized: "nothing") : names.joined(separator: ", ")
        return "\(left) → \(right)"
    }

    static func presetNames(for rule: AutoExportRule) -> [String] {
        rule.presetIDs.compactMap { id in ExportPreset.formatPreset(id: id).map(title) }
    }

    /// What people read and send first, then subtitles, then the formats for programs.
    static let formats: [ExportPreset] = {
        let first: [ExportFormat] = [.txt, .docx, .pdf, .md, .srt, .vtt]
        let all = ExportPreset.formatPresets
        return first.compactMap { format in all.first { $0.spec.format == format } } + all.filter { !first.contains($0.spec.format) }
    }()

    static func title(of preset: ExportPreset) -> String {
        Bundle.main.localizedString(forKey: preset.name, value: nil, table: nil)
    }

    private var filteredRuleIDs: Set<AutoExportRule.ID> {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return Set(
            model.autoExportRules
                .filter { filter.matches(enabled: $0.enabled) }
                .filter { rule in
                    guard !trimmed.isEmpty else { return true }
                    if rule.sourceExtensions.contains(where: { $0.lowercased().contains(trimmed) }) {
                        return true
                    }
                    return AutoExportSettings.presetNames(for: rule).contains { name in
                        name.lowercased().contains(trimmed)
                    }
                }
                .map(\.id)
        )
    }
}

private struct AutoExportRuleEditor: View {
    @Binding var rule: AutoExportRule
    var isNew = false
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var extensionsText: String = ""
    @State private var showsAllFormats = false

    /// What people read and send; the formats for programs come with More, or when one is chosen.
    private var shownFormats: [ExportPreset] {
        let all = AutoExportSettings.formats
        return showsAllFormats || all.dropFirst(6).contains { rule.presetIDs.contains($0.id) } ? all : Array(all.prefix(6))
    }

    var body: some View {
        Form {
            Section {
                FlowLayout(spacing: DS.Spacing.small, lineSpacing: DS.Layout.chipLineSpacing) {
                    ForEach(shownFormats) { preset in
                        let isOn = rule.presetIDs.contains(preset.id)
                        FilterChip(title: AutoExportSettings.title(of: preset), isSelected: isOn) {
                            if isOn {
                                rule.presetIDs.removeAll { $0 == preset.id }
                            } else {
                                rule.presetIDs.append(preset.id)
                            }
                        }
                    }
                    if shownFormats.count < AutoExportSettings.formats.count {
                        Button("More") { showsAllFormats = true }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(DS.Color.accentInk)
                            .frame(minHeight: DS.Layout.chipTarget)
                            .padding(.horizontal, DS.Spacing.regular)
                    }
                }
                .listRowInsets(EdgeInsets(top: DS.Spacing.regular, leading: DS.Spacing.medium, bottom: DS.Spacing.regular, trailing: DS.Spacing.medium))
            } header: {
                Text("Files to Write")
            }
            Section {
                TextField("mp4, mov", text: $extensionsText)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onChange(of: extensionsText) { _, new in
                        rule.sourceExtensions = Set(
                            new.split(separator: ",")
                                .map { AutoExportRule.normalizedExtension(String($0)) }
                                .filter { !$0.isEmpty }
                        )
                    }
            } header: {
                Text("Only for These File Types")
            } footer: {
                Text("Leave it empty for every file and recording.")
            }
            if !isNew {
                Section {
                    Toggle("Use this rule", isOn: $rule.enabled)
                }
                Section {
                    Button("Delete Rule", role: .destructive) {
                        onDelete()
                        dismiss()
                    }
                }
            }
        }
        .formColors()
        .navigationTitle(isNew ? "New Rule" : "Rule")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            extensionsText = rule.sourceExtensions.sorted().joined(separator: ", ")
        }
    }
}
