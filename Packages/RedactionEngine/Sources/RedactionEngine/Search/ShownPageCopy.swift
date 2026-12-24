import CoreGraphics
import Foundation
import PDFKit
import PDFKitGuard

/// The private copy of the open document that one reader reads: Search and
/// Scan, the check of the boxes after export, the live preview, and the page
/// reads the paint plan is made from.
///
/// The copy is PDFKit's own write of the document, opened again, and that write
/// can show a page otherwise than the open document does. A turn the file
/// writes as "90.0" is not a turn to PDFKit, which shows the page unturned; its
/// write (seen on macOS 27.2) holds the whole number 90, so the copy's page is
/// turned. A box is stored as a share of the page as shown: placed on such a
/// copy, it lies away from its word on the page that is shown and exported.
///
/// So each page of the copy is compared with the open document's page. A page
/// with another turn is given the turn it is shown with; nothing else is ever
/// set. A page whose turn or size still differs is not read
/// (`SendablePDFDocument.pagesNotRead`): it is reported as a page that could
/// not be opened, never as a page with no match. The live preview alone still
/// takes that page's text: it counts matches in the text and draws them on the
/// open document's page, so the copy's turn does not reach it.
///
/// Compared: the turn, and the page's size as PDFKit and as CoreGraphics read it.
/// Not compared: where the page's box begins, the page's text and drawing, its
/// other boxes, and /UserUnit (import refuses a page with one other than 1).
/// PDFKit on iOS 26.4.1 writes a page that begins elsewhere so that it begins
/// at 0,0, and moves the print with it, so a box lies at the same share of both
/// pages; `ShownPageCopyTests` holds that on each system it runs on. Such a page
/// must not be given the open page's box: that would cut it in another place.
///
/// A known page that is not read though its copy is right: PDFKit's write keeps
/// about seven digits of a number, so on macOS 27.2 and iOS 27.2 the copy of a
/// page that begins 100,000 points or more from 0,0, with decimals in its box,
/// can differ in size by 0.1 point, and from 1,000,000 points by 1 point (seen
/// on macOS), past `sideTolerance`. On macOS none of 18,184 made pages within
/// 3,000 points differed.
public enum ShownPageCopy {
    /// How far a side of the page may differ in length, in points: the
    /// tolerance of the run's own check of where its boxes lie.
    static let sideTolerance = RunRecord.boxPlaceTolerance

    /// The copy. nil when PDFKit cannot write the document or open what it
    /// wrote, or when the copy has another number of pages. `unlock` is called
    /// on a copy that opens locked; one that stays locked comes back locked,
    /// its pages not compared, and is the caller's to refuse. The open
    /// document's pages are read here on the caller's thread, as its write is.
    public static func copy(of source: SendablePDFDocument, unlock: (PDFDocument) -> Void = { _ in }) -> SendablePDFDocument? {
        guard let data = RSGuardedDataRepresentation(source.document),
              let copy = PDFDocument(data: data) else { return nil }
        if copy.isLocked { unlock(copy) }
        guard !copy.isLocked else { return SendablePDFDocument(copy) }
        guard let pagesNotRead = showAlike(copy, source.document) else { return nil }
        return SendablePDFDocument(copy, pagesNotRead: pagesNotRead)
    }

    /// Gives each page of `copy` that is shown otherwise than `shown`'s page
    /// that page's turn, and leaves every other page alone. Gives back the
    /// pages that still differ; nil when the page counts do.
    static func showAlike(
        _ copy: PDFDocument, _ shown: PDFDocument, set: (PDFPage, PDFPage) -> Void = { $0.rotation = $1.rotation }
    ) -> Set<Int>? {
        guard copy.pageCount == shown.pageCount else { return nil }
        var pagesNotRead: Set<Int> = []
        for index in 0..<shown.pageCount {
            guard let page = copy.page(at: index), let own = shown.page(at: index) else {
                pagesNotRead.insert(index)
                continue
            }
            if isShownAlike(page, own) { continue }
            set(page, own)
            if !isShownAlike(page, own) { pagesNotRead.insert(index) }
        }
        return pagesNotRead
    }

    /// Whether a box stored as a share of one page lies at the same place on
    /// the other, by the turn and the size of the two.
    static func isShownAlike(_ page: PDFPage, _ own: PDFPage) -> Bool {
        guard ((page.rotation - own.rotation) % 360) == 0,
              isSameSize(page.bounds(for: .cropBox).size, own.bounds(for: .cropBox).size) else { return false }
        // The export sizes a page by PDFKit's box and draws it by CoreGraphics',
        // so the size is asked in both. No file known today differs in this one alone.
        return isSameSize(drawnSize(page.pageRef), drawnSize(own.pageRef))
    }

    private static func isSameSize(_ size: CGSize, _ own: CGSize) -> Bool {
        abs(size.width - own.width) <= sideTolerance && abs(size.height - own.height) <= sideTolerance
    }

    /// The size CoreGraphics draws a page at: its crop box cut to the page,
    /// since `getBoxRect` gives the entry as the file writes it; the whole page
    /// when nothing of the crop box lies on it (on macOS 27.2 PDFKit gives such
    /// a page no size, and import refuses it).
    private static func drawnSize(_ page: CGPDFPage?) -> CGSize {
        guard let page else { return .zero }
        let whole = page.getBoxRect(.mediaBox), cut = page.getBoxRect(.cropBox).intersection(whole)
        return cut.isEmpty ? whole.size : cut.size
    }
}
