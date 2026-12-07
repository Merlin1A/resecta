import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

/// Over the G8 corpus, each document laid out as a text-layer page: a
/// never-flag term takes away only the boxes of its own text. Scan once with
/// no terms; then, for each text that scan listed, set that text as a
/// never-flag term and scan again. The characters held to it are those of
/// the document's own personal values (the corpus labels each one), so the
/// margin a box takes past its text does not count. Such a character boxed
/// by the first scan may go unboxed in the second only when every first-scan result covering it is
/// one the term drops (the matcher's own rule), and the character lies in
/// that result's own text, not in the part of its box the overlap step
/// widened over a match it beat.
///
/// One loss is counted apart and does not fail: a character whose every
/// first-scan result covering it is not one the term drops, but holds the
/// term's text inside its box. That result's group held a match the term
/// drops; with the term set, that match is left out before the overlap step,
/// so a match it joined to the group may stand alone and, below the
/// threshold, go unlisted. That is the term's match treated as never there.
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

    static func scan(_ doc: PDFDocument, terms: UserTermsIndex?) async -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setUserTerms(terms)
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

    /// Whether a place on the page that spells `text` lies wholly in the
    /// hit's box: its group held a match with that text.
    static func holds(_ hit: SearchResult, _ text: String, page: PDFPage, glyphs: [Glyph]) -> Bool {
        let centres = Dictionary(uniqueKeysWithValues: glyphs.map { ($0.index, $0.centre) })
        let b = box(hit)
        return spans(of: text, page: page).contains { span in
            span.allSatisfy { i in centres[i].map(b.contains) ?? true }
        }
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
        var docs = 0, pairs = 0, atRiskPairs = 0, violatingPairs = 0, joinedPairs = 0, joinedCharacters = 0
        var results = 0, unplaced = 0, unplacedShown: [String] = []
        var largestJoined = (count: 0, place: "none")
        var atRiskDocs: Set<String> = [], violatingDocs: Set<String> = [], joinedDocs: Set<String> = []
        var shown: [String] = []
        var line: String {
            "never-flag corpus: docs=\(docs) results=\(results) unplaced=\(unplaced) pairs=\(pairs) at-risk-pairs=\(atRiskPairs) at-risk-docs=\(atRiskDocs.count) "
                + "floor=\(atRiskPairsFloor) violating-pairs=\(violatingPairs) violating-docs=\(violatingDocs.count) "
                + "joined-through-term-pairs=\(joinedPairs) joined-through-term-docs=\(joinedDocs.count) "
                + "joined-through-term-characters=\(joinedCharacters) joined-through-term-largest=\(largestJoined.count) at \(largestJoined.place)"
        }
    }

    @Test("Each text Scan lists, set as a never-flag term, unboxes only that text")
    func neverFlagUnboxesOnlyItsOwnText() async throws {
        var tally = Tally()
        for doc in try Self.corpus() {
            let pdf = try ContentGlyphWalkTests.document(try Self.page(doc))
            let page = try #require(pdf.page(at: 0))
            let glyphs = Self.glyphs(page)
            let personal = Set(doc.pii_spans.flatMap { Self.spans(of: $0.value, page: page) }.flatMap { $0 })
            let first = await Self.scan(pdf, terms: nil).filter { $0.pageIndex == 0 && $0.hasBox }
            tally.docs += 1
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
                let second = await Self.scan(pdf, terms: terms).filter { $0.pageIndex == 0 && $0.hasBox }
                let boxedAfter = Set(glyphs.filter { g in second.contains { Self.box($0).contains(g.centre) } }.map(\.index))
                var atRisk = false, joined: [Int] = [], lost: [Int] = []
                for (index, hits) in covering {
                    let allDropped = hits.allSatisfy { Self.drops(terms, first[$0]) }
                    let inOwnText = hits.contains { own[$0]?.contains(index) ?? false }
                    if allDropped && !inOwnText { atRisk = true }
                    guard !boxedAfter.contains(index), !(allDropped && inOwnText) else { continue }
                    if hits.allSatisfy({ !Self.drops(terms, first[$0]) && Self.holds(first[$0], text, page: page, glyphs: glyphs) }) {
                        joined.append(index)
                    } else {
                        lost.append(index)
                    }
                }
                if atRisk { tally.atRiskPairs += 1; tally.atRiskDocs.insert(doc.id) }
                if !joined.isEmpty {
                    tally.joinedPairs += 1
                    tally.joinedDocs.insert(doc.id)
                    tally.joinedCharacters += joined.count
                    if joined.count > tally.largestJoined.count {
                        tally.largestJoined = (joined.count, "\(doc.id) term «\(text)» («\(Self.letters(joined, page: page))»)")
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
        print(tally.line)
        #expect(tally.unplaced == 0, "results whose own text is not in their box: \(tally.unplacedShown.joined(separator: "; "))")
        #expect(tally.atRiskPairs >= Self.atRiskPairsFloor, "too few pairs for the check to hold: \(tally.line)")
        #expect(tally.violatingPairs == 0, "\(tally.line); first: \(tally.shown.joined(separator: "; "))")
    }
}
