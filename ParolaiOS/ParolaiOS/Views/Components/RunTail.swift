import SwiftUI

/// Stands under the newest words while more can come: lines of blank words that come over and over. Without them the room under the text
/// reads as its end. Held still under Reduce Motion, and until the first words can come.
struct RunTail: View {
    var lines = 3
    var moves = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: Array(repeating: " ", count: lines).joined(separator: "\n"))
            .lineLimit(lines, reservesSpace: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { WritingLines(count: lines, moves: moves && !reduceMotion) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Moved by the render server: an animation drawn by the app would take from the transcription, and from the battery, for the whole run.
private struct WritingLines: UIViewRepresentable {
    let count: Int
    let moves: Bool

    func makeUIView(context: Context) -> LinesView { LinesView(count: count) }

    func updateUIView(_ view: LinesView, context: Context) { view.moves = moves }

    final class LinesView: UIView {
        private let count: Int
        private let words = WritingWords()

        var moves: Bool {
            get { words.moves }
            set { words.moves = newValue }
        }

        init(count: Int) {
            self.count = count
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            layer.addSublayer(words.layer)
            paint()
            registerForTraitChanges([UITraitUserInterfaceStyle.self, UITraitAccessibilityContrast.self]) { (view: LinesView, _) in view.paint() }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        private func paint() {
            words.color = UIColor.tertiarySystemFill.resolvedColor(with: traitCollection).cgColor
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            words.lay(out: bounds.size, lines: count)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            words.animate()
        }
    }
}
