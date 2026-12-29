import SwiftUI
import ParolaCore

/// Parola's green circle with the voice in it: the near-field sign at the text cursor, the head of the pill it opens into, and the preview in Settings.
struct DictationSignMark: NSViewRepresentable {
    enum Content: Equatable {
        case voice
        /// The voice around a symbol, for a take that isn't typed as it is spoken.
        case voiceAround(String)
        case working
        case progress(Double)
        case done
    }

    static let side = SignLayerView.side

    let content: Content
    var meter: LevelMeter?
    var samples: [Float]?
    var opacity = 1.0
    /// Alone over another app's text, where it casts a small shadow of its own.
    var isAlone = false

    @Environment(FloatingPresence.self) private var presence: FloatingPresence?

    func makeNSView(context: Context) -> SignLayerView {
        SignLayerView(frame: NSRect(x: 0, y: 0, width: Self.side, height: Self.side))
    }

    func updateNSView(_ view: SignLayerView, context: Context) {
        let look = SignLayerView.Look(
            content: content, samples: samples, opacity: opacity, isAlone: isAlone,
            isUp: !isAlone || presence?.isShown ?? true,
            holdsStill: context.environment.accessibilityReduceMotion,
            hasStrongEdge: context.environment.colorSchemeContrast == .increased
        )
        view.show(look, meter: meter)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: SignLayerView, context: Context) -> CGSize? {
        CGSize(width: Self.side, height: Self.side)
    }
}
