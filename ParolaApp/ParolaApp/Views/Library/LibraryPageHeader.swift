import SwiftUI
import ParolaCore

/// Test seam: counts a Library page header's body passes, so a test can tell what makes it run.
@MainActor
final class LibraryHeaderPasses {
    private(set) var count = 0

    func note() {
        count += 1
    }
}

extension EnvironmentValues {
    @Entry var libraryHeaderPasses: LibraryHeaderPasses?
}

/// The Library page's title and what it holds, with Filter and More; a filter or an order in use is named beside them.
struct LibraryPageHeader: View {
    /// A person only takes the title over an unset category; narrowed within one, the category keeps it.
    static func title(category: EntryCategory?, personName: String?, folderName: String? = nil, labelName: String? = nil) -> String {
        if let folderName { return folderName }
        if let category { return String(localized: String.LocalizationValue(libraryCategoryName(category))) }
        return personName ?? labelName ?? String(localized: "Library")
    }

    /// Folds only when the row laid out unfolded, subtitle whole, is wider than the header; 0 is a row not measured yet.
    static func foldsFilters(unfoldedRowWidth: CGFloat, rowWidth: CGFloat) -> Bool {
        rowWidth > 0 && unfoldedRowWidth > rowWidth
    }

    /// The subtitle as VoiceOver reads it, with the length in words.
    static func spokenSubtitle(
        count: Int, totalSeconds: Double, category: EntryCategory? = nil, isMe: Bool = false, lastChange: String? = nil,
        bundle: Bundle = .main, locale: Locale = AppFormat.locale
    ) -> String {
        guard count > 0 else { return lastChange ?? "" }
        let spoken = LibraryRowFormat.spokenSubtitle(
            count: count, totalSeconds: totalSeconds, category: category, bundle: bundle, locale: locale
        )
        if let lastChange { return "\(spoken), \(lastChange)" }
        return isMe ? "\(spoken), \(String(localized: "This is you", bundle: bundle))" : spoken
    }

    /// Counts the rows on screen and says "This is you" on one's own page; a folder page adds when those rows last changed.
    static func subtitle(
        count: Int, totalSeconds: Double, category: EntryCategory? = nil, isMe: Bool = false, lastChange: String? = nil,
        bundle: Bundle = .main
    ) -> String {
        guard count > 0 else { return lastChange ?? "" }
        let counted = LibraryRowFormat.subtitle(count: count, totalSeconds: totalSeconds, category: category, bundle: bundle)
        if let lastChange { return "\(counted) · \(lastChange)" }
        return isMe ? "\(counted) · \(String(localized: "This is you", bundle: bundle))" : counted
    }

    let title: String
    let subtitle: String
    var spokenSubtitle: String?
    let subtitleHelp: String?
    var personPage: Person?
    /// The folder this page is, which More acts on; its menu shows even with nothing to narrow.
    var folderPage: LibraryFolder?
    let filters: LibraryFilterBar
    /// An empty page has nothing to narrow or order; a filter already on stays so it can be cleared.
    let showsListControls: Bool
    /// The Dictations page's History | Saved picker stands beside the title, where it is on both of its pages.
    var showsDictationsPicker = false
    /// Whether this is the Library page itself, where a hidden shortcut row can be brought back.
    var offersShortcuts = false
    /// Whether results or a page stand over the list this header belongs to, so its controls offer no tips.
    var isCovered = false
    /// Passed through unread, so a row click redraws the bulk actions and not the header around them.
    let selection: Binding<Set<LibraryEntry.ID>>
    @Binding var pendingBulkDelete: Bool

    // Optional: AppKit can build a List cell after SwiftUI tore the List down, and a required read traps "No Observable object of type AppModel found".
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.libraryHeaderPasses) private var passes
    @State private var rowWidth: CGFloat = 0
    @State private var unfoldedRowWidth: CGFloat = 0
    @State private var photoDropTargeted = false

    private var hasSubtitle: Bool { !subtitle.isEmpty }

    var body: some View {
        let _ = passes?.note()
        HStack(spacing: DS.Spacing.regular) {
            if let personPage {
                PersonAvatar(
                    name: personPage.name, colorIndex: personPage.colorIndex, side: DS.Library.avatarPage, form: .header,
                    photo: model?.peopleController.personPhotos[personPage.id]
                )
                .overlay {
                    if photoDropTargeted { Circle().strokeBorder(DS.Color.accent, lineWidth: 2) }
                }
                .dropDestination(for: URL.self) { urls, _ in
                    model?.peopleController.dropPersonPhoto(urls, for: personPage.id) ?? false
                } isTargeted: { photoDropTargeted = $0 }
            } else if let folderPage {
                FolderTile(symbol: folderPage.symbolName, tint: folderPage.tint, side: DS.Library.avatarPage)
            }
            VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                if hasSubtitle {
                    titleLine
                }
                row(folded: Self.foldsFilters(unfoldedRowWidth: unfoldedRowWidth, rowWidth: rowWidth))
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { rowWidth = $0 }
                    // A copy nobody sees or reaches, measured so the header knows before it would overflow.
                    .background(alignment: .leading) { measuredRow }
            }
        }
    }

    private var measuredRow: some View {
        row(folded: false)
            .fixedSize()
            .hidden()
            .accessibilityHidden(true)
            .environment(nil as TipCenter?)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { unfoldedRowWidth = $0 }
    }

    private var titleLine: some View {
        HStack(spacing: DS.Spacing.regular) {
            titleText
            if showsDictationsPicker { DictationsPagePicker() }
        }
    }

    private var titleText: some View {
        Text(verbatim: title)
            .font(DS.Font.display)
            .tracking(DS.Tracking.display)
            .foregroundStyle(DS.Color.primaryText)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityAddTraits(.isHeader)
    }

    /// The controls ride the subtitle's line; a page with no subtitle puts them on the title's, so none is left alone on a row of its own.
    private func row(folded: Bool) -> some View {
        HStack(alignment: hasSubtitle ? .lastTextBaseline : .center, spacing: DS.Spacing.small) {
            if hasSubtitle {
                Text(verbatim: subtitle)
                    .font(DS.Font.secondaryDigits)
                    .foregroundStyle(DS.Color.secondaryText)
                    .lineLimit(1)
                    .modifier(OptionalHelp(help: subtitleHelp))
                    .accessibilityLabel(Text(verbatim: spokenSubtitle ?? subtitle))
            } else {
                titleLine
            }
            Spacer(minLength: DS.Spacing.regular)
            controls(folded: folded)
        }
        .frame(minHeight: 22)
    }

    private var showsFilters: Bool {
        showsListControls || filters.isFiltering
    }

    @ViewBuilder
    private func controls(folded: Bool) -> some View {
        LibraryBulkActions(selection: selection, pendingBulkDelete: $pendingBulkDelete)
        if showsFilters, !folded {
            filters
        }
        if showsListControls, !folded, let model, model.settings.librarySortOrder != .newest {
            LibrarySortMenu(model: model, isChip: true)
        }
        if showsFilters {
            LibraryFilterMenu(filters: filters, namesFilters: folded)
        }
        if showsListControls || showsDictationsPicker || personPage != nil || folderPage != nil {
            LibraryHeaderMore(
                showsListControls: showsListControls, offersShortcuts: offersShortcuts, personPage: personPage,
                folderPage: folderPage, showsDictationsPicker: showsDictationsPicker, offersTip: !isCovered
            )
        }
    }
}

/// Every way to narrow the list behind one button; it is marked only while no chip beside it says what is on.
private struct LibraryFilterMenu: View {
    let filters: LibraryFilterBar
    let namesFilters: Bool

    var body: some View {
        let marked = namesFilters && filters.isFiltering
        Menu {
            Group {
                filters.presented(as: .submenus)
                if filters.isFiltering {
                    Divider()
                    Button { filters.clear() } label: { Label("Clear Filters", systemImage: "xmark.circle") }
                        .axLeaf("MenuItem.ClearFilters")
                }
            }
            .menuIcons()
        } label: {
            Text("Filter")
        }
        .labelStyle(.titleAndIcon)
        .filterChip(isActive: marked)
        // It is marked as the row folds: a new view stands in its place at once, where the old one would slide there.
        .id(marked)
        .help("Filter")
        .accessibilityLabel("Filter")
        .accessibilityValue(filters.isFiltering ? Text("Filters on") : Text(verbatim: ""))
        .axLeaf("Menu.Filter")
    }
}

/// The order of the list: a submenu of More, and a chip that names the order while it isn't Newest First.
private struct LibrarySortMenu: View {
    let model: AppModel
    var isChip = false

    var body: some View {
        if isChip {
            menu
                .labelStyle(.titleAndIcon)
                .filterChip()
                .help("Sort")
                .accessibilityLabel("Sort")
                .accessibilityValue(Text(LocalizedStringKey(model.settings.librarySortOrder.label)))
                .axLeaf("Menu.ActiveSort")
        } else {
            menu.axLeaf("Menu.Sort")
        }
    }

    private var menu: some View {
        @Bindable var settings = model.settings
        return Menu {
            Picker("Sort", selection: $settings.librarySortOrder) {
                ForEach(LibrarySortOrder.allCases) { order in
                    Text(LocalizedStringKey(order.label)).tag(order)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Toggle("Group by Date", isOn: $settings.libraryGroupsByDate)
                .disabled(!model.settings.librarySortOrder.isChronological)
                .axLeaf("MenuItem.GroupByDate")
        } label: {
            Label(isChip ? LocalizedStringKey(model.settings.librarySortOrder.label) : "Sort By", systemImage: "arrow.up.arrow.down")
        }
    }
}

/// More holds how the list is laid out and ordered, then the page's own actions; with only Dictation Settings… left it is a gear chip.
private struct LibraryHeaderMore: View {
    let showsListControls: Bool
    let offersShortcuts: Bool
    let personPage: Person?
    let folderPage: LibraryFolder?
    let showsDictationsPicker: Bool
    let offersTip: Bool

    @Environment(AppModel.self) private var model: AppModel?

    private var offersShowShortcuts: Bool {
        guard offersShortcuts, let model else { return false }
        return model.shortcuts.showsNowhere(sidebarVisible: model.mainSidebar.visibility != .detailOnly)
    }

    var body: some View {
        if showsListControls || offersShowShortcuts || personPage != nil || folderPage != nil {
            menu
        } else if showsDictationsPicker {
            DictationSettingsChip()
        }
    }

    private var menu: some View {
        let layout = model?.settings.libraryLayout ?? .list
        return Menu {
            Group {
                if showsListControls, let model {
                    Picker("Layout", selection: Binding(get: { model.settings.libraryLayout }, set: { model.settings.libraryLayout = $0 })) {
                        ForEach(LibraryLayout.allCases) { layout in
                            Label(LocalizedStringKey(layout.title), systemImage: layout.symbol).tag(layout)
                        }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                    .axLeaf("MenuItem.Layout")
                    Divider()
                    LibrarySortMenu(model: model)
                    if offersShowShortcuts || personPage != nil || folderPage != nil || showsDictationsPicker {
                        Divider()
                    }
                }
                if offersShowShortcuts {
                    Button { model?.shortcuts.setLibraryPage(.whenSidebarHidden) } label: {
                        Label("Show Quick Actions", systemImage: "rectangle.grid.1x2")
                    }
                    .axLeaf("MenuItem.ShowShortcuts")
                }
                if let personPage {
                    Button { model?.peopleController.managePerson(.rename(personPage.id)) } label: {
                        Label("Rename…", systemImage: "pencil")
                    }
                    .axLeaf("MenuItem.RenamePerson")
                    Button { model?.openSettings(route: .people) } label: {
                        Label("Show in Settings", systemImage: "gearshape")
                    }
                    .axLeaf("MenuItem.ShowPersonInSettings")
                    Button { model?.peopleController.showingPeopleSheet = true } label: {
                        Label("Manage People…", systemImage: DS.Symbol.people)
                    }
                    .axLeaf("MenuItem.ManagePeople")
                }
                if let folderPage {
                    Button { model?.askForNewFolder(.subfolder(folderPage.id)) } label: {
                        Label("New Subfolder…", systemImage: "folder.badge.plus")
                    }
                    .axLeaf("MenuItem.NewSubfolder")
                    Button { model?.editFolder(folderPage.id) } label: {
                        Label("Edit Folder…", systemImage: "paintpalette")
                    }
                    .axLeaf("MenuItem.EditFolder")
                    if let model { FolderPinButton(model: model, folder: folderPage) }
                    Divider()
                    Button(role: .destructive) { model?.requestDeleteFolder(folderPage.id) } label: {
                        Label("Delete Folder…", systemImage: "trash")
                    }
                    .axLeaf("MenuItem.DeleteFolder")
                }
                if showsDictationsPicker {
                    Button { model?.openSettings(route: .dictation) } label: {
                        Label("Dictation Settings…", systemImage: "gearshape")
                    }
                    .axLeaf("MenuItem.DictationSettings")
                }
            }
            .menuIcons()
        } label: {
            // Set in a line of text, so the chip is as tall as the others.
            Text(Image(systemName: "ellipsis"))
        }
        .labelStyle(.titleAndIcon)
        .filterChip(showsChevron: false)
        .help("More")
        .accessibilityLabel("More")
        .tip(.libraryGrid, when: offersTip && showsListControls && layout == .list, used: layout == .grid, arrowEdge: .bottom)
        .axLeaf("Menu.More")
    }
}
