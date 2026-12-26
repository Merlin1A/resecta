import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// Pages whose box does not start at 0,0, or whose crop box is smaller or larger
// than the page. PDFKit on iOS 26.4.1 writes the search copy of some of them with
// another box and moves the print with it. The copy is compared by turn and size,
// not by where its box begins (`ShownPageCopy`), so these tests hold, on the
// system they run on, that a box of Search or Scan, or one the ink fit made on
// its own further copy, still covers its print in the exported picture. Where the
// print lies is reckoned from the file as it is written, never from the app's own
// search, so a fault in that search does not move the measure with the box. Lines
// that begin with BOX say what each page gave.
@Suite("Search's copy of a page whose box is written in another way", .serialized, .tags(.search))
struct PageBoxCopyTests {
    typealias Typed = DecimalPageTurnCopyTests

    /// A page whose box is written in another way, its turn a whole number.
    struct BoxForm: Sendable, CustomTestStringConvertible {
        let name: String, boxes: String, turn: String
        var testDescription: String { "\(name), turn \(turn)" }
    }

    static let boxForms = [
        BoxForm(name: "a page that starts at 0,0 (the control)", boxes: "/MediaBox [0 0 612 792]", turn: "0"),
        BoxForm(name: "a crop box inside a page that starts at 0,0", boxes: "/MediaBox [0 0 612 792] /CropBox [36 36 576 756]", turn: "0"),
        BoxForm(name: "a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762]", turn: "0"),
        BoxForm(name: "a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762]", turn: "90"),
        BoxForm(name: "a page that starts at 50,50", boxes: "/MediaBox [50 50 662 842]", turn: "0"),
        BoxForm(name: "a page that starts at 50,50", boxes: "/MediaBox [50 50 662 842]", turn: "270"),
        BoxForm(name: "a crop box inside a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762] /CropBox [16 6 556 726]", turn: "0"),
        BoxForm(name: "a crop box inside a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762] /CropBox [16 6 556 726]", turn: "90"),
        BoxForm(name: "a crop box inside a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762] /CropBox [16 6 556 726]", turn: "180"),
        BoxForm(name: "a crop box inside a page that starts at -20,-30", boxes: "/MediaBox [-20 -30 592 762] /CropBox [16 6 556 726]", turn: "270"),
        BoxForm(name: "a crop box larger than the page", boxes: "/MediaBox [0 0 612 792] /CropBox [-50 -50 700 900]", turn: "0"),
        BoxForm(name: "a crop box larger than the page", boxes: "/MediaBox [0 0 612 792] /CropBox [-50 -50 700 900]", turn: "90"),
    ]

    /// How the print is asked for: a typed word; a street address or a name
    /// Scan reads in the page's text; the address on a page that is only a picture.
    enum Asked: String, CaseIterable, Sendable {
        case search, scan, name, picture
        var listed: Typed.Listed? {
            switch self {
            case .search: nil
            case .scan, .picture: .address
            case .name: .name
            }
        }
        var query: AppliedSearchQuery {
            guard self != .search else { return AppliedSearchQuery(kind: .text(Typed.word), options: SearchOptions()) }
            return AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions(includeOCR: self == .picture))
        }
        /// The place of the rows that list the value, as one share of the page; null for none.
        func place(_ rows: [SearchResult]) -> CGRect {
            rows.filter { $0.hasBox && (listed == nil || $0.piiCategory == listed?.category) }.reduce(.null) { $0.union($1.normalizedRect) }
        }
    }

    /// The typed page as a picture, 200 dots to the inch, on a page with this
    /// box and turn; with the same line as hidden text over it, starting at
    /// `hidden`, or with none.
    static func pictureFile(_ line: String, form: BoxForm, hidden: CGPoint? = nil) throws -> Data {
        let typed = Typed.Sheet(turn: "0", laid: false).file(line)
        let provider = try #require(CGDataProvider(data: typed as CFData))
        let page = try #require(CGPDFDocument(provider)?.page(at: 1))
        let wide = 1700, high = 2200
        let context = try #require(CGContext(
            data: nil, width: wide, height: high, bitsPerComponent: 8, bytesPerRow: wide,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: wide, height: high))
        context.scaleBy(x: CGFloat(wide) / 612, y: CGFloat(high) / 792)
        context.drawPDFPage(page)
        let pixels = Data(bytes: try #require(context.data), count: wide * high)
        let text = hidden.map { " BT 3 Tr /F1 16 Tf \(Int($0.x)) \(Int($0.y)) Td (\(line)) Tj ET" } ?? ""
        let content = "q 612 0 0 792 0 0 cm /Im0 Do Q" + text
        let objects: [(head: String, stream: Data?)] = [
            ("<< /Type /Catalog /Pages 2 0 R >>", nil),
            ("<< /Type /Pages /Kids [3 0 R] /Count 1 >>", nil),
            ("<< /Type /Page /Parent 2 0 R \(form.boxes) /Rotate \(form.turn) /Contents 4 0 R /Resources << /XObject << /Im0 5 0 R >> /Font << /F1 6 0 R >> >> >>", nil),
            ("<< /Length \(content.utf8.count) >>", Data(content.utf8)),
            ("<< /Type /XObject /Subtype /Image /Width \(wide) /Height \(high) /ColorSpace /DeviceGray /BitsPerComponent 8 /Length \(pixels.count) >>", pixels),
            ("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica /Encoding /WinAnsiEncoding >>", nil),
        ]
        var out = Data("%PDF-1.4\n".utf8), offsets: [Int] = []
        for (index, object) in objects.enumerated() {
            offsets.append(out.count)
            out.append(Data("\(index + 1) 0 obj\n\(object.head)\n".utf8))
            if let stream = object.stream {
                out.append(Data("stream\n".utf8)); out.append(stream); out.append(Data("\nendstream\n".utf8))
            }
            out.append(Data("endobj\n".utf8))
        }
        let start = out.count
        let table = offsets.map { String(format: "%010d 00000 n \n", $0) }.joined()
        out.append(Data("xref\n0 \(objects.count + 1)\n0000000000 65535 f \n\(table)trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(start)\n%%EOF\n".utf8))
        return out
    }

    /// A page as PDFKit shows it, in gray, 2 pixels to the point.
    private struct Seen {
        let pixels: [UInt8], wide: Int, high: Int

        init(_ page: PDFPage) throws {
            let box = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
            let across = Int(((turned ? box.height : box.width) * 2).rounded())
            let down = Int(((turned ? box.width : box.height) * 2).rounded())
            let context = try #require(CGContext(
                data: nil, width: across, height: down, bitsPerComponent: 8, bytesPerRow: across,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: across, height: down))
            context.scaleBy(x: 2, y: 2)
            page.draw(with: .cropBox, to: context)
            let data = try #require(context.data)
            pixels = Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: across * down))
            wide = across
            high = down
        }

        /// Pixels from the bottom-left; white outside the page.
        private func gray(_ x: Int, _ y: Int) -> UInt8 {
            guard x >= 0, y >= 0, x < wide, y < high else { return 255 }
            return pixels[(high - 1 - y) * wide + x]
        }

        /// The smallest rectangle around the ink inside `share` of the page.
        func ink(in share: CGRect) -> CGRect {
            var found = CGRect.null
            for y in Int(share.minY * CGFloat(high))..<Int((share.maxY * CGFloat(high)).rounded(.up)) {
                for x in Int(share.minX * CGFloat(wide))..<Int((share.maxX * CGFloat(wide)).rounded(.up)) where gray(x, y) < 128 {
                    found = found.union(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            return found
        }

        func black(in area: CGRect) -> Double {
            var hits = 0, all = 0
            for y in Int(area.minY)..<Int(area.maxY) {
                for x in Int(area.minX)..<Int(area.maxX) {
                    all += 1
                    if gray(x, y) < 40 { hits += 1 }
                }
            }
            return all == 0 ? 0 : Double(hits) / Double(all)
        }
    }

    private static func boxes(of page: PDFPage) -> String {
        let drawn = page.pageRef.map { "crop \($0.getBoxRect(.cropBox)) media \($0.getBoxRect(.mediaBox))" } ?? "none"
        return "PDFKit crop \(page.bounds(for: .cropBox)) media \(page.bounds(for: .mediaBox)), CoreGraphics \(drawn)"
    }

    /// Where the file prints `value`, as a share of the page as it is shown.
    /// Each file here prints the typed page's line at that page's place, 72,700
    /// in 16 points; the page's own box and turn then say where it is seen.
    private static func printPlace(of value: String, in line: String, on page: PDFPage) throws -> CGRect {
        let typed = try #require(PDFDocument(data: Typed.Sheet(turn: "0", laid: false).file(line)))
        let typedPage = try #require(typed.page(at: 0))
        let printedAt = try #require(typed.findString(value, withOptions: []).first).bounds(for: typedPage)
        try #require(printedAt.minX >= 72 && printedAt.minY < 700 && printedAt.maxY > 700, "the line is written at 72,700: \(printedAt)")
        let shownAt = printedAt.applying(page.transform(for: .cropBox))
        let crop = page.bounds(for: .cropBox), turned = page.rotation % 180 != 0
        let width = turned ? crop.height : crop.width, height = turned ? crop.width : crop.height
        return CGRect(x: shownAt.minX / width, y: shownAt.minY / height, width: shownAt.width / width, height: shownAt.height / height)
    }

    /// How far the print reaches out of the box on its worst side, as a share of the page; below 0 when it lies inside.
    private static func bare(_ print: CGRect, under box: CGRect) -> CGFloat {
        max(box.minX - print.minX, box.minY - print.minY, print.maxX - box.maxX, print.maxY - box.maxY)
    }

    private static func timesItsSize(_ box: CGRect, _ print: CGRect) -> CGFloat {
        box.width * box.height / (print.width * print.height)
    }

    private static func rows(_ document: SendablePDFDocument, _ query: AppliedSearchQuery) async -> [SearchResult] {
        let searcher = DocumentSearcher()
        await searcher.setThresholdVector(Typed.balanced.thresholdVector)
        var rows: [SearchResult] = []
        for await row in searcher.search(document, mode: query.searchMode, progress: { _, _ in }) { rows.append(row) }
        return rows
    }

    @Test("On a page whose box is written in another way, a box of Search or Scan covers its print in the exported picture",
          .timeLimit(.minutes(5)), arguments: boxForms, Asked.allCases)
    func boxIsOnItsPrint(form: BoxForm, asked: Asked) async throws {
        DocumentSearcher.startNewInkFitSession()
        let value = asked.listed?.rawValue ?? Typed.word, line = asked.listed?.line ?? Typed.line
        let bytes = try asked == .picture ? Self.pictureFile(line, form: form)
            : Typed.Sheet(turn: form.turn, laid: false).file(line, boxes: form.boxes)
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Typed.searchCopy(of: source), copied = try #require(copy.document.page(at: 0))
        let label = "BOX \(form.testDescription), \(asked.rawValue)"
        print("\(label) | shown \(page.rotation) \(Self.boxes(of: page))")
        print("\(label) | copy \(copied.rotation) \(Self.boxes(of: copied))")
        let word = source.findString(value, withOptions: []).first?.bounds(for: page) ?? .null
        let copiedWord = copy.document.findString(value, withOptions: []).first?.bounds(for: copied) ?? .null
        print("\(label) | print at \(word) in the page, \(copiedWord) in the copy")

        // The print's place from the file, and the same search on the open document and on the copy.
        let place = try Self.printPlace(of: value, in: line, on: page)
        let query = asked.query
        let own = await Self.rows(SendablePDFDocument(source), query), listed = await Self.rows(copy, query)
        let ownPlace = asked.place(own), copiedPlace = asked.place(listed)
        print("\(label) | listed on the page \(own.map(\.matchedText)), on the copy \(listed.map(\.matchedText))")
        #expect(ownPlace.isNull == copiedPlace.isNull, "\(label): listed on one of the two alone")
        // A system with no model for names may list none: then nothing was asked of the box.
        if asked == .name, ownPlace.isNull { print("\(label) | NOT ASKED: no name is listed on this system"); return }
        try #require(!ownPlace.isNull && !copiedPlace.isNull, "\(label): the value is listed")
        let gap = max(abs(copiedPlace.minX - ownPlace.minX), abs(copiedPlace.minY - ownPlace.minY),
                      abs(copiedPlace.maxX - ownPlace.maxX), abs(copiedPlace.maxY - ownPlace.maxY))
        print("\(label) | the box lies \(gap) of the page off: \(copiedPlace), on the page itself \(ownPlace)")
        #expect(gap < (asked == .picture ? 0.01 : 0.002), "\(label): the copy's box lies \(gap) of the page off the open page's")
        for (box, whose) in [(ownPlace, "the open page"), (copiedPlace, "the copy")] {
            let bare = Self.bare(place, under: box), times = Self.timesItsSize(box, place)
            print("\(label) | the box of \(whose): the print at \(place) reaches \(bare) of the page out of it, and it is \(times) times the print")
            #expect(bare < (asked == .picture ? 0.005 : 0.002), "\(label), \(whose): the print reaches \(bare) of the page out of its box")
        }

        try await Self.exportAndMeasure(label, bytes: bytes, page: page, place: place, listed: listed, query: query, copy: copy)
    }

    @Test("On a page whose box is written in another way, a box fitted to a scan under hidden text covers its print",
          .timeLimit(.minutes(5)), arguments: boxForms)
    func fittedBoxIsOnItsPrint(form: BoxForm) async throws {
        DocumentSearcher.startNewInkFitSession()
        let line = Typed.Listed.address.line
        // The hidden line starts 3 points off the print, so its own place is not the print's.
        let bytes = try Self.pictureFile(line, form: form, hidden: CGPoint(x: 75, y: 697))
        let source = try #require(PDFDocument(data: bytes)), page = try #require(source.page(at: 0))
        let copy = try Typed.searchCopy(of: source), copied = try #require(copy.document.page(at: 0))
        let label = "BOX \(form.testDescription), hidden text"
        print("\(label) | shown \(page.rotation) \(Self.boxes(of: page))")
        print("\(label) | copy \(copied.rotation) \(Self.boxes(of: copied))")

        // The picture fills 0,0 to 612,792, so its print lies where the typed page has it.
        let place = try Self.printPlace(of: Typed.Listed.address.rawValue, in: line, on: page)

        // The count is kept by the document's address, which a document an
        // earlier test freed may have held: only the copy made here counts.
        let before = PrivatePDFCopies.shared.madeCount(of: copy.document)
        // Recognition is off, so each row comes from the hidden text and its box from the fit.
        let query = AppliedSearchQuery(kind: .piiScan(categories: Set(PIICategory.allCases)), options: SearchOptions(includeOCR: false))
        let listed = await Self.rows(copy, query)
        let fitted = Asked.scan.place(listed)
        print("\(label) | listed \(listed.map(\.matchedText)) at \(fitted), the print is at \(place)")
        try #require(!fitted.isNull, "\(label): the address is listed")
        // A close fit was 1.3 to 2.4 times its print's area, the fit's wide fall-back 7 to 12 times: printed, not asked.
        let bare = Self.bare(place, under: fitted)
        print("\(label) | the box is \(Self.timesItsSize(fitted, place)) times the print, which reaches \(bare) of the page out of it")
        // Asked of the box itself: the export grows a box to the ink it touches,
        // so the picture alone can hide a box a few points off its print.
        #expect(bare < 0.005, "\(label): the print reaches \(bare) of the page out of its box")
        #expect(PrivatePDFCopies.shared.madeCount(of: copy.document) - before == 1, "\(label): the box was fitted on a further copy of the page")
        try await Self.exportAndMeasure(label, bytes: bytes, page: page, place: place, listed: listed, query: query, copy: copy)
    }

    /// Every row applied and the page exported: how much of the print at `place` is black, each check, and the title.
    private static func exportAndMeasure(
        _ label: String, bytes: Data, page: PDFPage, place: CGRect, listed: [SearchResult], query: AppliedSearchQuery, copy: SendablePDFDocument
    ) async throws {
        let before = try Seen(page), ink = before.ink(in: place)
        try #require(!ink.isNull, "the value is printed at \(place)")
        let printed = before.black(in: ink)
        try #require(printed > 0.05 && printed < 0.7, "the paper shows between its letters: \(printed)")
        let boxes = listed.filter(\.hasBox).map {
            RedactionRegion(id: UUID(), normalizedRect: $0.normalizedRect, source: .searchMatch(term: $0.term))
        }
        let (file, results) = try await Typed.exportAndCheck(
            bytes, boxes: boxes, terms: listed.map { SensitiveTerm(text: $0.matchedText, requiresTokenBoundary: false) },
            applied: AppliedSearchRecord(query: query, foundCount: listed.count, scanConfiguration: query.isScan ? Typed.balanced : nil),
            copy: copy)
        let output = try #require(PDFDocument(data: file)), after = try Seen(try #require(output.page(at: 0)))
        let covered = after.wide == before.wide && after.high == before.high ? after.black(in: ink) : -1
        let title = Typed.title(results)
        print("\(label) | rows \(listed.count) | black \(covered), printed \(printed), sizes \(before.wide)x\(before.high) \(after.wide)x\(after.high) | \(title)")
        for result in results { print("\(label) |   \(result.name): \(result.status)") }
        #expect(covered > 0.95, "\(label): \(covered) of the print's place is black; \(title)")
        #expect(covered > 0.95 || title != "Checks Passed", "\(label): the print is bare and the title is \(title)")
    }
}
