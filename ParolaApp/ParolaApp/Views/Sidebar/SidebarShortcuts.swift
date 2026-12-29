import SwiftUI
import ParolaCore

/// The quick actions pinned under the sidebar's list, a row each. It reads only the shortcut store, so resizing or editing them never redraws the places above.
struct SidebarShortcuts: View {
    @Environment(AppModel.self) private var model
    let windowIsShort: Bool

    nonisolated static let rowHeight: CGFloat = 26
    nonisolated static let maxRows = 5
    /// Under this sidebar height the list above the rows gets down to about three of its own, so the section starts closed.
    nonisolated static let shortHeight: CGFloat = 640

    /// Up to five rows; past that the last one is More and holds the rest.
    nonisolated static func split(count: Int) -> (shown: Int, folded: Int) {
        guard count > maxRows else { return (count, 0) }
        return (maxRows - 1, count - (maxRows - 1))
    }

    var body: some View {
        let store = model.shortcuts
        Group {
            if store.showsInSidebar {
                section(store)
            }
        }
    }

    private func section(_ store: ShortcutStore) -> some View {
        let items = store.items
        let collapsed = ShortcutStore.isCollapsed(choice: store.collapsedChoice, windowIsShort: windowIsShort)
        return VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            header(store, collapsed: collapsed)
            if !collapsed {
                rows(items)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, DS.Spacing.small)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            Divider().opacity(0.6)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Quick Actions")
        .axLeaf("Shortcuts")
    }

    private func header(_ store: ShortcutStore, collapsed: Bool) -> some View {
        HStack(spacing: DS.Spacing.tight) {
            Button {
                store.setCollapsed(!collapsed)
            } label: {
                HStack(spacing: DS.Spacing.tight) {
                    Text("Quick Actions")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(DS.Color.secondaryText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(DS.Color.secondaryText)
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(QuietButtonStyle(reach: CGSize(width: 4, height: 2)))
            .accessibilityLabel("Quick Actions")
            .accessibilityValue(collapsed ? Text("Collapsed") : Text("Expanded"))
            .help(collapsed ? "Show Quick Actions" : "Hide Quick Actions")
            .axLeaf("Shortcuts.Disclosure")
            Spacer(minLength: 0)
            ShortcutAddMenu {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(DS.Color.secondaryText)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
        }
        .padding(.horizontal, DS.Spacing.tight)
    }

    private func rows(_ items: [LibraryShortcut]) -> some View {
        let parts = Self.split(count: items.count)
        return VStack(spacing: 0) {
            ForEach(items.prefix(parts.shown)) { shortcut in
                SidebarShortcutRow(shortcut: shortcut)
            }
            if parts.folded > 0 {
                SidebarMoreRow(folded: Array(items.dropFirst(parts.shown)))
            }
        }
        .focusSection()
    }
}

private struct SidebarShortcutRow: View {
    let shortcut: LibraryShortcut
    @Environment(AppModel.self) private var model

    var body: some View {
        let name = shortcut.displayName(in: model)
        let title = shortcut.tileTitle(appName: name)
        let help = shortcut.help(appName: name)
        Button { model.run(shortcut) } label: {
            SidebarRowLabel(title: title) {
                ShortcutGlyph(shortcut: shortcut, side: DS.Library.shortcutRowGlyph, symbolSize: 15, isListSign: true)
            }
        }
        .buttonStyle(SidebarRowStyle())
        .disabled(!model.isAvailable(shortcut))
        .help(help)
        .contextMenu { ShortcutContextMenu(shortcut: shortcut, place: .sidebar) }
        .shortcutAccessibility(shortcut, title: title, help: help, place: .sidebar, model: model)
        .axLeaf("Shortcut.\(shortcut.id)")
    }
}

private struct SidebarMoreRow: View {
    let folded: [LibraryShortcut]

    var body: some View {
        Menu {
            ForEach(folded) { shortcut in
                FoldedShortcutItem(shortcut: shortcut)
            }
        } label: {
            SidebarRowLabel(title: String(localized: "More…")) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(DS.Color.secondaryText)
                    .frame(width: DS.Library.shortcutRowGlyph, height: DS.Library.shortcutRowGlyph)
            }
        }
        .menuIndicator(.hidden)
        .menuStyle(.button)
        .buttonStyle(SidebarRowStyle())
        .help("More Quick Actions")
        .accessibilityLabel("More Quick Actions")
        .axLeaf("Shortcuts.More")
    }
}

/// The sign and the name at the places the list's own rows give theirs.
private struct SidebarRowLabel<Glyph: View>: View {
    let title: String
    @ViewBuilder let glyph: Glyph
    @Environment(\.controlActiveState) private var controlActiveState

    private var isKey: Bool { controlActiveState == .key }

    var body: some View {
        HStack(spacing: DS.Spacing.snug) {
            SidebarIcon { glyph }
                .opacity(isKey ? 1 : 0.55)
            Text(verbatim: title)
                .font(DS.Font.body)
                .foregroundStyle(isKey ? DS.Color.primaryText : DS.Color.secondaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, DS.Spacing.snug)
        .frame(maxWidth: .infinity, minHeight: SidebarShortcuts.rowHeight, maxHeight: SidebarShortcuts.rowHeight, alignment: .leading)
    }
}

private struct SidebarRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        Chrome(configuration: configuration)
    }

    private struct Chrome: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var fill: Color {
            if configuration.isPressed { return DS.Palette.pillFillHover }
            return hovering && isEnabled ? DS.Palette.pillFill : .clear
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: DS.Radius.small, style: .continuous)
            configuration.label
                .background(shape.fill(fill))
                .contentShape(shape)
                .opacity(isEnabled ? 1 : DS.Opacity.disabled)
                .onHover { hovering = $0 }
        }
    }
}

/// The sidebar's list with the quick actions under it; the short-window flag lives here, so crossing it redraws them and not the list's own pass.
struct SidebarShortcutsHost<Content: View>: View {
    @Environment(AppModel.self) private var model
    @ViewBuilder let content: Content
    @State private var windowIsShort = false

    var body: some View {
        VStack(spacing: 0) {
            content
            SidebarShortcuts(windowIsShort: windowIsShort)
                .axBranch("Sidebar")
        }
        .onGeometryChange(for: Bool.self) { $0.size.height < SidebarShortcuts.shortHeight } action: { windowIsShort = $0 }
        .task { await model.shortcuts.refreshMeetingApps() }
    }
}
