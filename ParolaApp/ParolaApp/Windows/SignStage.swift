import AppKit

/// Carries the near-field sign and the pill it opens into. The panel takes the room of a change at once and gives it back when the change is over; in between, layers make the way. The window server runs those at the display's rate, however busy the app is, and a new change adds to the one under way, so it can turn round anywhere.
final class SignStage: NSView {
    /// Where the HUD stands on the screen, its clear margin included.
    struct Stand: Equatable {
        var frame: NSRect
        var hasPill: Bool

        /// What is seen of it: the pill, or the circle it grows out of.
        var body: NSRect { frame.insetBy(dx: hasPill ? DS.Spacing.tight : 7, dy: hasPill ? DS.Spacing.tight : 7) }
        var radius: CGFloat { min(hasPill ? DS.Radius.floating : .infinity, body.height / 2) }
        /// With the shadow, which a moving pill draws itself.
        var room: NSRect { hasPill ? body.insetBy(dx: -PillShade.reach, dy: -PillShade.reach) : frame }
    }

    static let changing: TimeInterval = 0.26

    private let content: NSView
    private let clip = FlippedView()
    /// A moving pill's shadow, in a panel of its own below: the pixels of a shadow would take presses meant for the page.
    private let shade = CALayer()
    private var shadePanel: NSPanel?
    private let presence: FloatingPresence
    private(set) var stand: Stand?
    private var isMoving = false
    private var moves = 0

    init(carrying content: NSView, presence: FloatingPresence) {
        self.content = content
        self.presence = presence
        super.init(frame: content.frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        clip.wantsLayer = true
        clip.layer?.cornerCurve = .continuous
        shade.anchorPoint = .zero
        shade.opacity = 0
        addSubview(clip)
        content.autoresizingMask = []
        clip.addSubview(content)
        fill()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    /// For the styles that move by their window: the content fills the panel.
    func fill() {
        guard stand != nil || clip.frame != bounds else { return }
        stand = nil
        moves += 1
        isMoving = false
        presence.isStaged = false
        still {
            clip.frame = bounds
            content.frame = clip.bounds
            clip.layer?.masksToBounds = false
        }
        dropShade()
    }

    override func layout() {
        super.layout()
        if stand == nil { fill() }
    }

    // MARK: - Changing place and shape

    func go(to next: Stand, animated: Bool) {
        guard let window else { return }
        let old = stand
        guard next != old else { return }
        stand = next
        moves += 1
        let mine = moves
        presence.isStaged = true
        guard animated, let old, window.isVisible, !FloatingPanel.reducesMotion else {
            settle()
            return
        }
        let wasMoving = isMoving
        var room = old.room.union(next.room)
        if wasMoving { room = room.union(window.frame) }
        isMoving = true
        let showsPill = old.hasPill || next.hasPill || presence.hasPill
        presence.hasPill = showsPill
        still {
            CATransaction.setCompletionBlock { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.moves == mine else { return }
                    self.settle()
                }
            }
            window.hasShadow = false
            window.setFrame(room, display: false)
            if showsPill { putShade(under: window) }
            // The pill is laid out once, at its full size; the clip's edge is what moves.
            let size = NSSize(width: max(old.frame.width, next.frame.width), height: max(old.frame.height, next.frame.height))
            put(next, in: room, contentSize: size)
            clip.layer?.masksToBounds = showsPill
            let from = old.body, to = next.body
            let x = from.minX - to.minX, y = to.maxY - from.maxY
            for layer in [clip.layer, shade].compactMap(\.self) {
                layer.ease("position.x", by: x, over: Self.changing)
                layer.ease("position.y", by: y, over: Self.changing)
                layer.ease("bounds.size.width", by: from.width - to.width, over: Self.changing)
                layer.ease("bounds.size.height", by: from.height - to.height, over: Self.changing)
            }
            clip.layer?.ease("cornerRadius", by: old.radius - next.radius, over: Self.changing)
            // The circle stays where it is while the clip's corner leaves it.
            let inset = (old.frame.minX - from.minX) - (next.frame.minX - to.minX)
            content.layer?.ease("position.x", by: inset, over: Self.changing)
            content.layer?.ease("position.y", by: inset, over: Self.changing)
            // From here on it stands in for the window's shadow, which can't move along.
            if !wasMoving { shade.opacity = old.hasPill ? 1 : 0 }
            let strength: Float = next.hasPill ? 1 : 0
            shade.contents = PillShade.image(radius: max(old.radius, next.radius), on: self)
            shade.contentsScale = window.backingScaleFactor
            shade.contentsCenter = CGRect(x: 0.5, y: 0.5, width: 0.001, height: 0.001)
            shade.ease("opacity", by: CGFloat(shade.opacity - strength), over: strength == 1 ? Self.changing / 2 : Self.changing)
            shade.opacity = strength
        }
    }

    private func settle() {
        guard let window, let stand else { return }
        isMoving = false
        presence.hasPill = stand.hasPill
        still {
            window.setFrame(stand.frame, display: false)
            put(stand, in: stand.frame, contentSize: stand.frame.size)
            clip.layer?.masksToBounds = false
            window.hasShadow = stand.hasPill
            dropShade()
        }
        if stand.hasPill { window.invalidateShadow() }
    }

    private func putShade(under window: NSWindow) {
        let panel = shadePanel ?? {
            let panel = NSPanel(contentRect: window.frame, styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.alphaValue = FloatingPanel.shownAlpha
            let view = FlippedView()
            view.wantsLayer = true
            view.layer?.addSublayer(shade)
            view.setAccessibilityHidden(true)
            panel.contentView = view
            shadePanel = panel
            return panel
        }()
        panel.level = window.level
        panel.collectionBehavior = window.collectionBehavior
        panel.setFrame(window.frame, display: false)
        panel.order(.below, relativeTo: window.windowNumber)
    }

    func dropShade() {
        shade.opacity = 0
        shadePanel?.orderOut(nil)
    }

    private func put(_ stand: Stand, in room: NSRect, contentSize: NSSize) {
        let body = stand.body
        clip.frame = NSRect(x: body.minX - room.minX, y: room.maxY - body.maxY, width: body.width, height: body.height)
        clip.layer?.cornerRadius = stand.radius
        content.frame = NSRect(
            x: stand.frame.minX - body.minX, y: body.maxY - stand.frame.maxY, width: contentSize.width, height: contentSize.height
        )
        shade.bounds.size = CGSize(width: body.width + 2 * PillShade.reach, height: body.height + 2 * PillShade.reach)
        shade.position = CGPoint(x: clip.frame.minX - PillShade.reach, y: clip.frame.minY - PillShade.reach)
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }
}

private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The shadow of a pill on the move, as the window draws it around one at rest: a picture whose middle stretches, so no blur is computed on the way.
@MainActor
enum PillShade {
    nonisolated static let reach: CGFloat = 24
    private struct Key: Hashable { var radius: CGFloat, scale: CGFloat, isDark: Bool }
    private static var drawn: [Key: CGImage] = [:]

    static func image(radius: CGFloat, on view: NSView) -> CGImage? {
        let key = Key(
            radius: radius, scale: view.window?.backingScaleFactor ?? 2,
            isDark: view.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        )
        if let image = drawn[key] { return image }
        let image = draw(key)
        drawn[key] = image
        return image
    }

    private static func draw(_ key: Key) -> CGImage? {
        let body = CGRect(x: reach, y: reach, width: 2 * key.radius + 2, height: 2 * key.radius + 2)
        let side = body.width + 2 * reach, pixels = Int((side * key.scale).rounded())
        guard let context = CGContext(
            data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: key.scale, y: key.scale)
        let shape = CGPath(roundedRect: body, cornerWidth: key.radius, cornerHeight: key.radius, transform: nil)
        // Core Graphics counts a shadow's offset and blur in pixels.
        context.setShadow(offset: CGSize(width: 0, height: -4.6 * key.scale), blur: 13.8 * key.scale, color: CGColor(gray: 0, alpha: 0.16))
        context.addPath(shape)
        context.setFillColor(.black)
        context.fillPath()
        context.setShadow(offset: .zero, blur: 0, color: nil)
        context.setBlendMode(.clear)
        context.addPath(shape)
        context.fillPath()
        context.setBlendMode(.normal)
        let rim = 1 / key.scale
        context.setStrokeColor(CGColor(gray: 0, alpha: key.isDark ? 0.73 : 0.21))
        context.setLineWidth(2 * rim)
        context.addPath(CGPath(roundedRect: body.insetBy(dx: -rim, dy: -rim), cornerWidth: key.radius + rim, cornerHeight: key.radius + rim, transform: nil))
        context.strokePath()
        return context.makeImage()
    }
}
