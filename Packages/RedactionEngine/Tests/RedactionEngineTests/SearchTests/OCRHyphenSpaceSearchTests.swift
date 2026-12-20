import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Text recognition can put a space on each side of a hyphen inside a number
// ("502 - 19-7438" for "502-19-7438"). A typed number matches its line all the
// same, boxed on all the words the number was read as, and the export covers
// all of its print. The seeded rows run on recognised lines as Vision reads
// them; the last two tests read a drawn page through Vision itself.

@Suite("OCR literal search: a number read with spaces beside its hyphens", .tags(.search), .serialized)
struct OCRHyphenSpaceSearchTests {
    typealias Seeded = OCRConfusableSearchTests

    static let reads: [(line: String, typed: String, words: ClosedRange<Int>)] = [
        ("SSN 502 - 19-7438 on file", "502-19-7438", 1...3),
        ("SSN 502-19 - 7438 on file", "502-19-7438", 1...3),
        ("SSN 502 - 19 - 7438 on file", "502-19-7438", 1...5),
        ("SSN 502- 19 - 7438 on file", "502-19-7438", 1...4),
        ("Call 1-800 - 555 - 0199 now", "1-800-555-0199", 1...5),
        ("EIN 93 - 1048271, 2025", "93-1048271", 1...3),
    ]

    @Test("The typed number is found once, shown as typed, and boxed on every word it was read as", arguments: reads)
    func typedNumberIsFound(line: String, typed: String, words: ClosedRange<Int>) async throws {
        let read = Seeded.line(line)
        let (doc, hits) = try await Seeded.results([read], Seeded.text(typed))
        let page = try #require(doc.page(at: 0))
        #expect(hits.count == 1, "\(hits.map(\.matchedText))")
        #expect(hits.first?.matchedText == typed)
        #expect(Seeded.same(hits.first?.normalizedRect, Seeded.wordsBox(read, words, page: page)),
                "\(String(describing: hits.first?.normalizedRect))")
    }

    @Test("A term of a Multi-term search is found the same way, any term or every term", arguments: [false, true])
    func multiTerm(every: Bool) async throws {
        var options = SearchOptions(includeOCR: true)
        options.multiTermConjunction = every
        let lines = [Seeded.line("Delia Hartwell", y: 0.7), Seeded.line("SSN 502 - 19 - 7438", y: 0.6)]
        let (_, hits) = try await Seeded.results(lines, .multiTerm(["Delia", "502-19-7438"], options: options))
        #expect(hits.map(\.term) == ["Delia", "502-19-7438"], "\(hits.map(\.matchedText))")
    }

    @Test("A number read as it is printed is listed once, and a term inside one part of a spaced number once", arguments: [
        ("SSN 502-19-7438 on file", "502-19-7438"), ("SSN 502 - 19 - 7438 on file", "7438"),
        ("SSN 502 - 19 - 7438 on file", "502 - 19 - 7438"),
    ])
    func listedOnce(line: String, typed: String) async throws {
        let (_, hits) = try await Seeded.results([Seeded.line(line)], Seeded.text(typed))
        #expect(hits.count == 1, "\(hits.map(\.matchedText))")
    }

    @Test("Other spaces stay: beside a letter, in a run of two, at a line's end, and between numbers with no hyphen", arguments: [
        (["Unit B - 12 rear"], "B-12"), (["Ref 502  -  19 a"], "502-19"), (["Ref 502 19 a"], "502-19"),
        (["Ref 502", "- 19 a"], "502-19"),
    ])
    func otherSpacesStay(lines: [String], typed: String) async throws {
        let read = lines.enumerated().map { Seeded.line($1, y: 0.6 - 0.03 * CGFloat($0)) }
        let (_, hits) = try await Seeded.results(read, Seeded.text(typed))
        #expect(hits.isEmpty, "\(hits.map(\.matchedText))")
    }

    // MARK: - Read by Vision from a drawn page

    // A letter page scanned at 300 dots an inch, the number in an 11 pt
    // typewriter face: iOS 27's fast reading breaks it at its wide spaces,
    // so only the careful reading holds it whole.
    static let printed = "970 - 85 - 6042", typed = "970-85-6042"
    static let size = CGSize(width: 612, height: 792), pixels = CGSize(width: 2550, height: 3300)
    static let origin = CGPoint(x: 625, y: 2200)

    static func line(_ text: String, face: String = "CourierNewPSMT") -> CTLine {
        let font = CTFontCreateWithName(face as CFString, 46, nil)
        return CTLineCreateWithAttributedString(NSAttributedString(
            string: text, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
    }

    /// The page; `whole` adds a line above with the number as it is typed, which every reading holds.
    static func page(whole: Bool = false) async throws -> (PDFDocument, URL) {
        let ctx = try #require(createBitmapContext(width: Int(pixels.width), height: Int(pixels.height)))
        ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: pixels))
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.textMatrix = .identity
        for (row, text) in ["Schedule of records", "Entered by the clerk", printed, "Page one of one"].enumerated() {
            ctx.textPosition = CGPoint(x: origin.x, y: origin.y + CGFloat(2 - row) * 110)
            CTLineDraw(line(text), ctx)
        }
        if whole {
            ctx.textPosition = CGPoint(x: origin.x, y: origin.y + 500)
            CTLineDraw(line("Number on file " + typed, face: "Helvetica"), ctx)
        }
        return try await TestFixtures.imagePagesPDF([try #require(ctx.makeImage())], size: size)
    }

    /// The printed ink of the number on the drawn page, in its pixels.
    static func numberInk() -> CGRect {
        CTLineGetBoundsWithOptions(line(printed), .useGlyphPathBounds).offsetBy(dx: origin.x, dy: origin.y)
    }

    static func typedHits(_ doc: PDFDocument) async -> [SearchResult] {
        var out: [SearchResult] = []
        for await hit in DocumentSearcher().search(SendablePDFDocument(doc), mode: Seeded.text(typed), progress: { _, _ in }) {
            out.append(hit)
        }
        return out
    }

    @Test("Exported with the box the typed number gets, no pixel of its print is left uncovered", .timeLimit(.minutes(2)))
    func exportCoversTheWholeNumber() async throws {
        let (doc, url) = try await Self.page()
        defer { try? FileManager.default.removeItem(at: url) }
        let hits = await Self.typedHits(doc)
        try #require(!hits.isEmpty, "the typed number is found on the page")
        let boxes = hits.map { RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: $0.term)) }
        let pages = VerificationCorpusRunnerTests.buildPages(
            doc: doc, effectiveMode: .secureRasterization, regionsByPage: [0: boxes], textLayerStatus: [0: .none], hasHiddenOCG: false)
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("hyphen-spaces-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: out) }
        _ = try await ProductionPageLoop.runRedaction(pages: pages, outputURL: out)
        let written = try #require(PDFDocument(url: out))
        func picture(_ doc: PDFDocument) throws -> CGImage {
            let page = try #require(doc.page(at: 0)?.pageRef)
            let ctx = try #require(createBitmapContext(width: Int(Self.pixels.width), height: Int(Self.pixels.height)))
            ctx.setFillColor(red: 1, green: 1, blue: 1, alpha: 1)
            ctx.fill(CGRect(origin: .zero, size: Self.pixels))
            ctx.scaleBy(x: Self.pixels.width / Self.size.width, y: Self.pixels.height / Self.size.height)
            ctx.drawPDFPage(page)
            return try #require(ctx.makeImage())
        }
        let ink = Self.numberInk()
        #expect(DefaultBandNetTests.unpainted(ink, in: try picture(doc)) > 1000, "the original shows paper between the digits there")
        let bare = DefaultBandNetTests.unpainted(ink, in: try picture(written))
        #expect(bare == 0, "\(bare) pixels of the number's place are not filled")
    }

    @Test("The Search Re-check lists the number while it is printed; the coverage check reports a box short of it and leaves an unticked one out", .timeLimit(.minutes(2)))
    func theChecksReadItToo() async throws {
        let (doc, url) = try await Self.page()
        defer { try? FileManager.default.removeItem(at: url) }
        let request = TestFixtures.textRequest(Self.typed)
        let left = await TestFixtures.recheck(SendablePDFDocument(doc), requests: [request])
        #expect(left.status == .attention(""), "the box was deleted, so the number is still printed: \(left.status)")
        #expect(left.queryLines?.first?.remainingCount == 1, "\(String(describing: left.queryLines?.first?.remainingCount))")
        let rect = try #require(await Self.typedHits(doc).first).normalizedRect
        func shortfalls(_ box: CGRect, _ source: RedactionRegion.Source) async throws -> Int {
            try await RegionCoverage.check(
                source: SendablePDFDocument(doc), requests: [request],
                regions: [0: [RedactionRegion(id: UUID(), normalizedRect: box, source: source)]]).shortfalls.count
        }
        let half = CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height)
        #expect(try await shortfalls(half, .searchMatch(term: Self.typed)) == 1)
        #expect(try await shortfalls(rect, .searchMatch(term: Self.typed)) == 0)
        #expect(try await shortfalls(CGRect(x: 0.1, y: 0.1, width: 0.1, height: 0.02), .manual) == 0, "unticked: no box is its")
    }
}
