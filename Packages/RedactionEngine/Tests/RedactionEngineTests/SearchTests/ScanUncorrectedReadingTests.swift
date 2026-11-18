import Testing
import Foundation
import CoreGraphics
import PDFKit
@testable import RedactionEngine

// Scan on a recognised page reads each line twice: through the confusable
// correction, as it always has, and as Vision read it. A number written
// only in 0, 1, 5 and 8 after a label of letters ("Call 515-555-0181") is
// turned into letters by the correction ("Call SIS-SSS-OIBI"), and only the
// uncorrected reading lists it. Every result of the corrected reading stays
// as it was; one of the uncorrected reading is added only where none of
// them lies, with the text Vision read.
//
// Privacy rule: test names use locate/match/resolve vocabulary (audit-lint M-1).

@Suite("Scan reads a recognised line as Vision read it too", .tags(.search), .serialized)
struct ScanUncorrectedReadingTests {

    static let categories: Set<PIICategory> = Set(PIICategory.allCases).subtracting([.name])

    static func scanRecognisedLine(
        _ line: String, userTerms: UserTermMatcher? = nil
    ) async -> [SearchResult] {
        guard let doc = PDFDocument(data: TestFixtures.imageOnlyPDF()) else {
            Issue.record("Failed to create PDFDocument")
            return []
        }
        let searcher = DocumentSearcher()
        if let userTerms { await searcher.setUserTerms(UserTermsIndex(matcher: userTerms)) }
        await searcher._testSeedOCRLines(
            [OCREngine.TextLine(text: line,
                                normalizedRect: CGRect(x: 0.1, y: 0.5, width: 0.6, height: 0.05),
                                confidence: 0.9)],
            forPageIndex: 0)
        let stream = searcher.search(
            SendablePDFDocument(doc),
            mode: .piiScan(categories: categories, options: SearchOptions(includeOCR: true)),
            progress: { _, _ in })
        var out: [SearchResult] = []
        for await result in stream { out.append(result) }
        return out
    }

    struct Line: CustomTestStringConvertible, Sendable {
        let text: String
        let found: [String]
        let why: String
        var testDescription: String { text }
    }

    /// Each line, and the text of every result Scan gives on a recognised
    /// page carrying it, in order.
    static let lines: [Line] = [
        Line(text: "Call 515-555-0181", found: ["515-555-0181"],
             why: "corrected to SIS-SSS-OIBI: only the uncorrected reading lists the phone"),
        Line(text: "Phone: 800-555-0100", found: ["800-555-0100"],
             why: "corrected to BOO-SSS-OIOO: only the uncorrected reading lists the phone"),
        Line(text: "SSN 515-50-1855", found: ["515-50-1855"],
             why: "corrected to SIS-SO-IBSS: only the uncorrected reading lists the number"),
        Line(text: "Home Phone: (208) 555-0147", found: ["(208) 555-0147"],
             why: "the correction changes nothing: one reading, as before"),
        Line(text: "DOB 01/05/1988", found: ["01/05/1988"],
             why: "the correction changes nothing: one reading, as before"),
        Line(text: "Phone: 2O8-555-O147", found: ["208-555-0147"],
             why: "only the corrected reading lists it, and keeps its corrected text"),
        Line(text: "Phone 208-555-0147 ext l2", found: ["208-555-0147"],
             why: "both readings list the phone in one place: the corrected result stands alone"),
        Line(text: "Tel 555 0101", found: [],
             why: "neither reading lists a number"),
        Line(text: "Account 1005 0815 1180", found: [],
             why: "neither reading lists a number"),
        Line(text: "Member ID SO5518", found: [],
             why: "neither reading lists a number"),
    ]

    @Test("A recognised line gives the results of both readings, the corrected ones as before",
          arguments: lines)
    func eachLine(_ line: Line) async {
        let results = await Self.scanRecognisedLine(line.text)
        print("[SCAN-READINGS] \(line.text) -> \(results.map { "\($0.matchedText) [\($0.term)]" })")
        #expect(results.map(\.matchedText) == line.found, "\(line.why)")
        for result in results {
            if case .ocr = result.source {} else { Issue.record("not an OCR result: \(result.source)") }
        }
    }

    @Test("A never-flag term suppresses the uncorrected reading's result too")
    func neverFlagHoldsOnBothReadings() async {
        let matcher = UserTermMatcher.compile(
            alwaysFlag: [], neverFlag: [UserTerm(pattern: "515-555-0181", isRegex: false)])
        let results = await Self.scanRecognisedLine("Call 515-555-0181", userTerms: matcher)
        #expect(results.isEmpty, "never-flag: \(results.map(\.matchedText))")
    }

    // MARK: - Verification reads the same way

    @Test("The Detection Sweep lists a 0-1-5-8 phone left on an exported picture page")
    func detectionSweepListsTheNumberOnAPicturePage() async throws {
        let image = try TestFixtures.renderedTextImage("Call 515-555-0181", width: 1200, height: 1500, fontSize: 80)
        let (doc, url) = try await TestFixtures.imagePagesPDF([image], size: CGSize(width: 1200, height: 1500))
        defer { try? FileManager.default.removeItem(at: url) }
        #expect((doc.page(at: 0)?.string ?? "").isEmpty, "the fixture must carry no text layer")
        func scan(_ categories: Set<PIICategory>, origin: SearchRecheckRequest.Origin) -> SearchRecheckRequest {
            SearchRecheckRequest(
                record: AppliedSearchRecord(
                    query: AppliedSearchQuery(kind: .piiScan(categories: categories), options: SearchOptions()),
                    foundCount: origin == .applied ? 1 : 0),
                appliedCount: origin == .applied ? 1 : 0, appliedPages: origin == .applied ? [0] : [],
                origin: origin)
        }
        let outcome = try await DetectionSweep().run(
            outputDocument: SendablePDFDocument(doc),
            requests: [scan([.phone], origin: .applied), scan(Set(PIICategory.allCases), origin: .sweep)],
            observations: nil)
        print("[SCAN-READINGS] sweep on the picture page: \(outcome.status) pages \(outcome.pageReferences)")
        #expect(outcome.status.isAttention, "the applied scan's phone remains on the page; got \(outcome.status)")
        #expect(outcome.pageReferences == [0])
        #expect(outcome.queryLines?.first?.route == .ocr)
    }

    // MARK: - The two readings laid side by side

    static func page(_ texts: [String]) -> OCRPageCache.NormalizedPage {
        var concat = ""
        var entries: [OCRPageCache.NormalizedLineEntry] = []
        for (index, text) in texts.enumerated() {
            entries.append(OCRPageCache.NormalizedLineEntry(
                start: concat.utf16.count, normalizedText: text,
                normalizedRect: CGRect(x: 0.1, y: 0.9 - 0.1 * Double(index), width: 0.6, height: 0.05),
                confidence: 0.9))
            concat += text + "\n"
        }
        return OCRPageCache.NormalizedPage(concatenated: concat, entries: entries)
    }

    static func recognised(_ texts: [String]) -> [OCREngine.TextLine] {
        texts.enumerated().map { index, text in
            OCREngine.TextLine(text: text,
                               normalizedRect: CGRect(x: 0.1, y: 0.9 - 0.1 * Double(index), width: 0.6, height: 0.05),
                               confidence: 0.9)
        }
    }

    @Test("The uncorrected page keeps the corrected page's line starts and reads Vision's text")
    func uncorrectedPageSharesLineStarts() throws {
        let raw = ["Name", "Call 515-555-0181", "SSN 515-50-1855"]
        let corrected = Self.page(["Name", "Call SIS-SSS-OIBI", "SSN SIS-SO-IBSS"])
        let page = try #require(DocumentSearcher.uncorrectedOCRPage(Self.recognised(raw), alongside: corrected))
        #expect(page.entries.map(\.start) == corrected.entries.map(\.start))
        #expect(page.entries.map(\.normalizedText) == raw)
        #expect(page.entries.map(\.normalizedRect) == corrected.entries.map(\.normalizedRect))
        #expect(page.concatenated == raw.joined(separator: "\n") + "\n")
    }

    @Test("No uncorrected page when the correction changed no line, or the lines differ in number")
    func noUncorrectedPageWithoutAChange() {
        let texts = ["Home Phone: (208) 555-0147", "DOB 01/05/1988"]
        #expect(DocumentSearcher.uncorrectedOCRPage(Self.recognised(texts), alongside: Self.page(texts)) == nil)
        #expect(DocumentSearcher.uncorrectedOCRPage(
            Self.recognised(["Call 515-555-0181"]), alongside: Self.page(["Call SIS-SSS-OIBI", "x"])) == nil)
    }

    @Test("A line whose correction would change its length reads corrected in both")
    func lengthChangingLineReadsCorrected() throws {
        let raw = ["Call 515-555-0181", "ﬁle 15"]
        let corrected = Self.page(["Call SIS-SSS-OIBI", "file 15"])
        let page = try #require(DocumentSearcher.uncorrectedOCRPage(Self.recognised(raw), alongside: corrected))
        #expect(page.entries.map(\.normalizedText) == ["Call 515-555-0181", "file 15"])
        #expect(page.concatenated.utf16.count == corrected.concatenated.utf16.count)
    }

    // MARK: - Adding the uncorrected reading's results

    static func hit(_ text: String, at location: Int, _ length: Int, row: Int = 0, x: Double = 0.1) -> DocumentSearcher.OCRScanHit {
        let rect = CGRect(x: x, y: 0.9 - 0.1 * Double(row), width: 0.2, height: 0.05)
        return DocumentSearcher.OCRScanHit(
            result: SearchResult(pageIndex: 0, normalizedRect: rect, matchedText: text, contextSnippet: text,
                                 source: .ocr(confidence: 0.9), term: "phone"),
            range: NSRange(location: location, length: length))
    }

    @Test("An uncorrected result that shares a character with a corrected one is not added")
    func overlappingUncorrectedResultIsNotAdded() {
        let corrected = [Self.hit("208-555-0147", at: 6, 12)]
        let uncorrected = [Self.hit("208-555-01", at: 6, 10), Self.hit("47 ext l2", at: 16, 9)]
        let results = DocumentSearcher.addUncorrectedReadingHits(uncorrected, to: corrected)
        #expect(results.map(\.matchedText) == ["208-555-0147"])
        #expect(results.map(\.id) == corrected.map(\.result.id))
    }

    @Test("An uncorrected result next to a corrected one, sharing no character, is added in page order")
    func touchingUncorrectedResultIsAdded() {
        let corrected = [Self.hit("first", at: 0, 5, row: 0, x: 0.1), Self.hit("third", at: 40, 5, row: 2)]
        let uncorrected = [Self.hit("second", at: 5, 6, row: 1)]
        let results = DocumentSearcher.addUncorrectedReadingHits(uncorrected, to: corrected)
        #expect(results.map(\.matchedText) == ["first", "second", "third"])
    }

    @Test("Results with no range of their own lie together when their boxes meet")
    func rangelessResultsCompareBoxes() {
        let corrected = [Self.hit("12 Elm St", at: 60, 0, row: 1)]
        let meets = Self.hit("12 Elm Street", at: 60, 0, row: 1, x: 0.2)
        let apart = Self.hit("9 Oak Rd", at: 60, 0, row: 4)
        let results = DocumentSearcher.addUncorrectedReadingHits([meets, apart], to: corrected)
        #expect(results.map(\.matchedText) == ["12 Elm St", "9 Oak Rd"])
    }

    @Test("With no uncorrected results, the corrected results come back unchanged")
    func noUncorrectedResults() {
        let corrected = [Self.hit("a", at: 0, 1), Self.hit("b", at: 3, 1, row: 1)]
        let results = DocumentSearcher.addUncorrectedReadingHits([], to: corrected)
        #expect(results.map(\.id) == corrected.map(\.result.id))
    }
}
