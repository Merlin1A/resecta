import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

/// Over the G8 corpus, each document laid out as a text-layer page: a
/// never-flag term takes away only the boxes of its own text. Both scans
/// gate with the balanced preset's cutoffs, as the app's Scan does. Scan
/// once with no terms; then, for each text that scan listed, set that text
/// as a never-flag term and scan again. The characters held to it are those
/// of the document's own personal values (the corpus labels each one), so
/// the margin a box takes past its text does not count. Such a character
/// boxed by the first scan may go unboxed in the second only when every
/// first-scan result covering it is one the term drops (the matcher's own
/// rule) and it lies in such a result's own text, or when it lies in a place
/// that spells the term and in no covering result's own text.
///
/// An address listed beside the Name of its own state's code ("MI") shares that
/// Name's box, which is as wide as it is only because the two matches overlap.
/// With the address as the term the Name keeps its own two letters, and the
/// address's text goes unboxed as asked. So a character in the own text of such
/// an added result may go unboxed when the term drops that result and every
/// other result covering it has its own text elsewhere. Those pairs are
/// counted apart.
///
/// Where the system's name model is not installed, the Scan lists no state's
/// code as a Name on these pages, where macOS lists one on some of them. With
/// no such Name no address is listed beside one, so there the test asks for
/// no pair counted apart, and for the cause as well: no Name that reads a
/// state's code.
///
/// One loss is counted apart and does not fail: a character covered in the
/// first scan only by results the term drops, outside their own text, that
/// lies in the own text of a match a scan with the cutoffs off lists and the
/// gated scan does not. A match the term's match beat in the overlap step
/// then stands alone, as if the term's match had never been read, and below
/// its cutoff it is not listed.
@Suite("A never-flag term unboxes only its own text, over the G8 corpus")
struct ScanNeverFlagCorpusTests {
    struct Corpus: Decodable { let documents: [Doc] }
    struct Doc: Decodable { let id: String; let text: String; let pii_spans: [Span] }
    struct Span: Decodable { let value: String }

    /// The pairs (document, term) whose first scan boxes characters that lie
    /// outside the covering results' own text and are covered only by
    /// results the term drops: an overlap group whose loser reaches past its
    /// winner. Below this count the check has too little to hold; it is
    /// about half the count read at the base.
    static let atRiskPairsFloor = 150

    /// The documents the bundled corpus holds.
    static let documentCount = 1100

    /// The cutoff's class as measured on this corpus: 2 pairs in 2 documents,
    /// 8 characters, one of them foia_000031's plate under the term «LOH»
    /// («3888»). It is a known limit; a change that widens it fails here.
    static let belowCutoffPairsCeiling = 2, belowCutoffDocsCeiling = 2, belowCutoffCharactersCeiling = 8

    /// The pairs counted apart because the term is an added result beside its
    /// state's Name, as measured on this corpus: 9 addresses, one to a
    /// document. A change that widens the class fails here.
    static let addedBesidePairsCeiling = 9

    /// The two-letter codes of the 50 states and DC.
    static let stateCodes: Set<String> = [
        "AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA", "HI", "ID", "IL", "IN", "IA", "KS", "KY",
        "LA", "ME", "MD", "MA", "MI", "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY", "NC", "ND",
        "OH", "OK", "OR", "PA", "RI", "SC", "SD", "TN", "TX", "UT", "VT", "VA", "WA", "WV", "WI", "WY", "DC",
    ]

    /// A listed Name whose whole text is a state's code ("MI").
    static func readsAStateCode(_ hit: SearchResult) -> Bool {
        hit.piiCategory == .name && stateCodes.contains(hit.matchedText.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Whether the Scan runs where the system's name model is not installed,
    /// where it lists no state's code as a Name on this corpus.
    static var listsNoStateCodeName: Bool { !PIIDetector.isNameNERAvailable() }

    /// The balanced preset's cutoffs, from the engine's bundle: the vector the
    /// app's Scan sets for that preset.
    static func balanced() throws -> PresetThresholdVector {
        let bundle = PresetThresholdBundle.loadFromEngineBundle()
        try #require(bundle.status == .calibrated, "the calibrated cutoffs, not the built-in defaults")
        return try #require(bundle.presets[.balanced], "the balanced preset's cutoffs are bundled")
    }

    static let size = 10, leading = 14, top = 750, bottom = 30, width = 76

    /// WinAnsi codes for the corpus's letters outside ASCII.
    static let winAnsi: [Character: String] = [
        "Á": "\\301", "á": "\\341", "è": "\\350", "é": "\\351", "í": "\\355",
        "ñ": "\\361", "ó": "\\363", "ô": "\\364", "ú": "\\372", "—": "\\227",
    ]

    static func corpus() throws -> [Doc] {
        let found = try #require(G8BaselineHarnessTests.baselineCorpusURL(), "g8_corpus.json not bundled")
        try #require(!found.overridden, "the bundled corpus, not one named by the environment")
        return try JSONDecoder().decode(Corpus.self, from: Data(contentsOf: found.url)).documents
    }

    /// The document's lines, each wrapped at a space to at most `width`
    /// characters so it stays on the page.
    static func lines(_ text: String) -> [String] {
        var out: [String] = []
        for raw in text.components(separatedBy: "\n") {
            var line = ""
            for word in raw.split(separator: " ", omittingEmptySubsequences: false).map(String.init) {
                if line.isEmpty {
                    line = word
                } else if line.count + 1 + word.count <= width {
                    line += " " + word
                } else {
                    out.append(line)
                    line = word
                }
            }
            out.append(line)
        }
        return out
    }

    static func escaped(_ line: String) throws -> String {
        var out = ""
        for c in line {
            if c == "(" || c == ")" || c == "\\" {
                out += "\\" + String(c)
            } else if let code = winAnsi[c] {
                out += code
            } else {
                try #require(c.isASCII, "a letter the page's encoding has no code for: \(c)")
                out.append(c)
            }
        }
        return out
    }

    static func page(_ doc: Doc) throws -> String {
        let lines = Self.lines(doc.text)
        try #require(top - leading * (lines.count - 1) >= bottom, "\(doc.id): \(lines.count) lines run off the page")
        return try lines.enumerated().filter { !$0.element.isEmpty }.map { i, line in
            "BT /F1 \(size) Tf 72 \(top - leading * i) Td (\(try escaped(line))) Tj ET"
        }.joined(separator: "\n")
    }

    static func scan(_ doc: PDFDocument, terms: UserTermsIndex?, cutoffs: PresetThresholdVector?) async -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setUserTerms(terms)
        await searcher.setThresholdVector(cutoffs)
        var options = SearchOptions()
        options.includeOCR = false
        var hits: [SearchResult] = []
        for await r in searcher.search(SendablePDFDocument(doc), mode: .piiScan(categories: Set(PIICategory.allCases), options: options),
                                       progress: { _, _ in }) {
            hits.append(r)
        }
        return hits
    }

    static func neverFlag(_ text: String) -> UserTermsIndex {
        UserTermsIndex(matcher: .compile(alwaysFlag: [], neverFlag: [UserTerm(pattern: text, isRegex: false)]))
    }

    static func drops(_ terms: UserTermsIndex, _ hit: SearchResult) -> Bool {
        if case .neverFlag = terms.decision(for: hit.matchedText, category: hit.piiCategory) { return true }
        return false
    }

    /// The page's characters that draw something: their index in the page's
    /// text and the centre of their bounds.
    struct Glyph { let index: Int; let centre: CGPoint }

    /// The bounds of the page-text character at `index`, through a selection
    /// of that one character: the page's text and its places share one
    /// indexing there, line breaks included.
    static func bounds(_ index: Int, page: PDFPage) -> CGRect {
        page.selection(for: NSRange(location: index, length: 1))?.bounds(for: page) ?? .null
    }

    static func glyphs(_ page: PDFPage) -> [Glyph] {
        let text = (page.string ?? "") as NSString
        var out: [Glyph] = []
        for i in 0..<text.length {
            guard let scalar = Unicode.Scalar(text.character(at: i)),
                  !CharacterSet.whitespacesAndNewlines.contains(scalar) else { continue }
            let b = bounds(i, page: page)
            guard !b.isNull, b.width > 0, b.height > 0 else { continue }
            out.append(Glyph(index: i, centre: CGPoint(x: b.midX, y: b.midY)))
        }
        return out
    }

    /// A result by its text and its box, to tell one scan's results in another.
    static func key(_ hit: SearchResult) -> String { "\(hit.matchedText)|\(hit.normalizedRect)" }

    static func box(_ hit: SearchResult) -> CGRect { ContentGlyphRouteTests.points(hit.normalizedRect) }

    /// The page-text indices of a hit's own text: each place the page's
    /// letters and digits spell the hit's letters and digits (so a line break
    /// or the ", " an assembled address joins with does not matter) and that
    /// the hit's box reaches.
    static func ownText(_ hit: SearchResult, page: PDFPage, glyphs: [Glyph]) -> Set<Int> {
        let centres = Dictionary(uniqueKeysWithValues: glyphs.map { ($0.index, $0.centre) })
        let b = box(hit)
        var own: Set<Int> = []
        for span in spans(of: hit.matchedText, page: page) where span.contains(where: { centres[$0].map(b.contains) ?? false }) {
            own.formUnion(span)
        }
        return own
    }

    /// Each place the page's letters and digits spell `text`'s letters and
    /// digits, as a range of page-text indices.
    static func spans(of matched: String, page: PDFPage) -> [ClosedRange<Int>] {
        let text = (page.string ?? "") as NSString
        let spelled: [(index: Int, unit: unichar)] = (0..<text.length).compactMap { i in
            let u = text.character(at: i)
            guard let s = Unicode.Scalar(u), CharacterSet.alphanumerics.contains(s) else { return nil }
            return (index: i, unit: u)
        }
        let want = Array(matched.utf16).filter { Unicode.Scalar($0).map(CharacterSet.alphanumerics.contains) ?? false }
        guard !want.isEmpty, want.count <= spelled.count else { return [] }
        var out: [ClosedRange<Int>] = []
        for start in 0...(spelled.count - want.count) where spelled[start].unit == want[0] {
            guard (0..<want.count).allSatisfy({ spelled[start + $0].unit == want[$0] }) else { continue }
            out.append(spelled[start].index...spelled[start + want.count - 1].index)
        }
        return out
    }

    /// The page's characters at these indices, in page order.
    static func letters(_ indices: [Int], page: PDFPage) -> String {
        let s = (page.string ?? "") as NSString
        return indices.sorted().map { String(UnicodeScalar(s.character(at: $0)).map(Character.init) ?? "?") }.joined()
    }

    struct Tally {
        var seconds = 0, docs = 0, results = 0, unplaced = 0, pairs = 0, termIgnoredPairs = 0
        var atRiskPairs = 0, violatingPairs = 0, termTextCharacters = 0
        var besidePairs = 0, stateCodeNames = 0
        var belowPairs = 0, belowCharacters = 0, belowWholeValues = 0
        var largestBelow = (count: 0, place: "none")
        var atRiskDocs: Set<String> = [], violatingDocs: Set<String> = [], belowDocs: Set<String> = []
        var shown: [String] = [], unplacedShown: [String] = [], ignoredShown: [String] = [], wholeShown: [String] = [], belowShown: [String] = []
        var line: String {
            "never-flag corpus: seconds=\(seconds) docs=\(docs) results=\(results) unplaced=\(unplaced) pairs=\(pairs) "
                + "term-ignored-pairs=\(termIgnoredPairs) at-risk-pairs=\(atRiskPairs) at-risk-docs=\(atRiskDocs.count) "
                + "floor=\(atRiskPairsFloor) violating-pairs=\(violatingPairs) violating-docs=\(violatingDocs.count) "
                + "term-text-characters=\(termTextCharacters) added-beside-pairs=\(besidePairs) state-code-names=\(stateCodeNames) below-cutoff-pairs=\(belowPairs) below-cutoff-docs=\(belowDocs.count) "
                + "below-cutoff-characters=\(belowCharacters) below-cutoff-whole-values=\(belowWholeValues) "
                + "below-cutoff-largest=\(largestBelow.count) at \(largestBelow.place)"
        }
    }

    @Test("Each text Scan lists, set as a never-flag term, unboxes only that text")
    func neverFlagUnboxesOnlyItsOwnText() async throws {
        let clock = ContinuousClock(), start = clock.now
        let cutoffs = try Self.balanced()
        var tally = Tally()
        for doc in try Self.corpus() {
            let pdf = try ContentGlyphWalkTests.document(try Self.page(doc))
            let page = try #require(pdf.page(at: 0))
            let glyphs = Self.glyphs(page)
            let centres = Dictionary(uniqueKeysWithValues: glyphs.map { ($0.index, $0.centre) })
            let values = doc.pii_spans.flatMap { Self.spans(of: $0.value, page: page) }
            let personal = Set(values.flatMap { $0 })
            let listed = await Self.scan(pdf, terms: nil, cutoffs: cutoffs).filter { $0.pageIndex == 0 }
            let first = listed.filter(\.hasBox)
            tally.docs += 1
            tally.stateCodeNames += listed.filter(Self.readsAStateCode).count
            // Each first-scan result's own text lies in its own box: the
            // characters' places and the boxes agree, or nothing below holds.
            for hit in first {
                tally.results += 1
                if Self.ownText(hit, page: page, glyphs: glyphs).isEmpty {
                    tally.unplaced += 1
                    if tally.unplacedShown.count < 5 { tally.unplacedShown.append("\(doc.id) «\(hit.matchedText)»") }
                }
            }
            let covering: [Int: [Int]] = Dictionary(uniqueKeysWithValues: glyphs.filter { personal.contains($0.index) }.compactMap { g in
                let hits = first.indices.filter { Self.box(first[$0]).contains(g.centre) }
                return hits.isEmpty ? nil : (g.index, hits)
            })
            var own: [Int: Set<Int>] = [:]
            for i in Set(covering.values.flatMap { $0 }) { own[i] = Self.ownText(first[i], page: page, glyphs: glyphs) }
            for text in Set(first.map(\.matchedText)).sorted() {
                tally.pairs += 1
                let terms = Self.neverFlag(text)
                let second = await Self.scan(pdf, terms: terms, cutoffs: cutoffs).filter { $0.pageIndex == 0 && $0.hasBox }
                // The term took effect: the second scan lists none of its matches.
                if second.contains(where: { Self.drops(terms, $0) }) {
                    tally.termIgnoredPairs += 1
                    if tally.ignoredShown.count < 5 { tally.ignoredShown.append("\(doc.id) «\(text)»") }
                }
                let boxedAfter = Set(glyphs.filter { g in second.contains { Self.box($0).contains(g.centre) } }.map(\.index))
                let termText = Set(Self.spans(of: text, page: page).flatMap { $0 })
                var atRisk = false, besideText = false, widened: [Int] = [], lost: [Int] = []
                for (index, hits) in covering {
                    let allDropped = hits.allSatisfy { Self.drops(terms, first[$0]) }
                    let inOwnText = hits.contains { own[$0]?.contains(index) ?? false }
                    if allDropped && !inOwnText { atRisk = true }
                    guard !boxedAfter.contains(index), !(allDropped && inOwnText) else { continue }
                    let holders = hits.filter { own[$0]?.contains(index) ?? false }
                    if !holders.isEmpty && holders.allSatisfy({ first[$0].isAddedBeside && Self.drops(terms, first[$0]) }) {
                        besideText = true
                    } else if !inOwnText && termText.contains(index) {
                        tally.termTextCharacters += 1
                    } else if allDropped {
                        widened.append(index)
                    } else {
                        lost.append(index)
                    }
                }
                // A loss under the term's widened box alone is the cutoff's
                // only when it lies in the own text of a match the cutoffs-off
                // scan lists and the gated scan does not; any other such loss
                // is a fault.
                var below: [Int] = []
                if !widened.isEmpty {
                    let open = await Self.scan(pdf, terms: terms, cutoffs: nil).filter { $0.pageIndex == 0 && $0.hasBox }
                    let listed = Set(second.map(Self.key))
                    let gatedOut = open.filter { !listed.contains(Self.key($0)) }.map { Self.ownText($0, page: page, glyphs: glyphs) }
                    for index in widened {
                        if gatedOut.contains(where: { $0.contains(index) }) {
                            below.append(index)
                        } else {
                            lost.append(index)
                        }
                    }
                }
                if atRisk { tally.atRiskPairs += 1; tally.atRiskDocs.insert(doc.id) }
                if besideText { tally.besidePairs += 1 }
                if !below.isEmpty {
                    tally.belowPairs += 1
                    tally.belowDocs.insert(doc.id)
                    tally.belowCharacters += below.count
                    let gone = Set(below)
                    // A personal value counts as whole when none of its drawn characters
                    // is boxed after and one of them is the cutoff's.
                    for place in values where place.allSatisfy({ centres[$0] == nil || !boxedAfter.contains($0) }) && place.contains(where: gone.contains) {
                        tally.belowWholeValues += 1
                        if tally.wholeShown.count < 5 { tally.wholeShown.append("\(doc.id) term «\(text)»: «\(Self.letters(Array(place).filter { centres[$0] != nil }, page: page))»") }
                    }
                    if tally.belowShown.count < 5 { tally.belowShown.append("\(doc.id) term «\(text)» («\(Self.letters(below, page: page))»)") }
                    if below.count > tally.largestBelow.count {
                        tally.largestBelow = (below.count, "\(doc.id) term «\(text)» («\(Self.letters(below, page: page))»)")
                    }
                }
                if !lost.isEmpty {
                    tally.violatingPairs += 1
                    tally.violatingDocs.insert(doc.id)
                    if tally.shown.count < 5 {
                        tally.shown.append("\(doc.id) term \(text.debugDescription): \(lost.count) characters unboxed (\(Self.letters(lost, page: page)))")
                    }
                }
            }
        }
        tally.seconds = Int((clock.now - start) / .seconds(1))
        print(tally.line)
        if !tally.belowShown.isEmpty { print("never-flag corpus: below-cutoff pairs: \(tally.belowShown.joined(separator: "; "))") }
        if !tally.wholeShown.isEmpty { print("never-flag corpus: below-cutoff whole values: \(tally.wholeShown.joined(separator: "; "))") }
        #expect(tally.docs == Self.documentCount, "the corpus's documents, each laid out: \(tally.line)")
        #expect(tally.unplaced == 0, "results whose own text is not in their box: \(tally.unplacedShown.joined(separator: "; "))")
        #expect(tally.termIgnoredPairs == 0, "a term whose match the second scan still lists: \(tally.ignoredShown.joined(separator: "; "))")
        #expect(tally.atRiskPairs >= Self.atRiskPairsFloor, "too few pairs for the check to hold: \(tally.line)")
        if Self.listsNoStateCodeName {
            #expect(tally.stateCodeNames == 0, "a Name that reads a state's code, listed where none was: \(tally.line)")
            #expect(tally.besidePairs == 0, "an address listed beside its state's Name, where no such Name is listed: \(tally.line)")
        } else {
            #expect(tally.besidePairs > 0, "no address listed beside its state's Name was set as a term: \(tally.line)")
        }
        #expect(tally.besidePairs <= Self.addedBesidePairsCeiling,
                "more than \(Self.addedBesidePairsCeiling) added results unboxed beside a result the term keeps: \(tally.line)")
        #expect(tally.violatingPairs == 0, "\(tally.line); first: \(tally.shown.joined(separator: "; "))")
        #expect(tally.belowPairs <= Self.belowCutoffPairsCeiling && tally.belowDocs.count <= Self.belowCutoffDocsCeiling
                    && tally.belowCharacters <= Self.belowCutoffCharactersCeiling,
                "the cutoff's class grew past 2 pairs in 2 documents, 8 characters (foia_000031 «LOH» «3888» and one more): \(tally.line); now: \(tally.belowShown.joined(separator: "; "))")
    }
}
