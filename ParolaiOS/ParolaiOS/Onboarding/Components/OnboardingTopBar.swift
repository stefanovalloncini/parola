import SwiftUI

struct OnboardingTopBar: View {
    static let topPadding: CGFloat = 8
    static let height: CGFloat = 44
    static var clearance: CGFloat { topPadding + height }

    @Binding var step: OnboardingStep

    var body: some View {
        HStack {
            backButton
            Spacer(minLength: 0)
            skipButton
        }
        // Their own layer, or a long word for Skip pushes them aside.
        .background { dots }
        .frame(height: Self.height)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private var backButton: some View {
        if step.showsBack {
            Button {
                if let previous = step.previous { step = previous }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.title3.weight(.medium))
                    .foregroundStyle(Color.primary)
                    .frame(width: Self.height, height: Self.height)
                    .contentShape(.circle)
                    .glassEffect(.regular.interactive(), in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Back", bundle: .main))
        }
    }

    @ViewBuilder
    private var skipButton: some View {
        if step.showsSkip {
            Button {
                step = .done
            } label: {
                Text("Skip")
                    .font(.body)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .padding(.horizontal, DS.Spacing.medium)
                    .frame(height: Self.height)
                    .contentShape(.capsule)
                    .glassEffect(.regular.interactive(), in: .capsule)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Skip"))
        }
    }

    private var dots: some View {
        let steps = OnboardingStep.allCases.filter { $0.showsDots }
        let total = steps.count
        let currentIndex = steps.firstIndex(of: step) ?? 0
        return HStack(spacing: 8) {
            ForEach(steps, id: \.self) { dot in
                Capsule()
                    .fill(dot == step ? DS.Color.brand : Color.secondary.opacity(0.25))
                    .frame(width: dot == step ? 22 : 6, height: 6)
                    .animation(.spring(response: 0.4, dampingFraction: 0.85), value: step)
            }
        }
        .opacity(step.showsDots ? 1 : 0)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Step \(currentIndex + 1) of \(total)"))
    }
}
