import Foundation

// The update page's words, and nothing else: a change of words touches this
// file alone. The page shows once, to a person who had an earlier version.
// `UpdatePageTests` holds these words to their SHA-256, laid out as the
// title, the paragraphs and the button's word, each after a blank line.
enum UpdatePageCopy {
    /// The page's title, read as a heading.
    static let title = "Searchable Redaction Is No Longer Offered"

    /// The page's paragraphs, in their order.
    static let paragraphs = [
        "Resecta no longer offers Searchable Redaction, the export mode that kept unredacted text for search and selection. Every export now uses Secure Rasterization, which was already the default, and is image-only, with no text to search or copy. This update does not check or change files you already made with Searchable Redaction. What is known about them is in Known Issues, with the source code (Settings, Source Code).",
        "Resecta is one person's project, and Searchable Redaction needed a complex pipeline of its own: the wrong architecture for one person to maintain. Rebuilding the mode on text recognition (OCR) was too much work for this release. I may do that in a later one, but it is not a priority for the upcoming releases. My work now goes into one export mode and one set of checks. That is the project maturing, especially in security.",
        "If you relied on it, I am sorry to take it away.",
    ]

    static let continueTitle = "Continue"

    /// The page's words, as the view takes them.
    static func page() -> UpdatePageView.Copy {
        UpdatePageView.Copy(title: title, paragraphs: paragraphs, continueTitle: continueTitle)
    }
}
