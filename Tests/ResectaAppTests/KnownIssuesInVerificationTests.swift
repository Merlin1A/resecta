import CoreGraphics
import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// KI-60 to KI-64 of KNOWN_ISSUES.md, as cases. Each runs the steps the document
// publishes beside the same steps without the cause, which give the right
// answer, and asks for that answer. Where an issue still stands the expectation
// is marked as a known issue, only for the published wrong answer, by its
// words: any other answer fails the test, and so does the right one, which says
// that the mark can go.

@Suite("Known issues in the checks: the published steps, and the answer they should give", .serialized, .tags(.coordination))
@MainActor
struct KnownIssuesInVerificationTests {

    private typealias Controls = ExportControls

    /// Expects `condition`, which the known issue `name` breaks today with
    /// `wrong` in what is reported.
    private static func stillWrong(_ name: Comment, _ condition: Bool, reported: String, today wrong: String,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        withKnownIssue(name, sourceLocation: sourceLocation) {
            #expect(condition, "\(reported)", sourceLocation: sourceLocation)
        } matching: { issue in
            issue.comments.contains { $0.rawValue.contains(wrong) }
        }
    }

    // MARK: - KI-60: a number read with a space beside a hyphen

    /// How text recognition read one number on an exported page. The fast
    /// reading, the one Text Recognition of Each Page uses, put a space after
    /// each hyphen; the accurate one put spaces around the second.
    nonisolated static let spacedReadings = ["123- 45- 6789", "123-45 - 6789"]
    nonisolated static let printed = "123-45-6789"

    @Test("KI-60: the Detection Sweep's reader matches the number in each spaced reading", arguments: spacedReadings)
    func spacedNumberIsDetected(_ reading: String) async {
        let detector = PIIDetector()
        let plain = await detector.detect(in: "SSN \(Self.printed) on file", categories: [.ssn])
        #expect(plain.map(\.text) == [Self.printed], "the number read unbroken is found")
        let spaced = await detector.detect(in: "SSN \(reading) on file", categories: [.ssn])
        Self.stillWrong("KI-60", spaced.map(\.text) == [reading], reported: "found \(spaced.map(\.text))", today: "found []")
    }

    @Test("KI-60: Text Recognition of Each Page matches a covered number in its own spaced reading")
    func spacedNumberIsTheTerm() {
        let term = SensitiveTerm(text: Self.printed, requiresTokenBoundary: true)
        #expect(VerificationEngine.containsTerm("SSN \(Self.printed) on file", term), "the number read unbroken is found")
        #expect(VerificationEngine.containsTerm("SSN \(Self.spacedReadings[0]) on file", term))
    }

    @Test("KI-60: a typed search run again matches the number in each spaced reading", arguments: spacedReadings)
    func spacedNumberIsSearched(_ reading: String) async throws {
        #expect(try await Self.typedHits("SSN \(Self.printed) on file") == 1, "the number read unbroken is found")
        #expect(try await Self.typedHits("SSN \(reading) on file") == 1)
    }

    /// The matches a typed search for the printed number lists on a page read as one line.
    nonisolated private static func typedHits(_ line: String) async throws -> Int {
        let blank = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { $0.beginPage() }
        let document = try #require(PDFDocument(data: blank))
        let read = OCREngine.TextLine(text: line, normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.5, height: 0.03), confidence: 1)
        let searcher = DocumentSearcher()
        await searcher._testSeedOCRLines([read], forPageIndex: 0)
        var hits = 0
        for await _ in searcher.search(SendablePDFDocument(document), mode: .text(printed, options: SearchOptions(includeOCR: true)),
                                       progress: { _, _ in }) { hits += 1 }
        return hits
    }

    // MARK: - KI-61 and KI-62: a second Scan

    private static func scan() -> SearchState {
        let session = SearchState()
        session.searchModeType = .piiScan
        session.enabledPIICategories = [.email, .phone]
        return session
    }

    private static let kept = "rowan.hale@example.com"
    private static let left = "imogen.frye@example.com"

    /// Where a second Scan is run: in the sheet left open after the first
    /// Apply, or in one opened anew, which is another session to the app.
    nonisolated enum SecondScan: CaseIterable, Sendable { case sameSheet, sheetOpenedAgain }

    /// Scan, apply the address; with a second Scan, apply the phone number
    /// from its list, else apply it from the first.
    /// With `listingWide`, the second Scan lists the address in the wide box.
    private static func scanned(_ lines: [String], again second: SecondScan?, listingWide: Bool = false) async throws -> PipelineCoordinator {
        let coord = try Controls.printed(lines)
        var session = scan()
        try await Controls.run(session, on: coord)
        #expect(session.results.count == lines.count, "Scan lists each value once: \(session.results.map(\.matchedText))")
        if let second {
            try await Controls.apply(session, on: coord) { $0.matchedText == kept }
            if second == .sheetOpenedAgain { session = scan() }
            try await Controls.run(session, on: coord)
            #expect(session.results.contains { $0.matchedText == kept && !$0.isSelected }, "the address is listed again, unticked")
            if listingWide { session.results = session.results.map { $0.matchedText == kept ? inTheWideBox($0) : $0 } }
            try await Controls.apply(session, on: coord) { $0.piiCategory == .phone }
        } else {
            try await Controls.apply(session, on: coord) { $0.matchedText == kept || $0.piiCategory == .phone }
        }
        return coord
    }

    /// `result` listed in the box a word takes when its ink could not be read.
    private static func inTheWideBox(_ result: SearchResult) -> SearchResult {
        let box = result.normalizedRect
        let wide = DocumentSearcher.driftBound(
            around: CGRect(x: box.minX * 612, y: box.minY * 792, width: box.width * 612, height: box.height * 792))
        return SearchResult(
            id: result.id, pageIndex: result.pageIndex,
            normalizedRect: CGRect(x: wide.minX / 612, y: wide.minY / 792, width: wide.width / 612, height: wide.height / 792),
            matchedText: result.matchedText, contextSnippet: result.contextSnippet, source: result.source, term: result.term,
            isSelected: result.isSelected, piiCategory: result.piiCategory, piiConfidence: result.piiConfidence, inkFitDegraded: true)
    }

    @Test("KI-61: a box from the first Scan deleted after a second is reported as after one Scan",
          .timeLimit(.minutes(5)), arguments: SecondScan.allCases)
    func deletedBoxAfterASecondScan(_ second: SecondScan) async throws {
        var reports: [Bool: VerificationReport] = [:]
        for twice in [false, true] {
            let coord = try await Self.scanned(["Write to \(Self.kept)", "Call 217-555-0142"], again: twice ? second : nil)
            let state = coord.redactionState
            let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == Self.kept },
                                   "the address has its box")
            state.removeRegion(box.id, page: 0, undoManager: nil)
            reports[twice] = try await Controls.rowsAfterRedacting(coord)
        }
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let once = try #require(reports[false]).row(check), twice = try #require(reports[true]).row(check)
            #expect(once.shownWord == "Needs review", "after one Scan the address left open is reported: \(once)")
            if check == .searchRecheck { #expect(once.shownCaption == "1 match has no redaction box on page 1", "\(once)") }
            #expect(twice.shownWord == once.shownWord && twice.shownCaption == once.shownCaption, "\(twice)")
        }
    }

    /// The page stands for a scanned one on which the second Scan could not read
    /// the ink in time, so that it lists the address in the wide box.
    @Test("KI-61 and KI-62 when the second Scan lists the boxed address in a wide box: both rows read as after one Scan",
          .timeLimit(.minutes(5)), arguments: SecondScan.allCases, [false, true])
    func secondScanListsTheAddressWide(_ second: SecondScan, deleting: Bool) async throws {
        let lines = ["Write to \(Self.kept)", "Call 217-555-0142"] + (deleting ? [] : ["Copy to \(Self.left)"])
        var reports: [Bool: VerificationReport] = [:]
        for twice in [false, true] {
            let coord = try await Self.scanned(lines, again: twice ? second : nil, listingWide: true)
            let state = coord.redactionState
            if deleting {
                let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == Self.kept },
                                       "the address has its box")
                state.removeRegion(box.id, page: 0, undoManager: nil)
            }
            reports[twice] = try await Controls.rowsAfterRedacting(coord)
        }
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let once = try #require(reports[false]).row(check), twice = try #require(reports[true]).row(check)
            #expect(once.shownWord == (deleting ? "Needs review" : "Passed"), "after one Scan: \(once)")
            #expect(twice.shownWord == once.shownWord && twice.shownCaption == once.shownCaption, "\(twice)")
        }
    }

    /// The same cause, met from the other side: the first Scan's list is what
    /// holds the value as left unticked, and the second Scan is what boxes it.
    @Test("KI-61's cause: an address left unticked in the first Scan, boxed from the second and then deleted, is reported",
          .timeLimit(.minutes(5)))
    func deletedBoxOfAnAddressFirstLeftUnticked() async throws {
        let coord = try Controls.printed(["Write to \(Self.kept)", "Call 217-555-0142"])
        try await Controls.scanAndApply([.email, .phone], on: coord) { $0.piiCategory == .phone }
        try await Controls.scanAndApply([.email, .phone], on: coord) { $0.matchedText == Self.kept }
        let state = coord.redactionState
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == Self.kept },
                               "the address has its box")
        state.removeRegion(box.id, page: 0, undoManager: nil)
        let report = try await Controls.rowsAfterRedacting(coord)
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let row = try report.row(check)
            #expect(row.shownWord != "Passed", "\(row)")
        }
    }

    /// The box is deleted first and the second list applied after, with the
    /// address unticked in it: as after one Scan, nobody chose to leave it.
    @Test("KI-61: a box deleted before the second list is applied is reported as after one Scan",
          .timeLimit(.minutes(5)), arguments: SecondScan.allCases)
    func boxDeletedBeforeTheSecondApply(_ second: SecondScan) async throws {
        var reports: [Bool: VerificationReport] = [:]
        for twice in [false, true] {
            let coord = try await Self.deletedThen(twice ? .nothing(second) : nil)
            reports[twice] = try await Controls.rowsAfterRedacting(coord)
        }
        let one = try #require(reports[false]), two = try #require(reports[true])
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let once = try one.row(check), twice = try two.row(check)
            #expect(once.shownWord == "Needs review", "\(once)")
            #expect(twice.shownWord == once.shownWord && twice.shownCaption == once.shownCaption, "\(twice)")
        }
        let said = try one.row(.searchRecheck)
        #expect(said.shownCaption == "1 match has no redaction box on page 1", "\(said)")
    }

    /// What is done about the deleted box after the second Scan.
    nonisolated enum AfterDeleting: Sendable, CustomTestStringConvertible {
        case nothing(SecondScan), drawnByHand, tickedInTheFirstList, tickedInTheSecondList
        var testDescription: String { "\(self)" }
    }

    /// Scan, box the first address and delete its box; with `next`, Scan
    /// again. The phone number is boxed from the last list, and the second
    /// address is boxed from the first.
    private static func deletedThen(_ next: AfterDeleting?) async throws -> PipelineCoordinator {
        let coord = try Controls.printed(["Write to \(kept)", "Copy to \(left)", "Call 217-555-0142"])
        let state = coord.redactionState
        var session = scan()
        try await Controls.run(session, on: coord)
        let place = try #require(session.results.first { $0.matchedText == kept }?.normalizedRect)
        try await Controls.apply(session, on: coord) { $0.matchedText == kept || $0.matchedText == left || (next == nil && $0.piiCategory == .phone) }
        let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == kept }, "the address has its box")
        state.removeRegion(box.id, page: 0, undoManager: nil)
        guard let next else { return coord }
        if case .tickedInTheFirstList = next {
            try await Controls.apply(session, on: coord) { $0.matchedText == kept }
        }
        if case .nothing(.sheetOpenedAgain) = next { session = scan() }
        try await Controls.run(session, on: coord)
        var ticksIt = false
        if case .tickedInTheSecondList = next { ticksIt = true }
        try await Controls.apply(session, on: coord) { $0.piiCategory == .phone || (ticksIt && $0.matchedText == kept) }
        if case .drawnByHand = next {
            state.addRegion(RedactionRegion(id: UUID(), normalizedRect: place.insetBy(dx: -0.01, dy: -0.005), source: .manual),
                            page: 0, undoManager: nil)
        }
        return coord
    }

    @Test("KI-61: a deleted box placed again, by hand or from either list, covers its value and nothing is reported",
          .timeLimit(.minutes(5)), arguments: [AfterDeleting.drawnByHand, .tickedInTheFirstList, .tickedInTheSecondList])
    func deletedBoxPlacedAgain(_ again: AfterDeleting) async throws {
        let report = try await Controls.rowsAfterRedacting(try await Self.deletedThen(again))
        for check in [VerificationLayer.searchRecheck, .detectionSweep, .boxFill] {
            let row = try report.row(check)
            #expect(row.shownWord == "Passed", "\(row)")
        }
    }

    @Test("KI-62: a second Scan leaves a correct export's Search Re-check as after one Scan",
          .timeLimit(.minutes(5)), arguments: SecondScan.allCases)
    func secondScanOnACorrectExport(_ second: SecondScan) async throws {
        var rows: [Bool: ResultRow] = [:]
        for twice in [false, true] {
            let coord = try await Self.scanned(
                ["Write to \(Self.kept)", "Copy to \(Self.left)", "Call 217-555-0142"], again: twice ? second : nil)
            let report = try await Controls.rowsAfterRedacting(coord)
            #expect(try report.row(.boxFill).shownWord == "Passed", "every box is painted")
            rows[twice] = try report.row(.searchRecheck)
        }
        let once = try #require(rows[false]), twice = try #require(rows[true])
        #expect(once.shownWord == "Passed", "after one Scan the export reads as it is: \(once)")
        #expect(twice.shownWord == once.shownWord, "\(twice)")
    }

    /// One address printed twice, the first print boxed and the second left
    /// open: what an open print excuses is itself, never the boxed one.
    @Test("KI-61 and KI-62 with one address printed twice: a second Scan leaves both rows as after one Scan",
          .timeLimit(.minutes(5)), arguments: SecondScan.allCases, [false, true])
    func addressPrintedTwice(_ second: SecondScan, deleting: Bool) async throws {
        var reports: [Bool: VerificationReport] = [:]
        for twice in [false, true] {
            let coord = try Controls.printed(["Write to \(Self.kept)", "Copy to \(Self.kept)", "Call 217-555-0142"])
            var session = Self.scan()
            try await Controls.run(session, on: coord)
            let prints = session.results.filter { $0.matchedText == Self.kept }.map(\.normalizedRect)
            try #require(prints.count == 2, "Scan lists both prints: \(session.results.map(\.matchedText))")
            let upper = try #require(prints.max { $0.minY < $1.minY })
            let isUpper = { (r: SearchResult) in r.matchedText == Self.kept && abs(r.normalizedRect.minY - upper.minY) < 0.001 }
            if twice {
                try await Controls.apply(session, on: coord, where: isUpper)
                if second == .sheetOpenedAgain { session = Self.scan() }
                try await Controls.run(session, on: coord)
                try await Controls.apply(session, on: coord) { $0.piiCategory == .phone }
            } else {
                try await Controls.apply(session, on: coord) { isUpper($0) || $0.piiCategory == .phone }
            }
            let state = coord.redactionState
            if deleting {
                let box = try #require(state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.matchedText == Self.kept })
                state.removeRegion(box.id, page: 0, undoManager: nil)
            }
            reports[twice] = try await Controls.rowsAfterRedacting(coord)
        }
        for check in [VerificationLayer.searchRecheck, .detectionSweep] {
            let once = try #require(reports[false]).row(check), twice = try #require(reports[true]).row(check)
            #expect((once.shownWord == "Passed") == !deleting, "after one Scan: \(once)")
            #expect(twice.shownWord == once.shownWord && twice.shownCaption == once.shownCaption, "\(twice)")
        }
    }

    // MARK: - KI-63: the field changed after the search

    @Test("KI-63: Apply records the search whose results are shown, not the field's words", .timeLimit(.minutes(5)))
    func fieldChangedBeforeApply() async throws {
        var reports: [String: VerificationReport] = [:]
        for field in ["Smith", "Jo"] {
            let coord = try Controls.printed(["Account of Smith", "Branch in Jordan"])
            let session = SearchState()
            session.searchModeType = .text
            session.queryText = "Smith"
            try await Controls.run(session, on: coord)
            session.queryText = field
            try await Controls.apply(session, on: coord) { $0.matchedText == "Smith" }
            reports[field] = try await Controls.rowsAfterRedacting(coord)
        }
        let kept = try #require(reports["Smith"]), changed = try #require(reports["Jo"])
        #expect(try kept.row(.searchRecheck).shownWord == "Passed")
        for check in [VerificationLayer.searchRecheck, .binaryStringSearch] {
            let one = try kept.row(check), other = try changed.row(check)
            #expect(other == one, "\(other)")
        }
    }

    // MARK: - KI-64: all terms must match

    @Test("KI-64: a term left printed is reported with All terms must match on, as with it off", .timeLimit(.minutes(5)))
    func termLeftPrintedUnderAllTerms() async throws {
        var rows: [Bool: ResultRow] = [:]
        for allTerms in [false, true] {
            let coord = try Controls.printed(["First name John", "Surname Smith"])
            let session = SearchState()
            session.searchModeType = .multiTerm
            session.searchTerms = ["John", "Smith"]
            session.options.multiTermConjunction = allTerms
            try await Controls.run(session, on: coord)
            #expect(session.results.count == 2, "both terms are listed: \(session.results.map(\.matchedText))")
            try await Controls.apply(session, on: coord) { $0.matchedText == "Smith" }
            rows[allTerms] = try await Controls.rowsAfterRedacting(coord).row(.searchRecheck)
        }
        let off = try #require(rows[false]), on = try #require(rows[true])
        #expect(off.shownWord == "Needs review", "with the setting off the term is reported: \(off)")
        #expect(on.shownWord == off.shownWord && on.shownCaption == off.shownCaption, "\(on)")
    }

    /// The re-check speaks of the pages the person's search listed, and there
    /// of any of its terms still printed.
    @Test("KI-64: every listed page is asked for each term, and a page that only ever held one term is not reported",
          .timeLimit(.minutes(5)))
    func listedPagesUnderAllTerms() async throws {
        let coord = try Controls.printed(pages: [
            ["First name John", "Surname Smith"],  // the surname covered
            ["Again John", "Again Smith"],         // nothing applied
            ["Only John"],                         // never listed
        ])
        let session = SearchState()
        session.searchModeType = .multiTerm
        session.searchTerms = ["John", "Smith"]
        session.options.multiTermConjunction = true
        try await Controls.run(session, on: coord)
        #expect(Set(session.results.map(\.pageIndex)) == [0, 1])
        try await Controls.apply(session, on: coord) { $0.pageIndex == 0 && $0.matchedText == "Smith" }
        let row = try await Controls.rowsAfterRedacting(coord).row(.searchRecheck)
        #expect(row.shownWord == "Needs review", "\(row)")
        #expect(row.pages == [0, 1], "\(row)")
        #expect(row.queries.joined().contains("John"), "\(row)")
    }
}
