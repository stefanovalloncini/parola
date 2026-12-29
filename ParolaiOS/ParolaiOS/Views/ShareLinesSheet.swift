import SwiftUI
import ParolaCore

/// A part of a transcript to share, from the line it was opened on to the line that is tapped.
struct ShareLinesSheet: View {
    let entryID: LibraryEntry.ID
    let lines: [TranscriptSegment]
    let first: TranscriptSegment.ID
    let showsSpeakers: Bool
    let slots: [String: Int]
    /// What the recording's own sound goes out as, or its picture; nil where it is gone.
    let media: ShareFormat?
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var part: ClosedRange<Int>?
    @State private var sharing = TranscriptSharing()

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        row(line, isChosen: chosen.contains(index), opensTurn: index == 0 || lines[index - 1].speaker != line.speaker)
                            .contentShape(Rectangle())
                            .onTapGesture { part = Self.part(chosen, tappedAt: index) }
                            .accessibilityAction { part = Self.part(chosen, tappedAt: index) }
                    }
                }
                .listStyle(.plain)
                .onAppear { proxy.scrollTo(first, anchor: .top) }
                .toolbar { ToolbarItem(placement: .principal) { stretch(proxy) } }
            }
            .tint(DS.Color.accentInk)
            .navigationTitle(Text("Part of It…"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Color(.systemBackground), for: .navigationBar)
            .toolbarBackgroundVisibility(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    ShareMenu(formats: ShareFormat.words + [media].compactMap(\.self)) { format in
                        guard lines.indices.contains(chosen.upperBound) else { return }
                        sharing.share(format, of: entryID, lines: Set(lines[chosen].map(\.id)), from: model.library) {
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
        // The positions would mean other lines in a new text.
        .onChange(of: lines) { part = nil }
        .onDisappear { sharing.stop() }
    }

    private static let insets = EdgeInsets(
        top: DS.Spacing.small, leading: DS.Layout.screenMargin, bottom: DS.Spacing.small, trailing: DS.Layout.screenMargin
    )

    private var chosen: ClosedRange<Int> {
        if let part { return part }
        let index = lines.firstIndex { $0.id == first } ?? 0
        return index...index
    }

    /// A line before or after the part stretches it that far; one inside moves the nearer end.
    static func part(_ part: ClosedRange<Int>, tappedAt index: Int) -> ClosedRange<Int> {
        if index < part.lowerBound { return index...part.upperBound }
        if index > part.upperBound { return part.lowerBound...index }
        return index - part.lowerBound < part.upperBound - index ? index...part.upperBound : part.lowerBound...index
    }

    /// The two times of the part. Each goes to its line, which may be many screens away.
    private func stretch(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            if lines.indices.contains(chosen.upperBound) {
                let start = lines[chosen.lowerBound], end = lines[chosen.upperBound]
                HStack(spacing: DS.Spacing.snug) {
                    timeButton(start.start, "Go to the first line") { show(start.id, by: proxy) }
                    Text(verbatim: "–")
                    timeButton(end.end, "Go to the last line") { show(end.id, by: proxy) }
                }
                .font(.headline.monospacedDigit())
            }
            Text("Tap the first and the last line")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    private func timeButton(_ time: Double, _ hint: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        let words = TranscriptDetailView.segmentTimecode(time)
        return Button(action: action) {
            Text(verbatim: words)
                .foregroundStyle(DS.Color.accentInk)
                .contentShape(Rectangle().inset(by: -DS.Spacing.small))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(hint))
    }

    private func show(_ line: TranscriptSegment.ID, by proxy: ScrollViewProxy) {
        withAnimation(reduceMotion ? nil : .default) { proxy.scrollTo(line, anchor: .center) }
    }

    private func row(_ line: TranscriptSegment, isChosen: Bool, opensTurn: Bool) -> some View {
        VStack(alignment: .leading, spacing: DS.Spacing.tight) {
            HStack(spacing: DS.Spacing.small) {
                if showsSpeakers, opensTurn, let speaker = TranscriptDetailView.speakerLabel(for: line.speaker) {
                    Text(verbatim: SpeakerWords.app.drawn(speaker))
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
