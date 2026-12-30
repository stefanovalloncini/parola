import SwiftUI

/// What a Library page says before its rows, in their column: the take whose text is being written, then word about the model.
struct LibraryNotices: View {
    let isEmptyPage: Bool
    /// The suggested model is offered on the Library page alone; a download or a repair shows on every page.
    let offersModel: Bool
    // Optional: AppKit can build a List cell after SwiftUI tore the List down, and a required read traps "No Observable object of type AppModel found".
    @Environment(AppModel.self) private var model: AppModel?

    var body: some View {
        if let model {
            VStack(spacing: 0) {
                TakeInWriting()
                // An empty page doesn't scroll, and at its smallest it has room for a failure or for this.
                if !isEmptyPage || !failed(model) { ModelNotice(offers: offersModel) }
            }
            .environment(model)
        }
    }

    private func failed(_ model: AppModel) -> Bool {
        if case .failed = model.phase { return true }
        return false
    }
}

/// A stopped take until it is in the library: where its text is, how long it still needs, and the way back to its page.
private struct TakeInWriting: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let run = ContentRoutes.stageTranscription(for: model)
        Group {
            if let take = model.recording, run != nil, case .transcribing(let progress) = take.mode {
                Button { model.showStage() } label: {
                    PageStrip {
                        RunRing(fraction: progress)
                    } text: {
                        Text(verbatim: take.title)
                            .pageStripTitle()
                            .lineLimit(1)
                        StageTranscribingStatus(progress: progress, ticks: true)
                            .pageStripLine()
                    } action: {
                        Image(systemName: "chevron.forward")
                            .font(DS.Font.secondary.weight(.semibold))
                            .foregroundStyle(DS.Color.secondaryText)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Show the recording")
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.updatesFrequently)
                .axLeaf("Library.Button.TakeInWriting")
                .padding(.top, DS.Spacing.regular)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : DS.Motion.listRows, value: run != nil)
    }
}

/// One message in a page's column: a sign, what it says, and what can be done about it, under the text where the line has no room for both.
struct PageStrip<Icon: View, Content: View, Action: View>: View {
    /// The air over and under it.
    var inset: CGFloat = DS.Spacing.regular
    @ViewBuilder let icon: Icon
    @ViewBuilder let text: Content
    @ViewBuilder let action: Action

    /// Beside a narrower text the action goes under it.
    private static var leastTextWidth: CGFloat { 280 }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DS.Spacing.regular) {
                icon.frame(width: EntryRowMetrics.rowBadgeSide)
                lines
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(idealWidth: Self.leastTextWidth, maxWidth: .infinity, alignment: .leading)
                action
            }
            HStack(alignment: .top, spacing: DS.Spacing.regular) {
                icon.frame(width: EntryRowMetrics.rowBadgeSide)
                VStack(alignment: .leading, spacing: DS.Spacing.small) {
                    lines.fixedSize(horizontal: false, vertical: true)
                    action
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, DS.Spacing.regular)
        .padding(.vertical, inset)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.Radius.tile, style: .continuous).fill(DS.Palette.subtleFill))
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.hair) { text }
    }
}

extension View {
    func pageStripTitle() -> some View {
        font(DS.Font.bodyStrong).foregroundStyle(DS.Color.primaryText)
    }

    func pageStripLine() -> some View {
        font(DS.Font.secondary).foregroundStyle(DS.Color.secondaryText)
    }
}
