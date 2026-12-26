import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// One export can leave a whole redacted term printed on one page and a part
// of another beside its box, on that page or a different one. Text
// Recognition of Each Page has one status and one sentence, the whole
// term's. The parts stay beside it as values, each with its term, its page
// and the letters read, so the results can name both. Every rule here is
// asked of made hits; the exports are the app's tests.

@Suite("OCR Check: a whole term and a part of one, both named")
struct FragmentsBesideWholeTermsTests {
    typealias Engine = VerificationEngine

    private static let high: CGFloat = 0.02

    /// Page lines are given by their distance from the bottom.
    private static func hit(_ text: String, x: CGFloat, width: CGFloat, y: CGFloat) -> Engine.OCRHit {
        Engine.OCRHit(box: CGRect(x: x, y: y, width: width, height: high), wordBoxes: [], text: text, confidence: 0.9)
    }

    private static func box(x: CGFloat, width: CGFloat, y: CGFloat, source: RedactionRegion.Source = .manual) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: CGRect(x: x, y: y, width: width, height: high), source: source)
    }

    private static func terms(_ texts: String...) -> [SensitiveTerm] { texts.map { SensitiveTerm(text: $0) } }

    private static func page(_ number: Int, _ hits: [Engine.OCRHit], _ regions: [RedactionRegion], _ terms: [SensitiveTerm]) -> Engine.PageOCRResult {
        Engine.pageResult(page: number, hits: hits, pageRegions: regions, sensitiveTerms: terms, effectiveMode: .secureRasterization)
    }

    /// "Signed by [Maria Jensen] Hospital": the box ends the name, the next
    /// word is printed whole right beside it.
    private static let wholeBesideBox = (
        hits: [hit("Signed by", x: 0.10, width: 0.10, y: 0.80), hit("Hospital", x: 0.42, width: 0.10, y: 0.80)],
        regions: [box(x: 0.21, width: 0.20, y: 0.80)])
    /// "Signed by [Anna Ma]rek": the box ends inside the name.
    private static let partBesideBox = (
        hits: [hit("Signed by", x: 0.10, width: 0.10, y: 0.60), hit("rek", x: 0.42, width: 0.04, y: 0.60)],
        regions: [box(x: 0.21, width: 0.20, y: 0.60)])
    private static let covered = terms("Maria Jensen Hospital", "Hospital", "Anna Marek", "Marek")

    // MARK: - One page

    @Test("A page with a whole term and a part of another keeps the whole term's outcome and words, with the part beside them")
    func bothOnOnePage() {
        let both = Self.page(3, Self.wholeBesideBox.hits + Self.partBesideBox.hits,
                             Self.wholeBesideBox.regions + Self.partBesideBox.regions, Self.covered)
        #expect(both.outcome.page == 3 && both.outcome.bucket == .sensitiveTermOutsideRegions)
        #expect(both.reviewTermTexts == ["Hospital"])
        #expect(both.fragments == [
            TermFragment(termText: "Anna Marek", page: 2, letters: "rek"), TermFragment(termText: "Marek", page: 2, letters: "rek"),
        ])
    }

    @Test("A page with a part alone keeps its outcome and words")
    func partAlone() {
        let part = Self.page(1, Self.partBesideBox.hits, Self.partBesideBox.regions, Self.covered)
        #expect(part.outcome.bucket == .sensitiveTermFragmentBesideRegion && part.reviewTermTexts == ["Anna Marek", "Marek"])
        #expect(part.fragments.map(\.termText) == part.reviewTermTexts && part.fragments.allSatisfy { $0.page == 0 })
    }

    @Test("One place is named once: letters that are a whole term the page already names are no part beside it")
    func onePlaceOnce() {
        // "Hospital" also ends "Maria Jensen Hospital".
        let whole = Self.page(1, Self.wholeBesideBox.hits, Self.wholeBesideBox.regions, Self.covered)
        #expect(whole.outcome.bucket == .sensitiveTermOutsideRegions && whole.reviewTermTexts == ["Hospital"])
        #expect(whole.fragments.isEmpty)
        // With no such term of its own, the same letters are a part, beside
        // the whole term printed further down.
        let lower = Self.hit("Maria Jensen signed", x: 0.10, width: 0.25, y: 0.30)
        let searched = Self.page(1, [Self.hit("Jensen", x: 0.42, width: 0.08, y: 0.80), lower], Self.wholeBesideBox.regions,
                                 Self.terms("Maria Jensen"))
        #expect(searched.reviewTermTexts == ["Maria Jensen"])
        #expect(searched.fragments == [TermFragment(termText: "Maria Jensen", page: 0, letters: "jensen")])
    }

    @Test("A term made of one group again and again, whole beside a box, is no part of itself", arguments: ["555-555-5555", "New York, New York"])
    func repeatedGroup(text: String) {
        for hit in [Self.hit("on file \(text)", x: 0.05, width: 0.15, y: 0.80), Self.hit("\(text) on file", x: 0.42, width: 0.20, y: 0.80)] {
            let page = Self.page(1, [hit], Self.wholeBesideBox.regions, Self.terms(text))
            #expect(page.outcome.bucket == .sensitiveTermOutsideRegions && page.reviewTermTexts == [text])
            #expect(page.fragments.isEmpty, "\(page.fragments)")
        }
    }

    @Test("A term's words on the line below a search's box are a part, with the words read there")
    func acrossALineBreak() {
        let box = Self.box(x: 0.31, width: 0.12, y: 0.60, source: .searchMatch(term: "Marisol Vance-Oduya"))
        let hits = [Self.hit("The claimant is", x: 0.10, width: 0.20, y: 0.60), Self.hit("Vance-Oduya and her counsel.", x: 0.10, width: 0.35, y: 0.575),
                    Self.hit("Marisol Vance-Oduya", x: 0.10, width: 0.25, y: 0.30)]
        let page = Self.page(1, hits, [box], Self.terms("Marisol Vance-Oduya"))
        #expect(page.reviewTermTexts == ["Marisol Vance-Oduya"])
        #expect(page.fragments == [TermFragment(termText: "Marisol Vance-Oduya", page: 0, letters: "vanceoduya")])
    }

    @Test("The words named for a part are the ones of today, in today's order, and the letters are the longest read at each side")
    func lettersRead() {
        let term = SensitiveTerm(text: "Anna Marek")
        func letters(_ text: String, x: CGFloat, width: CGFloat) -> [String] {
            Engine.fragmentLettersBesideRegion(
                text: text, box: CGRect(x: x, y: 0.60, width: width, height: Self.high), term: term,
                pageRegions: Self.partBesideBox.regions).map { String($0) }
        }
        #expect(letters("rek", x: 0.42, width: 0.04) == ["rek"])
        #expect(letters("a Marek signed", x: 0.42, width: 0.15) == ["amarek"])
        #expect(letters("Signed by Anna Ma", x: 0.05, width: 0.15) == ["annama"])
        #expect(letters("Anna Marek", x: 0.42, width: 0.15).isEmpty, "the whole term has no part of itself at either end")
        #expect(letters("rek", x: 0.70, width: 0.04).isEmpty, "no box beside it")
        let hits = Self.partBesideBox.hits + [Self.hit("rek", x: 0.42, width: 0.04, y: 0.60)]
        #expect(Engine.fragmentTermTexts(hits: hits, pageRegions: Self.partBesideBox.regions, sensitiveTerms: Self.covered) == ["Anna Marek", "Marek"])
    }

    // MARK: - Over the pages

    private static func fragments(_ pages: [Engine.PageOCRResult]) -> [TermFragment] {
        let row = Engine.foldLayer2PageOutcomes(
            pages.map(\.outcome), pipelineMode: .secureRasterization, documentHasRegions: true,
            reviewTermsByPage: Dictionary(uniqueKeysWithValues: pages.map { ($0.outcome.page, $0.reviewTermTexts) }))
        return Engine.fragments(of: pages, beside: row.0)
    }

    @Test("A whole term on one page and a part on another: the row carries the part, in page order whatever the order the pages end in")
    func overThePages() {
        let whole = Self.page(1, Self.wholeBesideBox.hits, Self.wholeBesideBox.regions, Self.covered)
        let part = Self.page(2, Self.partBesideBox.hits, Self.partBesideBox.regions, Self.covered)
        let later = Self.page(3, Self.partBesideBox.hits, Self.partBesideBox.regions, Self.terms("Marek"))
        let expected = [("Anna Marek", 1), ("Marek", 1), ("Marek", 2)]
        for order in [[whole, part, later], [later, part, whole]] {
            let read = Self.fragments(order)
            #expect(read.map(\.termText) == expected.map(\.0) && read.map(\.page) == expected.map(\.1), "\(read)")
        }
    }

    @Test("A failed check carries no part, and neither does a check with nothing to review")
    func noneOnOtherRows() {
        let part = Self.page(2, Self.partBesideBox.hits, Self.partBesideBox.regions, Self.covered)
        #expect(!part.fragments.isEmpty)
        #expect(Self.fragments([Engine.PageOCRResult(1, .textInRegionSecureRaster), part]).isEmpty)
        #expect(Self.fragments([Engine.PageOCRResult(1, .clean), Engine.PageOCRResult(2, .unchecked)]).isEmpty)
    }

    // MARK: - What a row shows of them

    private static func row(_ status: VerificationStatus, pages: [Int]? = nil, terms: [String]? = nil, isFragment: Bool = false,
                            fragments: [TermFragment] = []) -> LayerResult {
        LayerResult(name: "Text Recognition of Each Page", symbolName: "eye", status: status, shortDescription: "before", detailDescription: "",
                    pageReferences: pages, durationSeconds: 1, reviewTermTexts: terms, layer: .ocrCheck, reviewIsFragment: isFragment,
                    fragments: fragments)
    }

    private static let maria = TermFragment(termText: "Mar\u{ED}a N\u{FA}\u{F1}ez", page: 1, letters: "nunez")

    @Test("A row shows parts beside a whole term only: a row that is itself about a part shows none of its own twice")
    func shownBesideAWholeTerm() {
        #expect(Self.row(.attention("a"), pages: [0], terms: ["Hospital"], fragments: [Self.maria]).fragmentsBesideWholeTerms == [Self.maria])
        #expect(Self.row(.attention("a"), pages: [1], terms: [Self.maria.termText], isFragment: true, fragments: [Self.maria]).fragmentsBesideWholeTerms.isEmpty)
        #expect(Self.row(.fail("f"), fragments: [Self.maria]).fragmentsBesideWholeTerms.isEmpty)
        #expect(Self.row(.attention("a"), pages: [0], terms: ["Hospital"]).fragmentsBesideWholeTerms.isEmpty)
    }

    // MARK: - The accurate reading's answer

    @Test("The accurate reading names a whole term on another page: the part read before it stays beside it")
    func thePartStaysBesideTheAnswer() {
        let answer = AccentedTerms.Answer(pages: [0], texts: ["Jos\u{E9}"])
        // The row was about the part alone.
        let part = Self.row(.attention("beside"), pages: [1], terms: [Self.maria.termText], isFragment: true, fragments: [Self.maria])
        let after = AccentedTerms.result(part, adding: answer, wholeTerms: [0: ["Jos\u{E9}"]])
        #expect(after.pageReferences == [0] && after.reviewTermTexts == ["Jos\u{E9}"] && !after.reviewIsFragment)
        #expect(after.fragmentsBesideWholeTerms == [Self.maria])
        // The row was about a whole term with the part beside it.
        let both = Self.row(.attention("own"), pages: [2], terms: ["Hospital"], fragments: [Self.maria])
        #expect(AccentedTerms.result(both, adding: answer, wholeTerms: [0: ["Jos\u{E9}"]]).fragmentsBesideWholeTerms == [Self.maria])
        // No answer for a page: the row is as it was, with its parts.
        #expect(AccentedTerms.result(both, adding: AccentedTerms.Answer(unanswered: true)).fragmentsBesideWholeTerms == [Self.maria])
    }

    @Test("The accurate reading names, on the same page, the very word whose letters were read as a part: named once")
    func theSamePlaceOnce() {
        let nunez = "N\u{FA}\u{F1}ez"
        let answer = AccentedTerms.Answer(pages: [1], texts: [nunez])
        let part = Self.row(.attention("beside"), pages: [1], terms: [Self.maria.termText], isFragment: true, fragments: [Self.maria])
        #expect(AccentedTerms.result(part, adding: answer, wholeTerms: [1: [nunez]]).fragmentsBesideWholeTerms.isEmpty)
        // The same word whole on another page says nothing of this one.
        #expect(AccentedTerms.result(part, adding: answer, wholeTerms: [0: [nunez]]).fragmentsBesideWholeTerms == [Self.maria])
    }

    @Test("The whole terms are told by page, from the counts of the terms' own requests")
    func wholeTermsByPage() {
        let pages = [AccentedTermsTests.page(4, [0: ["Maria": 1], 1: ["Jos\u{E9}": 2, "N\u{FA}\u{F1}ez": 0]]),
                     AccentedTermsTests.page(2, [0: [:], 1: [:]])]
        #expect(AccentedTerms.wholeTerms(in: pages, at: 1..<2) == [4: ["Jos\u{E9}"]])
    }
}
