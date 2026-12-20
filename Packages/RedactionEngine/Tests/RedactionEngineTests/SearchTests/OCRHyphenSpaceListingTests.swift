import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// How a match found only with the spaces beside a hyphen closed is listed:
// beside the results the search always gave, which keep their rows, boxes,
// order and limit, and only where they do not wholly cover it.

@Suite("OCR literal search: a match found with the spaces beside a hyphen closed is listed beside the rest", .tags(.search))
struct OCRHyphenSpaceListingTests {
    typealias Seeded = OCRConfusableSearchTests

    // MARK: - The fold

    @Test("The fold closes the space after a hyphen between digits, or the one on each side", arguments: [
        ("502- 19- 7438", "502-19-7438"), ("502 - 19-7438", "502-19-7438"), ("502 - 19 - 7438", "502-19-7438"),
        ("1 - 2- 3 -4", "1-2-3 -4"), ("pages 5 - 60", "pages 5-60"),
    ])
    func folds(read: String, folded: String) {
        #expect(TextNormalizer.foldOCRHyphenSpacesMapped(read).text == folded)
    }

    @Test("Any other space stays", arguments: [
        "502-19-7438", "100 -25", "-123 -45 -6789", "502  - 19", "502 -  19", "B - 12", "12 - B", "502\n- 19", "502 -\n19",
        "05/ 01/1984", "208. 555", "502 \u{2013} 19", "",
    ])
    func keeps(text: String) {
        let (folded, map) = TextNormalizer.foldOCRHyphenSpacesMapped(text)
        #expect(folded == text && map == nil)
    }

    @Test("The map leads each unit of the folded text back to its place in the read text", arguments: [
        "Ref 1 - 2 - 3 call 555 - 0147 now", "502- 19 - 7438", "Iñaki 502 - 19",
    ])
    func mapLeadsBack(text: String) throws {
        let (folded, offsets) = TextNormalizer.foldOCRHyphenSpacesMapped(text)
        let map = try #require(offsets), read = text as NSString, target = folded as NSString
        #expect(map.count == target.length + 1 && map.last == read.length)
        #expect((0..<target.length).allSatisfy { read.character(at: map[$0]) == target.character(at: $0) })
        #expect(zip(map, map.dropFirst()).allSatisfy { $0 < $1 })
    }

    // MARK: - What is listed

    static func search(
        accurate: [OCREngine.TextLine], fast: [OCREngine.TextLine] = [], _ mode: SearchMode, data: Data = TestFixtures.imageOnlyPDF()
    ) async throws -> [SearchResult] {
        let doc = try #require(PDFDocument(data: data))
        let searcher = DocumentSearcher()
        await searcher._testSeedOCRLines(accurate, forPageIndex: 0)
        await searcher._testSeedOCRFastLines(fast, forPageIndex: 0)
        var out: [SearchResult] = []
        for await hit in searcher.search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { out.append(hit) }
        return out
    }

    @Test("Only the match the closed spaces give is marked; it stands in page order among the rest")
    func markedInPageOrder() async throws {
        let hits = try await Self.search(
            accurate: [Seeded.line("A 502-19-7438", y: 0.8), Seeded.line("B 502 - 19 - 7438", y: 0.6), Seeded.line("C 502-19-7438", y: 0.4)],
            Seeded.text("502-19-7438"))
        #expect(hits.map(\.isAddedBeside) == [false, true, false])
        #expect(hits.allSatisfy { !$0.isUncorrectedReadingAddition })
    }

    // iOS 27 lists the first as it always did, so only the second tells there.
    @Test("A space only before a hyphen gives no added match, alone or beside a hyphen with a space on both sides", arguments: [
        ("Balance 100 -25 due", "100-25"), ("Balance 100 -25 - 30 due", "100-25-30"),
    ])
    func spaceBeforeGivesNone(line: String, typed: String) async throws {
        let hits = try await Self.search(accurate: [Seeded.line(line)], Seeded.text(typed))
        #expect(hits.filter(\.isAddedBeside).isEmpty, "\(hits.map(\.matchedText))")
    }

    @Test("The fast reading is matched as it always was: its own spaces on both sides are not closed")
    func fastReadingIsNotClosed() async throws {
        let hits = try await Self.search(
            accurate: [Seeded.line("SSN none")], fast: [Seeded.line("SSN 502 - 19 - 7438")], Seeded.text("502-19-7438"))
        #expect(hits.isEmpty, "\(hits.map(\.matchedText))")
    }

    @Test("Where the fast reading already lists the number, it is listed once, as it was", .enabled(if: DocumentSearcher.readsFastOCRBeside))
    func coveredByTheFastReading() async throws {
        let fast = [Seeded.line("SSN 502-  19-  7438".replacingOccurrences(of: "  ", with: " "))]
        let without = try await Self.search(accurate: [Seeded.line("SSN none")], fast: fast, Seeded.text("502-19-7438"))
        let hits = try await Self.search(accurate: [Seeded.line("SSN 502 - 19-7438")], fast: fast, Seeded.text("502-19-7438"))
        #expect(hits.count == 1 && !(hits.first?.isAddedBeside ?? true), "\(hits.map(\.normalizedRect))")
        #expect(hits.first?.normalizedRect == without.first?.normalizedRect)
    }

    @Test("A number that runs over two lines is listed on both, as one match, when one of them is not covered")
    func overTwoLines() async throws {
        let lines = [Seeded.line("Ref 502 - 19", y: 0.60), Seeded.line("7438 then", y: 0.57)]
        let hits = try await Self.search(accurate: lines, Seeded.text("502-19 7438"))
        #expect(hits.count == 2 && hits.allSatisfy(\.isAddedBeside), "\(hits.map(\.normalizedRect))")
        #expect(hits.first?.occurrenceID != nil && Set(hits.map(\.occurrenceID)).count == 1)
        let first = try #require(hits.first)
        let pageSize = CGSize(width: 612, height: 792)
        func match(_ hit: SearchResult) -> DocumentSearcher.OCRLiteralMatch { .init(result: hit.addedBeside(false), words: hit.normalizedRect) }
        let listed = [SearchResult(pageIndex: 0, normalizedRect: first.normalizedRect, matchedText: "", contextSnippet: "",
                                   source: .ocr(confidence: 1), term: first.term)]
        #expect(DocumentSearcher.addingHyphenClosed(hits.map(match), to: listed, layerRects: [], pageSize: pageSize).filter(\.isAddedBeside).count == 2,
                "one line covered, the other not: both are listed")
        #expect(DocumentSearcher.addingHyphenClosed([match(first)], to: listed, layerRects: [], pageSize: pageSize).filter(\.isAddedBeside).isEmpty)
    }

    static let words = CGRect(x: 0.2, y: 0.5, width: 0.2, height: 0.02)
    /// A name, the rects, and whether they cover `words` (page 1000 pt square, so 0.001 is 1 pt).
    static let covers: [(String, [CGRect], Bool)] = [
        ("nothing", [], false),
        ("the same box", [words], true),
        ("2 pt short at each end", [CGRect(x: 0.202, y: 0.5, width: 0.196, height: 0.02)], true),
        ("3 pt short at the end", [CGRect(x: 0.2, y: 0.5, width: 0.197, height: 0.02)], false),
        ("3 pt short at the start", [CGRect(x: 0.203, y: 0.5, width: 0.197, height: 0.02)], false),
        ("two that meet", [CGRect(x: 0.3, y: 0.5, width: 0.1, height: 0.02), CGRect(x: 0.2, y: 0.5, width: 0.1, height: 0.02)], true),
        ("two with a gap", [CGRect(x: 0.2, y: 0.5, width: 0.09, height: 0.02), CGRect(x: 0.3, y: 0.5, width: 0.1, height: 0.02)], false),
        ("the line above, touching", [CGRect(x: 0.2, y: 0.515, width: 0.2, height: 0.02)], false),
        ("half the height", [CGRect(x: 0.2, y: 0.5, width: 0.2, height: 0.0101)], true),
    ]

    @Test("What covers a match's words: the whole of the line's length within 2 pt, at half its height or more", arguments: covers)
    func coversWords(name: String, rects: [CGRect], covered: Bool) {
        let page = CGSize(width: 1000, height: 1000)
        #expect(DocumentSearcher.coversWords(Self.words, by: rects, pageSize: page) == covered, "\(name)")
        // A sideways scan's line runs up the page.
        func turned(_ r: CGRect) -> CGRect { CGRect(x: r.minY, y: r.minX, width: r.height, height: r.width) }
        #expect(DocumentSearcher.coversWords(turned(Self.words), by: rects.map(turned), pageSize: page) == covered, "\(name), sideways")
    }

    @Test("A match under 4 pt long with nothing over it is not covered")
    func shortMatchIsNotCoveredByNothing() {
        let page = CGSize(width: 1000, height: 1000), short = CGRect(x: 0.2, y: 0.5, width: 0.003, height: 0.002)
        #expect(!DocumentSearcher.coversWords(short, by: [], pageSize: page))
        #expect(!DocumentSearcher.coversWords(short, by: [CGRect(x: 0.6, y: 0.5, width: 0.1, height: 0.02)], pageSize: page))
    }

    // MARK: - A page with a text layer

    @Test("On a page with a text layer over a scan, the number the layer does not hold is listed beside the rest")
    func textLayerPage() async throws {
        let hits = try await Self.search(accurate: [Seeded.line("SSN 123 - 45 - 6789", y: 0.44)], Seeded.text("123-45-6789"),
                                         data: TestFixtures.stampedScanPDF())
        #expect(hits.count == 1 && hits.first?.isAddedBeside == true, "\(hits.map(\.matchedText))")
    }

    @Test("A text-layer result that wholly covers it leaves it out; one that covers part does not, nor part by it and part by the page's own")
    func textLayerCover() {
        func ocr(_ rect: CGRect) -> SearchResult {
            SearchResult(pageIndex: 0, normalizedRect: rect, matchedText: "502-19-7438", contextSnippet: "", source: .ocr(confidence: 1),
                         term: "502-19-7438")
        }
        // Padded by 2 pt, as every recognised result is.
        let closed = DocumentSearcher.OCRLiteralMatch(result: ocr(Self.words.insetBy(dx: -0.002, dy: -0.002)), words: Self.words)
        let start = CGRect(x: 0.2, y: 0.5, width: 0.12, height: 0.02), end = CGRect(x: 0.3, y: 0.5, width: 0.1, height: 0.02)
        func listed(_ layerRects: [CGRect], beside page: [SearchResult] = []) -> [Bool] {
            DocumentSearcher.addingHyphenClosed([closed], to: page, layerRects: layerRects, pageSize: CGSize(width: 1000, height: 1000))
                .map(\.isAddedBeside)
        }
        #expect(listed([Self.words]).isEmpty)
        #expect(listed([start]) == [true])
        #expect(listed([start, end]).isEmpty)
        #expect(listed([start], beside: [ocr(end)]).contains(true), "the merge can still leave the page's own result out")
    }

    /// How far the recognised words reach past the text layer's box at each end, in points, and whether they are listed beside it.
    static let reaches: [(points: CGFloat, listed: Bool)] = [(-1, false), (0.5, false), (1.5, false), (3, true)]
    static let typedModes: [SearchMode] = {
        var every = SearchOptions(includeOCR: true)
        every.multiTermConjunction = true
        return [Seeded.text("123-45-6789"), .multiTerm(["123-45-6789"], options: SearchOptions(includeOCR: true)),
                .multiTerm(["123-45-6789", "SSN"], options: every)]
    }()

    @Test("A number the text layer holds at the same place is listed once, as the layer's, in each way to search typed words; past the layer's box by more than 2 pt it is listed beside it",
          arguments: typedModes, reaches)
    func heldByTheLayer(mode: SearchMode, reach: (points: CGFloat, listed: Bool)) async throws {
        let data = TestFixtures.stampedScanPDF(stamp: "SSN 123-45-6789")
        let layer = try await Self.search(accurate: [], mode, data: data).filter { $0.term == "123-45-6789" }
        let place = try #require(layer.count == 1 ? layer.first?.mergeIdentity : nil, "\(layer.map(\.matchedText))")
        // The same words as recognition reads them there, with spaces beside the hyphens.
        let box = place.insetBy(dx: -reach.points / 612, dy: 0)
        let read = "123 - 45 - 6789", step = box.width / CGFloat(read.utf16.count)
        let words = [(0, 3), (4, 1), (6, 2), (9, 1), (11, 4)].map { start, length in
            OCREngine.WordBox(range: NSRange(location: start, length: length), normalizedRect: CGRect(
                x: box.minX + step * CGFloat(start), y: box.minY, width: step * CGFloat(length), height: box.height))
        }
        let line = OCREngine.TextLine(text: read, normalizedRect: box, confidence: 0.9, wordBoxes: words)
        let hits = try await Self.search(accurate: [line], mode, data: data).filter { $0.term == "123-45-6789" }
        #expect(hits.filter { !$0.isAddedBeside }.map(\.normalizedRect) == layer.map(\.normalizedRect))
        #expect(hits.contains(where: \.isAddedBeside) == reach.listed, "\(hits.map(\.contextSnippet))")
    }

    @Test("The leg typed search shares with Scan keeps a result listed beside the rest that the text layer wholly covers: Scan tells by its words")
    func sharedLegKeepsWhatTheLayerCovers() async throws {
        let doc = try #require(PDFDocument(data: TestFixtures.stampedScanPDF())), page = try #require(doc.page(at: 0))
        let added = SearchResult(pageIndex: 0, normalizedRect: Self.words, matchedText: "502-19-7438", contextSnippet: "",
                                 source: .ocr(confidence: 1), term: "SSN").addedBeside(true)
        let kept = await DocumentSearcher().hybridOCRLeg(page: page, pageIndex: 0, textLayerRects: [Self.words], includeOCR: true) { [added] }
        #expect(kept.map(\.id) == [added.id] && kept.first?.isAddedBeside == true)
    }

    // MARK: - The limit

    @Test("At a limit of two, an added match takes no place: both usual matches after it are listed")
    func addedTakesNoPlace() async throws {
        let lines = [Seeded.line("A 502 - 19-7438", y: 0.8), Seeded.line("B 502-19-7438", y: 0.7),
                     Seeded.line("C 502-19-7438", y: 0.6), Seeded.line("D 502-19-7438", y: 0.5)]
        for mode in [Seeded.text("502-19-7438"), .multiTerm(["502-19-7438"], options: SearchOptions(includeOCR: true))] {
            let hits = try await DocumentSearcher.$resultCapOverride.withValue(2) { try await Self.search(accurate: lines, mode) }
            #expect(hits.map(\.isAddedBeside) == [true, false, false], "\(hits.map(\.contextSnippet))")
        }
    }

    @Test("The capped emission counts matches, each kind under its own limit; past it a new one is dropped")
    func emissionCountsByKind() async {
        func piece(_ text: String, _ occurrence: UUID? = nil, added: Bool = false) -> SearchResult {
            SearchResult(pageIndex: 0, normalizedRect: Self.words, matchedText: text, contextSnippet: text, source: .ocr(confidence: 1),
                         term: "t", occurrenceID: occurrence).addedBeside(added)
        }
        let pair = UUID()
        let page = [piece("a1", pair, added: true), piece("a1", pair, added: true), piece("c1"), piece("a2", added: true),
                    piece("a3", added: true), piece("c2"), piece("c3")]
        let (stream, continuation) = AsyncStream<SearchResult>.makeStream()
        var total = 0, added = 0
        let searcher = DocumentSearcher()
        await DocumentSearcher.$resultCapOverride.withValue(2) {
            await searcher.emitCapped(page, into: continuation, total: &total, added: &added)
        }
        continuation.finish()
        var listed: [String] = []
        for await result in stream { listed.append(result.matchedText) }
        #expect(listed == ["a1", "a1", "c1", "a2", "c2"], "\(listed)")
        #expect(total == 2 && added == 2)
    }

    @Test("The checks count each kind toward its own limit: one usual match and one listed beside it stop neither at a limit of two; one of them does at a limit of one",
          .timeLimit(.minutes(2)))
    func checksCountEachLimitApart() async throws {
        typealias Page = OCRHyphenSpaceSearchTests
        let (doc, url) = try await Page.page(whole: true)
        defer { try? FileManager.default.removeItem(at: url) }
        let hits = await Page.typedHits(doc)
        try #require(hits.map(\.isAddedBeside) == [false, true], "\(hits.map(\.contextSnippet))")
        let request = TestFixtures.textRequest(Page.typed, found: 2, applied: 2)
        let boxes = [0: hits.map { RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: $0.term)) }]
        for (limit, stops) in [(2, false), (1, true)] {
            try await DocumentSearcher.$resultCapOverride.withValue(limit) {
                let row = await TestFixtures.recheck(SendablePDFDocument(doc), requests: [request])
                let said = "\(row.status) \(row.shortDescription) \(row.detailDescription)"
                #expect(said.contains("stopped at") == stops, "at \(limit): \(said)")
                let coverage = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request], regions: boxes)
                #expect(coverage.unreadPages == (stops ? [0] : []), "at \(limit)")
                #expect(coverage.shortfalls.isEmpty && coverage.comparedMatches == 2)
            }
        }
    }

    @Test("Every term wanted: a page kept only for an added match is listed beside the rest, whole; a page always kept is not")
    func everyTermWanted() async throws {
        var options = SearchOptions(includeOCR: true)
        options.multiTermConjunction = true
        let mode = SearchMode.multiTerm(["Delia", "502-19-7438"], options: options)
        let name = Seeded.line("Delia Hartwell", y: 0.8), spaced = Seeded.line("SSN 502 - 19 - 7438", y: 0.7)
        let newPage = try await Self.search(accurate: [name, spaced], mode)
        #expect(newPage.map(\.isAddedBeside) == [true, true])
        let keptPage = try await Self.search(accurate: [name, spaced, Seeded.line("SSN 502-19-7438", y: 0.6)], mode)
        #expect(keptPage.map(\.isAddedBeside) == [false, true, false], "\(keptPage.map(\.contextSnippet))")
    }

    @Test("A result whose box a merge grows keeps its mark")
    func markOutlivesANewBox() {
        let result = SearchResult(pageIndex: 0, normalizedRect: Self.words, matchedText: "", contextSnippet: "", source: .textLayer,
                                  term: "t").addedBeside(true)
        #expect(result.boxed(Self.words.insetBy(dx: -0.01, dy: 0), identity: Self.words).isAddedBeside)
        #expect(result.scanLimit == .addedBeside)
    }
}
