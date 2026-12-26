import Foundation
import PDFKit

extension WordsNotLookedFor {

    /// This, with the pages of `source` whose own text says what stands on
    /// them, as Search reads a page: its text can be read, and it carries no
    /// scan or photo that Search would read by recognition beside it. Asked
    /// before the checks and only where one of them needs it; the checks take
    /// the answer as it is. A page that does not open is not in it, nor is any
    /// page of no source or of a locked one, and none that a cancelled run did
    /// not come to: what is not known names a page, and never leaves one out.
    @concurrent
    public func withTextPages(of source: SendablePDFDocument?) async -> WordsNotLookedFor {
        guard holdsScanTerms, let document = source?.document, !document.isLocked else { return self }
        var words = self
        for index in 0..<document.pageCount where !Task.isCancelled {
            autoreleasepool {
                guard let page = document.page(at: index), TextLayerDetector.detectTextLayer(page) == .rich,
                      !TextLayerDetector.unreadableForSearch(page), !PageImageCensus.carriesImageContent(page) else { return }
                words.textPages.insert(index)
            }
        }
        return words
    }
}
