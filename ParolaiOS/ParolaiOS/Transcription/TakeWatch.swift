import Foundation

/// Tells the person that a recording ended with the app. After a crash nothing of Parola runs to say so, hence a notice
/// that always lies a minute ahead and is put off for as long as the recording goes on.
@MainActor
final class TakeWatch {
    static let delay: TimeInterval = 75
    static let interval: TimeInterval = 20

    private let set: @MainActor (TimeInterval) -> Void
    private let withdraw: @MainActor () -> Void
    private var putOffAt: Date?

    init(set: @escaping @MainActor (TimeInterval) -> Void, withdraw: @escaping @MainActor () -> Void) {
        self.set = set
        self.withdraw = withdraw
    }

    /// Hears what the Lock Screen card hears: every two seconds while a take records. A paused one may lie still for hours.
    func handle(_ event: RecordingActivityEvent, now: Date = .now) {
        guard case .state(_, let state) = event, state.phase == .recording else {
            if putOffAt != nil { withdraw() }
            putOffAt = nil
            return
        }
        if let putOffAt, abs(now.timeIntervalSince(putOffAt)) < Self.interval { return }
        putOffAt = now
        set(Self.delay)
    }
}
