import ParolaCore
import SwiftUI

/// The flags of the line or paragraph they stand over, each by its name; a click goes to its moment.
struct LineFlags: View {
    let flags: [EntryFlag]
    let playback: TranscriptPlayback

    @Environment(\.transcriptTextStep) private var textStep

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.regular) {
            ForEach(flags) { flag in
                Button { playback.jump(toSeconds: flag.time) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: DS.Spacing.tight) {
                        Image(systemName: "flag.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(DS.Color.flag)
                        if let label = flag.label {
                            Text(verbatim: label)
                                .font(DS.Font.transcriptTimestamp(step: textStep, monospaced: false))
                                .foregroundStyle(DS.Color.primaryText)
                                .lineLimit(1)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(Self.name(flag))
                .accessibilityLabel(Self.name(flag))
                .axLeaf("Chunk.Button.Flag")
            }
        }
    }

    static func name(_ flag: EntryFlag) -> Text {
        let time = Timecode.format(flag.time)
        return flag.label.map { Text("Flag at \(time): \($0)") } ?? Text("Flag at \(time)")
    }
}

/// Which line each flag stands on, worked out when the flags or the lines change and not on every redraw.
@MainActor
final class FlagLineMemo {
    private var key: (flags: [EntryFlag], segments: [TranscriptSegment])?
    private var lines: [TranscriptSegment.ID: [EntryFlag]] = [:]

    func lines(_ flags: [EntryFlag], in segments: [TranscriptSegment]) -> [TranscriptSegment.ID: [EntryFlag]] {
        if flags.isEmpty { return [:] }
        if let key, key.flags == flags, key.segments == segments { return lines }
        lines = flags.byLine(in: segments)
        key = (flags, segments)
        return lines
    }
}
