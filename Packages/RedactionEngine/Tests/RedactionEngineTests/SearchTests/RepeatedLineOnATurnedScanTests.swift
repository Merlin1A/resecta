import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A scan under hidden text that prints one name four times, in two columns on
// two rows, on a page with a turn. Each match's box is fitted to its own copy
// of the name by the copies' order on the page, so that order has to be read in
// the frame the page is shown in: with a turn written as a whole number, and
// with one written as a decimal, which PDFKit shows unturned and may write into
// Search's copy as a turned page (`DecimalPageTurnCopyTests`). Lines that begin
// with TURN say what each page gave.
@Suite("A line a scan prints more than once, on a page with a turn", .serialized, .tags(.search))
struct RepeatedLineOnATurnedScanTests {
    typealias Typed = DecimalPageTurnCopyTests

    static let name = "Maria Jensen"
    static let points: CGFloat = 11
    static let size = CGSize(width: 612, height: 792)
    /// Where each copy starts, one column after the other, as the columns of a form are written.
    static let starts: [CGPoint] = ([72, 330] as [CGFloat]).flatMap { x in ([700, 687.35] as [CGFloat]).map { CGPoint(x: x, y: $0) } }

    /// The page as typed: the name at each of its places.
    static func typedFile() throws -> Data {
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: size)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let page = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        page.beginPDFPage(nil)
        for start in starts {
            page.textPosition = start
            CTLineDraw(InkFitCopiesOnAScanTests.typeset(name, points), page)
        }
        page.endPDFPage()
        page.closePDF()
        return data as Data
    }

    /// The matches by the hidden text alone, searched again while one is
    /// degraded (a busy host can leave a fit so), four times at most.
    static func matches(_ copy: SendablePDFDocument, _ query: AppliedSearchQuery) async -> [SearchResult] {
        var rows: [SearchResult] = []
        for _ in 0..<4 {
            rows = []
            for await row in DocumentSearcher().search(copy, mode: query.searchMode, progress: { _, _ in }) { rows.append(row) }
            if !rows.contains(where: \.inkFitDegraded) { break }
        }
        return rows
    }

    @Test("Each copy of a name printed four times is under its own match's box, and black in the exported picture",
          .timeLimit(.minutes(5)), arguments: ["0", "90", "180", "270", "90.0", "180.0", "270.0"])
    func eachCopyIsUnderItsOwnBox(turn: String) async throws {
        DocumentSearcher.startNewInkFitSession()
        let label = "TURN repeated line, turn \(turn)"
        let bytes = try DecimalPageTurnPictureTests.turned(
            try TestFixtures.pictureUnderHiddenLayer(try Self.typedFile()), turn: turn, words: .hidden)
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Typed.searchCopy(of: source)
        print("\(label) | shown \(page.rotation), copy \(copy.document.page(at: 0)?.rotation ?? -1) | text \(page.string ?? "none")")

        // Where each copy is printed, as a share of the page as it is shown: the places the page was
        // typed at, and the ink the file itself draws there. Nothing here is asked of Search's copy or
        // of the fit. The letters stand on their line, so no other row's ink lies in the place asked.
        let before = try Typed.Shown(bytes)
        let wide = CGFloat(before.context.width), high = CGFloat(before.context.height)
        let length = CGFloat(CTLineGetTypographicBounds(InkFitCopiesOnAScanTests.typeset(Self.name, Self.points), nil, nil, nil))
        let inks = Self.starts.map { start in
            before.ink(in: CGRect(x: start.x - 1, y: start.y - 1, width: length + 2, height: 10).applying(before.transform))
        }
        for ink in inks {
            try #require(!ink.isNull)
            let printed = before.black(in: ink)
            try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")
        }
        let prints = inks.map { CGRect(x: $0.minX / wide, y: $0.minY / high, width: $0.width / wide, height: $0.height / high) }

        let query = AppliedSearchQuery(kind: .text(Self.name), options: SearchOptions(includeOCR: false))
        let rows = await Self.matches(copy, query)
        try #require(rows.count == Self.starts.count && rows.allSatisfy(\.hasBox), "each copy is listed with a box: \(rows.count)")
        var owners: Set<Int> = []
        for row in rows {
            // Which of the printed copies it stands for: its hidden words lie about 3 points off that
            // print, and the rows are 12.65 points apart. Farther off, it stands for none.
            let hidden = try #require(row.textLayerRect)
            func away(_ place: CGRect) -> CGFloat {
                hypot((place.midX - hidden.midX) * wide, (place.midY - hidden.midY) * high) / Typed.Shown.scale // pixels to points
            }
            let own = try #require(prints.indices.min { away(prints[$0]) < away(prints[$1]) })
            owners.insert(own)
            #expect(away(prints[own]) < 6, "\(label): a match's hidden words lie \(away(prints[own])) points off the nearest print")
            let box = row.normalizedRect, place = prints[own]
            let bare = max(box.minX - place.minX, box.minY - place.minY, place.maxX - box.maxX, place.maxY - box.maxY)
            let others = prints.indices.filter { $0 != own && box.contains(CGPoint(x: prints[$0].midX, y: prints[$0].midY)) }
            print("\(label) | copy \(own + 1), degraded \(row.inkFitDegraded): its print reaches \(bare) of the page out of its box, "
                + "which is \(box.width * box.height / (place.width * place.height)) times its ink and holds \(others.count) other copies; its hidden words lie \(away(place)) points off")
            #expect(bare < 0.002, "\(label), copy \(own + 1): the print at \(place) reaches \(bare) of the page out of its box \(box)")
            if PageImageInkFitTests.expectsEveryFitNotDegraded {
                #expect(!row.inkFitDegraded, "\(label), copy \(own + 1): each copy was read, so its match has its own box")
                #expect(others.isEmpty, "\(label), copy \(own + 1): its box also holds copies \(others.map { $0 + 1 })")
            }
        }
        #expect(owners.count == Self.starts.count, "\(label): each copy has a match of its own")

        let boxes = rows.map { RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: Self.name)) }
        let (file, results) = try await Typed.exportAndCheck(
            bytes, boxes: boxes, terms: [SensitiveTerm(text: Self.name, requiresTokenBoundary: false)],
            applied: AppliedSearchRecord(query: query, foundCount: rows.count), copy: copy)
        let after = try Typed.Shown(file), title = Typed.title(results)
        try #require(after.context.width == before.context.width && after.context.height == before.context.height,
                     "the page and its export are shown at one size")
        let covered = inks.map(after.black(in:))
        print("\(label) | black \(covered) | \(title)")
        for (index, share) in covered.enumerated() {
            #expect(share > 0.95, "\(label): \(share) of copy \(index + 1)'s place is black")
        }
    }
}
