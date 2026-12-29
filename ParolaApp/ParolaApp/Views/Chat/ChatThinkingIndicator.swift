import AppKit
import SwiftUI

/// Three dots that swell one after the other while an answer is on its way. The render server moves them: a `TimelineView` had the whole window laid out again at the display's own pace.
struct ChatThinkingIndicator: View {
    var isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Color.clear
            .frame(width: ThinkingDotsView.size.width, height: ThinkingDotsView.size.height)
            .overlay { ThinkingDots(moves: isActive && !reduceMotion).accessibilityHidden(true) }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct ThinkingDots: NSViewRepresentable {
    let moves: Bool

    func makeNSView(context: Context) -> ThinkingDotsView {
        ThinkingDotsView()
    }

    func updateNSView(_ view: ThinkingDotsView, context: Context) {
        view.color = DS.Color.secondaryText.resolve(in: context.environment).cgColor
        view.moves = moves
    }
}

final class ThinkingDotsView: SeenView {
    static let size = CGSize(width: 26, height: 6)
    nonisolated static let seconds = 1.2
    nonisolated static let steps = 15
    /// How strong the dots are while they stand still.
    nonisolated static let atRest: Float = 0.65

    private let dots = (0..<3).map { _ in CALayer() }

    var color: CGColor? {
        didSet { CATransaction.withoutActions { dots.forEach { $0.backgroundColor = color } } }
    }

    var moves = false {
        didSet { if moves != oldValue { run() } }
    }

    var isMoving: Bool { dots.contains { $0.animation(forKey: "swell") != nil } }

    override init() {
        super.init()
        for (index, dot) in dots.enumerated() {
            dot.frame = CGRect(x: CGFloat(index) * 10, y: 0, width: 6, height: 6)
            dot.cornerRadius = 3
            dot.opacity = Self.atRest
            layer?.addSublayer(dot)
        }
    }

    override func seenChanged() {
        run()
    }

    nonisolated static func opacity(at step: Int, dot: Int) -> Double {
        let phase = Double(step) / Double(steps) - Double(dot) * 0.15
        return 0.3 + 0.7 * sin((phase - phase.rounded(.down)) * .pi)
    }

    private func run() {
        dots.forEach { $0.removeAnimation(forKey: "swell") }
        guard moves, isSeen else { return }
        for (index, dot) in dots.enumerated() {
            let swell = CAKeyframeAnimation(keyPath: "opacity")
            swell.calculationMode = .discrete
            swell.values = (0..<Self.steps).map { Self.opacity(at: $0, dot: index) }
            swell.keyTimes = (0...Self.steps).map { NSNumber(value: Double($0) / Double(Self.steps)) }
            swell.duration = Self.seconds
            swell.repeatCount = .infinity
            swell.isRemovedOnCompletion = false
            swell.preferredFrameRateRange = .pulse
            dot.add(swell, forKey: "swell")
        }
    }
}
