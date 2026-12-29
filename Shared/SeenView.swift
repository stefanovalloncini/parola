#if os(macOS)
import AppKit

/// A layer view that knows whether anybody can see it, so what moves in it stands still in a covered window, in the Dock and on a sleeping display.
class SeenView: NSView {
    private(set) var isSeen = false {
        didSet { if isSeen != oldValue { seenChanged() } }
    }

    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var displaysSleep = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    isolated deinit {
        stopWatching()
    }

    /// Starts or stops what moves.
    func seenChanged() {}

    // A click goes to what lies under the drawing.
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()
        if let window {
            let workspace = NSWorkspace.shared.notificationCenter
            watch(NSWindow.didChangeOcclusionStateNotification, of: window, on: .default) { _ in }
            watch(NSWorkspace.screensDidSleepNotification, on: workspace) { $0.displaysSleep = true }
            watch(NSWorkspace.screensDidWakeNotification, on: workspace) { $0.displaysSleep = false }
        }
        lookAgain()
    }

    private func lookAgain() {
        isSeen = !displaysSleep && window?.occlusionState.contains(.visible) == true
    }

    // Final: at -O swift 6.4.4 drops the method and still lists it for the subclasses, and the app doesn't link.
    private final func watch(_ name: Notification.Name, of object: Any? = nil, on center: NotificationCenter, then: @escaping @MainActor (SeenView) -> Void) {
        observers.append((center, center.addObserver(forName: name, object: object, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                then(self)
                self.lookAgain()
            }
        }))
    }

    private func stopWatching() {
        for observer in observers { observer.center.removeObserver(observer.token) }
        observers = []
    }
}
#endif
