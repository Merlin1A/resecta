import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A typed search that ended with no match listed, asked again on the output.
// Nothing of it was applied, so there is no box and no match on the original
// to compare: the row says what the output shows and nothing about a
// comparison that was never owed. Text-layer pages stand for the output.

@Suite("Search Re-check: a search that listed nothing")
struct SearchRecheckListedNothingTests {

    private func document(_ pages: [String]) throws -> SendablePDFDocument {
        SendablePDFDocument(try #require(PDFDocument(data: TestFixtures.textPagesPDF(pages))))
    }

    private func request(_ text: String) throws -> SearchRecheckRequest {
        try #require(SearchRecheckRequest.forSearchThatListedNothing(
            AppliedSearchQuery(kind: .text(text), options: SearchOptions())))
    }

    private func recheck(_ output: SendablePDFDocument, _ requests: [SearchRecheckRequest],
                         regions: [Int: [RedactionRegion]] = [:], notLookedFor: WordsNotLookedFor = WordsNotLookedFor(),
                         source: SendablePDFDocument?) async -> LayerResult {
        let n = output.document.pageCount
        return await VerificationEngine().runLayer(
            .searchRecheck, outputDocument: output, sourcePageCount: n, regions: regions,
            sensitiveTerms: [], pipelineMode: .secureRasterization,
            filterDigests: Array(repeating: nil, count: n),
            perPageModes: Array(repeating: .secureRasterization, count: n),
            appliedSearches: requests, notLookedFor: notLookedFor, sourceDocument: source)
    }

    @Test("The word is on the output: needs review, its page, and no word of a comparison")
    func wordOnTheOutput() async throws {
        let result = await recheck(
            try document(["nothing here", "signed by Dunmore"]), [try request("Dunmore")],
            source: try document(["nothing here", "signed by Dunnore"]))
        #expect(TestFixtures.message(of: result.status) == "Re-ran 1 search — 1 match remains on page 2", "\(result.status)")
        #expect(result.status.isAttention)
        #expect(result.pageReferences == [1])
        #expect(result.couldNotVerifyPart == nil, "\(result.couldNotVerifyPart ?? "")")
        let line = try #require(result.queryLines?.first)
        #expect(line.label == "\u{201C}Dunmore\u{201D}")
        #expect(line.foundCount == 0 && line.appliedCount == 0 && line.remainingCount == 1)
        #expect(line.remainingPages == [1])
    }

    @Test("Two searches readable on different pages: each line has its own pages, the row has both")
    func pagesOfEachSearch() async throws {
        let output = try document(["Delia", "nothing here", "signed by Dunmore", "Delia and Delia"])
        let result = await recheck(output, [TestFixtures.textRequest("Delia"), try request("Dunmore")], source: output)
        #expect(result.queryLines?.map(\.remainingPages) == [[0, 3], [2]])
        #expect(result.queryLines?.map(\.remainingCount) == [3, 1])
    }

    /// An applied search in this state could not be verified ("compared
    /// nothing"); this one owes no comparison.
    @Test("The word is nowhere on the output: passed, beside boxes drawn by hand")
    func wordNowhere() async throws {
        let hand = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.05), source: .manual)
        let page = try document(["Statement of account"])
        let result = await recheck(page, [try request("Dunmore")], regions: [0: [hand]], source: page)
        #expect(result.status == .pass, "\(result.status)")
        #expect(!result.couldNotVerify)
        #expect(result.shortDescription == "Re-ran 1 search on the output — no remaining matches in the text the app can read.")
    }

    @Test("The original cannot be read: nothing of this search is left unchecked, and an applied search still says so")
    func originalNotReadable() async throws {
        let output = try document(["Statement of account"])
        let alone = await recheck(output, [try request("Dunmore")], source: nil)
        #expect(alone.status == .pass, "\(alone.status)")
        #expect(!alone.couldNotVerify)
        let beside = await recheck(output, [TestFixtures.textRequest("Delia"), try request("Dunmore")], source: nil)
        #expect(beside.status.isWarn && beside.couldNotVerify, "\(beside.status)")
        #expect(TestFixtures.message(of: beside.status) == "Re-ran 2 searches; \(SearchRecheck.coverageNotRunClause)")
    }

    /// Search was not given this page (`SendablePDFDocument.pagesNotRead`), so
    /// that it listed nothing there says nothing about the page.
    @Test("One page of the original was not read: the row names it and is not passed, though the word is nowhere on the output")
    func onePageNotRead() async throws {
        let output = try document(["Statement of account", "nothing here"])
        let source = SendablePDFDocument(output.document, pagesNotRead: [1])
        let result = await recheck(output, [try request("Dunmore")], source: source)
        #expect(result.status.isWarn && result.couldNotVerify, "\(result.status)")
        #expect(TestFixtures.message(of: result.status) == "Re-ran 1 search; \(SearchRecheck.coverageUnreadClause([1]))")
        #expect(result.pageReferences == [1])
    }

    /// A pattern keeps its accents, so on a page recognition reads as
    /// "Garcia" the pattern "García" counts nothing: the name may stand there.
    @Test("A pattern with an accented letter that found nothing is not passed on a page read without the accent; one without is")
    func patternWithAnAccent() async throws {
        let page = try document(["signed by Garcia"])
        func row(_ pattern: String) async throws -> LayerResult {
            let request = try #require(SearchRecheckRequest.forSearchThatListedNothing(
                AppliedSearchQuery(kind: .regex(pattern), options: SearchOptions())))
            return await recheck(page, [request], notLookedFor: WordsNotLookedFor(patterns: [[pattern]]), source: page)
        }
        let accented = try await row("García")
        #expect(accented.queryLines?.first?.remainingCount == 0, "the page does not hold the word as the pattern spells it")
        #expect(accented.status.isWarn && accented.couldNotVerify, "\(accented.status)")
        #expect(TestFixtures.message(of: accented.status) == "Re-ran 1 search; could not check it: this check cannot read some of its letters")
        let plain = try await row("Dunmore")
        #expect(plain.status == .pass && !plain.couldNotVerify, "\(plain.status)")
    }

    private static let kinds: [(AppliedSearchQuery.Kind, Bool)] = [
        (.text("Dunmore"), true), (.text("  Fox "), true), (.text("Jo"), false),
        (.text("   "), false), (.text("\u{738B}\u{82B3}"), true), (.regex("[0-9]"), true),
        (.multiTerm(["Delia", "Fox"]), true), (.multiTerm(["Delia", "Jo"]), false), (.multiTerm([]), false),
        (.piiScan(categories: [.ssn]), false),
    ]

    @Test("Which searches are asked again: a text under the floor and a Scan are not", arguments: kinds)
    func whichAreAsked(kind: AppliedSearchQuery.Kind, asked: Bool) {
        let request = SearchRecheckRequest.forSearchThatListedNothing(
            AppliedSearchQuery(kind: kind, options: SearchOptions()))
        #expect((request != nil) == asked, "\(kind)")
        if let request {
            #expect(request.origin == .listedNothing && request.appliedCount == 0 && request.appliedPages.isEmpty)
            #expect(SearchRecheck.isOwnRequest(request))
        }
    }
}
