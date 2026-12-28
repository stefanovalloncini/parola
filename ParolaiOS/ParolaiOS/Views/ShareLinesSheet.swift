import SwiftUI
import ParolaCore

/// A part of a transcript to share. It begins with the line it was opened on and ends with the line that is tapped.
struct ShareLinesSheet: View {
    let entryID: LibraryEntry.ID
    /// The first line to share and every one after it.
    let lines: [TranscriptSegment]
    let showsSpeakers: Bool
    let slots: [String: Int]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var last = 0
    @State private var sharing = TranscriptSharing()

    var body: some View {
        NavigationStack {
            List {
                Text("Tap the last line to share.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .listRowInsets(Self.insets)
                    .listRowSeparator(.hidden)
                ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                    row(line, isChosen: index <= last, opensTurn: index == 0 || lines[index - 1].speaker != line.speaker)
                        .contentShape(Rectangle())
                        .onTapGesture { last = index }
                        .accessibilityAction { last = index }
                }
            }
            .listStyle(.plain)
            .tint(DS.Color.accentInk)
            .navigationTitle(Text(verbatim: stretch))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareMenu(formats: ShareFormat.words) { format in
                        sharing.share(format, of: entryID, lines: Set(lines.prefix(last + 1).map(\.id)), from: model.library) {
                            model.lastError = FailureText.message(for: $0)
                        }
                    } label: {
                        ShareSymbol(isSlow: sharing.isSlow)
                    }
                    .accessibilityLabel(Text("Share"))
                }
            }
        }
        .shareSheet(sharing)
        .onDisappear { sharing.stop() }
    }

    private static let insets = EdgeInsets(
        top: DS.Spacing.small, leading: DS.Layout.screenMargin, bottom: DS.Spacing.small, trailing: DS.Layout.screenMargin
    )

    private var stretch: String {
        guard let first = lines.first, lines.indices.contains(last) else { return "" }
        return "\(TranscriptDetailView.segmentTimecode(first.start)) – \(TranscriptDetailView.segmentTimecode(lines[last].end))"
    }

    private func row(_ line: TranscriptSegment, isChosen: Bool, opensTurn: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            HStack(spacing: DS.Spacing.small) {
                if showsSpeakers, opensTurn, let speaker = TranscriptDetailView.speakerLabel(for: line.speaker) {
                    Text(verbatim: speaker)
                        .fontWeight(.semibold)
                        .foregroundStyle(DS.speakerColor(for: speaker, slots: slots))
                        .lineLimit(1)
                }
                Text(verbatim: TranscriptDetailView.segmentTimecode(line.start))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.footnote)
            Text(verbatim: TranscriptDetailView.displayText(line.text))
                .foregroundStyle(isChosen ? .primary : .secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .listRowInsets(Self.insets)
        .listRowBackground(isChosen ? DS.Color.selectionWash : Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
    }
}
