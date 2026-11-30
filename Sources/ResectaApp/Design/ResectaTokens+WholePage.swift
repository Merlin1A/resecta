import CoreGraphics

// nonisolated: pure values, usable from any isolation, as the canvas
// tokens they sit beside are.
nonisolated extension ResectaTokens.Canvas {
    /// The page marked whole: a veil of ink at 7 %; a hatch of ink at
    /// 26 %, lines at 45° rising to the right, `hatchSpacing` apart, each
    /// with a white 30 % line `hatchKeyBeside` beside it; and a frame of
    /// ink at 92 %, its centre `frameInset` inside the page's edge, with
    /// the white keyline `innerKeylineInset` inside it. Sizes in on-screen
    /// points.
    nonisolated struct WholePage: Equatable, Sendable {
        let veil: Tone
        let hatch: Stroke
        let hatchSpacing: CGFloat
        let hatchKey: Stroke
        let hatchKeyBeside: CGFloat
        let frame: Stroke
        let frameInset: CGFloat
        let innerKeylineInset: CGFloat
    }
    static let wholePage = WholePage(
        veil: Tone(red: ink.red, green: ink.green, blue: ink.blue, alpha: 0.07),
        hatch: Stroke(tone: Tone(red: ink.red, green: ink.green, blue: ink.blue, alpha: 0.26), width: 1),
        hatchSpacing: 15,
        hatchKey: Stroke(tone: Tone(red: 1, green: 1, blue: 1, alpha: 0.3), width: 0.8),
        hatchKeyBeside: 1.4,
        frame: Stroke(tone: Tone(red: ink.red, green: ink.green, blue: ink.blue, alpha: 0.92), width: 2),
        frameInset: 3,
        innerKeylineInset: 1.9)
}
