import SwiftUI

/// What a stretch of a recording's sound is painted with, wherever it is drawn: the colour of who speaks or of the recording's kind, and the same colour, fainter, where it isn't played or written yet.
struct SoundInk: Sendable, Equatable {
    let full: Color
    let ahead: Color

    /// How strong the sound stands while its recording is paused.
    static let paused = 0.5

    init(_ pair: BrandPalette.Pair) {
        self.init(pair, full: { _, _ in 1 }, ahead: { dark, strong in strong ? 0.6 : dark ? 0.45 : 0.35 })
    }

    private init(
        _ pair: BrandPalette.Pair, full: @escaping @Sendable (_ dark: Bool, _ strong: Bool) -> Double,
        ahead: @escaping @Sendable (_ dark: Bool, _ strong: Bool) -> Double
    ) {
        self.full = Self.color(pair, opacity: full)
        self.ahead = Self.color(pair, opacity: ahead)
    }

    /// Grey says one thing: nobody speaks here.
    static let nobody = SoundInk(
        BrandPalette.Pair(light: 0x000000, dark: 0xFFFFFF),
        full: { _, strong in strong ? 0.7 : 0.5 }, ahead: { dark, strong in strong ? 0.35 : dark ? 0.28 : 0.2 }
    )
    static let audio = SoundInk(BrandPalette.KindSound.audio)
    static let meeting = SoundInk(BrandPalette.KindSound.meeting)
    static let dictation = SoundInk(BrandPalette.KindSound.dictation)
    static let video = SoundInk(BrandPalette.KindSound.video)
    static let web = SoundInk(BrandPalette.KindSound.web)
    private static let speakers = BrandPalette.speakerTints.map { SoundInk($0) }

    static func speaker(_ slot: Int) -> SoundInk { speakers[slot % speakers.count] }

    private static func color(_ pair: BrandPalette.Pair, opacity: @escaping @Sendable (Bool, Bool) -> Double) -> Color {
        Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            let shade = dark ? pair.dark : pair.light
            return UIColor(red: shade.r, green: shade.g, blue: shade.b, alpha: opacity(dark, traits.accessibilityContrast == .high))
        })
    }
}
