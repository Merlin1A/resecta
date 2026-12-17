import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A search whose terms must all match lists a page only when every term is on
// it. On a page it listed, the re-check asks for each term by itself, so one
// left printed is reported though the others are covered. On any other page it
// asks as the search did: that page may hold one term alone, which the person's
// search never listed.

@Suite("Search Re-check: a search for all its terms", .tags(.search))
struct SearchRecheckAllTermsTests {

    private static let terms = ["Delia", "Hartwell"]

    private static func output(_ pages: [String]) throws -> SendablePDFDocument {
        SendablePDFDocument(try #require(PDFDocument(data: TestFixtures.textPagesPDF(pages))))
    }

    private static func request(all: Bool = true, listed: Set<Int>) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: AppliedSearchQuery(kind: .multiTerm(terms), options: SearchOptions(multiTermConjunction: all)),
                foundCount: 4, listedPages: listed),
            appliedCount: 1, appliedPages: [0])
    }

    private static func counts(_ pages: [String], listed: Set<Int>) async throws -> [Int] {
        try await OutputRecheck().observe(outputDocument: try output(pages), requests: [request(listed: listed)])
            .map { $0.counts[0]?.remaining ?? -1 }
    }

    @Test("A listed page is asked for each term by itself; any other page for all of them together")
    func eachTermOnListedPages() async throws {
        let pages = [
            "Delia alone",                  // listed, the other term covered
            "Delia and Hartwell together",  // listed, nothing applied
            "Delia alone",                  // never held both: not listed
            "Delia and Hartwell together",  // not listed (a page the search could not read)
        ]
        #expect(try await Self.counts(pages, listed: [0, 1]) == [1, 2, 0, 2])
        let row = await TestFixtures.recheck(try Self.output(pages), requests: [Self.request(listed: [0, 1])])
        #expect(row.status == .attention(""), "\(row.status)")
        #expect(row.pageReferences == [0, 1, 3])
        #expect(row.queryLines?.first?.perTerm?.map(\.remaining) == [3, 2])
    }

    @Test("With every term covered on the listed pages, a page with one term alone does not hold the row back")
    func oneTermElsewhereIsNotReported() async throws {
        let row = await TestFixtures.recheck(
            try Self.output(["Nothing here", "Delia alone"]), requests: [Self.request(listed: [0])])
        #expect(row.queryLines?.first?.remainingCount == 0)
    }

    /// Every Apply in the app names the pages; a record made without them is
    /// asked as the search asked.
    @Test("A record that names no page is asked for all the terms together on every page")
    func noListedPages() async throws {
        #expect(try await Self.counts(["Delia and Hartwell together", "Delia alone"], listed: []) == [2, 0])
    }

    @Test("A search for any of its terms asks for each on every page, listed or not")
    func anyTermIsAskedEverywhere() async throws {
        let row = await TestFixtures.recheck(try Self.output(["Delia alone"]), requests: [Self.request(all: false, listed: [])])
        #expect(row.queryLines?.first?.remainingCount == 1)
    }

    @Test("Two runs of one search joined list what either listed")
    func joinedAccounts() {
        var first = SearchAccount(pageCount: 3), second = SearchAccount(pageCount: 3)
        first.recordListed(page: 0)
        second.recordListed(page: 2)
        #expect(SearchAccount.joined([first, second])?.listedPages == [0, 2])
    }
}
