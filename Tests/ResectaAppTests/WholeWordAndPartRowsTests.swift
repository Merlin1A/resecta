import CoreGraphics
import PDFKit
import RedactionEngine
import Testing
import UIKit
@testable import ResectaApp

/// One export can leave a whole boxed word printed and part of another
/// beside its box. The check that reads both has one status and one sentence,
/// the whole word's; the results name both, each with its own words, pages
/// and step.
@Suite("Results: a whole boxed word and part of one, both named", .serialized)
@MainActor
struct WholeWordAndPartRowsTests {
    typealias Model = FindingRowModel
    typealias Problems = VerificationProblemModel

    // MARK: - Made results

    private static func part(_ text: String, page: Int) -> TermFragment { TermFragment(termText: text, page: page, letters: "rek") }

    private static func layer(_ status: VerificationStatus = .attention("a"), pages: [Int]? = [0], terms: [String]? = ["Hospital"],
                              isFragment: Bool = false, parts: [TermFragment] = [], unread: String? = nil, unreadPages: [Int]? = nil) -> LayerResult {
        LayerResult(name: VerificationLayer.ocrCheck.name, symbolName: "eye", status: status, shortDescription: "Short line.",
                    detailDescription: "", pageReferences: pages, durationSeconds: 0, reviewTermTexts: terms, layer: .ocrCheck,
                    reviewIsFragment: isFragment, couldNotVerifyPart: unread, couldNotVerifyPartPages: unreadPages, fragments: parts)
    }

    private static func rows(_ layers: [LayerResult]) -> (report: VerificationReport, rows: [VerificationProblem]) {
        let report = FindingRowTests.report(layers)
        return (report, Problems.derive(report: report, coveredPages: [], formValueCount: 0))
    }

    private static let both = layer(parts: [part("Anna Marek", page: 1), part("Marek", page: 1), part("Marek", page: 3)])
    private static let title = VerificationRowModel.title(for: both)

    @Test("Two rows, in the order the rows always had, each with its own words, pages, step and line")
    func twoRows() throws {
        let (report, rows) = Self.rows([Self.both])
        try #require(rows.map(\.kind) == [.boxedTextReadable, .partOfBoxedText])
        #expect(rows.map(\.pages) == [[0], [1, 3]] && rows.map(\.words) == [["Hospital"], ["Anna Marek", "Marek"]])
        #expect(rows.map(\.mark) == [.needsReview, .needsReview] && Set(rows.map(\.id)).count == 2)
        #expect(rows.map { Model.mainLine($0, report: report, previewAvailable: true) } == [Model.boxedTextReadable, Model.partOfBoxedText])
        #expect(Model.step(rows[0], report: report, previewAvailable: true) == nil)
        #expect(Model.step(rows[1], report: report, previewAvailable: true) == .sentence(VerificationRowModel.adjustTheBoxesRemedy))
        // Opened, each row's line names its own pages, never the other's.
        let lines = rows.map { Model.checkLines($0, report: report) }
        #expect(lines.map { $0.map(\.line) } == [["\(Self.title): needs review on\u{A0}page\u{A0}1"],
                                                 ["\(Self.title): needs review on pages 2\u{A0}and\u{A0}4"]])
        #expect(lines.map { $0.map(\.words) } == [[["Hospital"]], [["Anna Marek", "Marek"]]])
        // One part of one word: one box.
        let one = Self.rows([Self.layer(parts: [Self.part("Marek", page: 1)])])
        #expect(Model.step(try #require(one.rows.last), report: one.report, previewAvailable: true) == .sentence(VerificationRowModel.adjustTheBoxRemedy))
    }

    @Test("The list of checks names both in the check's own row, each sentence with its pages, and every page once")
    func theChecksOwnRow() {
        for onChips in [true, false] {
            let row = VerificationRowModel(layer: Self.both, perPageModes: [], pagesOnChips: onChips)
            #expect(row.caption == "\u{201C}Hospital\u{201D} is still readable on\u{A0}page\u{A0}1. "
                    + "Parts of \u{201C}Anna Marek\u{201D} and \u{201C}Marek\u{201D} are readable beside redaction boxes on pages 2\u{A0}and\u{A0}4. "
                    + "Adjust the boxes and redact again.")
            #expect(row.lead == [VerificationRowModel.reviewLead(termCount: 1)], "the whole word's own step stays")
            #expect(LayerResultRow.metaLinePages(layer: Self.both, pagesOnChips: onChips) == (onChips ? [0, 1, 3] : []))
            #expect(LayerResultRow.accessibilityLabel(model: row, layer: Self.both).hasSuffix(" Pages 1, 2, and 4."))
        }
        // Past the most chips a closed row shows, the opened one has them all.
        let many = Self.layer(pages: [0, 1, 2], parts: [2, 3, 4, 5].map { Self.part("Marek", page: $0) })
        let items = LayerResultRow.groupedExpandedItems(
            model: VerificationRowModel(layer: many, perPageModes: [], pagesOnChips: true), layer: many, pagesOnChips: true, passSharedWithReCheck: false)
        #expect(items.contains(.pageChips([0, 1, 2, 3, 4, 5])))
        // What the check could not read stays after both.
        let unread = Self.layer(parts: [Self.part("Marek", page: 1)], unread: "Could not read page 5", unreadPages: [4])
        #expect(VerificationRowModel(layer: unread, perPageModes: [], pagesOnChips: true).caption?.hasSuffix("Adjust the box and redact again; Could not read page 5") == true)
        #expect(Self.rows([unread]).rows.map(\.kind) == [.boxedTextReadable, .partOfBoxedText, .couldNotRunOnPages])
    }

    @Test("The share sheet has one line for the check, with the pages of both, each once")
    func theShareSheet() {
        let samePage = Self.layer(parts: [Self.part("Marek", page: 0), Self.part("Marek", page: 1)])
        #expect(DocumentEditorView.atRiskItemLines(report: FindingRowTests.report([samePage]))
                == ["\(Self.title): needs review on pages 1\u{A0}and\u{A0}2"])
        #expect(DocumentEditorView.shareNeedsFailConfirm(report: FindingRowTests.report([samePage]), acknowledged: false))
    }

    @Test("Controls: a whole word alone, part of one alone and a failed check read as they did")
    func controls() throws {
        let whole = Self.rows([Self.layer()])
        #expect(whole.rows.map(\.kind) == [.boxedTextReadable] && whole.rows[0].pages == [0])
        #expect(VerificationRowModel(layer: Self.layer(), perPageModes: [], pagesOnChips: true).caption == "\u{201C}Hospital\u{201D} is still readable.")
        #expect(DocumentEditorView.atRiskItemLines(report: whole.report) == ["\(Self.title): needs review on\u{A0}page\u{A0}1"])
        // A row that is about the part itself carries the same parts and
        // shows them once.
        for parts in [[], [Self.part("Marek", page: 1)]] {
            let layer = Self.layer(pages: [1], terms: ["Marek"], isFragment: true, parts: parts)
            let alone = Self.rows([layer])
            #expect(alone.rows.map(\.kind) == [.partOfBoxedText] && alone.rows[0].pages == [1] && alone.rows[0].checks.count == 1)
            #expect(VerificationRowModel(layer: layer, perPageModes: [], pagesOnChips: true).caption
                    == "Part of \u{201C}Marek\u{201D} is readable beside a redaction box. Adjust the box and redact again.")
            #expect(Model.checkLines(alone.rows[0], report: alone.report).map(\.line) == ["\(Self.title): needs review on\u{A0}page\u{A0}2"])
        }
        let failed = Self.rows([Self.layer(.fail("f"), terms: nil, parts: [Self.part("Marek", page: 1)])])
        #expect(failed.rows.map(\.kind) == [.failedCheck] && failed.rows[0].pages == [0])
        #expect(DocumentEditorView.atRiskItemLines(report: failed.report) == ["\(Self.title): failed on\u{A0}page\u{A0}1"])
    }

    // MARK: - Real exports

    /// One line of a made page: its first words lie under a box, which ends
    /// where they end; the rest is printed. With none covered, no box.
    nonisolated struct Line: Sendable { let covered: String, printed: String }
    nonisolated struct Made: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let pages: [[Line]]
        /// 0-based, nil where the export leaves none.
        let whole: Int?, part: Int?
        /// The whole word left is a second copy that has no box.
        static let whole = [Line(covered: "Hospital", printed: ""), Line(covered: "", printed: "The Hospital sent the bill on Monday.")]
        static let short = [Line(covered: "Anna Ma", printed: "rek")]
        static let all = [
            Made(testDescription: "a whole word on page 1, part of a name on page 2", pages: [whole, short], whole: 0, part: 1),
            Made(testDescription: "both on one page", pages: [whole + short], whole: 0, part: 0),
            Made(testDescription: "a whole word alone", pages: [whole], whole: 0, part: nil),
            Made(testDescription: "part of a name alone", pages: [short], whole: nil, part: 0),
        ]
    }

    @Test("An export that leaves both names both, on the page each is on", .timeLimit(.minutes(5)), arguments: Made.all)
    func exported(made: Made) async throws {
        let size = CGSize(width: 612, height: 792), font = try #require(UIFont(name: "Helvetica", size: 11), "the typeface is there")
        let look: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.black]
        func top(_ line: Int) -> CGFloat { 100 + CGFloat(line) * 80 }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(origin: .zero, size: size)).pdfData { context in
            for page in made.pages {
                context.beginPage()
                for (at, line) in page.enumerated() {
                    ((line.covered + line.printed) as NSString).draw(at: CGPoint(x: 72, y: top(at)), withAttributes: look)
                }
                ("Both parties received a copy of it on the same day." as NSString).draw(at: CGPoint(x: 72, y: 400), withAttributes: look)
            }
        }
        let loaded = try await PDFImportLoader().load(.bytes(data, declaredType: "pdf", door: .files), password: nil, limits: .standard)
        let coord = makeLoadedCoordinator(document: loaded.document.document)
        coord.documentState.textLayerStatus = loaded.facts.textLayerStatus
        coord.documentState.searchUnreadablePages = loaded.facts.searchUnreadablePages
        for (index, page) in made.pages.enumerated() {
            for (at, line) in page.enumerated() where !line.covered.isEmpty {
                let words = (line.covered as NSString).size(withAttributes: [.font: font])
                let room: CGFloat = line.printed.isEmpty ? 1 : 0
                let box = CGRect(x: 71, y: top(at) - 1, width: words.width + 1 + room, height: words.height + 2)
                coord.redactionState.addRegion(RedactionRegion(id: UUID(), normalizedRect: ExportControls.share(box, of: size), source: .manual),
                                               page: index, undoManager: nil)
            }
        }
        try await ExportControls.redact(coord)
        guard case .verified(let report) = coord.documentState.phase else {
            Issue.record("the run ended in \(coord.documentState.phase)")
            return
        }
        let rows = VerificationDetailsSection.findingRows(report: report, coveredPages: [], formValueCount: 0)
        let layer = try #require(report.layers.first { $0.layer == .ocrCheck })
        print("PARTS \(made.testDescription): \(rows.map { "\($0.kind) \($0.pages) \($0.words)" }), \(layer.fragments)")
        let whole = rows.filter { $0.kind == .boxedTextReadable }, part = rows.filter { $0.kind == .partOfBoxedText }
        #expect(whole.map(\.pages) == (made.whole.map { [[$0]] } ?? []) && whole.map(\.words) == (made.whole == nil ? [] : [["Hospital"]]))
        #expect(part.map(\.pages) == (made.part.map { [[$0]] } ?? []) && part.map(\.words) == (made.part == nil ? [] : [["Anna Marek", "Marek"]]))
        for row in part {
            #expect(Model.step(row, report: report, previewAvailable: true) == .sentence(VerificationRowModel.adjustTheBoxesRemedy))
        }
        #expect(report.overallStatus.isAttention && layer.status.isAttention && layer.reviewIsFragment == (made.whole == nil))
    }
}
