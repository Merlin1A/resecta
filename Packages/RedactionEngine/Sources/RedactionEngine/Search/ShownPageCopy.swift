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
/// So each page of the copy is compared with the open document's page and,
/// where they differ, set as that page is. A page that still differs is not
/// read (`SendablePDFDocument.pagesNotRead`): it is reported as a page that
/// could not be opened, never as a page with no match. The live preview alone
/// still takes that page's text: it counts matches in the text and draws them
/// on the open document's page, so the copy's turn does not reach it.
///
/// Compared: the turn, and the crop box as PDFKit and as CoreGraphics read it.
/// Not compared: the page's text and drawing, its other boxes, and /UserUnit
/// (import refuses a page with one other than 1).
public enum ShownPageCopy {
    /// How far a side of the crop box may differ, in points: the tolerance of
    /// the run's own check of where its boxes lie.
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

    /// Sets each page of `copy` that is shown otherwise than `shown`'s page as
    /// that page is, and leaves every other page alone. Gives the pages that
    /// still differ; nil when the page counts do.
    static func showAlike(
        _ copy: PDFDocument, _ shown: PDFDocument, set: (PDFPage, PDFPage) -> Void = setAsShown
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
    /// the other. Every draw of a page takes its turn from PDFKit
    /// (`PageRasterizer.drawingTransform`) and its box from CoreGraphics, so
    /// the box is compared in both readings.
    static func isShownAlike(_ page: PDFPage, _ own: PDFPage) -> Bool {
        guard ((page.rotation - own.rotation) % 360) == 0,
              RunRecord.sideGap(page.bounds(for: .cropBox), own.bounds(for: .cropBox)) <= sideTolerance else { return false }
        switch (page.pageRef, own.pageRef) {
        case (nil, nil): return true
        case let (drawn?, ownDrawn?):
            return RunRecord.sideGap(drawn.getBoxRect(.cropBox), ownDrawn.getBoxRect(.cropBox)) <= sideTolerance
        default: return false
        }
    }

    static func setAsShown(_ page: PDFPage, _ own: PDFPage) {
        page.rotation = own.rotation
        let box = own.bounds(for: .cropBox)
        if RunRecord.sideGap(page.bounds(for: .cropBox), box) > sideTolerance { page.setBounds(box, for: .cropBox) }
    }
}
