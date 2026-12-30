import QuartzCore

/// Lines of blank words, for text that is still on its way. While they move they come one after another, as words do, then fade for the next
/// round. The render server shows them, and a word that appears needs few frames where a line that grows needs all the display has.
@MainActor
final class WritingWords {
    struct Word: Equatable {
        var frame: CGRect
        /// When it appears, as a share of the time the writing takes.
        var comes: Double
    }

    /// How much of the width the last lines fill.
    private nonisolated static let shares: [CGFloat] = [0.97, 0.88, 0.52]
    /// The words' lengths, in heights of a word.
    private nonisolated static let lengths: [CGFloat] = [3.2, 5.6, 2.1, 6.8, 4.3, 2.6, 7.4, 3.8, 5.1, 2.4, 6.2, 4.7, 3]
    private static let secondsPerLine = 1.1
    /// All lines rest once they are written, then fade for the next round.
    private static let rest = 0.9
    private static let fade = 0.5
    private static let appearing = 0.2
    static let frames = CAFrameRateRange(minimum: 15, maximum: 15, preferred: 15)

    let layer = CALayer()
    private var lines = 0

    var color: CGColor? {
        didSet { still { layer.sublayers?.forEach { $0.backgroundColor = color } } }
    }

    var moves = false {
        didSet { if moves != oldValue { animate() } }
    }

    nonisolated static func words(in size: CGSize, lines: Int) -> [Word] {
        guard lines > 0, size.width > 0 else { return [] }
        let row = size.height / CGFloat(lines), height = (row * 0.38).rounded()
        guard height > 0 else { return [] }
        var words: [Word] = []
        for line in 0..<lines {
            let end = (size.width * shares[max(0, shares.count - lines + line)]).rounded()
            var x: CGFloat = 0
            while end - x > height * 1.5 {
                let width = min((lengths[words.count % lengths.count] * height).rounded(), end - x)
                let y = (row * (CGFloat(line) + 0.5) - height / 2).rounded()
                words.append(Word(frame: CGRect(x: x, y: y, width: width, height: height), comes: (Double(line) + Double(x / end)) / Double(lines)))
                x += width + (height * 0.6).rounded()
            }
        }
        return words
    }

    func lay(out size: CGSize, lines: Int) {
        guard size != layer.bounds.size || lines != self.lines else { return }
        self.lines = lines
        still {
            layer.frame = CGRect(origin: .zero, size: size)
            layer.sublayers?.forEach { $0.removeFromSuperlayer() }
            for word in Self.words(in: size, lines: lines) {
                let pill = CALayer()
                pill.frame = word.frame
                pill.cornerRadius = word.frame.height / 2
                pill.backgroundColor = color
                layer.addSublayer(pill)
            }
        }
        animate()
    }

    /// Also to be called when the layer comes into a window: outside one an animation doesn't last.
    func animate() {
        layer.removeAnimation(forKey: "fade")
        layer.sublayers?.forEach { $0.removeAnimation(forKey: "come") }
        guard moves, lines > 0 else { return }
        let writing = Self.secondsPerLine * Double(lines), round = writing + Self.rest + Self.fade
        for (pill, word) in zip(layer.sublayers ?? [], Self.words(in: layer.bounds.size, lines: lines)) {
            let from = word.comes * writing
            pill.add(Self.repeating([0, 0, 1, 1], at: [0, from / round, (from + Self.appearing) / round, 1], every: round), forKey: "come")
        }
        layer.add(Self.repeating([1, 1, 0], at: [0, 1 - Self.fade / round, 1], every: round), forKey: "fade")
    }

    private static func repeating(_ values: [Double], at times: [Double], every seconds: Double) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: "opacity")
        animation.values = values
        animation.keyTimes = times.map { NSNumber(value: $0) }
        animation.duration = seconds
        animation.repeatCount = .infinity
        animation.preferredFrameRateRange = frames
        // iOS drops a removable animation when the app leaves the screen.
        animation.isRemovedOnCompletion = false
        return animation
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}
