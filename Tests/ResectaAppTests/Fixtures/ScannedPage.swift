import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// One page drawn as it is shown, 612 by 792 points, and stored in a file
// turned, cut from a larger sheet, or both. Where each word is printed is
// known from the drawing alone, in the page as shown, so a case can say where
// a box and its pixels belong without asking the app to turn or move a
// rectangle.

struct ScannedPage: CustomTestStringConvertible, Sendable {

    /// How the page's print is stored.
    enum Print: String, Sendable {
        case picture = "a picture"
        case pictureWithHiddenText = "a picture with hidden text over it"
        case typed = "typed text"
    }

    let print: Print
    /// The page's /Rotate: 0, or 90 for a sheet stored on its side.
    let turn: Int
    /// The visible page is cut from a larger sheet, so its corner is not at
    /// 0, 0. The sheet's own corner is: iOS counts from there in any case.
    let offset: Bool
    let lines: [String]

    nonisolated init(print: Print, turn: Int = 0, offset: Bool = false, lines: [String] = ScannedPage.letter) {
        (self.print, self.turn, self.offset, self.lines) = (print, turn, offset, lines)
    }

    nonisolated var testDescription: String {
        "\(print.rawValue)\(turn == 0 ? "" : ", turned \(turn)")\(offset ? ", offset" : "")"
    }

    nonisolated static let letter = [
        "Statement of services for March",
        "Reviewed by Marisol Vance on Tuesday",
        "Write to rowan.hale@example.com before noon",
        "The file is closed after one year",
    ]

    // MARK: - The page as shown

    nonisolated static let size = CGSize(width: 612, height: 792)
    /// The page's pixels at 300 dots per inch, the quality a run uses unless
    /// the person chose another.
    nonisolated static let pixelsWide = 2550, pixelsHigh = 3300
    private nonisolated static let fontSize: CGFloat = 16
    private nonisolated static let left: CGFloat = 72

    private nonisolated func baseline(_ line: Int) -> CGFloat { 690 - 24 * CGFloat(line) }

    private nonisolated static func typeset(_ text: String) -> CTLine {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        let attributes = [kCTFontAttributeName as String: font] as CFDictionary
        return CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, text as CFString, attributes)!)
    }

    private nonisolated func drawLines(in ctx: CGContext) {
        ctx.setFillColor(gray: 0, alpha: 1)
        ctx.textMatrix = .identity
        for (i, text) in lines.enumerated() {
            ctx.textPosition = CGPoint(x: Self.left, y: baseline(i))
            CTLineDraw(Self.typeset(text), ctx)
        }
    }

    /// The pixels `word` is printed on: its full width, from just under its
    /// baseline to the height of a capital.
    func pixels(of word: String) throws -> PixelArea {
        let line = try #require(lines.firstIndex { $0.contains(word) }, "\(word) is printed")
        return area(line: line, range: (lines[line] as NSString).range(of: word))
    }

    /// The pixels of every place `value` is printed, one area for each line it
    /// stands on. A value may run from the end of one line to the start of the
    /// next, broken at one of its spaces.
    func areas(of value: String) throws -> [PixelArea] {
        var found: [PixelArea] = []
        let words = value.components(separatedBy: " ")
        for (i, line) in lines.enumerated() {
            let text = line as NSString
            var from = 0
            while from < text.length {
                let range = text.range(of: value, options: .literal, range: NSRange(location: from, length: text.length - from))
                guard range.location != NSNotFound else { break }
                found.append(area(line: i, range: range))
                from = range.location + range.length
            }
            guard i + 1 < lines.count else { continue }
            let next = lines[i + 1] as NSString
            for cut in words.indices.dropFirst() {
                let head = words[..<cut].joined(separator: " "), tail = words[cut...].joined(separator: " ")
                let start = text.range(of: head, options: [.literal, .backwards, .anchored])
                let end = next.range(of: tail, options: [.literal, .anchored])
                guard start.location != NSNotFound, end.location != NSNotFound else { continue }
                found += [area(line: i, range: start), area(line: i + 1, range: end)]
            }
        }
        try #require(!found.isEmpty, "\(value) is printed")
        return found
    }

    /// The pixels of the characters `range` of one line.
    private func area(line: Int, range: NSRange) -> PixelArea {
        let set = Self.typeset(lines[line])
        let x0 = Self.left + CTLineGetOffsetForStringIndex(set, range.location, nil)
        let x1 = Self.left + CTLineGetOffsetForStringIndex(set, range.location + range.length, nil)
        let scale = CGFloat(Self.pixelsWide) / Self.size.width
        return PixelArea(minX: Int((x0 * scale).rounded(.up)), maxX: Int((x1 * scale).rounded(.down)),
                         minRow: Int(((Self.size.height - baseline(line) - 11) * scale).rounded(.up)),
                         maxRow: Int(((Self.size.height - baseline(line) + 1) * scale).rounded(.down)))
    }

    /// The page as drawn, before it is stored or read by anything.
    nonisolated func picture() throws -> GrayPage {
        try GrayPage { ctx in
            ctx.scaleBy(x: CGFloat(Self.pixelsWide) / Self.size.width, y: CGFloat(Self.pixelsHigh) / Self.size.height)
            drawLines(in: ctx)
        }
    }

    // MARK: - The file

    func document() throws -> PDFDocument {
        let across = turn == 0 ? Self.size : CGSize(width: Self.size.height, height: Self.size.width)
        var crop = CGRect(origin: offset ? CGPoint(x: 51, y: 44) : .zero, size: across)
        var media = offset ? CGRect(x: 0, y: 0, width: across.width + 130, height: across.height + 95) : crop
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        let boxes = [kCGPDFContextMediaBox as String: Data(bytes: &media, count: MemoryLayout<CGRect>.size),
                     kCGPDFContextCropBox as String: Data(bytes: &crop, count: MemoryLayout<CGRect>.size)]
        ctx.beginPDFPage(boxes as CFDictionary)
        // From the page as shown to the sheet: a page shown a quarter turn
        // clockwise is stored a quarter turn the other way.
        ctx.concatenate(turn == 0
            ? CGAffineTransform(translationX: crop.minX, y: crop.minY)
            : CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: crop.minX + across.width, ty: crop.minY))
        if print != .typed { ctx.draw(try picture().image(), in: CGRect(origin: .zero, size: Self.size)) }
        if print == .pictureWithHiddenText { ctx.setTextDrawingMode(.invisible) }
        if print != .picture { drawLines(in: ctx) }
        ctx.endPDFPage()
        ctx.closePDF()

        let made = try #require(PDFDocument(data: data as Data), "the made page opens")
        try #require(made.page(at: 0)).rotation = turn
        let bytes = try #require(made.dataRepresentation())
        let stored = try #require(PDFDocument(data: bytes), "the stored page opens")
        let page = try #require(stored.page(at: 0))
        try #require(page.rotation == turn && page.bounds(for: .cropBox) == crop, "the page is stored as asked")
        return stored
    }

    /// A coordinator editing the page, with the text layer read as an import
    /// reads it.
    @MainActor func loaded(coverOtherWords: Bool) throws -> PipelineCoordinator {
        let document = try document()
        let coord = makeLoadedCoordinator(document: document)
        coord.documentState.textLayerStatus = [0: TextLayerDetector.detectTextLayer(try #require(document.page(at: 0)))]
        coord.settingsState.boxesAcrossColumn = coverOtherWords
        return coord
    }
}

// MARK: - Pixels

/// A rectangle of pixels, rows counted from the page's top, its ends left out.
struct PixelArea: Equatable, CustomStringConvertible {
    var minX, maxX, minRow, maxRow: Int

    func contains(_ x: Int, _ row: Int) -> Bool { x >= minX && x < maxX && row >= minRow && row < maxRow }
    func grown(by n: Int) -> PixelArea { PixelArea(minX: minX - n, maxX: maxX + n, minRow: minRow - n, maxRow: maxRow + n) }
    var description: String { "x \(minX)..<\(maxX), rows \(minRow)..<\(maxRow)" }
}

/// A page in gray at 300 dots per inch, its first row at the top.
struct GrayPage {
    private(set) var pixels: [UInt8]
    static let wide = ScannedPage.pixelsWide, high = ScannedPage.pixelsHigh

    /// White paper with `draw`'s drawing on it, in pixels from the bottom-left.
    nonisolated init(_ draw: (CGContext) throws -> Void) throws {
        var made = [UInt8](repeating: 255, count: ScannedPage.pixelsWide * ScannedPage.pixelsHigh)
        try made.withUnsafeMutableBytes { raw in
            let ctx = try #require(CGContext(data: raw.baseAddress, width: ScannedPage.pixelsWide, height: ScannedPage.pixelsHigh,
                                             bitsPerComponent: 8, bytesPerRow: ScannedPage.pixelsWide,
                                             space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
            try draw(ctx)
        }
        pixels = made
    }

    /// The one page of the file a run made.
    init(output url: URL) throws {
        let file = try #require(PDFDocument(url: url), "the file opens")
        let page = try #require(file.page(at: 0))
        let box = page.bounds(for: .cropBox)
        try #require(file.pageCount == 1 && page.rotation == 0 && abs(box.width - ScannedPage.size.width) < 1
                     && abs(box.height - ScannedPage.size.height) < 1, "the file's page is the page as shown: \(box), \(page.rotation)")
        try self.init { ctx in
            ctx.scaleBy(x: CGFloat(Self.wide) / box.width, y: CGFloat(Self.high) / box.height)
            page.draw(with: .cropBox, to: ctx)
        }
    }

    nonisolated func image() throws -> CGImage {
        let provider = try #require(CGDataProvider(data: Data(pixels) as CFData))
        return try #require(CGImage(width: ScannedPage.pixelsWide, height: ScannedPage.pixelsHigh, bitsPerComponent: 8,
                                    bitsPerPixel: 8, bytesPerRow: ScannedPage.pixelsWide, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue), provider: provider,
                                    decode: nil, shouldInterpolate: false, intent: .defaultIntent))
    }

    /// The share of `area` that is black.
    func black(in area: PixelArea) -> Double {
        share(of: area) { x, row in pixels[row * Self.wide + x] < 48 }
    }

    /// The share of `area` that is not as `other` has it.
    func changed(from other: GrayPage, in area: PixelArea) -> Double {
        share(of: area) { x, row in differs(from: other, x, row) }
    }

    /// How many pixels outside every one of `areas` are not as `other` has them.
    func changed(from other: GrayPage, outside areas: [PixelArea]) -> Int {
        var count = 0
        for row in 0..<Self.high {
            for x in 0..<Self.wide where differs(from: other, x, row) && !areas.contains(where: { $0.contains(x, row) }) {
                count += 1
            }
        }
        return count
    }

    private func differs(from other: GrayPage, _ x: Int, _ row: Int) -> Bool {
        abs(Int(pixels[row * Self.wide + x]) - Int(other.pixels[row * Self.wide + x])) > 110
    }

    private func share(of area: PixelArea, where counts: (Int, Int) -> Bool) -> Double {
        var hits = 0, all = 0
        for row in max(0, area.minRow)..<min(Self.high, area.maxRow) {
            for x in max(0, area.minX)..<min(Self.wide, area.maxX) {
                all += 1
                if counts(x, row) { hits += 1 }
            }
        }
        return all == 0 ? 0 : Double(hits) / Double(all)
    }
}
