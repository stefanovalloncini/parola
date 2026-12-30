import AppKit
import SwiftUI

/// The one panel the floating surfaces share: `.hud` for the dictation HUD and the take pill, `.overlay` for the captions, `.utility` for the Scratchpad and the Live Transcript.
final class FloatingPanel: NSPanel {
    enum Kind {
        case hud
        case overlay
        case utility

        fileprivate var styleMask: NSWindow.StyleMask {
            switch self {
            case .hud: [.nonactivatingPanel, .borderless]
            case .overlay: [.nonactivatingPanel, .borderless, .resizable]
            case .utility: [.titled, .closable, .resizable, .fullSizeContentView, .nonactivatingPanel, .utilityWindow]
            }
        }
    }

    let kind: Kind
    private let presence = FloatingPresence()
    /// Under the near-field sign, whose changes are layer animations.
    private var stage: SignStage?
    /// Bumped by each jump, so that one overtaken on its way doesn't land.
    private var jumps = 0
    private var isJumping = false
    /// When the near-field HUD last came up or changed its place. A press right after was meant for what was there before.
    private var stirred: CFTimeInterval?
    private static let unsureTime: CFTimeInterval = 0.5
    /// A right-click or Control-click anywhere on the panel, with where it landed on screen. The panel stays non-key.
    var onSecondaryClick: ((NSPoint) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown, let stirred, CACurrentMediaTime() - stirred < Self.unsureTime { return }
        if let onSecondaryClick, Self.isSecondaryClick(event) {
            onSecondaryClick(convertPoint(toScreen: event.locationInWindow))
            return
        }
        super.sendEvent(event)
    }

    static func isSecondaryClick(_ event: NSEvent) -> Bool {
        event.type == .rightMouseDown || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
    }

    /// SwiftUI content never hands a background drag to AppKit, so the face's own drag gesture follows this.
    override var isMovableByWindowBackground: Bool {
        didSet { presence.isMovable = isMovableByWindowBackground }
    }

    static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// A unit-test host orders its panels in, since the controllers read `isVisible`, but keeps them clear and click-through so none reaches the screen.
    static let staysClear = TestHostSandbox.isTestHost(ProcessInfo.processInfo.environment)

    static let shownAlpha: CGFloat = staysClear ? 0 : 1

    /// A localized `title` names the panel in the Window menu and to VoiceOver; `autosaveName` remembers where the user left it.
    init(kind: Kind, contentRect: NSRect, title: String = "", autosaveName: String? = nil) {
        self.kind = kind
        super.init(contentRect: contentRect, styleMask: kind.styleMask, backing: .buffered, defer: false)
        isReleasedWhenClosed = false
        isFloatingPanel = true
        level = .floating
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        // Once it is set, even to false, macOS no longer hands presses on clear pixels to the window below.
        if Self.staysClear { ignoresMouseEvents = true }
        collectionBehavior = kind == .utility
            ? [.canJoinAllSpaces, .stationary]
            : [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        switch kind {
        case .hud, .overlay:
            self.title = title
            isMovableByWindowBackground = true
            isOpaque = false
            backgroundColor = .clear
            hasShadow = true
            if kind == .overlay { appearance = NSAppearance(named: .darkAqua) }
        case .utility:
            self.title = title
            titlebarAppearsTransparent = true
            titleVisibility = .hidden
        }
        presence.isMovable = isMovableByWindowBackground
        if let autosaveName {
            let restored = WindowFrameMemory.restoreAndKeep(self, as: autosaveName)
            if !restored && kind == .utility { center() }
        }
    }

    /// The panel's content. A HUD keeps its frame to whoever places it, so SwiftUI never resizes the panel under that.
    func host<Content: View>(_ rootView: Content) {
        let hosting = NSHostingView(rootView: rootView.modifier(FloatingDrag()).environment(presence))
        if kind == .hud { hosting.sizingOptions = [] }
        let tracking = AlwaysTracking(frame: hosting.bounds)
        tracking.autoresizingMask = [.width, .height]
        hosting.addSubview(tracking)
        contentView = hosting
    }

    /// A utility panel is made key unless `makingKey` is off; a HUD or overlay never is.
    func show(makingKey: Bool = true) {
        isJumping = false
        if stand != nil, !isVisible { stirred = CACurrentMediaTime() }
        if isSignAlone {
            fade(to: Self.shownAlpha, over: 0)
        } else if !isVisible {
            alphaValue = 0
        }
        if kind == .utility, makingKey { makeKeyAndOrderFront(nil) } else { orderFrontRegardless() }
        presence.isShown = true
        if !isSignAlone { fade(to: Self.shownAlpha, over: Self.reducesMotion ? 0.12 : 0.18) }
    }

    func hide() {
        guard isVisible else { return }
        isJumping = false
        presence.isShown = false
        stage?.dropShade()
        guard !isSignAlone else {
            whenSignIsGone { [weak self] in
                if self?.isJumping == false { self?.orderOut(nil) }
            }
            return
        }
        fade(to: 0, over: Self.reducesMotion ? 0.12 : 0.16) { [weak self] in
            guard let self, !self.presence.isShown else { return }
            self.orderOut(nil)
            self.alphaValue = Self.shownAlpha
        }
    }

    private func fade(to alpha: CGFloat, over duration: TimeInterval, completion: (@MainActor () -> Void)? = nil) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = duration
            context.timingFunction = CAMediaTimingFunction(name: alpha == 0 ? .easeIn : .easeOut)
            animator().alphaValue = alpha
        } completionHandler: {
            MainActor.assumeIsolated { completion?() }
        }
    }

    // MARK: - The near-field sign

    /// It comes and goes by itself, layers in a panel that stays opaque.
    private var isSignAlone: Bool { stage?.stand?.hasPill == false }

    /// Where the near-field HUD stands, or is on its way to; the panel itself is larger while it moves.
    var stand: SignStage.Stand? { stage?.stand }

    /// Takes the near-field HUD to a place and a shape. A short way it glides; a long one it goes here and comes there.
    func take(to next: SignStage.Stand, animated: Bool, glides: Bool) {
        let stage = stage ?? makeStage()
        guard next != stage.stand else { return }
        if let old = stage.stand, old.hasPill == next.hasPill, old.frame.minX != next.frame.minX || old.frame.maxY != next.frame.maxY {
            stirred = CACurrentMediaTime()
        }
        jumps += 1
        guard animated, isVisible, presence.isShown || isJumping, !glides else {
            stage.go(to: next, animated: animated && glides && !isJumping)
            if isJumping { land() }
            return
        }
        let mine = jumps
        isJumping = true
        let arrive: @MainActor () -> Void = { [weak self] in
            guard let self, self.jumps == mine, self.isJumping else { return }
            stage.go(to: next, animated: false)
            self.land()
        }
        if isSignAlone {
            presence.isShown = false
            whenSignIsGone(arrive)
        } else {
            fade(to: 0, over: 0.12, completion: arrive)
        }
    }

    private func land() {
        isJumping = false
        presence.isShown = true
        fade(to: Self.shownAlpha, over: isSignAlone ? 0 : 0.18)
    }

    private func whenSignIsGone(_ then: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + SignLayerView.leaving) { [weak self] in
            MainActor.assumeIsolated {
                if self?.presence.isShown == false { then() }
            }
        }
    }

    /// For the other styles, which move by their window.
    func leaveStage() {
        guard stage?.stand != nil else { return }
        stage?.fill()
        hasShadow = true
    }

    private func makeStage() -> SignStage {
        let content = contentView ?? NSView()
        let stage = SignStage(carrying: content, presence: presence)
        contentView = stage
        self.stage = stage
        return stage
    }

    /// `completion` runs once the frame has settled, at once when nothing animates.
    func setFrame(_ frame: NSRect, animated: Bool, completion: (@MainActor () -> Void)? = nil) {
        guard animated, isVisible, !Self.reducesMotion else {
            setFrame(frame, display: true)
            completion?()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = DS.Motion.floatResizeDuration
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().setFrame(frame, display: true)
        } completionHandler: {
            MainActor.assumeIsolated {
                self.invalidateShadow()
                completion?()
            }
        }
    }
}

/// A floating panel shows while another app is in front, where SwiftUI's `.onHover` hears nothing until the window holds a tracking area that is always active.
private final class AlwaysTracking: NSView {
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func mouseEntered(with event: NSEvent) {}
    override func mouseExited(with event: NSEvent) {}
}

/// Whether the panel is up, for the face inside it to scale in and out with, and whether a drag on the face moves it.
@MainActor
@Observable
final class FloatingPresence {
    var isShown = false
    var isMovable = false
    /// The near-field sign's stage carries the face, so nothing else moves it.
    var isStaged = false
    /// The stage shows a pill, one that still closes included.
    var hasPill = false
}

extension View {
    /// Scales a floating face from 0.94 as its panel appears; a cross-fade alone under Reduce Motion.
    func floatingFace(anchor: UnitPoint = .center) -> some View {
        modifier(FloatingFace(anchor: anchor))
    }
}

/// A press on one of the face's buttons still clicks it; one that travels moves the panel.
private struct FloatingDrag: ViewModifier {
    @Environment(FloatingPresence.self) private var presence: FloatingPresence?

    func body(content: Content) -> some View {
        content
            .gesture(WindowDragGesture(), isEnabled: presence?.isMovable ?? false)
            .allowsWindowActivationEvents(presence?.isMovable ?? false)
    }
}

private struct FloatingFace: ViewModifier {
    let anchor: UnitPoint

    @Environment(FloatingPresence.self) private var presence: FloatingPresence?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let shown = presence?.isShown != false || presence?.isStaged == true
        content
            .scaleEffect(reduceMotion || shown ? 1 : 0.94, anchor: anchor)
            .animation(reduceMotion ? nil : DS.Motion.floatIn, value: shown)
    }
}

/// Window frames AppKit remembers in the app's defaults domain; a unit-test host and a `--test-mode` sandbox share that domain with the real app, so they neither read nor write it.
@MainActor
enum WindowFrameMemory {
    static let disabled = isOff(
        environment: ProcessInfo.processInfo.environment, arguments: CommandLine.arguments
    )

    nonisolated static func isOff(environment: [String: String], arguments: [String]) -> Bool {
        #if DEBUG
        TestHostSandbox.isTestHost(environment) || arguments.contains("--test-mode")
        #else
        TestHostSandbox.isTestHost(environment)
        #endif
    }

    static func restoreAndKeep(_ window: NSWindow, as name: String) -> Bool {
        guard !disabled else { return false }
        let restored = window.setFrameUsingName(name)
        window.setFrameAutosaveName(name)
        return restored
    }

    static func hasSavedFrame(named name: String) -> Bool {
        !disabled && UserDefaults.standard.string(forKey: "NSWindow Frame \(name)") != nil
    }
}
