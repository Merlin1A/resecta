import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// Whether a page draws an inline picture, asked of the one question the
// product asks (`PageContentFacts.drawsInlineImage`). A page whose content or
// form objects cannot all be read answers yes.

@Suite("A page that draws an inline picture")
struct InlinePictureWalkTests {
    typealias Pages = PageContentFactsTests

    static let inlinePicture = "BI /W 2 /H 2 /CS /G /BPC 8 /F /AHx ID 80C040A0> EI"
    static let helvetica = "/Font << /F1 5 0 R >>"

    static func draws(_ doc: PDFDocument) throws -> Bool {
        PageContentFacts.drawsInlineImage(try #require(doc.page(at: 0)?.pageRef))
    }

    /// The typed line over a chain of `forms` form objects, each drawn by the
    /// one before it; the last fills a square. None draws an inline picture.
    static func formChain(_ forms: Int) throws -> PDFDocument {
        let chain = (0..<forms).map { k in
            let last = k + 1 == forms
            let next = last ? "" : "/Resources << /XObject << /Fm1 \(7 + k) 0 R >> >>"
            return Pages.stream(6 + k, last ? "0 0 1 1 re f" : "/Fm1 Do",
                                dictionary: "/Type /XObject /Subtype /Form /BBox [0 0 1 1] \(next)")
        }
        return try Pages.page("/Fm1 Do\n" + Pages.text, resources: helvetica + " /XObject << /Fm1 6 0 R >>", extra: chain)
    }

    @Test("an inline picture in the page's own content is seen")
    func inThePage() throws {
        #expect(try Self.draws(Pages.page("q 60 0 0 30 480 740 cm \(Self.inlinePicture) Q\n" + Pages.text,
                                          resources: Self.helvetica)))
    }

    @Test("an inline picture inside a form object is seen")
    func inAForm() throws {
        let form = Pages.stream(6, Self.inlinePicture, dictionary: "/Type /XObject /Subtype /Form /BBox [0 0 1 1]")
        #expect(try Self.draws(Pages.page("q 60 0 0 30 480 740 cm /Fm1 Do Q\n" + Pages.text,
                                          resources: Self.helvetica + " /XObject << /Fm1 6 0 R >>", extra: [form])))
    }

    @Test("typed text alone draws none, a word that begins with the operator's letters included")
    func typedTextDrawsNone() throws {
        #expect(try !Self.draws(Pages.page(Pages.text, resources: Self.helvetica)))
        #expect(try !Self.draws(Pages.page("BT /F1 14 Tf 72 700 Td (BIRD count for Delia Hartwell) Tj ET",
                                           resources: Self.helvetica)))
    }

    @Test("a form chain one past the depth limit is taken to draw one; a chain at the limit is read, and draws none")
    func formChainPastTheLimit() throws {
        #expect(try Self.draws(Self.formChain(PageImageCensus.maxFormDepth + 1)), "one past the limit")
        #expect(try !Self.draws(Self.formChain(PageImageCensus.maxFormDepth)), "at the limit")
    }

    @Test("the operator is read only as a whole token")
    func operatorIsAWholeToken() {
        #expect(PageContentFacts.ContentWalk.hasInlineImageOperator(Data("q BI /W 2 ID x EI Q".utf8)))
        #expect(PageContentFacts.ContentWalk.hasInlineImageOperator(Data("BI\n/W 2".utf8)))
        #expect(!PageContentFacts.ContentWalk.hasInlineImageOperator(Data("BT (BIRD) Tj ET /BIx Do".utf8)))
        #expect(!PageContentFacts.ContentWalk.hasInlineImageOperator(Data("0 0 1 1 re f".utf8)))
    }
}
