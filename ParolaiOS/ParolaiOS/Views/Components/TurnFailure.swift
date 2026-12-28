import SwiftUI

/// What went wrong with something a model was asked, and a way to ask again.
struct TurnFailure: View {
    let reason: String
    /// Nil while it can't be asked again.
    let retry: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: DS.Spacing.regular) {
            Label {
                Text(verbatim: retry == nil ? reason : Self.besideButton(reason))
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            if let retry { TryAgainButton(action: retry) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The reason without a closing "Try again.", which the button under it says.
    static func besideButton(_ reason: String, bundle: Bundle = .main) -> String {
        let advice = String(localized: "Try again.", bundle: bundle)
        guard reason.hasSuffix(advice), reason.count > advice.count else { return reason }
        return reason.dropLast(advice.count).trimmingCharacters(in: .whitespaces)
    }
}

struct TryAgainButton: View {
    let action: () -> Void

    var body: some View {
        Button("Try Again", action: action)
            .quietButton()
            .buttonBorderShape(.capsule)
    }
}
