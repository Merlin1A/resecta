import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// One document, from the import to the copy that is shared. The page goes in
// through the import itself, so every fact about it is the import's own; a
// word is boxed by hand, one by Search and one by Scan, all on one coordinator;
// it is redacted once with the checks on; and the share copy is read, not the
// run's file. The copy's page is taken as the picture stored in it, decoded
// from its stream and never drawn, so a word hidden only by something on top
// of the picture is still seen.

@Suite("One document from the import to the shared copy", .serialized, .tags(.importFlow, .coordination, .critical))
@MainActor
struct ImportedToSharedFileTests {

    private typealias Controls = ExportControls

    private static let byHand = "services", bySearch = "Marisol", byScan = "rowan.hale@example.com"
    /// Words nobody boxes: beside the hand-drawn box, beside Search's box, and
    /// on a line of its own.
    private static let kept = ["Statement", "Vance", "closed"]

    nonisolated static let pages = [
        ScannedPage(print: .typed),
        ScannedPage(print: .pictureWithHiddenText, turn: 90, offset: true),
        ScannedPage(print: .picture),
    ]

    @Test("The boxed words are painted in the shared copy's own picture, the words beside them are print, and the checks had every boxed word to look for",
          .timeLimit(.minutes(3)), arguments: pages)
    func importedToShared(_ page: ScannedPage) async throws {
        let coord = makeCoordinator()
        defer { coord.tearDownTempDirectory() }
        let hasText = page.print != .picture

        await ImportService.importDocument(
            data: try #require(try page.document().dataRepresentation()), suggestedType: "pdf",
            documentState: coord.documentState, redactionState: coord.redactionState)
        try #require(coord.documentState.phaseKind == .editing, "the page is imported: \(coord.documentState.phase)")
        #expect(coord.documentState.textLayerStatus == [0: hasText ? .rich : .none], "the import reads the page's text status")

        coord.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: Self.share(try page.pixels(of: Self.byHand).grown(by: 6)), source: .manual),
            page: 0, undoManager: nil)
        try await Controls.searchAndApply(Self.bySearch, on: coord) { _ in true }
        try await Controls.scanAndApply([.email], on: coord) { $0.piiCategory == .email }
        try #require(coord.redactionState.regions[0]?.count == 3, "one box for each word")
        let report = try await Controls.rowsAfterRedacting(coord)

        let output = try #require(coord.redactionState.outputURL, "the run made a file")
        let copy = try DocumentEditorView.makeShareCopy(of: output, in: coord.tempExportDirectory)
        #expect(copy != output, "what is shared is a copy")
        let shared = try Self.storedPicture(of: copy)
        for word in [Self.byHand, Self.bySearch, Self.byScan] {
            let black = shared.black(in: try page.pixels(of: word))
            #expect(black == 1, "\(word): \(black) of its place is painted")
        }
        for word in Self.kept {
            let black = shared.black(in: try page.pixels(of: word))
            #expect(black > 0.02 && black < 0.6, "\(word) is still print: \(black) of its place is dark")
        }

        // The checks were told every boxed word that the page's text can give.
        let terms = try #require(coord.redactionState.lastRunInputs, "the run keeps its inputs").sensitiveTerms.terms.map(\.text)
        for word in [Self.bySearch, Self.byScan] + (hasText ? [Self.byHand] : []) {
            #expect(terms.contains { $0.localizedCaseInsensitiveContains(word) }, "the checks look for \(word): \(terms)")
        }
        #expect(report.rows.map(\.check) == Controls.checks)
        if hasText {
            #expect(report.rows.allSatisfy { $0.shownWord == "Passed" }, "\(report.rows)")
        } else {
            #expect(!report.layers.contains { $0.status.isFail }, "\(report.rows)")
        }
    }

    /// An area of the page's pixels, rows from the top, as a share of the page
    /// from its bottom-left.
    private static func share(_ area: PixelArea) -> CGRect {
        let wide = CGFloat(GrayPage.wide), high = CGFloat(GrayPage.high)
        return CGRect(x: CGFloat(area.minX) / wide, y: (high - CGFloat(area.maxRow)) / high,
                      width: CGFloat(area.maxX - area.minX) / wide, height: CGFloat(area.maxRow - area.minRow) / high)
    }

    /// The one picture stored in the file, decoded from its stream.
    private static func storedPicture(of file: URL) throws -> GrayPage {
        let streams = try ImageImportMetadataTests.jpegStreams(Data(contentsOf: file))
        try #require(streams.count == 1, "the file holds one picture: \(streams.count)")
        let source = try #require(CGImageSourceCreateWithData(streams[0] as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil), "the picture decodes")
        try #require(image.width == GrayPage.wide && image.height == GrayPage.high,
                     "the picture is the page at 300 dots per inch: \(image.width) by \(image.height)")
        return try GrayPage { ctx in
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: GrayPage.wide, height: GrayPage.high))
        }
    }
}
