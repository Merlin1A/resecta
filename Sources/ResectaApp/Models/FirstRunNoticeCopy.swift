import Foundation

// The first-run page's words. Its two paragraphs, the switch's name, its tag,
// its spoken name and its spoken hint are the Settings section's own, read
// from there, so the page and Settings say one thing.
enum FirstRunNoticeCopy {
    /// The page's title, and the row that opens the full page.
    static let title = "What Boxes Can Show"

    /// Under the switch, while it is off.
    static let offNote = "\(RedactionBoxesCopy.switchName) is off. You can turn it on here or later in Settings."

    static let continueTitle = "Continue"

    /// The page's words, as the view takes them.
    static func page() -> BoxWidthNoticeView.Copy {
        BoxWidthNoticeView.Copy(
            title: title,
            firstParagraph: RedactionBoxesCopy.widthParagraph,
            secondParagraph: RedactionBoxesCopy.switchParagraph(),
            switchName: RedactionBoxesCopy.switchName,
            switchTag: RedactionBoxesCopy.betaTag,
            switchSpokenName: RedactionBoxesCopy.switchSpokenName,
            switchHint: RedactionBoxesCopy.switchHint,
            offNote: offNote,
            fullPageRow: title,
            continueTitle: continueTitle)
    }
}
