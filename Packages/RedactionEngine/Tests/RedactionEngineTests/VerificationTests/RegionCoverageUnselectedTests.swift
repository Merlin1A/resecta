import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// The coverage check's excuses ask which match a box was placed for. A box
// over a match the user left unselected at the apply was not placed for it,
// so that match speaks for no box: a box over an unticked number that grazes
// the next line's address is not a neighbour's box, and the address's own
// box, drifted, is still caught.

@Suite("Coverage check: a match left unselected speaks for no box", .tags(.search))
struct RegionCoverageUnselectedTests {

    private static func match(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ category: PIICategory,
                              unselected: Bool = false) -> RegionCoverage.PageMatch {
        var match = RegionCoverage.PageMatch(requestIndex: 0, rect: CGRect(x: x, y: y, width: w, height: h), term: category.rawValue)
        match.unselected = unselected
        return match
    }

    private static func box(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ kind: RedactionRegion.PIIKind) -> RedactionRegion {
        RedactionRegion(id: UUID(), normalizedRect: CGRect(x: x, y: y, width: w, height: h), source: .detectedPII(kind: kind))
    }

    /// Two tight lines. Line 1 holds the corrected phone M' and a number only
    /// the uncorrected reading lists (not in the re-run); the box placed for
    /// that number covers the whole line and, with its pad, the top sample
    /// row of line 2's address U. U's own box drifted down onto blank space.
    private static let phoneOnLine1 = (x: CGFloat(0.10), y: CGFloat(0.80), w: CGFloat(0.30), h: CGFloat(0.04))
    private static let addressOnLine2 = (x: CGFloat(0.10), y: CGFloat(0.75), w: CGFloat(0.50), h: CGFloat(0.04))
    private static let lineBox = box(0.08, 0.785, 0.65, 0.058, .phone)
    private static let driftedAddressBox = box(0.10, 0.69, 0.50, 0.04, .address)

    @Test("Tight lines: the box placed for the line's other number covers the unticked phone and grazes the next line's address; the address is a shortfall, and the layer FAILs")
    func tightLinesUntickedPhone() {
        let p = Self.phoneOnLine1, a = Self.addressOnLine2
        let unticked = Self.match(p.x, p.y, p.w, p.h, .phone, unselected: true)
        let address = Self.match(a.x, a.y, a.w, a.h, .address)
        let found = RegionCoverage.pageShortfalls(page: 0, matches: [unticked, address], boxes: [Self.lineBox, Self.driftedAddressBox])
        #expect(found.count == 1, "\(found)")
        #expect(found.first.map { abs($0.coveredFraction - 1.0 / 6.0) < 0.01 } == true, "the address's top row is under the line's box: \(found)")
    }

    @Test("The same lines with the phone ticked: the line's box covers a match placed for, so it is a neighbour's box, as before")
    func tightLinesTickedPhone() {
        let p = Self.phoneOnLine1, a = Self.addressOnLine2
        let ticked = Self.match(p.x, p.y, p.w, p.h, .phone)
        let address = Self.match(a.x, a.y, a.w, a.h, .address)
        #expect(RegionCoverage.pageShortfalls(page: 0, matches: [ticked, address], boxes: [Self.lineBox, Self.driftedAddressBox]).isEmpty)
    }

    /// Two tight lines on a text page, a phone on each.
    static func twoPhoneLines() -> Data {
        let stream = "BT /F1 12 Tf 18 TL 72 700 Td (Home \\(217\\) 555-0100) Tj T* (Cell \\(217\\) 555-0199) Tj ET"
        return buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(stream.utf8.count) >>\nstream\n\(stream)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>"),
        ], rootId: 1)
    }

    @Test("Through the re-run: the unticked first phone, carried on the request, speaks for no box; the box over its line grazing the second phone does not excuse it, and the second phone's drifted box is reported")
    func unselectedResultOnTheRequest() async throws {
        let doc = try #require(PDFDocument(data: Self.twoPhoneLines()))
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.matchedText.contains("0100") }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.matchedText.contains("0199") }, "\(found.map(\.matchedText))")
        let f = first.normalizedRect, s = second.normalizedRect
        try #require(f.minY > s.maxY, "the first line sits above the second")
        // The box over the first line reaches down past its own glyphs onto
        // the second line's top sample row only.
        let reach = s.maxY - s.height * 0.12
        let lineBox = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: min(f.minX, s.minX) - 0.01, y: reach,
                                      width: max(f.maxX, s.maxX) - min(f.minX, s.minX) + 0.02, height: f.maxY + 0.002 - reach),
                                      source: .detectedPII(kind: .phone))
        let drifted = RedactionRegion(id: UUID(), normalizedRect: s.offsetBy(dx: 0, dy: -s.height * 4), source: .detectedPII(kind: .phone))
        func request(deselected: [SearchResult]) -> SearchRecheckRequest {
            SearchRecheckRequest(
                record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions(includeOCR: false)),
                                            foundCount: 2),
                appliedCount: 2, appliedPages: [0], origin: .applied, deselected: deselected)
        }
        let unticked = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request(deselected: [first])],
                                                      regions: [0: [lineBox, drifted]])
        #expect(unticked.shortfalls.count == 1, "the second phone is reported: \(unticked.shortfalls)")
        let ticked = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request(deselected: [])],
                                                    regions: [0: [lineBox, drifted]])
        #expect(ticked.shortfalls.isEmpty, "with the first phone ticked the line's box is a neighbour's, as before: \(ticked.shortfalls)")
    }

    @Test("A box placed for an addition of the uncorrected reading is left out, with no deselection facts (a later apply, a capped run): the box over the unticked phone's line does not excuse the next phone, and its drifted box is reported")
    func boxPlacedForAnAdditionIsLeftOut() async throws {
        let doc = try #require(PDFDocument(data: Self.twoPhoneLines()))
        let mode = SearchMode.piiScan(categories: [.phone], options: SearchOptions(includeOCR: false))
        var found: [SearchResult] = []
        for await r in DocumentSearcher().search(SendablePDFDocument(doc), mode: mode, progress: { _, _ in }) { found.append(r) }
        let first = try #require(found.first { $0.matchedText.contains("0100") }, "\(found.map(\.matchedText))")
        let second = try #require(found.first { $0.matchedText.contains("0199") }, "\(found.map(\.matchedText))")
        let f = first.normalizedRect, s = second.normalizedRect
        let reach = s.maxY - s.height * 0.12
        let lineBox = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: min(f.minX, s.minX) - 0.01, y: reach,
                                      width: max(f.maxX, s.maxX) - min(f.minX, s.minX) + 0.02, height: f.maxY + 0.002 - reach),
                                      source: .detectedPII(kind: .phone))
        let drifted = RedactionRegion(id: UUID(), normalizedRect: s.offsetBy(dx: 0, dy: -s.height * 4), source: .detectedPII(kind: .phone))
        func request(placedForAdditions: Set<UUID>) -> SearchRecheckRequest {
            SearchRecheckRequest(
                record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions(includeOCR: false)),
                                            foundCount: 2),
                appliedCount: 2, appliedPages: [0], origin: .applied, deselected: [], placedForAdditions: placedForAdditions)
        }
        let leftOut = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request(placedForAdditions: [lineBox.id])],
                                                     regions: [0: [lineBox, drifted]])
        #expect(leftOut.shortfalls.count == 1, "the drifted box pairs with a phone no box touches: \(leftOut.shortfalls)")
        let kept = try await RegionCoverage.check(source: SendablePDFDocument(doc), requests: [request(placedForAdditions: [])],
                                                  regions: [0: [lineBox, drifted]])
        #expect(kept.shortfalls.isEmpty, "a box placed for a corrected result is a neighbour's box, as before: \(kept.shortfalls)")
    }

    @Test("An unticked addition of the uncorrected reading is not in the re-run, so it marks none of its matches")
    func unselectedAdditionMarksNothing() {
        let r1 = CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.04)
        var byPage: [Int: [RegionCoverage.PageMatch]] = [0: [.init(requestIndex: 0, rect: r1, term: "Phone")]]
        let read: [(page: Int, index: Int, category: PIICategory?, text: String)] = [(0, 0, .phone, "(208) 555-0147")]
        var addition = SearchResult(pageIndex: 0, normalizedRect: r1, matchedText: "515-555-0181", contextSnippet: "515-555-0181",
                                    source: .ocr(confidence: 0.9), term: "Phone", piiCategory: .phone)
        addition.isUncorrectedReadingAddition = true
        RegionCoverage.markUnselected([addition], read: read, in: &byPage)
        #expect(byPage[0]?.map(\.unselected) == [false], "the line's box over a ticked phone is not read as unticked")
    }

    @Test("Each unselected Scan result marks one re-run match of its page and category: by text first, else by box overlap; another category's or another page's match is not marked")
    func unselectedMarksOneMatchEach() {
        func result(_ page: Int, _ category: PIICategory, _ text: String, _ rect: CGRect) -> SearchResult {
            SearchResult(pageIndex: page, normalizedRect: rect, matchedText: text, contextSnippet: text,
                         source: .ocr(confidence: 0.9), term: category.rawValue, piiCategory: category)
        }
        let r1 = CGRect(x: 0.1, y: 0.5, width: 0.3, height: 0.04), r2 = CGRect(x: 0.1, y: 0.4, width: 0.3, height: 0.04)
        var byPage: [Int: [RegionCoverage.PageMatch]] = [0: [
            .init(requestIndex: 0, rect: r1, term: "Phone"), .init(requestIndex: 0, rect: r2, term: "Phone"),
            .init(requestIndex: 0, rect: r1, term: "Address")]]
        let read: [(page: Int, index: Int, category: PIICategory?, text: String)] = [
            (0, 0, .phone, "(208) 555-0147"), (0, 1, .phone, "(208) 555-0199"), (0, 2, .address, "1 Main St")]
        // Same text as the second phone, the first phone's box: the text wins.
        RegionCoverage.markUnselected([result(0, .phone, "(208) 555-0199", r1)], read: read, in: &byPage)
        #expect(byPage[0]?.map(\.unselected) == [false, true, false])
        // A misread text, the first phone's box: the overlap pairs it; one each.
        RegionCoverage.markUnselected([result(0, .phone, "(2O8) 555-O147", r1), result(1, .phone, "(208) 555-0147", r1)],
                                      read: read, in: &byPage)
        #expect(byPage[0]?.map(\.unselected) == [true, true, false])
    }
}
