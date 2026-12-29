import os

/// Keeps how long a take was and how much was said in it out of the log, from the moment it is known to go into a password field.
public final class LogDiscretion: Sendable {
    /// What a record may still say: which part ran, on what, and what went wrong.
    static let kept: Set<LogField> = [.device, .engine, .error, .format, .mode, .model, .stage]

    private let state = OSAllocatedUnfairLock(initialState: false)

    public init() {}

    public var isOn: Bool { state.withLock { $0 } }

    public func begin() { state.withLock { $0 = true } }
}
