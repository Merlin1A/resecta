import Foundation

// The words of the Redaction Boxes section in Settings: its header, the
// switch's name and spoken hint, and its footer. The footer is one function,
// so a second screen that shows the same two paragraphs reads them from here.
enum RedactionBoxesCopy {
    static let sectionHeader = "Redaction Boxes"

    /// The switch's name. The sentences below and the measured sentence use it.
    static let switchName = "Cover Other Words"

    static let switchHint = "Where it can, widens boxes to the edges of their column, stopping short of words set apart by a wide gap, as in another column, cell, or field. Can cover the other words there."

    /// The footer's first paragraph: what a box's width can show.
    static let widthParagraph = "A box removes the text under it, but its width can still show how long that text was. That can be enough to tell which name or month it was, or how many digits an amount has."

    /// The switch's paragraph ends with it: what the switch does may change.
    static let mayChangeSentence = "\(switchName) is new: which boxes it widens, and how far, may change in later versions."

    /// The kinds of line the measured sentence names. Empty until the
    /// measured list is committed, so that sentence does not show.
    static let measuredKinds: [MeasuredLineKinds.Kind] = []

    /// The footer's second paragraph: what a box does with the switch off,
    /// what the switch does, what it leaves, and that it may change. The
    /// measured sentence is there only for a list of kinds.
    static func switchParagraph(measured kinds: [MeasuredLineKinds.Kind] = measuredKinds) -> String {
        [
            "With it off, a box Search or Scan placed on typed text can still run out along its line where nothing else is printed, stopping short of the next word.",
            "Where it can, \(switchName) widens such a box to the edges of its column on every line it touches, and stops short of words set apart by a wide gap, as in another column, cell, or field.",
            "It can cover the other words there too, and that is its cost.",
            "It leaves a box as it is over a scan or a picture, on a page with invisible text, or on a page that is mostly pictures or carries a high-resolution picture, such as a photo. It also leaves a box as it is over print that does not run level, upright, and left to right, where too little other text above and below it shows its column, and where you drew, moved, or resized the box by hand.",
            MeasuredLineKinds.sentence(for: kinds),
            "A widened box can still show about how long its text was: in a paragraph, by where the lines break, and more closely each time the same text appears.",
            mayChangeSentence,
        ].compactMap { $0 }.joined(separator: " ")
    }

    /// The section's footer: the two paragraphs.
    static func footer(measured kinds: [MeasuredLineKinds.Kind] = measuredKinds) -> String {
        widthParagraph + "\n\n" + switchParagraph(measured: kinds)
    }
}
