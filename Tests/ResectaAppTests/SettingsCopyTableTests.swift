import Testing
import RedactionEngine
@testable import ResectaApp

// Each line the Redaction Boxes section and the edited Settings lines show,
// byte for byte against the words of record.

@Suite("Settings: the words of each line")
@MainActor
struct SettingsCopyTableTests {

    nonisolated enum Line: CaseIterable, Sendable {
        case set01
        case set02
        case set02Tag
        case set02Spoken
        case set03
        case set03TwoKinds
        case set06
        case set10
        case set11
        case fr08c
        case exportQualityNote
        case balancedPreset
        case supportFooter
    }

    @Test("Settings shows thirteen lines of record")
    func lineCount() {
        #expect(Line.allCases.count == 13)
    }

    private static func shown(_ line: Line) -> String {
        switch line {
        case .set01: RedactionBoxesCopy.sectionHeader
        case .set02: RedactionBoxesCopy.switchName
        case .set02Tag: RedactionBoxesCopy.betaTag
        case .set02Spoken: RedactionBoxesCopy.switchSpokenName
        case .set03: RedactionBoxesCopy.footer()
        case .set03TwoKinds: RedactionBoxesCopy.footer(measured: [.leftAlignedParagraph, .justifiedParagraph])
        case .set06: SettingsView.secureModeDescription
        case .set10: SettingsView.runInProgressTitle
        case .set11: SettingsView.runInProgressBody
        case .fr08c: RedactionBoxesCopy.switchHint
        case .exportQualityNote: SettingsView.exportQualityNote
        case .balancedPreset: SettingsPreset.balanced.mechanismDescription
        case .supportFooter: SettingsView.supportFooter
        }
    }

    private static func wanted(_ line: Line) -> String {
        switch line {
        case .set01: "Redaction Boxes"
        case .set02: "Cover Other Words"
        case .set02Tag: "Beta"
        case .set02Spoken: "Cover Other Words, Beta"
        case .set03: "A box removes the text under it, but its width can still show how long that text was. That can be enough to tell which name or month it was, or how many digits an amount has.\n\nWith it off, a box Search or Scan placed on typed text can still run out along its line where nothing else is printed, stopping short of the next word. Where it can, Cover Other Words widens such a box to the edges of its column on every line it touches, and stops short of words set apart by a wide gap, as in another column, cell, or field. It can cover the other words there too, and that is its cost. It leaves a box as it is over a scan or a picture, on a page with invisible text, or on a page that is mostly pictures or carries a high-resolution picture, such as a photo. It also leaves a box as it is over print that does not run level, upright, and left to right, where too little other text above and below it shows its column, and where you drew, moved, or resized the box by hand. A widened box can still show about how long its text was: in a paragraph, by where the lines break, and more closely each time the same text appears. Cover Other Words is in beta: which boxes it widens, and how far, may change in later versions."
        case .set03TwoKinds: "A box removes the text under it, but its width can still show how long that text was. That can be enough to tell which name or month it was, or how many digits an amount has.\n\nWith it off, a box Search or Scan placed on typed text can still run out along its line where nothing else is printed, stopping short of the next word. Where it can, Cover Other Words widens such a box to the edges of its column on every line it touches, and stops short of words set apart by a wide gap, as in another column, cell, or field. It can cover the other words there too, and that is its cost. It leaves a box as it is over a scan or a picture, on a page with invisible text, or on a page that is mostly pictures or carries a high-resolution picture, such as a photo. It also leaves a box as it is over print that does not run level, upright, and left to right, where too little other text above and below it shows its column, and where you drew, moved, or resized the box by hand. In Resecta's test, Cover Other Words reduced what the page shows about how long the text was on lines of a left-aligned paragraph and lines of a justified paragraph. A widened box can still show about how long its text was: in a paragraph, by where the lines break, and more closely each time the same text appears. Cover Other Words is in beta: which boxes it widens, and how far, may change in later versions."
        case .set06: "Produces image-only output with all text removed, so the PDF has no text to search or copy. A court or regulator that requires searchable PDFs may refuse an image-only PDF."
        case .set10: "Redaction in progress"
        case .set11: "A redaction is running. Changes apply to the next one."
        case .fr08c: "Where it can, widens boxes to the edges of their column, stopping short of words set apart by a wide gap, as in another column, cell, or field. Can cover the other words there."
        case .exportQualityNote: "Higher quality gives sharper pages and larger files. If iOS warns that memory is low, exports drop to 150 DPI until you close the document."
        case .balancedPreset: "Uses the default evidence threshold for each item type"
        case .supportFooter: "These links open in Safari, Mail, or the App Store. Resecta itself makes no network connections."
        }
    }

    @Test("Each line reads as its words of record", arguments: Line.allCases)
    func eachLine(_ line: Line) {
        #expect(Self.shown(line) == Self.wanted(line))
    }
}
