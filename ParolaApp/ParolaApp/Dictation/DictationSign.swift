import AppKit
import Observation

/// How the near-field sign behaves: it opens into the pill while the pointer is on it, and goes along with the caret without running after every letter.
@MainActor
@Observable
final class DictationSign {
    /// Opened by the pointer. Something to read opens it too, which the controller knows.
    private(set) var isPointedAt = false
    @ObservationIgnored var changed: @MainActor () -> Void = {}
    /// A menu that came out of the pill keeps it open.
    @ObservationIgnored var isHeldOpen: @MainActor () -> Bool = { false }
    @ObservationIgnored var pointerLocation: @MainActor () -> NSPoint = { NSEvent.mouseLocation }
    @ObservationIgnored private var restingPointer = NSPoint.zero
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var openedAt: ContinuousClock.Instant?

    private static let opensAfter: Duration = .milliseconds(100)
    private static let closesAfter: Duration = .milliseconds(600)

    func pointer(isOver: Bool) {
        task?.cancel()
        guard isOver != isPointedAt else { return }
        task = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: isOver ? Self.opensAfter : Self.closesAfter)
                if Task.isCancelled { return }
            } while self?.isWaiting(toOpen: isOver) == true
            self?.open(isOver)
        }
    }

    private func open(_ opens: Bool) {
        isPointedAt = opens
        openedAt = opens ? .now : nil
        changed()
    }

    /// A click on the circle: the first opens the pill, and only one in a pill that has been open for a moment stops the take.
    func click(at now: ContinuousClock.Instant = .now, stop: () -> Void) {
        guard isPointedAt, let openedAt else {
            task?.cancel()
            open(true)
            return
        }
        if openedAt.duration(to: now) >= .milliseconds(500) { stop() }
    }

    /// The sign can come up, or move, under a pointer nobody is touching: that opens nothing until the pointer moves.
    private func isWaiting(toOpen opens: Bool) -> Bool {
        guard opens else { return isHeldOpen() }
        let pointer = pointerLocation()
        return hypot(pointer.x - restingPointer.x, pointer.y - restingPointer.y) < 3
    }

    func placed() {
        if !isPointedAt { restingPointer = pointerLocation() }
    }

    func wentDown() {
        task?.cancel()
        isPointedAt = false
        openedAt = nil
    }

    // MARK: - Going along with the caret

    enum Step {
        case stay
        /// Not there yet: the caret still moves, or a hand is on its way to the sign.
        case wait
        case go
    }

    /// The sign stays for a few letters, waits while the caret travels, and goes once it rests; at once only when it stands on the line being written.
    nonisolated static func step(
        from shown: FieldAnchor?, to found: FieldAnchor?, before: FieldAnchor?, signFrame: NSRect, isReachedFor: Bool
    ) -> Step {
        if let shown, let found, isClose(found, to: shown, by: found.isCaret ? 24 : 2) { return .stay }
        if isReachedFor { return .wait }
        if let found, found.isCaret, signFrame.intersects(found.rect.insetBy(dx: -40, dy: 1)) { return .go }
        switch (found, before) {
        case (nil, nil): return .go
        case (let found?, let before?): return isClose(found, to: before, by: 1) ? .go : .wait
        default: return .wait
        }
    }

    nonisolated private static func isClose(_ a: FieldAnchor, to b: FieldAnchor, by reach: CGFloat) -> Bool {
        guard a.isCaret == b.isCaret, a.screenFrame == b.screenFrame, abs(a.rect.minX - b.rect.minX) <= reach else { return false }
        if a.isCaret { return abs(a.rect.minY - b.rect.minY) < max(2, min(a.rect.height, b.rect.height) / 2) }
        return abs(a.rect.minY - b.rect.minY) <= reach && abs(a.rect.width - b.rect.width) <= reach && abs(a.rect.height - b.rect.height) <= reach
    }

    /// A pointer that moves near the sign, or presses there, may be about to click it.
    nonisolated static func isReachedFor(_ frame: NSRect, by pointer: NSPoint, movedAgo: TimeInterval, isPressed: Bool) -> Bool {
        (movedAgo < 0.6 || isPressed) && frame.insetBy(dx: -80, dy: -80).contains(pointer)
    }

    static func isReachedFor(_ frame: NSRect) -> Bool {
        isReachedFor(
            frame, by: NSEvent.mouseLocation,
            movedAgo: CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .mouseMoved),
            isPressed: NSEvent.pressedMouseButtons != 0
        )
    }
}
