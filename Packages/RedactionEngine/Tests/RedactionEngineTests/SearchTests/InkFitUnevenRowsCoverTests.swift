import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// One name on three rows of a scan, unevenly spaced. The first row has no
// hidden text and the third is misread, so two copies are hidden and two are
// read, though not the same ones. The second row was read right: it must be
// covered, however far below it the third one stands.

@Suite("Ink fit: three rows of one name, unevenly spaced, all covered", .serialized, .tags(.search))
struct InkFitUnevenRowsCoverTests {
    typealias Scan = InkFitCopiesOnAScanTests
    static let name = "Maria Jensen"

    /// The three rows, the second `first` points below the first, the third
    /// `second` points below that.
    static func rows(_ first: CGFloat, _ second: CGFloat) -> [Scan.Line] {
        [Scan.Line(hidden: "", printed: name, x: 72, y: 700), Scan.Line(hidden: name, x: 72, y: 700 - first),
         Scan.Line(hidden: name, printed: "Varia Jensen", x: 72, y: 700 - first - second)]
    }

    /// `Scan.scan`'s page, its hidden text as wide as the print, `tall`
    /// times as high and `raised` points above it.
    static func scan(_ lines: [Scan.Line], points: CGFloat, tall: CGFloat, raised: CGFloat = 0) throws -> PDFDocument {
        let printed = try #require(try Scan.scan(lines.map { Scan.Line(hidden: "", printed: $0.printed ?? $0.hidden, x: $0.x, y: $0.y) },
                                                 points: points, raised: 0).page(at: 0)?.pageRef)
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: Scan.size)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let page = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        page.beginPDFPage(nil)
        page.drawPDFPage(printed)
        page.setTextDrawingMode(.invisible)
        for line in lines where !line.hidden.isEmpty {
            page.textMatrix = CGAffineTransform(scaleX: 1, y: tall)
            page.textPosition = CGPoint(x: line.x, y: line.y + raised)
            CTLineDraw(Scan.typeset(line.hidden, points), page)
        }
        page.endPDFPage()
        page.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }

    static func bare(_ document: PDFDocument, _ lines: [Scan.Line], points: CGFloat,
                     includeOCR: Bool = false) async throws -> (shares: [Double], wide: [Bool]) {
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Scan.search(document, name, includeOCR: true) : await Scan.hits(document, name)
        try #require(found.count >= 2)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Scan.size) }
        let shares = try lines.map {
            try PageImageInkFitTests.inkOutside(page, word: try Scan.print($0.printed ?? name, in: $0, points: points), boxes: boxes).share
        }
        return (shares, found.map(\.inkFitDegraded))
    }

    @Test("Rows 12 and 40 points apart: the second and the third row are covered", arguments: [false, true])
    func farThirdRow(includeOCR: Bool) async throws {
        let lines = Self.rows(12, 40)
        let result = try await Self.bare(try Scan.scan(lines, points: 11, raised: 0), lines, points: 11, includeOCR: includeOCR)
        Swift.print("ROWS 12 and 40 apart, recognition \(includeOCR): bare by row \(result.shares); wide \(result.wide)")
        #expect(result.shares[1] == 0 && result.shares[2] == 0, "bare by row \(result.shares)")
    }

    @Test("Small type, hidden text half as high as the print, the third row a little farther down than the second: the second row is covered")
    func thirdRowNearTheBound() async throws {
        for step in 0...16 {
            let below = 9 + 0.25 * CGFloat(step)
            let lines = Self.rows(9, below)
            let result = try await Self.bare(try Self.scan(lines, points: 8, tall: 0.5), lines, points: 8)
            Swift.print("ROWS 9 and \(below) apart, hidden text half as high: bare by row \(result.shares); wide \(result.wide)")
            #expect(result.shares[1] == 0, "\(below) points below: bare by row \(result.shares)")
        }
    }

    /// Hidden text much flatter than the print, and raised, so that the
    /// second row's match lies near enough to the first row's print to be
    /// given it: only then does the third row's distance decide. Whether the
    /// row is left bare where the count does not ask a pair's edges is for the
    /// planted fault on that condition to show.
    struct Flat: CustomTestStringConvertible, Sendable {
        let tall: CGFloat, raised: CGFloat
        var testDescription: String { "hidden text \(tall) as high, \(raised) points up" }
    }

    /// Whether the pages below are known to reach both sides of the bound on
    /// this system. iOS 27.2 reads small type with other letters: at most of
    /// the distances the second row comes back as "vana Jensen" or the like,
    /// no read word matches its hidden text, and its box is the wide one at
    /// all seventeen. The wide box covers the row, which is asked on every
    /// system; there the split is printed and not asked.
    static var reachesBothSides: Bool {
        #if !os(macOS)
        if #available(iOS 27, *) { return false }
        #endif
        return true
    }

    @Test("Hidden text much flatter than the print, the third row at every distance about the bound: the second row is covered",
          arguments: [Flat(tall: 0.5, raised: 2)])
    func thirdRowAboutTheBoundOfFlatText(flat: Flat) async throws {
        var tight: [CGFloat] = [], wide: [CGFloat] = []
        for step in 0...16 {
            let below = 9 + 0.25 * CGFloat(step)
            let lines = Self.rows(9, below)
            let page = try Self.scan(lines, points: 8, tall: flat.tall, raised: flat.raised)
            let result = try await Self.bare(page, lines, points: 8)
            Swift.print("ROWS 9 and \(below) apart, \(flat): bare by row \(result.shares); wide \(result.wide)")
            #expect(result.shares[1] == 0, "\(below) points below: bare by row \(result.shares); wide \(result.wide)")
            if result.wide[0] { wide.append(below) } else { tight.append(below) }
        }
        Swift.print("SPLIT \(flat): tight at \(tight), wide at \(wide)")
        if Self.reachesBothSides {
            #expect(!tight.isEmpty && !wide.isEmpty, "the pages reach both sides of the bound: tight at \(tight), wide at \(wide)")
        }
        #if os(macOS)
        // Recorded as a Mac reads these pages. The bound is held against the
        // row as it was read, and its read edge can move from page to page. On
        // iOS 26.4.1 the second row's top is read a point higher at some of
        // the distances: its box is wide at 9.5 and 9.75 points, tight from 10
        // to 10.5 and wide from 10.75, and the row is covered at every one.
        // So no order of tight and wide is asked on every system.
        #expect(tight.last == 10.5 && wide.first == 10.75,
                "a record of 2026-12-21, not a goal, the row is covered either way: its box is tight from 9 to 10.5 points and wide from 10.75 to 13; now tight at \(tight), wide at \(wide)")
        #endif
    }
}
