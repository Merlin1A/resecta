import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The copy Search and Scan read shows each page as the open document does: a
// page that agrees is left alone, a page that differs is set right, and a page
// that cannot be set right is reported as not opened to every reader.
@Suite("The search copy's pages are shown as the open document's", .serialized, .tags(.search))
struct ShownPageCopyTests {

    /// A file with one page per entry: what the page's own dictionary adds,
    /// and its line of print. `tree` is added to the page tree's root.
    static func file(_ pages: [(entries: String, line: String)], tree: String = "") -> Data {
        var objects = [
            "<< /Type /Catalog /Pages 2 0 R >>",
            "<< /Type /Pages /Kids [\(pages.indices.map { "\(4 + 2 * $0) 0 R" }.joined(separator: " "))] /Count \(pages.count) \(tree) >>",
            "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>",
        ]
        for (index, page) in pages.enumerated() {
            let content = "BT /F1 16 Tf 72 600 Td (\(page.line)) Tj ET"
            objects.append("<< /Type /Page /Parent 2 0 R \(page.entries) /Contents \(5 + 2 * index) 0 R /Resources << /Font << /F1 3 0 R >> >> >>")
            objects.append("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream")
        }
        var body = "%PDF-1.6\n", offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(body.utf8.count)
            body += "\(index + 1) 0 obj\n\(object)\nendobj\n"
        }
        let start = body.utf8.count
        body += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
        body += offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        body += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n"
        return Data(body.utf8)
    }

    static let letter = "/MediaBox [0 0 612 792]"
    static let line = "Reviewed by Marisol Vance, SSN 123-45-6789"

    /// PDFKit's write of a document, opened again and not yet compared.
    private static func rewritten(_ document: PDFDocument) throws -> PDFDocument {
        let written = try #require(document.dataRepresentation())
        return try #require(PDFDocument(data: written))
    }

    // MARK: - A page that agrees

    /// Turns written as whole numbers, and page boxes in the forms files use.
    static let agreeing: [(name: String, entries: String, tree: String)] = [
        ("turn 0", letter + " /Rotate 0", ""), ("turn 90", letter + " /Rotate 90", ""),
        ("turn 180", letter + " /Rotate 180", ""), ("turn 270", letter + " /Rotate 270", ""),
        ("turn -90", letter + " /Rotate -90", ""), ("turn 450", letter + " /Rotate 450", ""),
        ("an inherited turn", letter, "/Rotate 90"),
        ("a box in decimals", "/MediaBox [0 0 595.27559 841.88976]", ""),
        ("a crop box in decimals", letter + " /CropBox [10.123456 20.654321 500.987654 700.111111]", ""),
        ("a box off the origin", "/MediaBox [-20 -30 592 762] /Rotate 90", ""),
        ("a box from its other corner", "/MediaBox [612 792 0 0]", ""),
        ("a crop box past the media box", letter + " /CropBox [-50 -50 700 900]", ""),
        ("inherited boxes", "", letter + " /CropBox [36 36 576 756]"),
        ("a unit of 1", letter + " /UserUnit 1.0", ""),
    ]

    @Test("A page the copy already shows alike is left alone", arguments: agreeing.indices)
    func agreeingPageIsLeftAlone(row: Int) throws {
        let (name, entries, tree) = Self.agreeing[row]
        let shown = try #require(PDFDocument(data: Self.file([(entries, Self.line)], tree: tree)))
        let copy = try Self.rewritten(shown)
        let own = try #require(shown.page(at: 0)), page = try #require(copy.page(at: 0))
        print("TURN page box, \(name) | shown \(own.rotation) \(own.bounds(for: .cropBox)), copy \(page.rotation) \(page.bounds(for: .cropBox))")
        var set = 0
        let notRead = ShownPageCopy.showAlike(copy, shown, set: { _, _ in set += 1 })
        #expect(notRead == [], "\(name): read")
        #expect(set == 0, "\(name): nothing is set on the page")
    }

    @Test("No page of the stored sample files is touched")
    func storedFilesAreLeftAlone() throws {
        let files = try #require(Bundle.module.urls(forResourcesWithExtension: "pdf", subdirectory: "TestResources"))
        #expect(files.count >= 6, "the stored files are there: \(files.count)")
        for url in files {
            let shown = try #require(PDFDocument(url: url), "\(url.lastPathComponent)")
            var set = 0
            let copy = try Self.rewritten(shown)
            let notRead = ShownPageCopy.showAlike(copy, shown, set: { _, _ in set += 1 })
            #expect(notRead == [], "\(url.lastPathComponent)")
            #expect(set == 0, "\(url.lastPathComponent)")
        }
    }

    // MARK: - A page that differs

    @Test("Only the page with a decimal turn is set right, its own turn or an inherited one")
    func decimalTurnIsSetRight() throws {
        let three = try #require(PDFDocument(data: Self.file([
            (Self.letter + " /Rotate 90", Self.line), (Self.letter + " /Rotate 90.0", Self.line), (Self.letter, Self.line)])))
        var set: [Int] = []
        let copy = try Self.rewritten(three)
        let notRead = ShownPageCopy.showAlike(copy, three, set: { page, own in
            set.append(copy.index(for: page))
            ShownPageCopy.setAsShown(page, own)
        })
        #expect(notRead == [])
        #expect(set.allSatisfy { $0 == 1 }, "pages set: \(set)")
        let turns = (0..<3).map { copy.page(at: $0)?.rotation }, shownTurns = (0..<3).map { three.page(at: $0)?.rotation }
        #expect(turns == shownTurns)

        // A decimal turn on the page tree, or on a page under a turn it inherits.
        for (own, tree) in [("", "/Rotate 90.0"), (" /Rotate 90.0", "/Rotate 180"), (" /Rotate 0.0", "/Rotate 90")] {
            let shown = try #require(PDFDocument(data: Self.file([(Self.letter + own, Self.line)], tree: tree)))
            let made = try #require(ShownPageCopy.copy(of: SendablePDFDocument(shown)))
            let turn = made.document.page(at: 0)?.rotation, shownTurn = shown.page(at: 0)?.rotation
            print("TURN inherited, page\(own), tree \(tree) | shown \(String(describing: shownTurn)), copy \(String(describing: turn))")
            #expect(made.pagesNotRead.isEmpty, "page\(own), tree \(tree)")
            #expect(turn == shownTurn, "page\(own), tree \(tree)")
        }
    }

    /// Where a search places the page's one "Marisol", as a share of the page.
    private static func place(in document: PDFDocument) async throws -> CGRect {
        var places: [CGRect] = []
        let rows = DocumentSearcher().search(SendablePDFDocument(document), mode: .text("Marisol", options: SearchOptions()), progress: { _, _ in })
        for await row in rows { places.append(row.normalizedRect) }
        try #require(places.count == 1, "one match: \(places)")
        return places[0]
    }

    private static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(abs(a.minX - b.minX), abs(a.minY - b.minY), abs(a.maxX - b.maxX), abs(a.maxY - b.maxY))
    }

    /// Two files made with different whole turns, so the step is asked its
    /// question on every system, whatever PDFKit's own write does.
    @Test("A page with another turn is set as shown, and a match then lies at the same place on both pages",
          arguments: [("", " /Rotate 90"), (" /Rotate 90", ""), (" /Rotate 180", " /Rotate 270")])
    func otherTurnIsSetAsShown(shownTurn: String, copyTurn: String) async throws {
        let shown = try #require(PDFDocument(data: Self.file([(Self.letter + shownTurn, Self.line)])))
        let turned = Self.file([(Self.letter + copyTurn, Self.line)])
        let asItStands = try #require(PDFDocument(data: turned)), copy = try #require(PDFDocument(data: turned))
        let wanted = try await Self.place(in: shown), before = try await Self.place(in: asItStands)
        #expect(Self.gap(before, wanted) > 0.05, "as it stands, the match lies elsewhere: \(before), \(wanted)")

        let notRead = ShownPageCopy.showAlike(copy, shown)
        #expect(notRead == [])
        let page = try #require(copy.page(at: 0)), own = try #require(shown.page(at: 0))
        #expect(page.rotation == own.rotation)
        let drawn = page.pageRef?.rotationAngle, ownDrawn = own.pageRef?.rotationAngle
        #expect(drawn == ownDrawn, "CoreGraphics' turn")
        let after = try await Self.place(in: copy)
        #expect(Self.gap(after, wanted) < 0.002, "\(after), \(wanted)")
    }

    @Test("A page with another crop box is set right in both readings of the box, or it is not read")
    func otherCropBoxIsNeverReadAsItStands() throws {
        let shown = try #require(PDFDocument(data: Self.file([(Self.letter + " /CropBox [36 36 576 756]", Self.line)])))
        let other = try #require(PDFDocument(data: Self.file([(Self.letter, Self.line)])))
        let own = try #require(shown.page(at: 0)), page = try #require(other.page(at: 0))
        #expect(!ShownPageCopy.isShownAlike(page, own), "the two pages differ to begin with")
        let notRead = try #require(ShownPageCopy.showAlike(other, shown))
        let drawn = try #require(page.pageRef).getBoxRect(.cropBox), box = page.bounds(for: .cropBox)
        print("TURN other crop box | not read \(notRead.sorted()), PDFKit \(box), CoreGraphics \(drawn)")
        let wanted = CGRect(x: 36, y: 36, width: 540, height: 720)
        #expect(notRead == [0] || (box == wanted && drawn == wanted), "read with PDFKit \(box), CoreGraphics \(drawn)")
    }

    @Test("A copy with another number of pages is no copy")
    func otherPageCountIsNoCopy() throws {
        let one = try #require(PDFDocument(data: Self.file([(Self.letter, Self.line)])))
        let two = try #require(PDFDocument(data: Self.file([(Self.letter, Self.line), (Self.letter, Self.line)])))
        #expect(ShownPageCopy.showAlike(two, one) == nil)
        #expect(ShownPageCopy.showAlike(one, two) == nil)
    }

    // MARK: - A page that cannot be set right

    /// Two pages with one line each; the copy's first page is turned and stays so.
    private static func firstPageStaysTurned() throws -> (shown: PDFDocument, copy: SendablePDFDocument) {
        let shown = try #require(PDFDocument(data: file([(letter, line), (letter, line)])))
        let copy = try #require(PDFDocument(data: file([(letter + " /Rotate 90", line), (letter, line)])))
        let notRead = try #require(ShownPageCopy.showAlike(copy, shown, set: { _, _ in }))
        #expect(notRead == [0], "the page that still differs is named")
        return (shown, SendablePDFDocument(copy, pagesNotRead: notRead))
    }

    enum Mode: String, CaseIterable, Sendable {
        case text, pattern, terms, everyTerm, scan
        var search: SearchMode {
            var every = SearchOptions()
            every.multiTermConjunction = true
            return switch self {
            case .text: .text("Marisol", options: SearchOptions())
            case .pattern: .regex("Maris[a-z]+", options: SearchOptions())
            case .terms: .multiTerm(["Marisol", "Vance"], options: SearchOptions())
            case .everyTerm: .multiTerm(["Marisol", "Vance"], options: every)
            case .scan: .piiScan(categories: Set(PIICategory.allCases), options: SearchOptions())
            }
        }
    }

    private final class Reports: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [PageSearchCoverage] = []
        func add(_ report: PageSearchCoverage) { lock.withLock { kept.append(report) } }
        var all: [PageSearchCoverage] { lock.withLock { kept } }
    }

    @Test("A page that cannot be set right is reported as not opened, in every kind of search, and the next page is read",
          arguments: Mode.allCases)
    func pageNotReadIsReported(mode: Mode) async throws {
        let (_, copy) = try Self.firstPageStaysTurned()
        let searcher = DocumentSearcher(), reports = Reports()
        await searcher.setPageCoverageSink { reports.add($0) }
        var pages: [Int] = []
        for await row in searcher.search(copy, mode: mode.search, progress: { _, _ in }) { pages.append(row.pageIndex) }
        #expect(!pages.isEmpty && pages.allSatisfy { $0 == 1 }, "rows only from the page that is read: \(pages)")
        #expect(reports.all.filter { $0.pageIndex == 0 }.map(\.route) == [.unopenable], "\(reports.all)")
        #expect(reports.all.contains { $0.pageIndex == 1 && $0.route == .textLayer }, "\(reports.all)")
    }

    @Test("The paint plan gets no read of a page that cannot be set right")
    func pageNotReadGivesNoPageRead() async throws {
        let (_, copy) = try Self.firstPageStaysTurned()
        let reads = await RunRecord.PageRead.reads(of: copy, pages: [0, 1], hasHiddenOCG: false)
        #expect(reads.keys.sorted() == [1])
        #expect(copy.page(at: 0) == nil && copy.page(at: 1) != nil)
    }

    /// What was applied before the export: with a box on both pages, or only on
    /// the second, since the first page lists nothing to box; or nothing at all.
    enum Applied: String, CaseIterable, Sendable {
        case textBoth, scanBoth, textSecond, scanSecond, nothing
        var isText: Bool { self == .textBoth || self == .textSecond }
        var pages: Set<Int> {
            switch self {
            case .textBoth, .scanBoth: [0, 1]
            case .textSecond, .scanSecond: [1]
            case .nothing: []
            }
        }
    }

    @Test("After export, a page that cannot be set right is one that could not be checked, boxed or not, never one that passed",
          arguments: Applied.allCases)
    func pageNotReadIsNotAPass(applied: Applied) async throws {
        let (shown, copy) = try Self.firstPageStaysTurned()
        let everything = AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions())
        let query = applied.isText ? AppliedSearchQuery(kind: .text("Marisol"), options: SearchOptions()) : everything
        // The box covers the page's one line.
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.08, y: 0.74, width: 0.84, height: 0.05),
                                  source: .searchMatch(term: "Marisol"))
        let regions = Dictionary(uniqueKeysWithValues: applied.pages.map { ($0, [box]) })
        let bytes = try #require(shown.dataRepresentation())
        let url = try await TestPipeline.processAndExport(bytes, regions: regions)
        defer { try? FileManager.default.removeItem(at: url) }
        let count = applied.pages.count
        let request = SearchRecheckRequest(
            record: AppliedSearchRecord(query: query, foundCount: count), appliedCount: count, appliedPages: applied.pages,
            origin: applied == .nothing ? .sweep : .applied)
        func recheck(_ source: SendablePDFDocument) async throws -> LayerResult {
            let output = SendablePDFDocument(try #require(PDFDocument(url: url)))
            return await VerificationEngine().runLayer(
                .searchRecheck, outputDocument: output, sourcePageCount: 2, regions: regions, sensitiveTerms: [],
                pipelineMode: .secureRasterization, filterDigests: [nil, nil],
                perPageModes: [.secureRasterization, .secureRasterization],
                appliedSearches: [request], sourceDocument: source)
        }
        let read = try await recheck(SendablePDFDocument(shown)), notRead = try await recheck(copy)
        print("TURN after export, \(applied) | read \(read.status), not read \(notRead.status): \(notRead.shortDescription)")
        #expect(!read.couldNotVerify, "with both pages read the row stands: \(read.status)")
        // A typed search is also run on the exported file, and names the word left there.
        #expect(notRead.couldNotVerify || (applied == .textSecond && notRead.status.isAttention), "\(notRead.status)")
    }
}
