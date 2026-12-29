import SwiftUI

/// A page whose work couldn't go on: what happened, why, and the ways on.
struct PageFailure<Actions: View>: View {
    let symbol: String
    let title: Text
    let reason: Text
    @ViewBuilder let actions: Actions

    var body: some View {
        ViewThatFits(in: .vertical) {
            page
            ScrollView { page }
        }
    }

    private var page: some View {
        VStack(spacing: 0) {
            Spacer()
            Image(systemName: symbol)
                .font(.system(size: 40))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            title
                .font(.title3.weight(.semibold))
                .padding(.top, DS.Spacing.regular)
            reason
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.top, DS.Spacing.snug)
            VStack(spacing: DS.Spacing.regular) { actions }
                .frame(maxWidth: 440)
                .padding(.top, DS.Spacing.large)
            Spacer()
            Spacer()
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, DS.Layout.screenMargin)
        .frame(maxWidth: .infinity)
    }
}
