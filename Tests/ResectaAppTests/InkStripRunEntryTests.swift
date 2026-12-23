import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// A scanned page whose text is an invisible layer drifted along the line from
// its print is written as an image only in a Searchable run, with the
// invisible-text reason and no hidden text, whatever box is on it: a box drawn
// by hand over a name, one on a first word narrower than the drift, one on a
// short word, a Search box widened by hand, and one on a line's first word.
// The page's mode is decided before any box is read, so no box's strip of
// hidden copies is reached. The hand-box capture still names the boxed words,
// not the words whose hidden copies drifted under the box. Driven through the
// run's own entry (`PipelineRunner.captureRunEntry`) and the rasterizer.

@Suite("Strip by ink at run entry", .serialized, .tags(.coordination))
@MainActor
struct InkStripRunEntryTests {

    static func hiddenBox(_ page: PDFPage, _ word: String) -> CGRect? {
        let range = ((page.string ?? "") as NSString).range(of: word)
        guard range.location != NSNotFound, let sel = page.selection(for: range),
              let n = DocumentSearcher().normalizedRect(for: sel, page: page) else { return nil }
        return CGRect(x: n.minX * 612, y: n.minY * 792, width: n.width * 612, height: n.height * 792)
    }

    /// The run entry in a Searchable run, the page's rasterization, the
    /// surviving glyphs inside `covered`'s hidden box, and every glyph the
    /// output page still carries.
    static func run(_ coord: PipelineCoordinator, covered: String) async throws
        -> (page: PDFPageData, survivors: String, terms: [String], glyphs: Int) {
        let entry = try await PipelineRunner.captureRunEntry(
            coordinator: coord, effectiveMode: .searchableRedaction,
            runSettings: .snapshot(from: coord.settingsState)
        ) { await coord.collectSensitiveTermSet(planInk: true) }
        let page = try #require(entry.pages.first)
        let source = try #require(coord.documentState.sourceDocument?.page(at: 0))
        let box = try #require(hiddenBox(source, covered))
        let raster = try await PageRasterizer().rasterize(page)
        let left = (raster.pageOutput.textLayerEntries ?? []).filter {
            $0.bounds.intersects(box) && !$0.character.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return (page, left.map(\.character).joined(), entry.sensitiveTerms.terms.map(\.text),
                raster.pageOutput.textLayerEntries?.count ?? 0)
    }

    /// The page is written as an image only, for its invisible text, and
    /// carries no hidden word.
    static func expectPicture(_ r: (page: PDFPageData, survivors: String, terms: [String], glyphs: Int),
                              _ comment: Comment) {
        #expect(r.page.pipelineMode == .secureRasterization, comment)
        #expect(r.page.fallbackReason == .invisibleText, "\(comment): \(String(describing: r.page.fallbackReason))")
        #expect(r.glyphs == 0, "\(comment): an image-only page carries no hidden text")
        #expect(r.survivors.isEmpty, "\(comment): the boxed word's hidden copy survived: \(r.survivors)")
    }

    @Test("a hand-drawn box over a name: the page is an image only, and the capture names the boxed name")
    func handBoxOnName() async throws {
        let coord = try DriftedScanPage.coordinator()
        coord.redactionState.addRegion(DriftedScanPage.hand(DriftedScanPage.inkRect(line: 5, phrase: "Marisol", through: "Vance-Oduya")),
                                       page: 0, undoManager: nil)
        let r = try await Self.run(coord, covered: "Marisol Vance-Oduya")
        Self.expectPicture(r, "hand box on the name")
        #expect(r.terms.contains("Marisol") || r.terms.contains("Marisol Vance-Oduya"), "the capture names the boxed name: \(r.terms)")
        #expect(!r.terms.contains("Contact"), "the capture does not name the neighbour whose hidden copy drifted under the box: \(r.terms)")
    }

    @Test("a hand-drawn box over a short word: the page is an image only")
    func handBoxOnShortWord() async throws {
        let coord = try DriftedScanPage.coordinator()
        coord.redactionState.addRegion(DriftedScanPage.hand(DriftedScanPage.inkRect(line: 11, phrase: "Lee")), page: 0, undoManager: nil)
        Self.expectPicture(try await Self.run(coord, covered: "Lee"), "hand box on a short word")
    }

    @Test("a Search box widened by hand: the page is an image only")
    func widenedSearchBox() async throws {
        let coord = try DriftedScanPage.coordinator()
        let page = try #require(coord.documentState.sourceDocument?.page(at: 0))
        let range = ((page.string ?? "") as NSString).range(of: "Signed")
        let selection = try #require(page.selection(for: range))
        let strip = try #require(DocumentSearcher().normalizedRect(for: selection, page: page))
        let result = SearchResult(pageIndex: 0, normalizedRect: DriftedScanPage.inkRect(line: 11, phrase: "Signed"), matchedText: "Signed",
                                  contextSnippet: "… Signed …", source: .textLayer, term: "signed", isSelected: true,
                                  piiCategory: nil, textLayerRect: strip)
        let prepared = prepareApply(selected: [result], existingRectsByPage: [:], existingStripRectsByPage: [:],
                                    appliedAt: Date(), searchRecord: nil)
        for region in prepared.createdRegions[0] ?? [] { coord.redactionState.addRegion(region, page: 0, undoManager: nil) }
        let id = try #require(coord.redactionState.regions[0]?.first?.id)
        _ = coord.redactionState.resizeRegion(id, page: 0, newRect: DriftedScanPage.inkRect(line: 11, phrase: "Signed", through: "Lee"),
                                              undoManager: nil)
        Self.expectPicture(try await Self.run(coord, covered: "Lee"), "widened Search box")
    }

    @Test("a hand-drawn box on the first word of a line: the page is an image only")
    func handBoxOnFirstWord() async throws {
        let coord = try DriftedScanPage.coordinator()
        coord.redactionState.addRegion(DriftedScanPage.hand(DriftedScanPage.inkRect(line: 11, phrase: "Signed")), page: 0, undoManager: nil)
        Self.expectPicture(try await Self.run(coord, covered: "Signed"), "hand box on the first word")
    }

    @Test("a hand-drawn box on a first word narrower than the drift: the page is an image only")
    func handBoxOnNarrowFirstWord() async throws {
        let coord = try DriftedScanPage.coordinator()
        coord.redactionState.addRegion(DriftedScanPage.hand(DriftedScanPage.inkRect(line: 0, phrase: "The")), page: 0, undoManager: nil)
        Self.expectPicture(try await Self.run(coord, covered: "The"), "hand box on a narrow first word")
    }
}
