import SwiftUI
import ParolaCore

struct SummaryError: View {
    let failure: AIFailure
    let onRetry: () -> Void
    let onPick: (LanguageModelProviderChoice) -> Void

    var body: some View {
        OpticalCentre {
            VStack(spacing: DS.Spacing.regular) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 28, weight: .light))
                    .foregroundStyle(DS.Color.secondaryText)
                    .accessibilityHidden(true)
                Text("Couldn't Generate a Summary")
                    .font(DS.Font.heading)
                    .foregroundStyle(DS.Color.primaryText)
                    .multilineTextAlignment(.center)
                Text(verbatim: failure.message)
                    .font(DS.Font.body)
                    .foregroundStyle(DS.Color.secondaryText)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DS.Spacing.small) { actions }
                    VStack(spacing: DS.Spacing.small) { actions }
                }
                .padding(.top, DS.Spacing.small)
            }
            .frame(maxWidth: 420)
            .frame(maxWidth: .infinity)
        }
    }

    @ViewBuilder
    private var actions: some View {
        Button("Retry", action: onRetry)
            .buttonStyle(DSPillButtonStyle(kind: .primary))
            .axLeaf("Summary.Button.Retry")
        TryAnotherModel(failure: failure, place: "Summary", drawsArrow: true, ask: onPick)
            .buttonStyle(DSPillButtonStyle(kind: .secondary))
            .fixedSize()
    }
}

struct SummaryUnavailable: View {
    let reason: String

    var body: some View {
        ContentUnavailableView {
            Label("Summaries Need Apple Intelligence", systemImage: "sparkles")
        } description: {
            Text(verbatim: reason)
        } actions: {
            OpenAISettingsButton(leaf: "Summary.Button.OpenAISettings")
                .buttonStyle(DSPillButtonStyle(kind: .secondary))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
