import Testing
import Foundation
import PDFKit
@testable import RedactionEngine

// "Why this match?" and the match's details sheet show the score Scan used.
// Scan judges a scored family's match on the composed score (the detector's
// score, the context model and the floor) and lists it when that score
// clears the preset's cutoff; the details sheet reads the score Scan stored,
// and "Why this match?" builds the tapped match's own row from it. The other
// rows are each detector's score for the selected text on its own, with no
// document type: Scan reads every family whatever the document's type.
//
// Privacy rule: test names use locate/match/resolve vocabulary (audit-lint M-1).

@Suite("Why this match? shows the score Scan used", .tags(.search), .serialized)
struct WhyThisMatchScoreTests {

    static let balanced: PresetThresholdVector =
        PresetThresholdBundle.loadFromEngineBundle().presets[.balanced]
        ?? PresetThresholdBundle.builtInDefaults.presets[.balanced]!

    /// A phone number with no phone word near it.
    static let phonePage = "She wrote 555-010-0199 at the top of the form."

    /// The first page of a court filing that quotes a medical record number.
    static let courtPage = [
        "UNITED STATES DISTRICT COURT",
        "SOUTHERN DISTRICT OF NEW YORK",
        "JOHN SMITH, Plaintiff, v. ACME HOSPITAL, Defendant.",
        "Case No. 1:24-cv-01234",
        "COMPLAINT AND DEMAND FOR JURY TRIAL",
        "Plaintiff's chart, MRN: 4417220931, is attached as Exhibit A.",
    ]

    /// Scan over every category at Balanced, as the app runs it.
    static func scan(_ data: Data) async -> [SearchResult] {
        guard let doc = PDFDocument(data: data) else {
            Issue.record("Failed to create PDFDocument")
            return []
        }
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(balanced)
        await searcher.setUserTerms(nil)
        let stream = searcher.search(
            SendablePDFDocument(doc),
            mode: .piiScan(categories: Set(PIICategory.allCases), options: SearchOptions()),
            progress: { _, _ in })
        var out: [SearchResult] = []
        for await result in stream { out.append(result) }
        for result in out {
            let r = result.rationale
            print("[score] row \(result.piiCategory?.rawValue ?? "-") \(String(reflecting: result.matchedText))"
                + " pre=\(r.map { String($0.preThresholdScore) } ?? "-") final=\(r.map { String($0.finalScore) } ?? "-")"
                + " cutoff=\(r?.appliedThreshold.map { String($0) } ?? "-") rule=\(r?.ruleID ?? "-")")
        }
        return out
    }

    /// The sheet as the app opens it for a tapped row: the selected text is
    /// the match, its context the row's snippet, no document type, and what
    /// Scan stored for the row (SearchAndRedactSheet+DegradeBanner.swift,
    /// ReverseRationalePopover.swift).
    static func sheet(for result: SearchResult) async -> ReverseRationale {
        let context = result.contextSnippet.contains(result.matchedText)
            ? result.contextSnippet : "\(result.contextSnippet) \(result.matchedText)"
        let (detector, _) = PIIDetector.loadWithDiagnostics()
        let sheet = await detector.reverseRationale(
            for: result.matchedText, fullContext: context, doctype: nil,
            thresholdVector: balanced, userTerms: nil, scanned: ScannedMatchScore(result))
        for row in sheet.considered {
            print("[score] sheet \(row.category.rawValue) \(row.reason)"
                + " score=\(row.finalScore.map { String($0) } ?? "-") needs=\(row.threshold.map { String($0) } ?? "-")")
        }
        return sheet
    }

    // MARK: - The match's details sheet

    @Test("Details sheet: a phone number with no phone word near it stores the score Scan compared with its cutoff")
    func phoneStoredScore() async throws {
        let rows = await Self.scan(TestFixtures.textLayerPDF(text: Self.phonePage))
        let phone = try #require(rows.first { $0.piiCategory == .phone }, "Scan lists the phone number")
        let rationale = try #require(phone.rationale)
        let cutoff = try #require(rationale.appliedThreshold)
        #expect(rationale.finalScore >= cutoff,
                "stored \(rationale.finalScore), cutoff \(cutoff): Scan listed the match, so the score it used clears the cutoff")
    }

    // MARK: - "Why this match?"

    @Test("Why this match?: the phone number's own row reads Matched, with the score Scan stored and its cutoff")
    func phoneSheetRow() async throws {
        let data = TestFixtures.textLayerPDF(text: Self.phonePage)
        let rows = await Self.scan(data)
        let phone = try #require(rows.first { $0.piiCategory == .phone }, "Scan lists the phone number")
        let rationale = try #require(phone.rationale)
        let sheet = await Self.sheet(for: phone)
        let row = try #require(sheet.considered.first { $0.category == .phone })
        #expect(row.reason == .aboveThreshold)
        #expect(row.matched)
        #expect(row.finalScore == rationale.finalScore)
        #expect(row.threshold == rationale.appliedThreshold)
    }

    @Test("Why this match?: a medical record number Scan listed in a court filing reads Matched, with its score and cutoff")
    func courtRecordNumberSheetRow() async throws {
        let data = TestFixtures.multiLineTextLayerPDF(lines: Self.courtPage)
        let rows = await Self.scan(data)
        let record = try #require(rows.first { $0.piiCategory == .medicalRecord }, "Scan lists the record number")
        let rationale = try #require(record.rationale)
        let sheet = await Self.sheet(for: record)
        let row = try #require(sheet.considered.first { $0.category == .medicalRecord })
        #expect(row.reason == .aboveThreshold)
        #expect(row.matched)
        #expect(row.finalScore == rationale.finalScore)
        #expect(row.threshold == rationale.appliedThreshold)
    }
}
