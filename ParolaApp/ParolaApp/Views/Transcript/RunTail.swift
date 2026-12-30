import AppKit
import ParolaCore
import SwiftUI

/// Stands after the newest line of a run: lines of blank words that come over and over, and stand still until the first real ones can.
/// The page keeps room free under the text, which without them reads as the end.
struct RunTail: View {
    let host: TranscriptHost

    @Environment(AppModel.self) private var model
    @Environment(\.transcriptTextStep) private var textStep
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let state = State.of(phase: model.transcriptRoutePhase, stage: model.fileTranscribeStage)
        if host.isRunning, state != .none {
            VStack(alignment: .leading, spacing: textStep.leading) {
                ForEach(0..<WritingLines.count, id: \.self) { _ in
                    Text(verbatim: " ").font(DS.Font.transcript(step: textStep, serif: false))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay { WritingLines(moves: state == .writing && !reduceMotion) }
            .padding(.top, textStep.leading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .transition(.opacity)
        }
    }

    enum State {
        case waiting
        case writing
        /// The text is whole, and only its speakers or its endings are looked at.
        case none

        static func of(phase: AppModel.Phase, stage: TranscribeStage?) -> State {
            guard case .transcribing = phase else { return .waiting }
            return switch stage {
            case .preparingAudio: .waiting
            case .transcribing, .mixingTracks, nil: .writing
            case .checkingSignOffs, .checkingLanguages, .detectingSpeakers: .none
            }
        }
    }
}

/// Moved by the render server, like `ArrivalCover`: an animation drawn by the app would take from the transcription for the whole run.
private struct WritingLines: NSViewRepresentable {
    static let count = 3
    let moves: Bool

    func makeNSView(context: Context) -> LinesView {
        LinesView()
    }

    func updateNSView(_ view: LinesView, context: Context) {
        view.words.color = DS.Palette.pillFill.resolve(in: context.environment).cgColor
        view.words.moves = moves
    }

    final class LinesView: NSView {
        let words = WritingWords()

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.addSublayer(words.layer)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func layout() {
            super.layout()
            words.lay(out: bounds.size, lines: WritingLines.count)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            words.animate()
        }
    }
}
