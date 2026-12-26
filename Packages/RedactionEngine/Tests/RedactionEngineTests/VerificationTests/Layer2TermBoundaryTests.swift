import Testing
import Foundation
import CoreGraphics
@testable import RedactionEngine

// Layer-2 OCR-side term-matching boundary discipline.
// The per-term boundary flag the byte layers already honor
// (`SensitiveTermAutomaton.tokenFilteredMatches`) applies to the OCR gate
// too, via the String-space mirror `containsTerm`: a boundary-required name
// term cannot substring-match inside an unrelated word read off a raster
// (the "POS inside Deposits" class), while a standalone occurrence still
// raises the term signals. Bare-string terms keep substring semantics.

@Suite("Layer 2 term boundary discipline")
struct Layer2TermBoundaryTests {
    private static func region(_ r: CGRect) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: r, source: .manual)
    }

    private static func hit(_ text: String, box: CGRect) -> VerificationEngine.OCRHit {
        VerificationEngine.OCRHit(box: box, wordBoxes: [], text: text, confidence: 0.9)
    }

    // Region in the bottom-right; hits placed top-left sit fully outside it.
    private static let pageRegion = region(CGRect(x: 0.6, y: 0.05, width: 0.3, height: 0.2))
    private static let outsideBox = CGRect(x: 0.05, y: 0.7, width: 0.4, height: 0.05)
    private static let insideBox = CGRect(x: 0.65, y: 0.10, width: 0.2, height: 0.1)

    @Test("containsTerm boundary matrix")
    func containsTermMatrix() {
        let pos = SensitiveTerm(text: "POS", requiresTokenBoundary: true)
        // Embedded in an alphanumeric run — no match, any case.
        #expect(!VerificationEngine.containsTerm("Deposits and Other Credits", pos))
        #expect(!VerificationEngine.containsTerm("a deposit has posted", pos))
        #expect(!VerificationEngine.containsTerm("REPOS", pos))
        #expect(!VerificationEngine.containsTerm("POS1", pos))
        // Bounded occurrences — whitespace, punctuation, text edges, non-ASCII.
        #expect(VerificationEngine.containsTerm("POS PURCHASE PARKVIEW", pos))
        #expect(VerificationEngine.containsTerm("pos purchase", pos))
        #expect(VerificationEngine.containsTerm("POS", pos))
        #expect(VerificationEngine.containsTerm("(POS)", pos))
        #expect(VerificationEngine.containsTerm("éPOS", pos))
        // A later bounded occurrence is found past an embedded one.
        #expect(VerificationEngine.containsTerm("Deposits POS", pos))
        // Substring terms keep the pre-model semantics.
        let phone = SensitiveTerm(text: "800-555-0199")
        #expect(VerificationEngine.containsTerm("call 1-800-555-0199 now", phone))
    }

    // MARK: - A space read after a hyphen (KI-60)

    /// "123- 45- 6789" is how text recognition read "123-45-6789" on an
    /// exported page.
    @Test("a number matches with a space read after its hyphens, in the line or in the term")
    func spaceAfterAHyphen() {
        let readings = ["123-45-6789", "123- 45- 6789", "123- 45-6789", "123-45- 6789"]
        for bounded in [true, false] {
            for reading in readings {
                for printed in readings {
                    #expect(VerificationEngine.containsTerm("SSN \(reading) on file", SensitiveTerm(text: printed, requiresTokenBoundary: bounded)),
                            "\(printed) in \(reading), boundary \(bounded)")
                }
            }
        }
        let dashed = SensitiveTerm(text: "123\u{2013}45\u{2013}6789", requiresTokenBoundary: true)
        #expect(VerificationEngine.containsTerm("123\u{2013} 45\u{2013} 6789", dashed))
    }

    /// A space before a hyphen parts two numbers: amounts below zero in a row,
    /// or the two ends of a range.
    @Test("a space before a hyphen is kept, so two numbers never read as one")
    func spaceBeforeAHyphenIsKept() {
        for bounded in [true, false] {
            for reading in ["-123 -45 -6789", "123 -45 -6789", "123-45 - 6789", "123 - 45 - 6789", "123 - 45- 6789"] {
                #expect(!VerificationEngine.containsTerm("row \(reading) end", SensitiveTerm(text: "123-45-6789", requiresTokenBoundary: bounded)),
                        "\(reading), boundary \(bounded)")
            }
        }
        #expect(!VerificationEngine.containsTerm("pages 5 - 60", SensitiveTerm(text: "5-6")))
        #expect(!VerificationEngine.containsTerm("05/01/2026 - 08/31/2026", SensitiveTerm(text: "2026-08")))
    }

    @Test("closing the space after a hyphen makes no other text match, and takes no match away")
    func spaceAfterAHyphenAndNothingElse() {
        let number = SensitiveTerm(text: "123-45-6789", requiresTokenBoundary: true)
        for other in ["9123- 45- 6789", "123- 45- 67890", "123- 45- 678", "123 45 6789", "123-  45-6789", "123- 45- 6788"] {
            #expect(!VerificationEngine.containsTerm(other, number), "\(other)")
        }
        // Only between two digits: a hyphen beside a letter keeps its space.
        #expect(!VerificationEngine.containsTerm("Unit B- 12", SensitiveTerm(text: "B-12", requiresTokenBoundary: true)))
        // A term the line holds as it was read, with no number of its own to close.
        #expect(VerificationEngine.containsTerm("Suite 45- 6", SensitiveTerm(text: "Suite 45-")))
    }

    @Test("the spaced number is reported outside every box, and Failed inside one")
    func spaceAfterAHyphenOnThePage() {
        let terms = [SensitiveTerm(text: "123-45-6789", requiresTokenBoundary: true)]
        func page(_ box: CGRect) -> VerificationEngine.PageOCRFinding {
            VerificationEngine.classifyPageOCR(
                hits: [Self.hit("123- 45- 6789", box: box)], pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        }
        #expect(page(Self.outsideBox) == .sensitiveTermOutsideRegions)
        #expect(page(Self.insideBox) == .sensitiveTermInRegion)
        #expect(VerificationEngine.outsideRegionTermTexts(
            hits: [Self.hit("123- 45- 6789", box: Self.outsideBox)], pageRegions: [Self.pageRegion], sensitiveTerms: terms) == ["123-45-6789"])
    }

    // MARK: - One word, as the page stores it and as recognition reads it

    /// The line as text recognition reads it, and the words under a box as
    /// the page's text holds them. A reader sees one and the same word.
    static let sameWord: [(line: String, stored: String)] = [
        ("Signed by O'Brien today", "O\u{2019}Brien"),
        ("Signed by O\u{2019}Brien today", "O'Brien"),
        ("Call 208-555-0147 now", "208\u{2013}555\u{2013}0147"),
        ("ID 123-45-6789 here", "123\u{2011}45\u{2011}6789"),
        ("ID 123-45-6789 here", "123\u{2010}45\u{2010}6789"),
        ("Johanson attended", "Johan\u{00AD}son"),
        ("Johanson attended", "Johan\u{200B}son"),
        ("paid to Jane Doe", "Jane  Doe"),
        // A match over a line break is stored with the break; a second copy can stand on one line.
        ("paid to Jane Doe", "Jane\nDoe"),
        ("ID 123-45-6789 here", "123-45-\n6789"),
        // The dash and the space recognition adds after it, together.
        ("Call 208- 555- 0147", "208\u{2013}555\u{2013}0147"),
    ]

    @Test("A word stored with a curly apostrophe, a long dash or a mark no reader sees is matched on the line that shows it", arguments: sameWord)
    func storedFormIsMatched(line: String, stored: String) {
        #expect(VerificationEngine.containsTerm(line, SensitiveTerm(text: stored, requiresTokenBoundary: true)),
                "\(stored.debugDescription) on \(line.debugDescription)")
    }

    @Test("Such a word is reported outside every box, and Failed inside one")
    func storedFormOnThePage() {
        let terms = [SensitiveTerm(text: "O\u{2019}Brien", requiresTokenBoundary: true)]
        func page(_ box: CGRect) -> VerificationEngine.PageOCRFinding {
            VerificationEngine.classifyPageOCR(
                hits: [Self.hit("Signed by O'Brien today", box: box)], pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        }
        #expect(page(Self.outsideBox) == .sensitiveTermOutsideRegions)
        #expect(page(Self.insideBox) == .sensitiveTermInRegion)
    }

    /// Lines that hold another word or number than the stored one, and must
    /// stay quiet however the forms above come to be matched.
    static let otherWord: [(line: String, stored: String)] = [
        // Accents tell names apart.
        ("Jose attended", "Jos\u{00E9}"),
        // A space before a hyphen parts two numbers.
        ("Balance 100 -25 due", "100-25"),
        ("O'Briens attended", "O\u{2019}Brien"),
        ("Deposits", "POS"),
        ("ref 512-345", "12\u{2013}34"),
        ("ID 1123-45-6789 here", "123\u{2011}45\u{2011}6789"),
        ("Balance 100 -25 due", "100\u{2013}25"),
        // Two spaces after a hyphen are a gap between two numbers.
        ("ID 123-  45-6789 here", "123\u{2011}45\u{2011}6789"),
        // A box over a lone dash: a term with no letter or digit in it.
        ("a - b", "\u{2013}"),
    ]

    @Test("Another name, another number, a part of a word and a lone dash are not matched", arguments: otherWord)
    func otherWordIsNotMatched(line: String, stored: String) {
        #expect(!VerificationEngine.containsTerm(line, SensitiveTerm(text: stored, requiresTokenBoundary: true)),
                "\(stored.debugDescription) on \(line.debugDescription)")
    }

    /// One row for each step of the form: joined letters, capitals, a soft
    /// hyphen where a line ends, a tab, a no-break space, a curly quote, a
    /// long dash, and a hyphen where a line ends.
    static let forms: [(text: String, form: String)] = [
        ("Gri\u{FB03}n", "griffin"),
        ("JANE Doe", "jane doe"),
        ("Johan\u{00AD}\nson", "johanson"),
        ("Jane\tDoe", "jane doe"),
        ("Jane\u{00A0} Doe", "jane doe"),
        ("O\u{2019}Brien", "o'brien"),
        ("208\u{2013}555", "208-555"),
        ("123-45-\n6789", "123-45-6789"),
        ("Jos\u{00E9}", "jos\u{00E9}"),
    ]

    /// The check takes the steps by itself. Search's side is asked with its
    /// options as they come, so a changed default turns this red.
    @Test("The form the check compares is the one typed Search compares, step by step")
    func searchFormIsWhatSearchCompares() {
        let options = SearchOptions()
        for (text, form) in Self.forms {
            #expect(VerificationEngine.searchForm(text) == form, "\(text.debugDescription)")
        }
        for text in Self.forms.map(\.text) + (Self.sameWord + Self.otherWord).flatMap({ [$0.line, $0.stored] }) {
            let search = SearchCore.preparedQuery(normalized: SearchCore.normalizedText(text, options: options), options: options)
            #expect(VerificationEngine.searchForm(text) == search, "\(text.debugDescription)")
        }
    }

    /// The rule skips Search's form for a plain line and a plain term. That
    /// is right only while the form changes nothing in them but the case.
    @Test("Search's form of a plain text is the text in lower case, for every pair of characters")
    func plainTextIsItsOwnSearchForm() {
        let characters = (UInt8(0x20)...0x7E).map { String(UnicodeScalar($0)) }
        var pairs = 0
        for first in characters {
            for second in characters where first + second != "  " {
                let text = "a" + first + second + "1"
                if !VerificationEngine.isPlain(text) || VerificationEngine.searchForm(text) != text.lowercased() {
                    Issue.record("\(text.debugDescription)")
                }
                pairs += 1
            }
        }
        #expect(pairs == 95 * 95 - 1)
        for text in ["Jane  Doe", "Jane\tDoe", "O\u{2019}Brien", "Johan\u{00AD}son", "Jos\u{00E9}"] {
            #expect(!VerificationEngine.isPlain(text), "\(text.debugDescription)")
        }
    }

    @Test("out-of-region embedded match stays quiet; standalone still signals")
    func outOfRegion_boundaryGate() {
        let terms = [SensitiveTerm(text: "POS", requiresTokenBoundary: true)]

        let embedded = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("Deposits and Other Credits", box: Self.outsideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        #expect(embedded == .textOutsideRegionsOnly,
                "an embedded case-variant must not raise the term-outside signal — got \(embedded)")

        let standalone = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("POS PURCHASE PARKVIEW CINEMA", box: Self.outsideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        #expect(standalone == .sensitiveTermOutsideRegions,
                "a bounded occurrence keeps the term-outside signal — got \(standalone)")
    }

    @Test("in-region FAIL arm honors the boundary too")
    func inRegion_boundaryGate() {
        let terms = [SensitiveTerm(text: "POS", requiresTokenBoundary: true)]

        let embedded = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("Deposits", box: Self.insideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        #expect(embedded == .textInRegion,
                "embedded case-variant in-region stays the generic in-region signal — got \(embedded)")

        let standalone = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("POS", box: Self.insideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: terms)
        #expect(standalone == .sensitiveTermInRegion,
                "a bounded in-region occurrence still FAILs — got \(standalone)")
    }

    @Test("[String] compatibility overload keeps substring semantics")
    func stringOverload_substringSemantics() {
        let legacy = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("Deposits and Other Credits", box: Self.outsideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: ["POS"])
        #expect(legacy == .sensitiveTermOutsideRegions,
                "bare-string terms keep the pre-model substring behavior — got \(legacy)")
    }

    @Test("A manual-captured token (boundary-required): an OCR word embedding it stays quiet; the standalone word signals")
    func manualCapturedToken_boundaryGate() {
        let captured = [SensitiveTerm(text: "Smith", requiresTokenBoundary: true)]
        let embedded = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("Smithsonian Institution", box: Self.outsideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: captured)
        #expect(embedded == .textOutsideRegionsOnly, "got \(embedded)")
        let standalone = VerificationEngine.classifyPageOCR(
            hits: [Self.hit("Dr Smith attended", box: Self.outsideBox)],
            pageRegions: [Self.pageRegion], sensitiveTerms: captured)
        #expect(standalone != .textOutsideRegionsOnly, "got \(standalone)")
    }
}
