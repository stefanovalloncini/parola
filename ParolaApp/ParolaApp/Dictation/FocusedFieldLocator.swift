import AppKit
import ApplicationServices
import Carbon.HIToolbox
import os
import ParolaDictation

struct ScreenGeometry: Sendable {
    var primaryHeight: CGFloat
    var screens: [(frame: NSRect, visible: NSRect)]
    /// The app in front, whose window stands in for a field nobody can find.
    var frontProcess: pid_t?

    @MainActor
    static func current() -> ScreenGeometry {
        ScreenGeometry(
            primaryHeight: NSScreen.screens.first?.frame.height ?? 0,
            screens: NSScreen.screens.map { ($0.frame, $0.visibleFrame) },
            frontProcess: NSWorkspace.shared.frontmostApplication?.processIdentifier
        )
    }
}

/// Blocks on accessibility calls; callers run it off the main actor.
protocol FieldAnchorProviding: Sendable {
    func takeBegan()
    func currentAnchor(on geometry: ScreenGeometry) -> FieldAnchor?
}

extension FieldAnchorProviding {
    func takeBegan() {}
}

final class FocusedFieldLocator: FieldAnchorProviding {
    private struct Memory {
        var woken: Set<pid_t> = []
        /// Apps that answered too slowly: how many times in a row, and until when they are left alone.
        var slow: [pid_t: (rounds: Int, until: ContinuousClock.Instant)] = [:]
        var last: (process: pid_t, anchor: FieldAnchor?)?
    }

    private struct Reading {
        var caret: FoundCaret?
        var field: CGRect?
    }

    private static let slowRound: Duration = .milliseconds(200)
    private static let wakingTime: Duration = .milliseconds(300)

    private let memory = OSAllocatedUnfairLock(uncheckedState: Memory())
    private let isTrusted: @Sendable () -> Bool
    private let questions: @Sendable () -> AccessibilityQuestions

    init(
        isTrusted: @escaping @Sendable () -> Bool = { AXIsProcessTrusted() },
        questions: @escaping @Sendable () -> AccessibilityQuestions = { AccessibilityQuestions() }
    ) {
        self.isTrusted = isTrusted
        self.questions = questions
    }

    /// An app is woken once per take, and the place it had in the last one says nothing about this one.
    func takeBegan() {
        memory.withLock { memory in
            memory.woken = []
            memory.last = nil
        }
    }

    func currentAnchor(on geometry: ScreenGeometry) -> FieldAnchor? {
        guard isTrusted() else { return Self.anchor(window: window(on: geometry), on: geometry) }
        let front = geometry.frontProcess ?? 0
        let (rests, last) = memory.withLock { memory in
            (memory.slow[front].map { $0.until > .now } ?? false, memory.last?.process == front ? memory.last?.anchor : nil)
        }
        if rests { return last ?? Self.anchor(window: window(on: geometry), on: geometry) }

        let started = ContinuousClock.now
        let ask = questions()
        var reading = Self.reading(asking: ask)
        let isSlow = ask.wentUnanswered || started.duration(to: .now) > Self.slowRound
        // The focus itself is the first question, and the one a hung app leaves open.
        let wasCutShort = ask.wentUnanswered || (reading == nil && isSlow)
        if reading == nil, !isSlow { reading = readingOnceAwake(front) }
        let anchor = Self.anchor(caret: reading?.caret, field: reading?.field, window: reading?.caret == nil ? window(on: geometry) : nil, on: geometry)
        return memory.withLock { memory in
            memory.slow[front] = isSlow ? Self.slowed(memory.slow[front]?.rounds ?? 0) : nil
            // A round cut short says nothing new.
            let kept = wasCutShort ? last ?? anchor : anchor
            memory.last = (front, kept)
            return kept
        }
    }

    /// Two seconds' rest after the first slow round, as an app that has just opened needs, then twice as long each time.
    private static func slowed(_ rounds: Int) -> (rounds: Int, until: ContinuousClock.Instant) {
        (rounds + 1, .now + .seconds(2 << min(rounds, 4)))
    }

    /// Chrome and Electron describe their pages only once a client asks the application for its role, some 20 ms later. Electron's own switch, AXManualAccessibility, would put Visual Studio Code in its screen reader mode.
    private func readingOnceAwake(_ process: pid_t) -> Reading? {
        guard process > 0, memory.withLock({ $0.woken.insert(process).inserted }) else { return nil }
        let ask = questions()
        guard ask.role(of: AXUIElementCreateApplication(process)) != nil else { return nil }
        let deadline = ContinuousClock.now + Self.wakingTime
        while ContinuousClock.now < deadline, !ask.wentUnanswered {
            usleep(20_000)
            if let reading = Self.reading(asking: ask) { return reading }
        }
        return nil
    }

    private static func reading(asking ask: AccessibilityQuestions) -> Reading? {
        guard let element = ask.focusedElement() else { return nil }
        var field = ask.frame(of: element).flatMap { CaretFinder.isFinite($0) && $0.height > 0 ? $0 : nil }
        if let window = ask.element(kAXWindowAttribute, of: element).flatMap({ ask.frame(of: $0) }) {
            let shown = field.map { $0.intersection(window) } ?? window
            field = shown.isNull ? nil : shown
        }
        if let caret = CaretFinder.caret(in: element, within: field, asking: ask) { return Reading(caret: caret, field: field) }
        guard let role = ask.role(of: element), textRoles.contains(role) else { return nil }
        return Reading(caret: field.flatMap(CaretFinder.caret(heldBy:)), field: field)
    }

    private func window(on geometry: ScreenGeometry) -> CGRect? {
        guard let front = geometry.frontProcess else { return nil }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        return FrontWindowScreen.frontWindow(of: front, in: windows)
    }

    static func appKitRect(fromTopLeft rect: CGRect, primaryScreenHeight: CGFloat) -> NSRect {
        NSRect(
            x: rect.minX,
            y: primaryScreenHeight - rect.minY - rect.height,
            width: rect.width,
            height: rect.height
        )
    }

    /// The caret, else the field when it is no larger than half the screen, else the window; all given from the top left.
    static func anchor(
        caret: FoundCaret? = nil, field: CGRect? = nil, window: CGRect? = nil, on geometry: ScreenGeometry
    ) -> FieldAnchor? {
        if let caret, let anchor = anchor(caret.rect, as: caret.isGuess ? .line : .caret, on: geometry) { return anchor }
        if let field, field.width > 0, field.height > 0, let anchor = anchor(field, as: .field, on: geometry) {
            let screenArea = anchor.screenFrame.width * anchor.screenFrame.height
            if field.width * field.height <= screenArea * 0.5 { return anchor }
        }
        return window.flatMap { anchor($0, as: .window, on: geometry) }
    }

    private static func anchor(_ topLeft: CGRect, as source: FieldAnchor.Source, on geometry: ScreenGeometry) -> FieldAnchor? {
        guard CaretFinder.isFinite(topLeft), topLeft != .zero else { return nil }
        let rect = appKitRect(fromTopLeft: topLeft, primaryScreenHeight: geometry.primaryHeight)
        guard let screen = screen(containing: rect, in: geometry.screens) else { return nil }
        return FieldAnchor(rect: rect, source: source, screenFrame: screen.frame, screenVisibleFrame: screen.visible)
    }

    static func screen(
        containing rect: NSRect,
        in screens: [(frame: NSRect, visible: NSRect)]
    ) -> (frame: NSRect, visible: NSRect)? {
        let mid = NSPoint(x: rect.midX, y: rect.midY)
        if let hit = screens.first(where: { $0.frame.contains(mid) }) { return hit }
        let best = screens.max { lhs, rhs in
            intersectionArea(lhs.frame, rect) < intersectionArea(rhs.frame, rect)
        }
        guard let best, intersectionArea(best.frame, rect) > 0 else { return nil }
        return best
    }

    private static func intersectionArea(_ a: NSRect, _ b: NSRect) -> CGFloat {
        let intersection = a.intersection(b)
        guard !intersection.isNull else { return 0 }
        return intersection.width * intersection.height
    }

    private static let secureProbeQueue = DispatchQueue(label: "app.parola.dictation.secure", qos: .userInitiated)

    /// Whether a password may be going into the field in focus.
    static func focusedFieldSecrecy() async -> DictationFieldSecrecy {
        // Not behind the queue, which a hung app can hold.
        if IsSecureEventInputEnabled() { return .secure }
        return await withCheckedContinuation { continuation in
            secureProbeQueue.async {
                continuation.resume(returning: secrecy(
                    secureInputIsOn: IsSecureEventInputEnabled(), isTrusted: AXIsProcessTrusted(), asking: AccessibilityQuestions()
                ))
            }
        }
    }

    /// Browsers and macOS's own password fields turn secure input on, so that answers at once, whatever the app in front is doing.
    static func secrecy(secureInputIsOn: Bool, isTrusted: Bool, asking ask: AccessibilityQuestions) -> DictationFieldSecrecy {
        if secureInputIsOn { return .secure }
        guard isTrusted else { return .open }
        guard let element = ask.focusedElement() else { return ask.focusIsUnknown ? .unknown : .open }
        return ask.secrecy(of: element)
    }

    /// True only when Accessibility names a focused element that can't take text, like a Finder list or a button.
    /// An app that tells Accessibility nothing (Electron, terminals) or no focus at all reads as false, so the paste still goes.
    static func focusedElementRefusesText(bundleID: String?) async -> Bool {
        guard AXIsProcessTrusted() else { return false }
        return await withCheckedContinuation { continuation in
            secureProbeQueue.async { continuation.resume(returning: focusedElementRefusesTextNow(bundleID: bundleID)) }
        }
    }

    private static let textRoles: Set<String> = [
        kAXTextFieldRole as String, kAXTextAreaRole as String, kAXComboBoxRole as String,
    ]

    private static let nonTextRoles: Set<String> = [
        kAXListRole as String, kAXOutlineRole as String, kAXTableRole as String, kAXBrowserRole as String,
        kAXButtonRole as String, kAXImageRole as String, kAXCheckBoxRole as String, kAXRadioButtonRole as String,
        kAXPopUpButtonRole as String, kAXMenuButtonRole as String, kAXSliderRole as String, kAXTabGroupRole as String,
        kAXDisclosureTriangleRole as String,
    ]

    static func refusesText(role: String, editable: Bool, bundleID: String?) -> Bool {
        if editable || textRoles.contains(role) { return false }
        if bundleID == "com.apple.finder" { return true }
        return nonTextRoles.contains(role)
    }

    private static func focusedElementRefusesTextNow(bundleID: String?) -> Bool {
        guard let element = focusedElement() else { return false }
        var ref: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &ref) == .success,
              let role = ref as? String else { return false }
        var settable: DarwinBoolean = false
        let editable = AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &settable) == .success
            && settable.boolValue
        return refusesText(role: role, editable: editable, bundleID: bundleID) && !mayBeInWokenPage(element)
    }

    /// Chrome, Electron and Firefox name what has focus only once `readingOnceAwake` has woken them. Their pages can take keys where no field is, and what they say of a selection isn't what ⌘C copies.
    static func mayBeInWokenPage(_ element: AXUIElement) -> Bool {
        var names: CFArray?, asked: CFArray?
        guard AXUIElementCopyAttributeNames(element, &names) == .success else { return true }
        let error = AXUIElementCopyParameterizedAttributeNames(element, &asked)
        return mayBeInWokenPage(attributes: names as? [String], parameterized: error == .cannotComplete ? nil : asked as? [String] ?? [])
    }

    /// Nil stands for names the app didn't give in time, which must not refuse anybody's text.
    static func mayBeInWokenPage(attributes: [String]?, parameterized: [String]?) -> Bool {
        guard let attributes, let parameterized else { return true }
        return attributes.contains("ChromeAXNodeId") || parameterized.contains { $0.hasPrefix("AXMoz") }
    }

    /// A password field, or an element that didn't say in time whether it is one: nothing may be read from either.
    static func mayBeSecure(_ element: AXUIElement) -> Bool { AccessibilityQuestions().secrecy(of: element) != .open }

    static func secrecy(_ error: AXError, subrole: String?) -> DictationFieldSecrecy {
        guard saysSomething(error) else { return .unknown }
        return error == .success && subrole == kAXSecureTextFieldSubrole as String ? .secure : .open
    }

    /// Whether an app answered at all, if only that it has no such thing.
    static func saysSomething(_ error: AXError) -> Bool {
        [.success, .noValue, .attributeUnsupported, .notImplemented, .apiDisabled].contains(error)
    }

    /// The default AX messaging timeout is 6 s per call; a beachballing frontmost app would hold the probe queue that long.
    static let messagingTimeout: Float = 0.25

    private static func focusedElement() -> AXUIElement? { AccessibilityQuestions().focusedElement() }
}
