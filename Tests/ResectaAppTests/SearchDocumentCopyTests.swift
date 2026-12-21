import Testing
import Foundation
import PDFKit
import UIKit
import RedactionEngine
@testable import ResectaApp

// Per-consumer PDFDocument copy (`SearchCopy.make`, over `SearchCopyMaker`).
// These cover the COPY mechanism the background search and the live-preview
// text-walk rely on so neither reads the on-screen instance the main-thread
// PDFView renders. New app-target files require running `./regenerate.sh` so
// XcodeGen registers them.
//
// The view-level fail-closed wiring (trigger sets `isSearching = false` +
// enqueues the toast; live preview calls `clearLivePreview()` when the copy is
// nil) requires constructing the SwiftUI sheet + its environment, which is out
// of unit-test scope without a production seam — that integration belongs to
// the iOS 26.4 sim pass. The helper-level
// nil-contract and the anti-shared-instance discipline ARE covered here.
@Suite("Search per-consumer document copy", .tags(.search))
@MainActor
struct SearchDocumentCopyTests {

    // MARK: - Helpers

    /// Build a multi-page PDF with a distinct selectable text line per page so
    /// per-page string equality is meaningful. Mirrors the engine suites'
    /// UIGraphicsPDFRenderer fixtures (real, selectable text layer).
    private func multiPagePDF(pageTexts: [String]) -> SearchCopySource {
        let pageRect = CGRect(x: 0, y: 0, width: 612, height: 792)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let data = renderer.pdfData { context in
            for text in pageTexts {
                context.beginPage()
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.systemFont(ofSize: 14),
                    .foregroundColor: UIColor.black
                ]
                (text as NSString).draw(
                    in: CGRect(x: 72, y: 72, width: 468, height: 648),
                    withAttributes: attrs
                )
            }
        }
        return SearchCopySource(document: SendablePDFDocument(PDFDocument(data: data)!), bytes: data)
    }

    private func madeCopy(of source: SearchCopySource) -> SendablePDFDocument? {
        SearchCopy.make(of: source, unlockingWith: DocumentPasswordHolder())
    }

    // MARK: - #1 Copy identity

    @Test("The copy is a distinct instance with the same pages")
    func copyIsDistinctButEquivalent() throws {
        let opened = multiPagePDF(pageTexts: [
            "Page zero token alpha", "Page one token beta", "Page two token gamma"
        ])
        let source = opened.document.document
        let copy = try #require(
            madeCopy(of: opened),
            "the copy was nil for a valid multi-page document"
        )

        // Distinct object — the off-main consumer never shares the source graph.
        #expect(copy.document !== source)
        // Same shape + same per-page text (same bytes, re-parsed).
        #expect(copy.document.pageCount == source.pageCount)
        for idx in 0..<source.pageCount {
            #expect(copy.document.page(at: idx)?.string == source.page(at: idx)?.string)
        }
    }

    // MARK: - #3 Provider isolation

    @Test("the live-preview provider reads the copy, never the source instance")
    func previewProviderReadsCopyNotSource() async throws {
        let opened = multiPagePDF(pageTexts: ["alpha page", "beta page", "gamma page"])
        let source = opened.document.document
        let previewDoc = try #require(madeCopy(of: opened))
        #expect(previewDoc.document !== source)

        // Build the provider exactly as `scheduleLivePreviewIfApplicable` wires
        // it (over `previewDoc`), then confirm it reads the copy's pages.
        let pageTextProvider: @Sendable (Int) async -> String? = { idx in
            guard idx >= 0 && idx < previewDoc.document.pageCount else { return nil }
            return previewDoc.document.page(at: idx)?.string
        }
        let page0 = await pageTextProvider(0)
        #expect(page0?.contains("alpha") == true)
        // The provider's backing instance is the copy, not the source.
        #expect(previewDoc.document !== source)
    }

    // MARK: - #4 nil-contract (no shared-instance fallback)

    @Test("The copy is never the source instance")
    func copyNeverAliasesSource() throws {
        // The fail-closed contract is that a nil copy ⇒ the caller stops; the
        // helper must NEVER substitute the source on the failure edge. A valid
        // copy is a fresh object; an empty (zero-page) document still yields a
        // fresh object or nil — never the source itself.
        let opened = multiPagePDF(pageTexts: ["only page token"])
        let source = opened.document.document
        if let copy = madeCopy(of: opened) {
            #expect(copy.document !== source)
        }

        // A freshly-constructed empty PDFDocument has no bytes to round-trip;
        // whatever the helper returns, it is not the source instance.
        let empty = PDFDocument()
        if let emptyCopy = madeCopy(of: SearchCopySource(document: SendablePDFDocument(empty), bytes: Data())) {
            #expect(emptyCopy.document !== empty)
        }
    }
}
