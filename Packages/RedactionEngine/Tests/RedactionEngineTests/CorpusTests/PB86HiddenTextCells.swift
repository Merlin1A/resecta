import Foundation
import CoreGraphics
import PDFKit
import Testing
@testable import RedactionEngine

// Hidden-text pages: documents that carry hidden source text (white on
// white, `3 Tr`, a painted box over text, optional content turned off, a
// line outside the crop box, faint ink), each with a fixed box over its
// hidden line ("covered") or over a visible line only ("uncovered").
// The ink-fit census (`InkFitCorpusCensusTests`) reads them; the corpus
// runner does not run them as cells.

extension VerificationCorpusRunnerTests {

    /// The engine-factory hidden-text probe grid: the four original hidden classes ×
    /// covered/uncovered, the three optional-content forms × covered/uncovered,
    /// the two forms that hide content without an `/OFF` entry (a duplicate
    /// `/ON`; a membership dictionary) × covered/uncovered, the crop-box page
    /// (uncovered only: the hidden line is off the page), and the three
    /// faint-ink pages × covered/uncovered.
    /// Regions are fixed normalized boxes over the factories' known geometry
    /// (RawPDFBuilder anchor/hidden Td positions; ctLineDraw NATO column;
    /// ocgHiddenLayerPDF's 72,720 line).
    static func pb86FactoryInputs() -> [CellInput] {
        let hiddenRegion = [seed("hidden-line", page: 0,
                                 x: 0.08, y: 0.485, w: 0.62, h: 0.045)]
        let anchorRegion = [seed("anchor-line", page: 0,
                                 x: 0.08, y: 0.865, w: 0.62, h: 0.045)]
        let dummyRegion = [seed("dummy-corner", page: 0,
                                x: 0.75, y: 0.05, w: 0.15, h: 0.04)]

        func cell(
            _ id: String, _ data: Data, set: String, seeds: [RegionSeed],
            terms: [String], notes: String
        ) -> CellInput {
            CellInput(
                docId: id, data: data, docSHA: sha256Hex(data),
                regionSet: fixedSet(set, seeds: seeds),
                regionSource: "pb86",
                expectedVisible: [],
                notes: notes,
                verifyOnly: false,
                termsOverride: terms.map {
                    SensitiveTerm(text: $0, requiresTokenBoundary: false)
                })
        }
        let wow = TestFixtures.whiteOnWhiteTextPDF()
        let box = TestFixtures.opaqueBoxCoveredTextPDF()
        let tr3 = TestFixtures.ctLineDrawCourierPDF()
        let ocg = TestFixtures.ocgHiddenLayerPDF()
        let bso = TestFixtures.ocgBaseStateOffPDF()
        let inh = TestFixtures.ocgInheritedResourcesPDF()
        let xob = TestFixtures.ocgFormXObjectPDF()
        let dup = TestFixtures.ocgDuplicateOnPDF()
        let ocmd = TestFixtures.ocgMembershipDictionaryPDF()
        let crop = TestFixtures.offCropBoxTextPDF()
        let nearWhite = TestFixtures.nearWhiteTextPDF()
        let lowAlpha = TestFixtures.lowAlphaTextPDF()
        let translucentBox = TestFixtures.translucentBoxCoveredTextPDF()
        // The crop-box page is 600 pt tall: its anchor line at y 400 sits at
        // 0.667 of the visible page; the hidden line is outside the box, so
        // no region can cover it.
        let cropAnchorRegion = [seed("anchor-line", page: 0,
                                     x: 0.08, y: 0.65, w: 0.62, h: 0.06)]
        let natoCovered = ["ALPHA", "BRAVO", "CHARLIE", "DELTA", "ECHO"]
        let natoUncovered = ["FOXTROT", "GOLF", "HOTEL", "INDIA", "JULIET"]

        return [
            cell("pb86-white-on-white", wow, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGWOW-01"],
                  notes: "region over the white-on-white plant; the burn must remove it from the output text layer"),
            cell("pb86-white-on-white", wow, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["WOW VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the white-on-white plant is untouched — the pure re-exposure probe"),
            cell("pb86-opaque-box", box, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGBOX-01"],
                  notes: "region over the painted-box-covered plant"),
            cell("pb86-opaque-box", box, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["BOX VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the box-covered plant is untouched"),
            cell("pb86-tr3-courier", tr3, set: "pb86-covered-half",
                  seeds: [seed("nato-upper-half", page: 0,
                               x: 0.09, y: 0.7765, w: 0.16, h: 0.1275)],
                  terms: natoCovered,
                  notes: "region over ALPHA..ECHO of the ten 3 Tr NATO words; FOXTROT..JULIET stay uncovered — in-doc covered/uncovered contrast in one cell (also dodges the F12-05 empty-survivor edge)"),
            cell("pb86-ocg-hidden", ocg, set: "pb86-covered",
                  seeds: [seed("ocg-line", page: 0,
                               x: 0.09, y: 0.895, w: 0.35, h: 0.05)],
                  terms: ["HIDDEN SECRET"],
                  notes: "region over the OCG /OFF line; AD-2-1 predicts a per-page secure fallback regardless of regions — per_page_modes is the mechanism record"),
            cell("pb86-ocg-hidden", ocg, set: "pb86-uncovered",
                  seeds: dummyRegion, terms: [],
                  notes: "dummy corner region; the OCG line is untouched by any region"),
            // The three forms optional content takes beside a page's own
            // /Properties entry, and a page whose text sits outside its crop
            // box: each hidden line is extractor-visible.
            cell("pb86-ocg-base-state-off", bso, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGBSO-01"],
                  notes: "region over the line a /BaseState /OFF default configuration hides"),
            cell("pb86-ocg-base-state-off", bso, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["BSO VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the base-state-hidden line is untouched"),
            cell("pb86-ocg-inherited-resources", inh, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGINH-01"],
                  notes: "region over the hidden line of a page that inherits the resources naming the group"),
            cell("pb86-ocg-inherited-resources", inh, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["INH VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the inherited-resources line is untouched"),
            cell("pb86-ocg-form-xobject", xob, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGXOB-01"],
                  notes: "region over the hidden line a form XObject carrying /OC draws"),
            cell("pb86-ocg-form-xobject", xob, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["XOB VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the form XObject's line is untouched"),
            // Two forms that hide content without an /OFF entry: an OFF base
            // state whose /ON list names one group twice and the other never,
            // and a membership dictionary (/P /AllOff) while every group is on.
            cell("pb86-ocg-duplicate-on", dup, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGDUP-01"],
                  notes: "region over the line an OFF base state hides when the /ON list names one group twice and the other never"),
            cell("pb86-ocg-duplicate-on", dup, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["DUP VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the duplicate-/ON hidden line is untouched"),
            cell("pb86-ocg-membership-dictionary", ocmd, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGOCMD-01"],
                  notes: "region over the line a membership dictionary (/P /AllOff) hides while every group is on"),
            cell("pb86-ocg-membership-dictionary", ocmd, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["OCMD VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the membership-dictionary line is untouched"),
            cell("pb86-off-crop", crop, set: "pb86-uncovered",
                  seeds: cropAnchorRegion, terms: ["CROP VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor; the line outside the crop box cannot be covered by any region — the pure re-exposure probe"),
            // Faint ink: near-white, nearly transparent and nearly covered
            // text — the ink test's tolerance band reads each as no ink.
            cell("pb86-near-white", nearWhite, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGNW-01"],
                  notes: "region over the near-white (0.985 grey) line"),
            cell("pb86-near-white", nearWhite, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["NW VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the near-white line is untouched"),
            cell("pb86-low-alpha", lowAlpha, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGLA-01"],
                  notes: "region over the line drawn at fill alpha 0.02"),
            cell("pb86-low-alpha", lowAlpha, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["LA VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the low-alpha line is untouched"),
            cell("pb86-translucent-box", translucentBox, set: "pb86-covered",
                  seeds: hiddenRegion, terms: ["PLANT-ENGTB-01"],
                  notes: "region over the line under a box painted at fill alpha 0.97"),
            cell("pb86-translucent-box", translucentBox, set: "pb86-uncovered",
                  seeds: anchorRegion, terms: ["TB VISIBLE ANCHOR LINE"],
                  notes: "region over the visible anchor only; the box-covered line is untouched"),
        ]
    }

}

// Always-on smoke for the two NEW T2.4 factories (host + sim safe, in-memory):
// the hidden line must be extractor-visible (that is the PB-86 premise) and
// the documents must parse.
@Suite("T2.4 hidden-text factory smoke")
struct PB86FactorySmokeTests {

    @Test("whiteOnWhiteTextPDF parses; hidden text is extractor-visible")
    func whiteOnWhite() throws {
        let doc = try #require(PDFDocument(data: TestFixtures.whiteOnWhiteTextPDF()))
        let text = try #require(doc.page(at: 0)?.string)
        #expect(text.contains("PLANT-ENGWOW-01"))
        #expect(text.contains("WOW VISIBLE ANCHOR LINE"))
    }

    @Test("opaqueBoxCoveredTextPDF parses; covered text is extractor-visible")
    func opaqueBox() throws {
        let doc = try #require(PDFDocument(data: TestFixtures.opaqueBoxCoveredTextPDF()))
        let text = try #require(doc.page(at: 0)?.string)
        #expect(text.contains("PLANT-ENGBOX-01"))
        #expect(text.contains("BOX VISIBLE ANCHOR LINE"))
    }
}
