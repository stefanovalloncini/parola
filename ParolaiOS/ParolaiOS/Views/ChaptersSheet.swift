import SwiftUI
import ParolaCore

/// A transcript's chapters, each a tap from its moment. The one that plays is marked.
struct ChaptersSheet: View {
    let chapters: [Chapter]
    var mentions = SpeakerMentions.none
    let jump: (Chapter) -> Void
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dismiss) private var dismiss
    @State private var current: Chapter.ID?

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(chapters) { chapter in
                    Button {
                        jump(chapter)
                        dismiss()
                    } label: {
                        ChapterRow(chapter: chapter, isCurrent: chapter.id == current, mentions: mentions)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 0, leading: DS.Layout.screenMargin, bottom: 0, trailing: DS.Layout.screenMargin))
                }
                .listStyle(.plain)
                .onAppear {
                    current = Self.chapter(at: playback.currentTime, in: chapters)
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            .background { Follower(chapters: chapters, current: $current) }
            .navigationTitle("Chapters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { ConfirmButton("Done") { dismiss() } }
            }
        }
    }

    /// Nil before anything has been played, and before the first chapter.
    static func chapter(at time: Double, in chapters: [Chapter]) -> Chapter.ID? {
        time > 0 ? chapters.last { $0.start <= time }?.id : nil
    }

    /// Apart, so that the list is drawn again with each chapter and not ten times a second.
    private struct Follower: View {
        let chapters: [Chapter]
        @Binding var current: Chapter.ID?
        @Environment(PlaybackController.self) private var playback

        var body: some View {
            Color.clear.onChange(of: ChaptersSheet.chapter(at: playback.currentTime, in: chapters)) { current = $1 }
        }
    }
}

struct ChapterRow: View {
    let chapter: Chapter
    var isCurrent = false
    var mentions = SpeakerMentions.none
    @Environment(PlaybackController.self) private var playback
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: DS.Spacing.hair))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: DS.Spacing.regular))
        layout {
            Text(verbatim: ClockTime.string(chapter.start))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(playback.hasAudio ? DS.Color.accentInk : Color.secondary)
                .frame(minWidth: 48, alignment: .leading)
            Text(verbatim: mentions.drawn(chapter.title))
                .fontWeight(isCurrent ? .semibold : .regular)
                .foregroundStyle(isCurrent ? DS.Color.accentInk : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, DS.Spacing.small)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(isCurrent ? Text("Current chapter") : Text(verbatim: ""))
    }
}
