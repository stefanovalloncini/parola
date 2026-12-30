import ParolaCore
import SwiftUI

/// The iPad's page beside the library while no transcript is open: what one would come here to do.
struct StartPage: View {
    /// Off while the last recording is being saved, as the library's own button is.
    var canRecord = true
    /// A recording runs, with its page put aside.
    var isRecording = false
    /// The recording opened last, and where its player was left.
    var last: Last?
    let record: () -> Void
    let importFile: () -> Void
    var askLibrary: (() -> Void)?

    struct Last {
        let title: String
        let kind: EntrySourceKind
        let place: Double
        let open: () -> Void
    }

    var body: some View {
        ScrollView {
            VStack(spacing: DS.Spacing.regular) {
                if let last {
                    action(last.kind.symbol, tint: DS.KindTile.foot(of: last.kind), Text(verbatim: last.title), Text("Go on at \(ClockTime.string(last.place))"), run: last.open)
                }
                if isRecording {
                    action("mic.fill", tint: DS.Color.recordingFill, "Show the Recording", "It goes on while you look around.", run: record)
                } else {
                    action("mic.fill", tint: DS.Color.recordingFill, "Record", "The sound is saved as it comes in, the text follows when you stop.", run: record)
                        .disabled(!canRecord)
                }
                action("plus", tint: DS.KindTile.foot(of: .audio), "Import a File", "Audio or a video, from Files or another app.", run: importFile)
                if let askLibrary {
                    action("sparkles", tint: DS.Color.accentFill, "Ask Library", "One question to all your recordings, with a link to each line.", run: askLibrary)
                }
            }
            .frame(maxWidth: 440)
            .padding(DS.Spacing.large)
            .containerRelativeFrame(.vertical)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func action(_ symbol: String, tint: Color, _ title: LocalizedStringKey, _ line: LocalizedStringKey, run: @escaping () -> Void) -> some View {
        action(symbol, tint: tint, Text(title), Text(line), run: run)
    }

    private func action(_ symbol: String, tint: Color, _ title: Text, _ line: Text, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            HStack(spacing: DS.Spacing.medium) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(Circle().fill(tint))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: DS.Spacing.hair) {
                    title.font(.headline).lineLimit(2)
                    line.font(.subheadline).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(DS.Spacing.medium)
            .contentShape(.rect(cornerRadius: DS.Radius.card))
            .background(RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous).fill(Color(.secondarySystemBackground)))
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
    }
}
