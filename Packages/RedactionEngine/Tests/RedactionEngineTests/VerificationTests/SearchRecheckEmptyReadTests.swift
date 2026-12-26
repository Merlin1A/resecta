import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A page of the output on which recognition returned no line. A search that
// listed no match is answered by the pages alone, so silence on such a page
// may not be said as "looked, and it is not there" while the page shows print.
// Recognition's empty answer is handed in; whether it gives one for a page
// with print differs by system version.

@Suite("Search Re-check: a page recognition read nothing on")
struct SearchRecheckEmptyReadTests {

    /// One page with one line of text at the top left.
    private static func page() throws -> SendablePDFDocument {
        SendablePDFDocument(try #require(PDFDocument(data: TestFixtures.textPagesPDF(["Dunmore"]))))
    }

    private static func box(_ rect: CGRect) -> [Int: [RedactionRegion]] {
        [0: [RedactionRegion(id: UUID(), normalizedRect: rect, source: .manual)]]
    }

    /// Over the whole line, and over a blank part of the page.
    private static let overTheLine = box(CGRect(x: 0.10, y: 0.84, width: 0.40, height: 0.08))
    private static let elsewhere = box(CGRect(x: 0.10, y: 0.20, width: 0.40, height: 0.08))

    private static func recheck(_ requests: [SearchRecheckRequest], regions: [Int: [RedactionRegion]],
                                readAsEmpty: Bool = true) async throws -> SearchRecheck.Outcome {
        let page = try page()
        let none = RecheckObservation.Count(remaining: 0, hitCap: false, perTerm: [:])
        let seen = RecheckObservation(
            pageIndex: 0, route: .ocr, regexTimedOut: false,
            counts: Dictionary(uniqueKeysWithValues: requests.indices.map { ($0, none) }), readAsEmpty: readAsEmpty)
        return try await SearchRecheck().run(
            outputDocument: page, requests: requests, observations: [seen], sourceDocument: page, regions: regions)
    }

    private static func listedNothing() throws -> SearchRecheckRequest {
        try #require(SearchRecheckRequest.forSearchThatListedNothing(
            AppliedSearchQuery(kind: .text("Hartwell"), options: SearchOptions())))
    }

    @Test("The page shows print: it could not be checked, and the row does not pass")
    func printLeft() async throws {
        for regions in [[:], Self.elsewhere] {
            let outcome = try await Self.recheck([try Self.listedNothing()], regions: regions)
            #expect(TestFixtures.message(of: outcome.status) == "Re-ran 1 search; 1 page could not be checked: 1",
                    "\(outcome.status)")
            #expect(outcome.status.isWarn)
        }
    }

    @Test("Its only line is under a box: there is nothing to read, and the row passes")
    func lineCovered() async throws {
        let outcome = try await Self.recheck([try Self.listedNothing()], regions: Self.overTheLine)
        #expect(outcome.status == .pass, "\(outcome.status)")
    }

    @Test("A page that was read is not looked at again, and a run of applied searches alone keeps its row")
    func otherRunsKeepTheirRow() async throws {
        let read = try await Self.recheck([try Self.listedNothing()], regions: [:], readAsEmpty: false)
        #expect(read.status == .pass, "\(read.status)")
        let applied = try await Self.recheck([TestFixtures.textRequest("Hartwell")], regions: [:])
        #expect(TestFixtures.message(of: applied.status) == "Re-ran 1 search; \(SearchRecheck.coverageNoSearchMatchClause)")
    }

    @Test("Print is told from paper: a blank page has none, a grey line has, and a page that is not there counts as having some")
    func whatCountsAsPrint() throws {
        func shows(_ gray: CGFloat?, outside boxes: [CGRect] = []) throws -> Bool {
            var box = CGRect(x: 0, y: 0, width: 200, height: 100)
            let data = NSMutableData()
            let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
            let context = try #require(CGContext(consumer: consumer, mediaBox: &box, nil))
            context.beginPDFPage(nil)
            if let gray {
                context.setFillColor(gray: gray, alpha: 1)
                context.fill(CGRect(x: 20, y: 40, width: 60, height: 4))
            }
            context.endPDFPage()
            context.closePDF()
            let document = try #require(PDFDocument(data: data as Data))
            let page = try #require(document.page(at: 0))
            return OutputRecheck.showsPrint(on: page, outside: boxes)
        }
        #expect(try !shows(nil))
        #expect(try shows(0.6))
        #expect(try !shows(0, outside: [CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.04)]))
        #expect(try shows(0, outside: [CGRect(x: 0.6, y: 0.4, width: 0.3, height: 0.04)]))
        #expect(OutputRecheck.showsPrint(on: nil, outside: []))
    }

    @Test("The pass over the output says which page read as empty: a blank picture did, a page with text of its own did not")
    func passSaysReadAsEmpty() async throws {
        let blank = try TestFixtures.renderedTextImage(" ", width: 600, height: 750, fontSize: 40)
        let (document, url) = try await TestFixtures.imagePagesPDF([blank], size: CGSize(width: 600, height: 750))
        defer { try? FileManager.default.removeItem(at: url) }
        let request = try Self.listedNothing()
        let empty = try await OutputRecheck().observe(outputDocument: SendablePDFDocument(document), requests: [request])
        #expect(empty.map(\.readAsEmpty) == [true])
        #expect(empty.first?.restricted(to: [0]).readAsEmpty == true)
        let text = try await OutputRecheck().observe(outputDocument: try Self.page(), requests: [request])
        #expect(text.map(\.readAsEmpty) == [false])
    }
}
