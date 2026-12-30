import SwiftUI
import ParolaCore

enum LibraryDateRangeFilter: String, CaseIterable, Identifiable {
    case all, today, week, month, year
    var id: String { rawValue }
    var label: LocalizedStringKey { LocalizedStringKey(title) }

    /// The source key, so the casing and the Italian can be read back.
    var title: String {
        switch self {
        case .all: return "Any Time"
        case .today: return "Today"
        case .week: return "Last 7 Days"
        case .month: return "Last 30 Days"
        case .year: return "Last Year"
        }
    }
    var cutoff: Date? {
        let cal = Calendar.current
        switch self {
        case .all: return nil
        case .today: return cal.startOfDay(for: Date())
        case .week: return cal.date(byAdding: .day, value: -7, to: Date())
        case .month: return cal.date(byAdding: .day, value: -30, to: Date())
        case .year: return cal.date(byAdding: .year, value: -1, to: Date())
        }
    }
}

/// The Labels, People, Language and date pull-downs: submenus of Filter, and in the header a chip for each one in use.
struct LibraryFilterBar: View {
    enum Presentation {
        /// A chip shows only while it filters, with the value it keeps.
        case chips
        /// A submenu of Filter keeps the dimension's name in front of the value.
        case submenus
    }

    // Optional: AppKit can build a List cell after SwiftUI tore the List down, and a required read traps "No Observable object of type AppModel found".
    @Environment(AppModel.self) private var model: AppModel?
    @Binding var labelFilter: String?
    @Binding var languageFilter: String?
    @Binding var dateRangeFilter: LibraryDateRangeFilter
    @Binding var personFilter: UUID?
    let labelOptions: [String]
    let languageOptions: [String]
    let peopleOptions: [Person]
    var presentation: Presentation = .chips
    /// A person's own page has no People chip: the person is the page, and the sidebar switches people.
    var hidesPeople = false

    /// One long label or name shouldn't be enough to fold the chips.
    static let valueCharacterCap = 24

    static func capped(_ value: String) -> String {
        value.count <= valueCharacterCap ? value : String(value.prefix(valueCharacterCap - 1)) + "…"
    }

    enum ChipWords: Equatable {
        case dimension
        case value(String)
        case dimensionAndValue(String)
    }

    /// The dimension at rest; once it filters, the value on a chip and the dimension with its value in a submenu.
    static func chipWords(value: String?, presentation: Presentation) -> ChipWords {
        guard let value else { return .dimension }
        let shown = capped(value)
        return presentation == .chips ? .value(shown) : .dimensionAndValue(shown)
    }

    var isFiltering: Bool {
        labelFilter != nil || languageFilter != nil || dateRangeFilter != .all || (personFilter != nil && !hidesPeople)
    }

    /// Whether the presentation offers a dimension: Filter needs something to choose from, a chip a value in use, which stays so it can be cleared.
    static func shows(in presentation: Presentation, optionCount: Int, least: Int = 1, filtering: Bool) -> Bool {
        filtering || (presentation == .submenus && optionCount >= least)
    }

    func clear() {
        labelFilter = nil
        languageFilter = nil
        dateRangeFilter = .all
        if !hidesPeople { personFilter = nil }
    }

    func presented(as presentation: Presentation) -> LibraryFilterBar {
        var copy = self
        copy.presentation = presentation
        return copy
    }

    var body: some View {
        if Self.shows(in: presentation, optionCount: labelOptions.count, filtering: labelFilter != nil) {
            labelsMenu
        }
        if !hidesPeople, Self.shows(in: presentation, optionCount: peopleOptions.count, filtering: personFilter != nil) {
            peopleMenu
        }
        if Self.shows(in: presentation, optionCount: languageOptions.count, least: 2, filtering: languageFilter != nil) {
            languageMenu
        }
        if Self.shows(in: presentation, optionCount: LibraryDateRangeFilter.allCases.count, filtering: dateRangeFilter != .all) {
            dateMenu
        }
    }

    private var labelsMenu: some View {
        Menu {
            Toggle("All Labels", isOn: clearing($labelFilter))
                .axLeaf("MenuItem.AllLabels")
            Divider()
            ForEach(labelOptions, id: \.self) { label in
                Toggle(isOn: choosing(label, in: $labelFilter)) { LabelMenuTitle(label, tint: model?.labels.tint(of: label)) }
                    .axLeaf("MenuItem.Label.\(label)")
            }
        } label: {
            menuLabel(title(Text("Labels"), value: labelFilter) { Text("Labels: \($0)") }, symbol: "tag")
        }
        .filterChip(isActive: labelFilter != nil)
        .modifier(FilterValue(name: Text("Labels"), value: labelFilter.map { Text("Labels: \($0)") }))
        .axLeaf("Menu.Labels")
    }

    private var peopleMenu: some View {
        Menu {
            Toggle("All People", isOn: clearing($personFilter))
                .axLeaf("MenuItem.AllPeople")
            if !peopleOptions.isEmpty {
                Divider()
                ForEach(peopleOptions) { person in
                    Toggle(isOn: choosing(person.id, in: $personFilter)) { Text(verbatim: person.name) }
                        .axLeaf("MenuItem.Person.\(person.name)")
                }
            }
            Divider()
            Button("Manage People…") { model?.peopleController.showingPeopleSheet = true }
                .axLeaf("MenuItem.ManagePeople")
        } label: {
            menuLabel(title(Text("People"), value: selectedName) { Text("People: \($0)") }, symbol: DS.Symbol.people)
        }
        .filterChip(isActive: personFilter != nil)
        .modifier(FilterValue(name: Text("People"), value: selectedName.map { Text("People: \($0)") }))
        .axLeaf("Menu.People")
    }

    private var languageMenu: some View {
        let name = languageFilter.map(languageName)
        return Menu {
            Toggle("All Languages", isOn: clearing($languageFilter))
                .axLeaf("MenuItem.AllLanguages")
            Divider()
            ForEach(languageOptions, id: \.self) { code in
                Toggle(isOn: choosing(code, in: $languageFilter)) { Text(verbatim: languageName(code)) }
                    .axLeaf("MenuItem.Language.\(code)")
            }
        } label: {
            menuLabel(title(Text("Language"), value: name) { Text("Language: \($0)") }, symbol: "globe")
        }
        .filterChip(isActive: languageFilter != nil)
        .modifier(FilterValue(name: Text("Language"), value: name.map { Text("Language: \($0)") }))
        .axLeaf("Menu.Language")
    }

    private var dateMenu: some View {
        Menu {
            ForEach(LibraryDateRangeFilter.allCases) { option in
                Toggle(isOn: Binding(get: { dateRangeFilter == option }, set: { if $0 { dateRangeFilter = option } })) {
                    Text(option.label)
                }
                .axLeaf("MenuItem.Date.\(option.rawValue)")
            }
        } label: {
            menuLabel(presentation == .chips || dateRangeFilter != .all ? Text(dateRangeFilter.label) : Text("Date"), symbol: "calendar")
        }
        .filterChip(isActive: dateRangeFilter != .all)
        .axLeaf("Menu.Date")
    }

    private func title(_ name: Text, value: String?, prefixed: (String) -> Text) -> Text {
        switch Self.chipWords(value: value, presentation: presentation) {
        case .dimension: return name
        case .value(let shown): return Text(verbatim: shown)
        case .dimensionAndValue(let shown): return prefixed(shown)
        }
    }

    /// A glyph in front of the name where the menu is a submenu of More, and the bare name on a chip, which has none.
    @ViewBuilder
    private func menuLabel(_ text: Text, symbol: String) -> some View {
        switch presentation {
        case .chips: text
        case .submenus: Label { text } icon: { Image(systemName: symbol) }
        }
    }

    /// "All …" carries the checkmark while nothing is picked, as "Any Time" does; choosing it clears the filter.
    private func clearing<Value>(_ filter: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { filter.wrappedValue == nil }, set: { if $0 { filter.wrappedValue = nil } })
    }

    /// A checkmark on the one value the list is narrowed to; picking it again clears the filter.
    private func choosing<Value: Equatable>(_ value: Value, in filter: Binding<Value?>) -> Binding<Bool> {
        Binding(get: { filter.wrappedValue == value }, set: { filter.wrappedValue = $0 ? value : nil })
    }

    /// Falls back to the full directory: a filtered person can be absent from this category's own options.
    private var selectedName: String? {
        guard let personFilter else { return nil }
        return (peopleOptions.first { $0.id == personFilter } ?? model?.peopleController.person(id: personFilter))?.name
    }

    private func languageName(_ code: String) -> String {
        LanguageDisplay.name(for: code) ?? code.uppercased()
    }
}

/// The chip shows only the value; the tooltip and VoiceOver get the dimension's name in front of all of it.
private struct FilterValue: ViewModifier {
    let name: Text
    let value: Text?

    func body(content: Content) -> some View {
        content
            .help(value ?? Text(verbatim: ""))
            .accessibilityLabel(value ?? name)
    }
}
