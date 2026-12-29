import Foundation
import os

#if canImport(FoundationModels)
import FoundationModels

@available(macOS 26.0, iOS 26.0, visionOS 26.0, *)
extension SystemLanguageModel {
    /// Apple's model for rewriting or explaining what somebody said or wrote. The default guardrails stop a quoted insult or threat;
    /// these let it through to a plain text answer, and change nothing for a structured one.
    static var forOwnText: SystemLanguageModel { SystemLanguageModel(guardrails: .permissiveContentTransformations) }
}

@available(macOS 26.0, iOS 26.0, visionOS 26.0, *)
struct FoundationLanguageModel: LanguageModel {
    private let instructions: String
    /// Set for a conversation: its session is kept, so the next question doesn't have the model read the instructions again.
    private let conversation: KeptConversation<LanguageModelSession>?

    init(instructions: String, keepsConversation: Bool = false) {
        self.instructions = instructions
        conversation = keepsConversation ? KeptConversation() : nil
    }

    func respond(history: [ChatTurn]) async throws -> String {
        let (session, prompt) = try session(for: history)
        var answer = ""
        for try await snapshot in session.streamResponse(to: prompt) {
            answer = snapshot.content
            guard !RunawayAnswer.isRunaway(answer) else {
                ParolaLog.notice(.ai, "the on-device model wrote the same words over and over, stopped it", [.count: .int(answer.count)])
                throw ReplyCutOff()
            }
        }
        try Task.checkCancellation()
        conversation?.keep(session, after: history, answer: answer)
        return answer
    }

    func stream(history: [ChatTurn]) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                var emittedBytes = 0
                do {
                    let (session, prompt) = try session(for: history)
                    let response = session.streamResponse(to: prompt)
                    var answer = ""
                    for try await snapshot in response {
                        try Task.checkCancellation()
                        answer = snapshot.content
                        guard let delta = Self.delta(of: answer, after: emittedBytes) else { continue }
                        continuation.yield(delta.text)
                        emittedBytes = delta.bytes
                    }
                    try Task.checkCancellation()
                    conversation?.keep(session, after: history, answer: answer)
                    continuation.finish()
                } catch {
                    // The window filled up while the answer was written: what is there is worth keeping.
                    let ranFull = emittedBytes > 0 && LanguageModelFactory.isContextOverflow(error)
                    continuation.finish(throwing: ranFull ? ReplyCutOff() : error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func prepare(history: [ChatTurn]) async {
        guard let conversation, !conversation.isKept(for: history) else { return }
        let session = makeSession(after: history)
        session.prewarm()
        conversation.keep(session, holding: history)
    }

    /// The text a snapshot added past the `emittedBytes` already sent, or nil when it added none; it assumes each snapshot extends the last.
    static func delta(of snapshot: String, after emittedBytes: Int) -> (text: String, bytes: Int)? {
        let bytes = snapshot.utf8.count
        guard bytes > emittedBytes,
              let text = String(snapshot.utf8.dropFirst(emittedBytes))
        else { return nil }
        return (text, bytes)
    }

    private func session(for history: [ChatTurn]) throws -> (LanguageModelSession, String) {
        guard let last = history.last, last.role == .user else {
            throw UnansweredHistory()
        }
        let earlier = Array(history.dropLast())
        return (conversation?.take(for: earlier) ?? makeSession(after: earlier), last.text)
    }

    private func makeSession(after turns: [ChatTurn]) -> LanguageModelSession {
        var entries: [FoundationModels.Transcript.Entry] = []
        entries.append(.instructions(
            FoundationModels.Transcript.Instructions(
                segments: [.text(.init(content: instructions))],
                toolDefinitions: []
            )
        ))
        for turn in turns {
            switch turn.role {
            case .user:
                entries.append(.prompt(
                    FoundationModels.Transcript.Prompt(segments: [.text(.init(content: turn.text))])
                ))
            case .assistant:
                entries.append(.response(
                    FoundationModels.Transcript.Response(assetIDs: [], segments: [.text(.init(content: turn.text))])
                ))
            }
        }
        return LanguageModelSession(model: .forOwnText, transcript: FoundationModels.Transcript(entries: entries))
    }
}

private struct UnansweredHistory: LocalizedError {
    var errorDescription: String? { FixedFailureText.historyMustEndWithUserTurn }
}
#endif

/// The session of a conversation between two questions, with the turns it has read. It is handed out once: a question that fails or is
/// stopped doesn't give it back, and the next one starts a new session.
final class KeptConversation<Session: Sendable>: Sendable {
    private struct Kept {
        let session: Session
        let turns: [ChatTurn]
    }

    private let kept = OSAllocatedUnfairLock<Kept?>(initialState: nil)

    /// The kept session when `turns` are the ones it has read. Any other conversation drops it.
    func take(for turns: [ChatTurn]) -> Session? {
        let turns = Self.settled(turns)
        return kept.withLock { kept in
            defer { kept = nil }
            return kept?.turns == turns ? kept?.session : nil
        }
    }

    func isKept(for turns: [ChatTurn]) -> Bool {
        let turns = Self.settled(turns)
        return kept.withLock { $0?.turns == turns }
    }

    func keep(_ session: Session, after history: [ChatTurn], answer: String) {
        keep(session, holding: history + [ChatTurn(role: .assistant, text: answer)])
    }

    func keep(_ session: Session, holding turns: [ChatTurn]) {
        let turns = Self.settled(turns)
        kept.withLock { $0 = Kept(session: session, turns: turns) }
    }

    /// A chat keeps a reply without the space around it.
    private static func settled(_ turns: [ChatTurn]) -> [ChatTurn] {
        turns.map { ChatTurn(role: $0.role, text: $0.text.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }
}
