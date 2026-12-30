import AppKit
import SwiftUI

/// A symbol whose parts light up one after the other while Parola listens. AppKit moves it: SwiftUI's `symbolEffect` drew the window again
/// at the display's own pace for as long as nobody spoke.
struct ListeningSymbol: View {
    let name: String
    let size: CGFloat
    var weight = NSFont.Weight.regular
    let color: Color
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(Font(NSFont.systemFont(ofSize: size, weight: weight)))
            .hidden()
            .overlay { Symbol(name: name, size: size, weight: weight, color: color, moves: isActive && !reduceMotion) }
            .accessibilityHidden(true)
    }

    private struct Symbol: NSViewRepresentable {
        let name: String
        let size: CGFloat
        let weight: NSFont.Weight
        let color: Color
        let moves: Bool

        func makeNSView(context: Context) -> SymbolView {
            SymbolView()
        }

        func updateNSView(_ view: SymbolView, context: Context) {
            view.show(name, size: size, weight: weight)
            view.tint = NSColor(cgColor: color.resolve(in: context.environment).cgColor)
            view.moves = moves
        }
    }

    final class SymbolView: SeenView {
        private let image = NSImageView()
        private var shown: (name: String, size: CGFloat, weight: NSFont.Weight)?
        private(set) var isMoving = false

        var tint: NSColor? {
            didSet { if tint != oldValue { image.contentTintColor = tint } }
        }

        var moves = false {
            didSet { if moves != oldValue { run() } }
        }

        override init() {
            super.init()
            image.imageScaling = .scaleNone
            image.autoresizingMask = [.width, .height]
            image.setAccessibilityElement(false)
            addSubview(image)
        }

        func show(_ name: String, size: CGFloat, weight: NSFont.Weight) {
            guard shown.map({ $0 != (name, size, weight) }) ?? true else { return }
            shown = (name, size, weight)
            image.image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: size, weight: weight))
            // An effect belongs to the picture it was added to.
            if isMoving {
                isMoving = false
                image.removeAllSymbolEffects()
                run()
            }
        }

        override func seenChanged() {
            run()
        }

        private func run() {
            guard isMoving != (moves && isSeen) else { return }
            isMoving.toggle()
            if isMoving {
                image.addSymbolEffect(.variableColor.iterative, options: .repeat(.continuous))
            } else {
                image.removeAllSymbolEffects()
            }
        }
    }
}
