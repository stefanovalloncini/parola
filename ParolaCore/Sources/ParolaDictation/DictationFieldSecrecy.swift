/// What is known of the field a take goes into, from the least careful to the most.
public enum DictationFieldSecrecy: Int, Sendable, Comparable {
    case open
    /// The field didn't say in time, or a password field came into focus before anything was sent: no online service gets the take.
    case unknown
    /// A password field, or secure keyboard input: the take goes in as heard, and nothing of it is sent, logged or kept.
    case secure

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}
