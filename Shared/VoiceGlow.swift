import QuartzCore
import SwiftUI

/// The light round a field in which one talks to the AI: quiet while the cursor is in it, running round the edge while an answer is on its way.
/// It shines in the colours recordings and voices are drawn in, and nothing else in Parola glows. Lay it over the field.
struct VoiceGlow: View {
    enum Light: Equatable, Sendable {
        case out
        /// The cursor is in the field.
        case listening
        /// A question is on its way and no word has come back.
        case thinking
        /// The answer is being written.
        case answering
        /// The question got no answer: the light goes at once.
        case failed
    }

    let light: Light
    let cornerRadius: CGFloat
    /// The plain line that takes the light's place under Increase Contrast.
    let accent: Color

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.displayScale) private var displayScale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// How far the shine reaches past the field.
    nonisolated static let reach: CGFloat = 30

    var body: some View {
        Host(
            light: light,
            look: Look(isDark: colorScheme == .dark, cornerRadius: cornerRadius, scale: displayScale, moves: !reduceMotion, shines: !reduceTransparency),
            solidLine: contrast == .increased ? accent : nil
        )
        .padding(-Self.reach)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct Look: Equatable, Sendable {
        var isDark = false
        var cornerRadius: CGFloat = 18
        var scale: CGFloat = 2
        var moves = true
        /// Without it only the line is lit.
        var shines = true
        var solidLine: CGColor?

        func with(_ solidLine: CGColor?) -> Look {
            var look = self
            look.solidLine = solidLine
            return look
        }
    }
}

// MARK: - The layers

/// Two strips of colour slide behind a still, once blurred picture of the edge. The render server moves them; the app starts them and is done.
@MainActor
final class VoiceGlowLayers {
    let root = CALayer()
    private let shine = CALayer()
    private let edge = CALayer()
    /// What falls into the field from the edge while a question is on its way.
    private let fall = CALayer()
    private let voices = Orbit(seconds: 36, frames: CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15))
    private let runner = Orbit(seconds: 5.5, frames: CAFrameRateRange(minimum: 24, maximum: 48, preferred: 40))
    private let line = CALayer()
    private var size = CGSize.zero
    private var isDrawn = false

    var look = VoiceGlow.Look() {
        didSet {
            guard look != oldValue else { return }
            isDrawn = false
            update(over: 0)
        }
    }

    private(set) var light = VoiceGlow.Light.out

    /// Off while nobody can see the window: nothing moves then.
    var isSeen = false {
        didSet { if isSeen != oldValue { update(over: 0) } }
    }

    var isMoving: Bool { voices.isMoving || runner.isMoving }

    init() {
        let mask = CALayer()
        mask.addSublayer(edge)
        mask.addSublayer(fall)
        shine.mask = mask
        fall.opacity = 0
        for orbit in [voices, runner] {
            orbit.root.opacity = 0
            shine.addSublayer(orbit.root)
        }
        line.opacity = 0
        line.cornerCurve = .continuous
        line.borderWidth = 2
        root.addSublayer(shine)
        root.addSublayer(line)
        root.isHidden = true
    }

    func lay(out size: CGSize) {
        guard size != self.size else { return }
        if size.height != self.size.height { isDrawn = false }
        self.size = size
        update(over: 0)
    }

    func show(_ light: VoiceGlow.Light) {
        guard light != self.light else { return }
        let before = self.light
        self.light = light
        if light == .thinking { runner.startOver() }
        update(over: Self.fade(from: before, to: light))
    }

    /// Calm by default; the question's way out answers the key at once, and a failure doesn't linger.
    static func fade(from: VoiceGlow.Light, to: VoiceGlow.Light) -> Double {
        switch to {
        case .failed: 0.08
        case .thinking: 0.3
        case .answering: 1.4
        case .listening: from == .answering || from == .thinking ? 1.2 : 0.6
        case .out: from == .answering || from == .thinking ? 1.2 : 0.35
        }
    }

    private var levels: (voices: Float, runner: Float) {
        switch light {
        case .out, .failed: (0, 0)
        case .listening: (look.isDark ? 0.72 : 0.6, 0)
        case .thinking: look.moves ? (look.isDark ? 0.9 : 0.65, 1) : (1, 0)
        case .answering: (look.isDark ? 1 : 0.85, 0)
        }
    }

    private func update(over seconds: Double) {
        let field = CGRect(origin: .zero, size: size).insetBy(dx: VoiceGlow.reach, dy: VoiceGlow.reach)
        guard field.width > 0, field.height > 0 else { return }
        let isLit = levels.voices > 0
        let isPlain = look.solidLine != nil
        still {
            if isLit { root.isHidden = false }
            root.frame = CGRect(origin: .zero, size: size)
            line.frame = field
            line.cornerRadius = look.cornerRadius
            line.borderColor = look.solidLine
            for layer in [shine, shine.mask, edge, fall] { layer?.frame = root.bounds }
            if isLit, !isPlain { draw(field) }
            for orbit in [voices, runner] { orbit.lay(out: size, round: field.size) }
        }
        if isSeen, look.moves, !isPlain {
            if levels.voices > 0 { voices.move() }
            if levels.runner > 0 { runner.move() }
        } else {
            voices.stop()
            runner.stop()
        }
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.settle() } }
        voices.root.fade(to: isPlain ? 0 : levels.voices, over: seconds)
        runner.root.fade(to: isPlain ? 0 : levels.runner, over: seconds)
        fall.fade(to: light == .thinking ? 1 : 0, over: seconds)
        line.fade(to: isPlain && isLit ? 1 : 0, over: min(seconds, 0.2))
        CATransaction.commit()
    }

    /// Once a light has faded, its strip stands still, and with the last one the whole glow is gone from the screen.
    private func settle() {
        for orbit in [voices, runner] where orbit.root.opacity == 0 && !orbit.root.isFading { orbit.stop() }
        if ![voices.root, runner.root, line].contains(where: { $0.opacity > 0 || $0.isFading }) { still { root.isHidden = true } }
    }

    private func draw(_ field: CGRect) {
        guard !isDrawn else { return }
        isDrawn = true
        for (layer, picture) in [(edge, VoiceGlowDrawing.edge), (fall, VoiceGlowDrawing.fall)] {
            layer.contentsScale = look.scale
            layer.contents = picture(field.height, look)
            layer.contentsCenter = VoiceGlowDrawing.middle(look)
        }
        voices.strip = VoiceGlowDrawing.strip(.voices, isDark: look.isDark)
        runner.strip = VoiceGlowDrawing.strip(.runner, isDark: look.isDark)
    }
}

/// One pattern sliding along the top and, turned round, back along the foot: it goes round the edge at one pace however wide the field is.
/// A turning conic gradient would crowd its colours into the middle of a wide field's sides and race along the rest.
@MainActor
private final class Orbit {
    let root = CALayer()
    private let halves = [CALayer(), CALayer()]
    private let strips = [CALayer(), CALayer()]
    private let seconds: Double
    private let frames: CAFrameRateRange
    private var round: CGFloat = 0
    /// Where the first period begins when the light starts at the field's right end, by the send button.
    private var lead: Double = 0
    private var began: CFTimeInterval = 0

    init(seconds: Double, frames: CAFrameRateRange) {
        self.seconds = seconds
        self.frames = frames
        for (half, strip) in zip(halves, strips) {
            strip.anchorPoint = .zero
            half.addSublayer(strip)
            root.addSublayer(half)
        }
    }

    var strip: CGImage? {
        didSet { strips.forEach { $0.contents = strip } }
    }

    var isMoving: Bool { strips[0].animation(forKey: "slide") != nil }

    func startOver() {
        began = CACurrentMediaTime()
        stop()
    }

    func lay(out size: CGSize, round field: CGSize) {
        let round = 2 * (field.width + field.height)
        guard root.bounds.size != size || round != self.round else { return }
        self.round = round
        lead = Double((field.width + field.height / 2 + VoiceGlow.reach) / round) - VoiceGlowMix.head
        root.frame = CGRect(origin: .zero, size: size)
        for (index, (half, strip)) in zip(halves, strips).enumerated() {
            half.bounds = root.bounds
            half.position = CGPoint(x: size.width / 2, y: size.height / 2)
            half.transform = CATransform3DMakeRotation(index == 0 ? 0 : .pi, 0, 0, 1)
            strip.bounds = CGRect(x: 0, y: 0, width: round * 2, height: size.height)
            strip.position = CGPoint(x: -round * (index == 0 ? 1 : 0.5), y: 0)
        }
        if isMoving {
            stop()
            move()
        }
    }

    func move() {
        guard !isMoving, round > 0 else { return }
        let now = CACurrentMediaTime()
        let begin = now - (now - began).truncatingRemainder(dividingBy: seconds) - seconds
        for (index, strip) in strips.enumerated() {
            let slide = CABasicAnimation(keyPath: "position.x")
            slide.fromValue = -round
            slide.toValue = 0
            slide.duration = seconds
            slide.beginTime = strip.convertTime(begin, from: nil)
            slide.timeOffset = (lead + (index == 0 ? 0 : 0.5)) * seconds
            slide.repeatCount = .infinity
            slide.isRemovedOnCompletion = false
            slide.preferredFrameRateRange = frames
            strip.add(slide, forKey: "slide")
        }
    }

    func stop() {
        strips.forEach { $0.removeAnimation(forKey: "slide") }
    }
}

private extension CALayer {
    static let fadeKey = "fade"

    var isFading: Bool { animation(forKey: Self.fadeKey) != nil }

    func fade(to level: Float, over seconds: Double) {
        guard level != opacity || (isFading && seconds > 0) else { return }
        let shown = presentation()?.opacity ?? opacity
        still { opacity = level }
        removeAnimation(forKey: Self.fadeKey)
        guard seconds > 0 else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = shown
        fade.toValue = level
        fade.duration = seconds
        fade.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        add(fade, forKey: Self.fadeKey)
    }
}

private func still(_ change: () -> Void) {
    CATransaction.begin()
    CATransaction.setDisableActions(true)
    change()
    CATransaction.commit()
}

// MARK: - The pictures

/// Which voice shines where on the way round, from 0 to 1.
struct VoiceGlowMix: Sendable {
    struct Voice: Sendable {
        let color: BrandPalette.Shade
        let place: Double
        let width: Double
        let strength: Double
    }

    let voices: [Voice]
    /// What is left between two voices.
    let floor: Double
    /// How far the colours are lightened toward white on dark ground.
    let lift: Double

    static let head = 0.5

    static let voices = VoiceGlowMix(voices: [
        Voice(color: BrandPalette.accent.dark, place: 0.02, width: 0.08, strength: 1),
        Voice(color: BrandPalette.KindSound.audio.dark, place: 0.22, width: 0.06, strength: 0.9),
        Voice(color: BrandPalette.KindSound.video.dark, place: 0.49, width: 0.06, strength: 0.75),
        Voice(color: BrandPalette.KindSound.dictation.dark, place: 0.76, width: 0.045, strength: 0.65),
    ], floor: 0.12, lift: 0.12)

    /// One light with a clear front and a long tail.
    static let runner = VoiceGlowMix(voices: [
        Voice(color: BrandPalette.KindSound.audio.dark, place: head, width: 0.035, strength: 1),
        Voice(color: BrandPalette.KindSound.audio.dark, place: head - 0.06, width: 0.05, strength: 0.7),
        Voice(color: BrandPalette.accent.dark, place: head - 0.16, width: 0.07, strength: 0.55),
    ], floor: 0, lift: 0.3)

    /// Red, green, blue and how strong the light is.
    func light(at place: Double, isDark: Bool) -> SIMD4<Double> {
        var sum = SIMD3<Double>.zero, weight = 1e-6, strength = 0.0
        for voice in voices {
            let away = (place - voice.place) - (place - voice.place).rounded()
            let share = exp(-away * away / (2 * voice.width * voice.width))
            sum += SIMD3(voice.color.r, voice.color.g, voice.color.b) * share
            weight += share
            strength += voice.strength * share
        }
        var color = sum / weight
        let grey = SIMD3(repeating: color.sum() / 3)
        // White ground greys a tint, and dark ground dulls it.
        color = grey + (color - grey) * (isDark ? 1.35 : 1.3)
        if isDark { color += (1 - color) * lift }
        color.clamp(lowerBound: .zero, upperBound: .one)
        return SIMD4(color, min(1, floor + (1 - floor) * strength))
    }
}

private enum VoiceGlowDrawing {
    static let deepest = 0.12

    /// Two rounds of the pattern side by side, strong at the top and gone at the foot, where the other half takes over.
    static func strip(_ mix: VoiceGlowMix, isDark: Bool) -> CGImage? {
        let round = 512, rows = 32
        var pixels = [UInt8](repeating: 0, count: round * 2 * rows * 4)
        for column in 0..<round * 2 {
            let light = mix.light(at: Double(column % round) / Double(round), isDark: isDark)
            for row in 0..<rows {
                let down = min(max((Double(row) / Double(rows - 1) - 0.3) / 0.4, 0), 1)
                let alpha = light.w * (1 - down * down * (3 - 2 * down))
                let index = (row * round * 2 + column) * 4
                for part in 0..<3 { pixels[index + part] = UInt8((light[part] * alpha * 255).rounded()) }
                pixels[index + 3] = UInt8((alpha * 255).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(
            width: round * 2, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: round * 8, space: space,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        )
    }

    /// The edge as a mask: a thin line and its shine outside the field.
    static func edge(height: CGFloat, look: VoiceGlow.Look) -> CGImage? {
        picture(height: height, look: look) { canvas in
            if look.shines {
                canvas.clip(to: canvas.outside)
                canvas.shine(canvas.form(), blur: 25, strength: look.isDark ? 0.65 : 0.5)
                canvas.shine(canvas.form(), blur: 7, strength: look.isDark ? 0.75 : 0.6)
                canvas.context.resetClip()
            }
            canvas.line(strength: !look.shines ? 0.9 : look.isDark ? 0.75 : 0.62)
        }
    }

    /// The light that falls into the field as a mask: strongest at the edge and gone before the words begin.
    static func fall(height: CGFloat, look: VoiceGlow.Look) -> CGImage? {
        guard look.shines else { return nil }
        return picture(height: height, look: look) { canvas in
            canvas.clip(to: canvas.form())
            canvas.shine(canvas.around(canvas.form(inset: 5)), blur: 6, strength: deepest)
        }
    }

    /// The part of both pictures that stretches with the field's width.
    static func middle(_ look: VoiceGlow.Look) -> CGRect {
        let width = 2 * cap(look) + 2
        return CGRect(x: cap(look) / width, y: 0, width: 2 / width, height: 1)
    }

    private static func cap(_ look: VoiceGlow.Look) -> CGFloat { VoiceGlow.reach + look.cornerRadius + 26 }

    private static func picture(height: CGFloat, look: VoiceGlow.Look, _ draw: (Canvas) -> Void) -> CGImage? {
        let whole = CGRect(x: 0, y: 0, width: 2 * cap(look) + 2, height: height + 2 * VoiceGlow.reach)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: nil, width: Int((whole.width * look.scale).rounded()), height: Int((whole.height * look.scale).rounded()),
            bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.scaleBy(x: look.scale, y: look.scale)
        draw(Canvas(context: context, whole: whole, look: look))
        return context.makeImage()
    }

    private struct Canvas {
        let context: CGContext
        let whole: CGRect
        let look: VoiceGlow.Look

        var outside: CGPath { around(form()) }

        func form(inset: CGFloat = 0) -> CGPath {
            let field = whole.insetBy(dx: VoiceGlow.reach, dy: VoiceGlow.reach)
            return RoundedRectangle(cornerRadius: look.cornerRadius, style: .continuous).inset(by: inset).path(in: field).cgPath
        }

        func around(_ path: CGPath) -> CGPath {
            let around = CGMutablePath()
            around.addRect(whole.insetBy(dx: -40, dy: -40))
            around.addPath(path)
            return around
        }

        func clip(to path: CGPath) {
            context.addPath(path)
            context.clip(using: .evenOdd)
        }

        /// The blurred copy of a shape that itself stays off the picture.
        func shine(_ path: CGPath, blur: CGFloat, strength: CGFloat) {
            let away = whole.width * 2
            context.saveGState()
            context.setShadow(offset: CGSize(width: away * look.scale, height: 0), blur: blur * look.scale, color: white(strength))
            context.translateBy(x: -away, y: 0)
            context.addPath(path)
            context.fillPath(using: .evenOdd)
            context.restoreGState()
        }

        func line(strength: CGFloat) {
            context.setShadow(offset: .zero, blur: 4 * look.scale, color: white(strength * 0.7))
            context.setStrokeColor(white(strength))
            context.setLineWidth(1)
            context.addPath(form(inset: 0.5))
            context.strokePath()
        }

        private func white(_ alpha: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: alpha) }
    }
}

// MARK: - The view under it

#if os(macOS)
private struct Host: NSViewRepresentable {
    let light: VoiceGlow.Light
    let look: VoiceGlow.Look
    let solidLine: Color?

    func makeNSView(context: Context) -> VoiceGlowView {
        VoiceGlowView()
    }

    func updateNSView(_ view: VoiceGlowView, context: Context) {
        view.glow.look = look.with(solidLine?.resolve(in: context.environment).cgColor)
        view.glow.show(light)
    }
}

final class VoiceGlowView: NSView {
    let glow = VoiceGlowLayers()
    private var observers: [(center: NotificationCenter, token: any NSObjectProtocol)] = []
    private var displaysSleep = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.addSublayer(glow.root)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    isolated deinit {
        stopWatching()
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        glow.lay(out: newSize)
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
        glow.isSeen = !displaysSleep && window?.occlusionState.contains(.visible) == true
    }

    private func watch(_ name: Notification.Name, of object: Any? = nil, on center: NotificationCenter, then: @escaping @MainActor (VoiceGlowView) -> Void) {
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
#else
private struct Host: UIViewRepresentable {
    let light: VoiceGlow.Light
    let look: VoiceGlow.Look
    let solidLine: Color?

    func makeUIView(context: Context) -> VoiceGlowView {
        VoiceGlowView()
    }

    func updateUIView(_ view: VoiceGlowView, context: Context) {
        view.glow.look = look.with(solidLine?.resolve(in: context.environment).cgColor)
        view.glow.show(light)
    }
}

final class VoiceGlowView: UIView {
    let glow = VoiceGlowLayers()

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        layer.addSublayer(glow.root)
        for name in [UIScene.didEnterBackgroundNotification, UIScene.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(sceneChanged), name: name, object: nil)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        glow.lay(out: bounds.size)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        glow.isSeen = window != nil
    }

    @objc private func sceneChanged(_ notification: Notification) {
        guard let scene = notification.object as? UIScene, scene === window?.windowScene else { return }
        glow.isSeen = notification.name == UIScene.willEnterForegroundNotification
    }
}
#endif
