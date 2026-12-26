import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// Which words a run hands to the checks as ones they cannot look for: the
// words under a hand-drawn box, each of them, and those of the applied rows,
// the searches and the person's own Scan terms, by who gave them.

@Suite("The words a run's checks look for, by who gave them", .tags(.coordination))
@MainActor
struct RunWordsTests {

    private static func query(_ kind: AppliedSearchQuery.Kind) -> AppliedSearchQuery {
        AppliedSearchQuery(kind: kind, options: SearchOptions())
    }

    private static func request(_ kind: AppliedSearchQuery.Kind, own terms: [String] = [], ownPatterns: [String] = [], applied: Int = 1) -> SearchRecheckRequest {
        let own = terms.map { UserTerm(pattern: $0, isRegex: false) } + ownPatterns.map { UserTerm(pattern: $0, isRegex: true) }
        return SearchRecheckRequest(
            record: AppliedSearchRecord(
                query: query(kind), foundCount: applied,
                scanConfiguration: own.isEmpty ? nil : ScanRunConfiguration(thresholdVector: nil, alwaysFlag: own, neverFlag: [])),
            appliedCount: applied, appliedPages: [0])
    }

    /// Applied boxes, one for each row: its words and the search that placed
    /// it; nil for a box no search is recorded for.
    private static func applied(_ rows: [(String, AppliedSearchQuery.Kind?)]) -> (
        [Int: [RedactionRegion]], [UUID: RegionMetadata], [UUID: MatchAuditSnapshot]) {
        var regions: [RedactionRegion] = [], metadata: [UUID: RegionMetadata] = [:], audit: [UUID: MatchAuditSnapshot] = [:]
        for (text, kind) in rows {
            let region = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05), source: .searchMatch(term: text, rationale: nil))
            regions.append(region)
            metadata[region.id] = RegionMetadata(piiKind: .searchMatch(term: text), confidence: 1, matchedText: text, recognitionLevel: .accurate)
            guard let kind else { continue }
            audit[region.id] = MatchAuditSnapshot(
                origin: .search, resultID: UUID(), regionID: region.id, pageIndex: 0, matchedText: text, source: .textLayer,
                piiCategory: nil, piiConfidence: nil, rationale: nil, term: nil, appliedAt: Date(),
                searchRecord: AppliedSearchRecord(query: query(kind), foundCount: 1))
        }
        return ([0: regions], metadata, audit)
    }

    @Test("A typed search's rows apart from every other row, a pattern's among those; a pattern with the words of its rows; every Scan's own terms")
    func byWhoGaveThem() {
        let pattern = #"\p{Lu}\p{Ll}+"#
        let scan = AppliedSearchQuery.Kind.piiScan(categories: [.name])
        let (regions, metadata, audit) = Self.applied([
            ("José", .text("José")), ("Иван", .regex(pattern)), ("García", .regex("G.*")), ("Ana", .regex("Garc[ií]a")), ("Zoë", .multiTerm(["Zoë", "Ana"])), ("Müller", scan), ("Núñez", nil), ("É. Dupont", scan),
        ])
        let words = PipelineCoordinator.runWords(
            fromAppliedRegions: regions, metadata: metadata, audit: audit,
            requests: [Self.request(.text("José")), Self.request(.regex(pattern)), Self.request(.regex("G.*")), Self.request(.regex("Garc[ií]a")), Self.request(.multiTerm(["Zoë", "Ana"])),
                       Self.request(scan, own: ["ACME", "Пётр"]), Self.request(scan, own: ["García"], ownPatterns: ["Garc[ií]a", "x+"]), Self.request(.regex("x+"))])
        #expect(words == RunWords(
            ofSearchRows: ["José", "Zoë"], ofOtherRows: ["Иван", "García", "Ana", "Müller", "Núñez", "É. Dupont"],
            searches: [["José"], ["Zoë", "Ana"]], patterns: [[pattern, "Иван"], ["G.*", "García"], ["Garc[ií]a", "Ana"], ["x+"]], scanTerms: ["ACME", "Пётр", "García"],
            scanPatterns: ["Garc[ií]a", "x+"]))
        let kept = SensitiveTermSet(terms: []).naming(words).notLookedFor
        #expect(kept == WordsNotLookedFor(covered: ["Müller", "Núñez", "É. Dupont", "Иван", "García"],
                                          patterns: [["Иван"], ["García"], ["Garc[ií]a"]], scanTerms: ["Пётр"], scanPatterns: ["Garc[ií]a"]))
        #expect(kept.covered == ["García", "Müller", "Núñez", "É. Dupont", "Иван"])
        #expect(kept.searches.count == 3 && kept.scanTerms == ["Пётр"] && kept.scanPatterns == ["Garc[ií]a"])
    }

    @Test("Words that lie under a box placed for others count as the rows' own do, by the search that listed them")
    func wordsUnderAnotherBox() {
        let run = makeLoadedCoordinator(), state = run.redactionState
        let drawn = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.5, width: 0.5, height: 0.1), source: .manual)
        state.addRegion(drawn, page: 0, undoManager: nil)
        let scan = AppliedSearchQuery.Kind.piiScan(categories: [.name])
        // By who listed it; the last is what a listed row took in.
        let under: [(String, AppliedSearchQuery.Kind?)] = [
            ("Иван", .text("Иван")), ("García", .regex("G.*")), ("Müller", scan), ("Łukasz Wójcik", nil), ("", nil)]
        let words = under.map { WordsUnderBox(apply: UUID(), resultID: UUID(), text: $0.0, category: nil, query: $0.1) }
        // Those of a box that is gone are looked for no more.
        state.putWords([drawn.id: words, UUID(): [WordsUnderBox(apply: UUID(), resultID: UUID(), text: "Пётр", category: .name)]])
        let found = run.collectRunWords(requests: [Self.request(.regex("G.*"), applied: 0)])
        #expect(found == RunWords(ofSearchRows: ["Иван"], ofOtherRows: ["García", "Müller", "Łukasz Wójcik"],
                                  patterns: [["G.*", "García"]]))
        #expect(SensitiveTermSet.empty.naming(found).notLookedFor.covered == ["García", "Müller", "Łukasz Wójcik", "Иван"])
    }

    @Test("A search with no box of its own counts when the run asks it again")
    func aSearchWithNoBox() {
        let words = PipelineCoordinator.runWords(
            fromAppliedRegions: [:], metadata: [:], audit: [:], requests: [Self.request(.text("محمد"), applied: 0)])
        #expect(SensitiveTermSet.empty.naming(words).notLookedFor.searches == ["محمد"])
        #expect(PipelineCoordinator.runWords(fromAppliedRegions: [:], metadata: [:], audit: [:], requests: []) == RunWords())
    }

    @Test("A search that listed no match counts too, a pattern by its own letters")
    func aSearchThatListedNothing() throws {
        let requests = try [AppliedSearchQuery.Kind.regex("García"), .text("Иван"), .regex("Garcia")].map {
            try #require(SearchRecheckRequest.forSearchThatListedNothing(Self.query($0)))
        }
        let words = PipelineCoordinator.runWords(fromAppliedRegions: [:], metadata: [:], audit: [:], requests: requests)
        #expect(SensitiveTermSet.empty.naming(words).notLookedFor.searches == ["Иван", "García"], "\(words)")
    }

    @Test("Under a hand-drawn box each word counts, also one no term is made of; one Latin letter alone does not",
          arguments: [("Signed by Łu Jensen", true), ("李 明", true), ("И. Ли", true),
                      ("Signed by Maria Jensen", false), ("É. Dupont", false), ("Ø 12 mm", false)])
    func wordsUnderABox(line: String, counts: Bool) throws {
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            context.beginPage()
            (line as NSString).draw(at: CGPoint(x: 72, y: 100), withAttributes: [.font: UIFont.systemFont(ofSize: 24), .foregroundColor: UIColor.black])
        }
        let document = try #require(PDFDocument(data: data))
        let box = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.1), source: .manual)
        let set = PipelineCoordinator.sensitiveTermSet(applied: [], manualRegions: [0: [box]], in: document, textLayerStatus: [0: .rich])
        #expect(!set.terms.isEmpty, "the box was read")
        #expect(set.notLookedFor.covered.isEmpty == !counts, "\(set.notLookedFor.covered) of \(set.terms.map(\.text))")
    }
}
