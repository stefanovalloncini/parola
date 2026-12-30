import AppKit
import ParolaCore

/// The sign as layers. The app says where they should go; the window server takes them there at the display's rate, so nothing runs here between two changes and a busy app doesn't make them stutter.
final class SignLayerView: NSView {
    struct Look: Equatable {
        var content = DictationSignMark.Content.voice
        var samples: [Float]?
        var opacity = 1.0
        var isAlone = false
        /// False before it comes and as it goes.
        var isUp = true
        var holdsStill = false
        var hasStrongEdge = false
    }

    static let leaving: TimeInterval = 0.14

    private enum Ear {
        case off
        case open(any DispatchSourceTimer)
        /// Nothing to hear; the meter says when there is.
        case resting
    }

    nonisolated static let side: CGFloat = 30

    private let whole = CALayer()
    private let disc = CALayer()
    private let ring = CALayer()
    private let glyph = CALayer()
    private let bars = SignBar.resting.map { _ in CALayer() }
    private var track: CAShapeLayer?
    private var arc: CAShapeLayer?

    private(set) var look = Look()
    private var meter: LevelMeter?
    private var isShown = false
    private var isUp = false
    private var shape = SignBar.resting
    private var level: CGFloat = 0
    /// How the voice still moves each bar's height, and the ring, towards where it was sent.
    private var swings = SignBar.resting.map { _ in Swing() }
    private var ringSwing = Swing()
    private var ear = Ear.off
    private var waveBegan: CFTimeInterval?
    private var occlusion: (any NSObjectProtocol)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        guard let layer else { return }
        let box = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        whole.frame = box
        whole.opacity = 0
        disc.frame = box
        disc.cornerRadius = Self.side / 2
        disc.shadowPath = CGPath(ellipseIn: box, transform: nil)
        disc.shadowRadius = 1.5
        disc.shadowOffset = CGSize(width: 0, height: -0.5)
        ring.frame = box.insetBy(dx: 2.5, dy: 2.5)
        ring.cornerRadius = ring.frame.width / 2
        ring.borderWidth = 1.5
        ring.borderColor = .white
        ring.opacity = 0
        glyph.frame = box
        glyph.contentsGravity = .center
        glyph.opacity = 0
        for (bar, shape) in zip(bars, shape) {
            bar.backgroundColor = .white
            bar.cornerRadius = SignBar.width / 2
            bar.bounds.size = CGSize(width: shape.width, height: shape.height)
            bar.position = shape.center
        }
        ([disc, ring, glyph] + bars).forEach(whole.addSublayer)
        layer.addSublayer(whole)
        color()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    isolated deinit {
        if case .open(let timer) = ear { timer.cancel() }
        meter?.whenSoundReturns(nil)
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
    }

    override var intrinsicContentSize: NSSize { NSSize(width: Self.side, height: Self.side) }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    // MARK: - What it shows

    func show(_ next: Look, meter: LevelMeter?) {
        let hearsAnother = meter !== self.meter
        if hearsAnother { listen(false) }
        guard next != look || hearsAnother || !isShown else { return }
        let animates = isShown && window != nil
        self.meter = meter
        look = next
        isShown = true
        still {
            color()
            fade(disc, "shadowOpacity", from: disc.shadowOpacity, to: next.isAlone ? 0.28 : 0, over: animates ? 0.2 : 0)
            disc.shadowOpacity = next.isAlone ? 0.28 : 0
            if hearsAnother, meter == nil { level = 0 }
            arrange(over: animates ? 0.24 : 0)
            if window != nil || !next.isUp { rise(next.isUp, animated: window != nil) }
        }
        run()
    }

    /// Comes and goes with a small scale around its middle.
    private func rise(_ rises: Bool, animated: Bool) {
        guard rises != isUp else { return }
        isUp = rises
        let scale: CGFloat = rises || look.holdsStill ? 1 : 0.86, old = whole.value(forKeyPath: "transform.scale.x") as? CGFloat ?? 1
        whole.transform = CATransform3DMakeScale(scale, scale, 1)
        let duration = rises ? 0.16 : Self.leaving, opacity: Float = rises ? 1 : 0
        if animated {
            // Coming up it is to be seen at once, so that starts at full speed.
            let curve: CAMediaTimingFunction = rises ? .arriving : .turning
            if old != scale { whole.ease("transform.scale", by: old - scale, over: duration, curve: curve) }
            whole.ease("opacity", by: CGFloat(whole.opacity - opacity), over: duration, curve: curve)
        }
        whole.opacity = opacity
    }

    private func arrange(over duration: TimeInterval) {
        var symbol: String?
        if case .voiceAround(let name) = look.content { symbol = name }
        if let symbol { draw(symbol) }
        fade(glyph, to: symbol == nil ? 0 : 1, over: duration / 2)
        fade(ring, to: symbol == nil ? 0 : ringStrength, over: duration / 2)
        progress(over: duration)
        let hidesBars = switch look.content {
        case .voiceAround, .progress: true
        case .voice, .working, .done: false
        }
        for (index, bar) in bars.enumerated() {
            fade(bar, to: hidesBars ? 0 : 1, over: duration / 2)
            move(index, to: target(of: index), over: duration)
        }
    }

    private func target(of index: Int) -> SignBar {
        switch look.content {
        case .voice:
            if let samples = look.samples { return SignBar.speaking(index, level: WaveformHistory.share(of: samples.indices.contains(index) ? samples[index] : 0)) }
            if look.holdsStill { return meter == nil ? SignBar.resting[index] : SignBar.speaking(index, level: 0.7) }
            return SignBar.speaking(index, level: level)
        case .done: return SignBar.check[index]
        case .working, .voiceAround, .progress: return SignBar.resting[index]
        }
    }

    private var ringStrength: Float { look.holdsStill ? 0.7 : 0.25 + 0.65 * Float(level) }

    private func progress(over duration: TimeInterval) {
        guard case .progress(let fraction) = look.content else {
            for layer in [track, arc].compactMap(\.self) { fade(layer, to: 0, over: duration / 2) }
            return
        }
        if track == nil {
            let circle = CGMutablePath()
            circle.addArc(center: CGPoint(x: Self.side / 2, y: Self.side / 2), radius: 7, startAngle: .pi / 2, endAngle: -1.5 * .pi, clockwise: true)
            let made = [CAShapeLayer(), CAShapeLayer()]
            for layer in made {
                layer.frame = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
                layer.path = circle
                layer.fillColor = nil
                layer.strokeColor = .white
                layer.lineWidth = 2.5
                layer.lineCap = .round
                layer.opacity = 0
                layer.contentsScale = window?.backingScaleFactor ?? 2
                whole.addSublayer(layer)
            }
            made[0].strokeColor = CGColor(gray: 1, alpha: 0.3)
            made[1].strokeEnd = 0
            (track, arc) = (made[0], made[1])
        }
        guard let track, let arc else { return }
        fade(track, to: 1, over: duration / 2)
        fade(arc, to: 1, over: duration / 2)
        let end = min(1, max(0.03, fraction))
        if duration > 0, !look.holdsStill { arc.ease("strokeEnd", by: arc.strokeEnd - end, over: 0.5) }
        arc.strokeEnd = end
    }

    // MARK: - Moving

    /// Every change adds its own animation to those still running, from where the bar was sent before; so one can come at any moment, and none jumps.
    private func move(_ index: Int, to next: SignBar, over duration: TimeInterval) {
        let old = shape[index], bar = bars[index]
        guard next != old else { return }
        shape[index] = next
        bar.bounds.size = CGSize(width: next.width, height: next.height)
        bar.position = next.center
        bar.transform = CATransform3DMakeRotation(next.tilt, 0, 0, 1)
        guard duration > 0, !look.holdsStill else { return }
        for (path, delta) in [
            ("bounds.size.height", old.height - next.height), ("bounds.size.width", old.width - next.width),
            ("position.x", old.center.x - next.center.x), ("position.y", old.center.y - next.center.y),
            ("transform.rotation.z", old.tilt - next.tilt),
        ] where delta != 0 {
            bar.ease(path, by: delta, over: duration)
        }
    }

    private func fade(_ layer: CALayer, to opacity: Float, over duration: TimeInterval) {
        fade(layer, "opacity", from: layer.opacity, to: opacity, over: duration)
        layer.opacity = opacity
    }

    private func fade(_ layer: CALayer, _ path: String, from old: Float, to new: Float, over duration: TimeInterval) {
        if duration > 0, old != new { layer.ease(path, by: CGFloat(old - new), over: duration) }
    }

    private func still(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    // MARK: - The voice

    /// Listens, waves or rests, by what is shown and whether anybody can see it.
    private func run() {
        let isSeen = window?.occlusionState.contains(.visible) == true
        let hears = switch look.content {
        case .voice, .voiceAround: true
        case .working, .progress, .done: false
        }
        listen(isSeen && hears && !look.holdsStill && look.samples == nil && meter != nil)
        wave(isSeen && look.content == .working && !look.holdsStill)
    }

    private static let hearing: TimeInterval = 1.0 / 12

    private func listen(_ listens: Bool) {
        switch ear {
        case .off where listens: open()
        case .open(let timer) where !listens:
            timer.cancel()
            ear = .off
        case .resting where !listens:
            meter?.whenSoundReturns(nil)
            ear = .off
        default: break
        }
    }

    private func open() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: Self.hearing, leeway: .milliseconds(8))
        timer.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.hear() } }
        ear = .open(timer)
        timer.resume()
    }

    private func hear() {
        guard let meter, case .open(let timer) = ear else { return }
        guard LevelMeterSchedule.isResting(lastSound: meter.lastSound, now: .now) else {
            // Between the loudest moment since the last look and this one, so neither a syllable nor the gap after it is lost.
            speak(CGFloat((meter.takePeak() + meter.level) / 2))
            return
        }
        speak(0)
        timer.cancel()
        ear = .resting
        meter.whenSoundReturns { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.wake() } }
        }
    }

    private func wake() {
        guard case .resting = ear else { return }
        open()
    }

    /// The middle bar goes with the voice, the ones beside it a little slower. A change too small to see is left out.
    ///
    /// All bars get their new way at once and each has only one: movements that overlap would keep the window server drawing at every refresh, whatever rate each of them asks for.
    private func speak(_ next: CGFloat) {
        guard abs(next - level) >= 0.03 || (next == 0 && level != 0) else { return }
        let rises = next > level, now = CACurrentMediaTime()
        level = next
        still {
            if case .voiceAround = look.content {
                let old = CGFloat(ring.opacity)
                ring.opacity = ringStrength
                ringSwing.turn(by: old - CGFloat(ringStrength), speed: rises ? 26 : 11, at: now)
                ring.follow(ringSwing, "opacity", isQuick: false)
                return
            }
            var pixels: CGFloat = 0
            for index in bars.indices {
                let old = shape[index].height, lag = CGFloat(abs(index - SignBar.middle))
                shape[index] = target(of: index)
                bars[index].bounds.size.height = shape[index].height
                swings[index].turn(by: old - shape[index].height, speed: (rises ? 26 : 11) * (1 - 0.18 * lag), at: now)
                pixels = max(pixels, swings[index].quickest * (window?.backingScaleFactor ?? 2) / 2)
            }
            for (bar, swing) in zip(bars, swings) { bar.follow(swing, "bounds.size.height", isQuick: pixels > 60) }
        }
    }

    /// A low wave through the resting bars, for as long as the text is being written; the window server repeats it by itself.
    private func wave(_ waves: Bool) {
        guard waves != (waveBegan != nil) else { return }
        let now = CACurrentMediaTime()
        let phase = waveBegan.map { (now - $0).truncatingRemainder(dividingBy: SignBar.waveTime) / SignBar.waveTime } ?? 0
        waveBegan = waves ? now : nil
        still {
            for (index, bar) in bars.enumerated() {
                let here = SignBar.wave(index, at: phase)
                if waves {
                    let wave = CAKeyframeAnimation(keyPath: "bounds.size.height")
                    wave.values = SignBar.waves[index]
                    wave.duration = SignBar.waveTime
                    wave.repeatCount = .infinity
                    wave.isAdditive = true
                    wave.beginTime = now
                    wave.preferredFrameRateRange = .slow
                    bar.add(wave, forKey: "wave")
                    bar.ease("bounds.size.height", by: -here, over: 0.2)
                } else {
                    bar.removeAnimation(forKey: "wave")
                    if window != nil { bar.ease("bounds.size.height", by: here, over: 0.2) }
                }
            }
        }
    }

    // MARK: - Where it is seen

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let occlusion { NotificationCenter.default.removeObserver(occlusion) }
        occlusion = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.run() }
            }
        }
        if window != nil, isShown { still { rise(look.isUp, animated: true) } }
        run()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        let scale = window?.backingScaleFactor ?? 2
        still {
            [track, arc].compactMap(\.self).forEach { $0.contentsScale = scale }
            if case .voiceAround(let symbol) = look.content { draw(symbol) }
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        still { color() }
    }

    private static let green = ThemeColor.brand(BrandPalette.accentFill).nsColor

    private func color() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            disc.backgroundColor = Self.green.withAlphaComponent(max(0.4, min(1, look.opacity))).cgColor
        }
        disc.borderColor = CGColor(gray: 1, alpha: look.hasStrongEdge ? 0.9 : 0.16)
        disc.borderWidth = look.hasStrongEdge ? 1 : 0.5
    }

    private func draw(_ symbol: String) {
        let scale = window?.backingScaleFactor ?? 2
        let configuration = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold).applying(.init(paletteColors: [.white]))
        guard let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        glyph.contentsScale = scale
        glyph.contents = image.layerContents(forContentsScale: scale)
    }
}

/// One of the sign's five bars: where it stands, in the sign's own 30 points from the bottom left.
struct SignBar: Equatable {
    var height: CGFloat
    var width = SignBar.width
    var center: CGPoint
    var tilt: CGFloat = 0

    static let width: CGFloat = 2.5
    private static let tallest: CGFloat = 15
    private static let step: CGFloat = 4.5
    private static let shares: [CGFloat] = [0.5, 0.8, 1, 0.8, 0.5]
    static let middle = shares.count / 2

    static let resting = shares.indices.map { speaking($0, level: 0) }

    static func speaking(_ index: Int, level: CGFloat) -> SignBar {
        SignBar(
            height: width + (tallest - width) * level * shares[index],
            center: CGPoint(x: SignLayerView.side / 2 + CGFloat(index - middle) * step, y: SignLayerView.side / 2)
        )
    }

    /// The system's check mark, 13 points and bold, out of two bars that lean over; the other three go inside them.
    static let check: [SignBar] = {
        let short = SignBar(height: 7.65, width: 2.05, center: CGPoint(x: 11.93, y: 12.17), tilt: 0.686)
        let long = SignBar(height: 13.28, width: 2.05, center: CGPoint(x: 16.78, y: 14.7), tilt: -0.58)
        func inside(_ bar: SignBar) -> SignBar { SignBar(height: bar.height - 1.5, width: 1, center: bar.center, tilt: bar.tilt) }
        return [inside(short), short, inside(long), long, inside(long)]
    }()

    static let waveTime: CFTimeInterval = 1.6

    /// How far each bar rises over a turn of the wave that runs through them while the text is written.
    static let waves: [[CGFloat]] = {
        let frames = 48, steps = 8
        var heights = [Double](repeating: 0, count: shares.count)
        var waves = [[CGFloat]](repeating: [], count: shares.count)
        // The second turn, which begins as the one before it ends.
        for tick in 0...(2 * frames * steps) {
            let turn = Double(tick) / Double(frames * steps) * 2 * .pi
            for index in heights.indices {
                let wave = pow(max(0, sin(turn - Double(index) * 0.7)), 2) * 0.4
                heights[index] += (wave - heights[index]) * (1 - exp(-waveTime / Double(frames * steps) / (wave > heights[index] ? 0.09 : 0.18)))
                if tick >= frames * steps, tick % steps == 0 { waves[index].append((tallest - width) * heights[index]) }
            }
        }
        return waves
    }()

    static func wave(_ index: Int, at phase: Double) -> CGFloat {
        let place = phase * Double(waves[index].count - 1), before = Int(place)
        let after = min(before + 1, waves[index].count - 1)
        return waves[index][before] + (waves[index][after] - waves[index][before]) * (place - Double(before))
    }
}

extension CAFrameRateRange {
    /// Every frame costs the window server the same, however little changes in it, so a bar gets no more of them than its edges cross pixels: 36 or 40 a second for most of a voice and for the wave, 48 or 60 for a loud syllable.
    static let slow = CAFrameRateRange(minimum: 30, maximum: 40, preferred: 36)
    static let quick = CAFrameRateRange(minimum: 40, maximum: 60, preferred: 60)
}

/// What is left of a movement that comes to rest without overshooting: how far it still is from where it was sent, and how fast it goes.
struct Swing: Equatable {
    private(set) var distance: CGFloat = 0
    private(set) var velocity: CGFloat = 0
    private(set) var speed: CGFloat = 1
    private(set) var began: CFTimeInterval = 0

    func distance(after time: CFTimeInterval) -> CGFloat { (distance + (velocity + speed * distance) * time) * exp(-speed * time) }
    private func velocity(after time: CFTimeInterval) -> CGFloat { (velocity - speed * (velocity + speed * distance) * time) * exp(-speed * time) }

    /// Sends it elsewhere, `delta` further off, from the place and at the pace it has now.
    mutating func turn(by delta: CGFloat, speed: CGFloat, at now: CFTimeInterval) {
        let time = max(0, now - began)
        (distance, velocity) = (distance(after: time) + delta, velocity(after: time))
        self.speed = speed
        began = now
    }

    /// Its greatest speed from now on, roughly.
    var quickest: CGFloat { max(abs(velocity), abs(distance) * speed * 0.37) }
    /// When less than a hundredth of the way is left.
    var lasts: CFTimeInterval { 6.6 / speed }
}

extension CAMediaTimingFunction {
    /// Starts from standing, so one that adds to another never makes a corner.
    static var turning: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.33, 0, 0.3, 1) }
    static var arriving: CAMediaTimingFunction { CAMediaTimingFunction(controlPoints: 0.1, 0.7, 0.3, 1) }
}

extension CALayer {
    /// Takes the place of the way it was on, which `swing` goes on from.
    func follow(_ swing: Swing, _ keyPath: String, isQuick: Bool) {
        let steps = 24, way = CAKeyframeAnimation(keyPath: keyPath)
        way.values = (0...steps).map { step in step == steps ? 0 : swing.distance(after: swing.lasts * pow(Double(step) / Double(steps), 1.5)) }
        way.keyTimes = (0...steps).map { NSNumber(value: pow(Double($0) / Double(steps), 1.5)) }
        way.duration = swing.lasts
        way.beginTime = swing.began
        way.isAdditive = true
        way.preferredFrameRateRange = isQuick ? .quick : .slow
        add(way, forKey: "voice")
    }

    /// Starts `delta` away from where the layer already stands and brings it there. It adds to every other animation of the same value, so changes overlap without a corner.
    func ease(_ keyPath: String, by delta: CGFloat, over duration: TimeInterval, curve: CAMediaTimingFunction = .turning) {
        let move = CABasicAnimation(keyPath: keyPath)
        move.fromValue = delta
        move.toValue = 0
        move.isAdditive = true
        move.duration = duration
        move.timingFunction = curve
        add(move, forKey: nil)
    }
}
