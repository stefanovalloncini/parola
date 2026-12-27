import SwiftUI
import ParolaCore

/// What the recording has said so far, in a few points, over the page that goes on recording.
struct CatchUpSheet: View {
    let segments: () -> [TranscriptSegment]
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Spacing.regular) { content }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DS.Layout.screenMargin)
            }
            .navigationTitle("Catch Me Up")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Try Again", systemImage: "arrow.clockwise") { model.catchUp.start(on: segments()) }
                        .disabled(model.catchUp.state == .working)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .close) { dismiss() }
                }
            }
        }
        .onAppear { model.catchUp.start(on: segments()) }
        .onDisappear { model.catchUp.end() }
        .onChange(of: model.catchUp.state) { _, state in
            switch state {
            case .ready(let points): AccessibilityNotification.Announcement(ChatMarkdown.spoken(ChatMarkdown.blocks(points))).post()
            case .failed(let reason): AccessibilityNotification.Announcement(reason).post()
            case .working, nil: break
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch model.catchUp.state {
        case .ready(let points):
            ReplyText(blocks: ChatMarkdown.blocks(points))
        case .failed(let reason):
            Label { Text(verbatim: reason) } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        case .working, nil:
            HStack(spacing: DS.Spacing.regular) {
                ProgressView()
                Text("Catching up…").foregroundStyle(.secondary)
            }
        }
    }
}
