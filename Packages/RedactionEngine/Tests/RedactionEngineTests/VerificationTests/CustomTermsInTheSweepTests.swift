import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// A person's own term in the Detection Sweep. The exported page is a picture,
// and its reading can lose an accent: "García" comes back as "Garcia". The
// sweep compares as the Scan does on a recognised page, so a copy left on the
// page remains whichever way it is read, a row the person left out is taken
// off the count once, and one copy is one item, however many Scans read it.

@Suite("The sweep looks for a person's own term also where its accent is lost")
struct CustomTermsInTheSweepTests {

    private typealias Item = RecheckObservation.RemainingItem

    private static let place = CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.04)
    private static let elsewhere = CGRect(x: 0.1, y: 0.2, width: 0.2, height: 0.04)

    private static func scan(_ terms: [String], left: [(String, CGRect)] = [], origin: SearchRecheckRequest.Origin = .applied) -> SearchRecheckRequest {
        SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: AppliedSearchQuery(kind: .piiScan(categories: origin == .sweep ? Set(PIICategory.allCases) : [.ssn]), options: SearchOptions()),
                foundCount: 2,
                scanConfiguration: ScanRunConfiguration(thresholdVector: nil, alwaysFlag: terms.map { UserTerm(pattern: $0, isRegex: false) })),
            appliedCount: 2, appliedPages: [0], origin: origin,
            deselected: left.map {
                SearchResult(pageIndex: 0, normalizedRect: $0.1, matchedText: $0.0, contextSnippet: "", source: .textLayer, term: "Custom")
            })
    }

    private static func item(_ text: String, _ box: CGRect, recognised: Bool = true) -> Item {
        Item(pageIndex: 0, category: nil, normalizedRect: box, matchedText: text, isRecognised: recognised)
    }

    /// The row where each of `requests` reads `items` on the one page.
    private static func row(_ requests: [SearchRecheckRequest], _ items: [Item]) -> DetectionSweep.Outcome {
        let count = RecheckObservation.Count(remaining: items.count, hitCap: false, perTerm: [:], items: items)
        return DetectionSweep.fold(
            requests: requests,
            observations: [RecheckObservation(pageIndex: 0, route: .ocr, regexTimedOut: false,
                                              counts: Dictionary(uniqueKeysWithValues: requests.indices.map { ($0, count) }))],
            pageCount: 1)
    }

    private static func said(_ outcome: DetectionSweep.Outcome) -> String { outcome.copyOverride?.short ?? "" }

    @Test("A copy left on the page remains, read with its accent or without; the row left out is taken off the count",
          arguments: [("García", "García"), ("García", "Garcia"), ("Garcia", "García"), ("GARCÍA", "Garcia")])
    func remains(saved: String, read: String) {
        let printed = Self.row([Self.scan([saved])], [Self.item(read, Self.place)])
        #expect(printed.status.isAttention && printed.pageReferences == [0], "\(printed.status)")
        #expect(Self.said(printed).contains("1 remains on page 1"), "\(Self.said(printed))")
        // The row of that place was left out.
        let left = Self.row([Self.scan([saved], left: [("García", Self.place)])], [Self.item(read, Self.place)])
        #expect(left.status == .pass, "\(left.status)")
        #expect(Self.said(left) == "Re-ran your scan on the output — 1 remains, the 1 you left unredacted.")
        // One left out, and another copy: that one remains.
        let both = Self.row([Self.scan([saved], left: [("García", Self.place)])], [Self.item(read, Self.place), Self.item(read, Self.elsewhere)])
        #expect(both.status.isAttention, "\(both.status)")
        #expect(Self.said(both).contains("2 remain on page 1 (1 you left unredacted)"), "\(Self.said(both))")
    }

    @Test("One copy is one item: what the applied Scan read is not a possible item of the sweep as well")
    func showsOnce() {
        let requests = [Self.scan(["García"]), Self.scan(["García"], origin: .sweep)]
        for read in ["García", "Garcia"] {
            let outcome = Self.row(requests, [Self.item(read, Self.place)])
            #expect(outcome.status.isAttention)
            #expect(Self.said(outcome).contains("in your scan's categories: 1 remains; outside them: nothing further on page 1"), "\(Self.said(outcome))")
            #expect(outcome.queryLines?.map(\.remainingCount) == [1, 0])
            // Left out by the person: nothing further, in either count.
            let left = Self.row([Self.scan(["García"], left: [("García", Self.place)]), requests[1]], [Self.item(read, Self.place)])
            #expect(left.status == .pass, "\(left.status)")
        }
        // Typed text is compared with its accents: this was no row of the Scan.
        let typed = Self.row(requests, [Self.item("Garcia", Self.place, recognised: false)])
        #expect(Self.said(typed).contains("outside them: 1 possible item"), "\(Self.said(typed))")
    }

    @Test("Of two saved terms that differ by an accent, one left out and a copy of the other left on the page: that one remains",
          arguments: ["Peña", "Pena"], ["Peña", "Pena"])
    func twoTermsApart(readAsLeft: String, readAsCopy: String) {
        for (leftOut, other) in [("Peña", "Pena"), ("Pena", "Peña")] {
            for (left, copy) in [(Self.place, Self.elsewhere), (Self.elsewhere, Self.place)] {
                let requests = [Self.scan(["Peña", "Pena"], left: [(leftOut, left)])]
                let outcome = Self.row(requests, [Self.item(readAsLeft, left), Self.item(readAsCopy, copy)])
                #expect(outcome.status.isAttention, "\(outcome.status)")
                #expect(Self.said(outcome).contains("2 remain on page 1 (1 you left unredacted)"), "\(Self.said(outcome))")
                // The one left out lies under another box: only a copy of its
                // place is taken off the count, so the other term's remains.
                #expect(Self.row(requests, [Self.item(other, copy)]).status.isAttention, "\(leftOut) left out, \(other) read at another place")
            }
        }
    }

    @Test("Read off a picture: a saved García printed as Garcia remains, once; a word that only holds a saved name does not")
    func readOffAPicture() async throws {
        let image = try TestFixtures.renderedTextImage("Garcia business", width: 1200, height: 1500, fontSize: 90)
        let (document, url) = try await TestFixtures.imagePagesPDF([image], size: CGSize(width: 1200, height: 1500))
        defer { try? FileManager.default.removeItem(at: url) }
        func outcome(_ term: String) async throws -> DetectionSweep.Outcome {
            try await DetectionSweep().run(
                outputDocument: SendablePDFDocument(document), requests: [Self.scan([term]), Self.scan([term], origin: .sweep)], observations: nil)
        }
        let found = try await outcome("García")
        #expect(found.status.isAttention, "\(found.status)")
        #expect(Self.said(found).contains("in your scan's categories: 1 remains; outside them: nothing further on page 1"), "\(Self.said(found))")
        for term in ["Inés", "Muñoz"] {
            let none = try await outcome(term)
            #expect(none.status == .pass, "\(term): \(none.status)")
        }
    }
}
