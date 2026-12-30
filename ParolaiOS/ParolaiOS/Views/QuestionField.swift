import SwiftUI

/// The field Chat and Ask Library take a question in, lit while the AI listens and while it works.
struct QuestionField: View {
    enum Progress {
        case idle
        /// The question is on its way and no word has come back.
        case waiting
        case answering
        /// The last question got no answer.
        case failed
    }

    let prompt: LocalizedStringKey
    @Binding var draft: String
    let progress: Progress
    let send: () -> Void
    let stop: () -> Void
    @FocusState private var isFocused: Bool
    @State private var sparesPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    /// Half of the height with one line, so that the field is a capsule until it grows.
    private static let radius: CGFloat = 21

    private var isAnswering: Bool { progress == .waiting || progress == .answering }
    private var isSendDisabled: Bool { Self.isSendDisabled(draft: draft, isAnswering: isAnswering) }

    /// While an answer is written the button stops it.
    static func isSendDisabled(draft: String, isAnswering: Bool) -> Bool {
        !isAnswering && draft.allSatisfy(\.isWhitespace)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: DS.Spacing.small) {
            TextField(prompt, text: $draft, axis: .vertical)
                .lineLimit(1...5)
                .submitLabel(.send)
                .focused($isFocused)
                // In a field that grows, the Send key types a line break and submits nothing.
                .onChange(of: draft) { before, now in
                    guard now == before + "\n" else { return }
                    draft = before
                    send()
                }
                .frame(minHeight: 30)
            Button { isAnswering ? stop() : send() } label: {
                Image(systemName: isAnswering ? "stop.fill" : "arrow.up")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(isSendDisabled ? Color.secondary : DS.Color.onAccent)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(isSendDisabled ? Color(.tertiarySystemFill) : DS.Color.accentFill))
            }
            .accessibilityLabel(isAnswering ? Text("Stop") : Text("Send"))
            .disabled(isSendDisabled)
        }
        .padding(.leading, 14)
        .padding(.trailing, DS.Spacing.snug)
        .padding(.vertical, DS.Spacing.snug)
        .background(RoundedRectangle(cornerRadius: Self.radius, style: .continuous).fill(Color(.secondarySystemFill)))
        .overlay { VoiceGlow(light: light, cornerRadius: Self.radius, accent: DS.Color.accentInk, standsStill: sparesPower) }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in
            sparesPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }

    private var light: VoiceGlow.Light {
        switch progress {
        case .waiting: .thinking
        case .answering: .answering
        case .failed where draft.isEmpty: .failed
        case .idle, .failed: isFocused ? .listening : .out
        }
    }
}
