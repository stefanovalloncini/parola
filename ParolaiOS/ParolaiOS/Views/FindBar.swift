import SwiftUI
import ParolaCore

/// Find, and under it Replace, at the foot of a transcript. How matches are found is in the magnifier's menu.
struct FindBar: View {
    @Binding var query: String
    @Bindable var find: TranscriptFindState
    /// Nil while the lines can't be edited.
    let replace: ((_ all: Bool) -> Void)?
    /// Not where the words are in it already, and the page is there to be read.
    var opensKeyboard = true
    let undo: () -> Void
    let close: () -> Void
    @State private var isReplacing = false
    @FocusState private var focused: Field?

    private enum Field { case query, replacement }

    var body: some View {
        VStack(spacing: DS.Spacing.small) {
            if let count = find.replaced { outcome(count) }
            searchRow
            if isReplacing, let replace { replaceRow(replace) }
        }
        .tint(DS.Color.accentInk)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, DS.Layout.screenMargin)
        .padding(.vertical, DS.Spacing.snug)
        .barBackdrop()
        .onAppear { if opensKeyboard { focused = .query } }
        .onChange(of: isReplacing) { _, shown in focused = shown && !query.isEmpty ? .replacement : .query }
        .onChange(of: find.replaced) { _, count in
            if let count { AccessibilityNotification.Announcement(Self.outcome(count)).post() }
        }
    }

    private var searchRow: some View {
        HStack(spacing: DS.Spacing.small) {
            HStack(spacing: DS.Spacing.small) {
                options
                TextField("Find in transcript", text: $query)
                    .focused($focused, equals: .query)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { find.advance() }
            }
            .findField()
            if !query.isEmpty {
                Text(counter)
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            HStack(spacing: 0) {
                Button { find.retreat() } label: {
                    Image(systemName: "chevron.up").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Previous match"))
                Button { find.advance() } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44)
                }
                .accessibilityLabel(Text("Next match"))
            }
            .disabled(find.matches.isEmpty)
            Button("Done", action: close)
                .fixedSize()
        }
    }

    private var options: some View {
        Menu {
            if replace != nil {
                Toggle("Replace", systemImage: "arrow.2.squarepath", isOn: $isReplacing)
                Divider()
            }
            Toggle(isOn: $find.rule.isExact) {
                Text("Exact match")
                Text("Case and accents")
                Image(systemName: "textformat")
            }
            Toggle("Whole words", systemImage: "text.word.spacing", isOn: $find.rule.wholeWords)
        } label: {
            HStack(spacing: DS.Spacing.hair) {
                Image(systemName: "magnifyingglass").font(.system(size: 17))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(find.rule == TranscriptFind.Rule() ? Color.secondary : DS.Color.accentInk)
            .frame(height: 44)
            .contentShape(Rectangle())
        }
        .accessibilityLabel(Text("Find options"))
    }

    private func replaceRow(_ replace: @escaping (_ all: Bool) -> Void) -> some View {
        HStack(spacing: DS.Spacing.small) {
            TextField("Replace with", text: $find.replacement)
                .focused($focused, equals: .replacement)
                .submitLabel(.done)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .findField()
            Group {
                Button("Replace") { replace(false) }
                    .fixedSize()
                // On a small phone, or in a language with longer words, the field needs the room.
                ViewThatFits(in: .horizontal) {
                    Button("Replace All") { replace(true) }
                    Button("All") { replace(true) }
                        .accessibilityLabel(Text("Replace All"))
                }
            }
            .font(.subheadline.weight(.medium))
            .lineLimit(1)
            .buttonBorderShape(.capsule)
            .quietButton()
            .disabled(find.matches.isEmpty)
        }
    }

    private func outcome(_ count: Int) -> some View {
        HStack(spacing: DS.Spacing.regular) {
            Text(Self.outcome(count))
                .foregroundStyle(.secondary)
            if count > 0 {
                Button("Undo", action: undo)
                    .fontWeight(.medium)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                    .padding(.vertical, -DS.Spacing.snug)
            }
            Spacer(minLength: 0)
        }
        .font(.subheadline)
        .monospacedDigit()
        // On the line of the words in the fields.
        .padding(.leading, DS.Spacing.regular)
    }

    private static func outcome(_ count: Int) -> String { String(localized: "\(count) replaced") }

    private var counter: String {
        find.matches.isEmpty ? String(localized: "No matches") : String(localized: "\(find.currentMatchIndex + 1) of \(find.matches.count)")
    }
}

private extension View {
    func findField() -> some View {
        padding(.horizontal, DS.Spacing.regular)
            .frame(height: 40)
            .background(Capsule(style: .continuous).fill(Color(.secondarySystemFill)))
    }
}
