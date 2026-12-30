import AppKit
import SwiftUI
import ParolaCore

/// The newest takes as pictures above the list, which holds them too and says what is in them.
struct RecentShelf: View {
    let rows: [LibraryRowDisplay]
    let cursor: LibraryEntry.ID?
    let listHasFocus: Bool
    let rename: (LibraryEntry) -> Void
    let delete: (Set<LibraryEntry.ID>) -> Void
    let choose: (LibraryEntry.ID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.small) {
            SectionCaption("Recent")
                .padding(.top, DS.Spacing.large)
                .accessibilityHidden(true)
            HStack(alignment: .top, spacing: RecentShelfRules.tileSpacing) {
                // An id of its own: the list has the same recording as a row, and scrolls to it by that id.
                ForEach(rows, id: \.shelfID) { row in
                    RecentTile(
                        row: row,
                        isSelected: cursor == row.id,
                        hasFocus: listHasFocus,
                        rename: rename,
                        delete: delete,
                        select: { choose(row.id) },
                        showsExcerpt: false
                    )
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent")
        .accessibilityAddTraits(.isHeader)
    }
}

extension LibraryRowDisplay {
    fileprivate var shelfID: String { "shelf/\(id)" }
}

struct RecentTile: View {
    let row: LibraryRowDisplay
    let isSelected: Bool
    let hasFocus: Bool
    let rename: (LibraryEntry) -> Void
    let delete: (Set<LibraryEntry.ID>) -> Void
    let select: () -> Void
    /// Off on the shelf, whose recordings have their words in the list below.
    var showsExcerpt = true
    /// The page's selection, which the card's menu acts on while the card is part of it; the shelf's tiles act on themselves.
    var selection: Binding<Set<LibraryEntry.ID>>?
    var identifierPrefix = "library.shelf."

    // Optional: AppKit can build a List cell after SwiftUI tore the List down, and a required read traps "No Observable object of type AppModel found".
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovering = false

    static func open(_ id: LibraryEntry.ID, inNewWindow: Bool, in model: AppModel?) {
        model?.openEntryFromLibrary(id, inNewWindow: inNewWindow)
    }

    /// Option opens in a window of its own, as it does on a row.
    private static var optionIsDown: Bool { NSEvent.modifierFlags.contains(.option) }

    private var look: RecentShelfRules.SelectionLook {
        RecentShelfRules.selectionLook(
            isSelected: isSelected, hasFocus: hasFocus, windowIsKey: controlActiveState == .key
        )
    }

    private var onAccent: Bool { look == .active }
    private var primaryInk: Color { onAccent ? DS.Color.onAccent : DS.Color.primaryText }
    private var secondaryInk: Color { onAccent ? DS.Color.onAccentSecondary : DS.Color.secondaryText }

    private var excerptInk: Color {
        if onAccent { return DS.Color.onAccent }
        return DS.Color.primaryText.opacity(colorScheme == .dark ? 0.66 : 0.78)
    }

    private var fill: Color {
        switch look {
        case .none: return DS.Palette.surface
        case .active: return DS.Color.accentFill
        case .inactive: return Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        }
    }

    var body: some View {
        let lift: CGFloat = isHovering ? -2 : 0
        let shadow = isHovering ? DS.Elevation.cardHover : DS.Elevation.card
        return content
            .padding(DS.Spacing.medium)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: DS.Radius.regular, style: .continuous)
                    .fill(fill)
                    .shadow(color: shadow.color, radius: shadow.radius, y: shadow.y)
            }
            .overlay {
                RoundedRectangle(cornerRadius: DS.Radius.regular, style: .continuous)
                    .strokeBorder(isHovering && look == .none ? DS.Color.primaryText.opacity(0.16) : DS.Palette.divider, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: DS.Radius.regular, style: .continuous))
            .visualEffect { content, _ in content.offset(y: lift) }
            .animation(reduceMotion ? nil : DS.Motion.rowState, value: isHovering)
            .onHover { isHovering = $0 }
            .gesture(
                TapGesture(count: 2).onEnded { Self.open(row.id, inNewWindow: Self.optionIsDown, in: model) }
                    .simultaneously(with: TapGesture().onEnded { select() })
            )
            .contextMenu {
                if let model {
                    RecentTileMenu(model: model, entry: row.entry, selection: selection, rename: rename, delete: delete)
                }
            }
            .draggable(containerItemID: row.id)
            .help(row.tooltip)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(verbatim: LibraryRowFormat.spokenLabel(for: row, detail: [row.excerpt ?? ""])))
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .modifier(LibraryRowAccessibility(
                model: model, entry: row.entry, menuEntries: { menuEntries(in: model) }, rename: rename, delete: delete
            ))
            .accessibilityIdentifier("\(identifierPrefix)\(row.id)")
    }

    private func menuEntries(in model: AppModel?) -> [LibraryEntry] {
        guard let selection, let model else { return [row.entry] }
        return LibraryRowsTarget.menuEntries(for: row.entry, selection: selection.wrappedValue, in: model.libraryEntries)
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 0) {
            if SoundPicture.media(of: row.entry) == nil {
                EntryTile(kind: row.sourceKind, sourceAppBundleID: row.entry.sourceAppBundleID, side: 36, onAccent: onAccent)
            } else {
                SoundPictureView(entry: row.entry, updated: row.entry.updatedAt, kind: row.sourceKind, onAccent: onAccent)
                    .frame(height: 36)
            }
            Group {
                if showsExcerpt {
                    ViewThatFits(in: .horizontal) {
                        text(titleLines: 1, excerptLines: 3)
                        text(titleLines: 2, excerptLines: 2)
                    }
                } else {
                    heading(titleLines: 1)
                }
            }
            .padding(.top, DS.Spacing.regular)
        }
    }

    /// A title that needs two lines gives the excerpt one fewer, so every card holds five lines of text and none leaves dead space.
    private func text(titleLines: Int, excerptLines: Int) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heading(titleLines: titleLines, isWhole: titleLines == 1)
            // Its ideal width is 0, so only the title decides whether the first candidate fits.
            excerptText
                .font(DS.Font.excerpt)
                .lineSpacing(2)
                .foregroundStyle(hasExcerpt ? excerptInk : secondaryInk)
                .lineLimit(excerptLines, reservesSpace: true)
                .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity, alignment: .leading)
                .padding(.top, DS.Spacing.small)
        }
    }

    private func heading(titleLines: Int, isWhole: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(row.displayTitle)
                .font(DS.Font.heading)
                .foregroundStyle(primaryInk)
                .lineLimit(titleLines)
                .fixedSize(horizontal: isWhole, vertical: true)
            HStack(spacing: DS.Spacing.snug) {
                if SoundPicture.media(of: row.entry) != nil {
                    EntryTile(kind: row.sourceKind, sourceAppBundleID: row.entry.sourceAppBundleID, side: 16, onAccent: onAccent)
                }
                whenOrState
                    .font(DS.Font.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                LabelDots(names: row.labels, onAccent: onAccent)
                if let state = row.takeState, !state.hintsTranscribing {
                    TakeStateChip(state: state, onAccent: onAccent)
                }
            }
            .padding(.top, DS.Spacing.tight)
        }
    }

    /// With no excerpt to say it, a recording without text says so in place of its date, which its row in the list keeps.
    private var whenOrState: Text {
        if !showsExcerpt, !hasExcerpt, let state = row.takeState, state.hintsTranscribing {
            return Text(state.chipTitle).foregroundStyle(onAccent ? DS.Color.onAccent : DS.Color.warningChip.text)
        }
        return Text(verbatim: [row.when, row.duration].compactMap { $0 }.joined(separator: " · ")).foregroundStyle(secondaryInk)
    }

    /// A recording with no text says why there is none where its text would be, so nothing cuts its date.
    private var excerptText: Text {
        guard !hasExcerpt, let state = row.takeState, state.hintsTranscribing else { return Text(verbatim: excerpt) }
        let ink = onAccent ? DS.Color.onAccent : DS.Color.warningChip.text
        return Text("\(Text(state.chipTitle).foregroundStyle(ink))\n\(Text(verbatim: excerpt))")
    }

    private var hasExcerpt: Bool { !(row.excerpt ?? "").isEmpty }

    private var excerpt: String {
        if let excerpt = row.excerpt, !excerpt.isEmpty { return excerpt }
        let afterRecording = model?.takesAfterRecording.state(of: row.id)
        guard afterRecording != nil || row.takeState?.hintsTranscribing == true else { return " " }
        return TakeTitleState.transcribeHint(afterRecording)
    }
}

/// Reads the selection in its own body, so a card that skipped a redraw still offers the menu for what is selected now.
private struct RecentTileMenu: View {
    let model: AppModel
    let entry: LibraryEntry
    let selection: Binding<Set<LibraryEntry.ID>>?
    let rename: (LibraryEntry) -> Void
    let delete: (Set<LibraryEntry.ID>) -> Void

    var body: some View {
        let entries = selection.map {
            LibraryRowsTarget.menuEntries(for: entry, selection: $0.wrappedValue, in: model.libraryEntries)
        } ?? [entry]
        LibraryRowMenu(model: model, entries: entries, rename: rename, delete: delete)
    }
}
