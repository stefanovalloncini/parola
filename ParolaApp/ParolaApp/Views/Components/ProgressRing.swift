import AppKit
import SwiftUI

/// How far something is, as an arc that closes clockwise from the top. The render server slides it: a SwiftUI animation has the whole window
/// laid out again at the display's own pace for as long as it lasts, and a run takes a step every half second.
struct ProgressRing: View {
    let fraction: Double
    let color: Color
    let lineWidth: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Ring(fraction: fraction, color: color, lineWidth: lineWidth, slides: !reduceMotion)
            .accessibilityHidden(true)
    }

    private struct Ring: NSViewRepresentable {
        let fraction: Double
        let color: Color
        let lineWidth: CGFloat
        let slides: Bool

        func makeNSView(context: Context) -> RingView {
            RingView()
        }

        func updateNSView(_ view: RingView, context: Context) {
            view.show(fraction, color: color.resolve(in: context.environment).cgColor, lineWidth: lineWidth, sliding: slides)
        }
    }

    final class RingView: NSView {
        private let arc = CAShapeLayer()
        var shownEnd: CGFloat { arc.strokeEnd }
        var isSliding: Bool { arc.animation(forKey: "slide") != nil }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            arc.fillColor = nil
            arc.lineCap = .round
            arc.strokeEnd = 0
            layer?.addSublayer(arc)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            CATransaction.withoutActions {
                arc.frame = bounds
                let path = CGMutablePath()
                path.addArc(
                    center: CGPoint(x: bounds.midX, y: bounds.midY), radius: min(bounds.width, bounds.height) / 2,
                    startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true
                )
                arc.path = path
            }
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeScale()
        }

        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            takeScale()
        }

        private func takeScale() {
            CATransaction.withoutActions { arc.contentsScale = window?.backingScaleFactor ?? 2 }
        }

        func show(_ fraction: Double, color: CGColor, lineWidth: CGFloat, sliding: Bool) {
            CATransaction.withoutActions {
                arc.strokeColor = color
                arc.lineWidth = lineWidth
            }
            let end = CGFloat(min(max(fraction, 0), 1))
            guard end != arc.strokeEnd else { return }
            let shown = arc.presentation()?.strokeEnd ?? arc.strokeEnd
            CATransaction.withoutActions { arc.strokeEnd = end }
            arc.removeAnimation(forKey: "slide")
            let travel = (end - shown) * .pi * min(bounds.width, bounds.height)
            guard sliding, window != nil, let frames = CAFrameRateRange.crossing(travel, in: DS.Motion.progressSeconds) else { return }
            let slide = CABasicAnimation(keyPath: "strokeEnd")
            slide.fromValue = shown
            slide.toValue = end
            slide.duration = DS.Motion.progressSeconds
            slide.preferredFrameRateRange = frames
            slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
            arc.add(slide, forKey: "slide")
        }
    }
}
