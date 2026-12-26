import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// A repeated line on a scan, searched whole: the print is a picture that text
// recognition reads, the hidden text another app's, a little above it. Every
// printed copy must be inside some match's box. (`InkFitCopiesTests` holds
// the matching itself; here the fit hands it the page's own hidden text.)

@Suite("Ink fit: a repeated line on a scan, searched", .serialized, .tags(.search))
struct InkFitCopiesOnAScanTests {
    struct Line {
        /// The hidden text, and what is printed where that differs.
        let hidden: String
        var printed: String?
        let x: CGFloat
        let y: CGFloat
    }

    static let size = CGSize(width: 612, height: 792)

    static func typeset(_ text: String, _ points: CGFloat) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica" as CFString, points, nil),
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 0, alpha: 1)]))
    }

    /// One page: a 300 dpi picture of the printed lines, and the hidden text
    /// over it, line by line in the order given, `raised` points higher and
    /// `left` points to the left. Each is a document of its own, as in the app,
    /// which starts a new session at each one it opens: pages that share a text
    /// and their picture's stored length share a key within a session, and
    /// nothing kept for one may answer for another.
    static func scan(_ lines: [Line], points: CGFloat, raised: CGFloat, left: CGFloat = 0) throws -> PDFDocument {
        DocumentSearcher.startNewInkFitSession()
        let scale: CGFloat = 300 / 72
        let picture = try #require(CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                             bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        picture.setFillColor(gray: 1, alpha: 1)
        picture.fill(CGRect(x: 0, y: 0, width: picture.width, height: picture.height))
        picture.scaleBy(x: scale, y: scale)
        for line in lines {
            picture.textPosition = CGPoint(x: line.x, y: line.y)
            CTLineDraw(typeset(line.printed ?? line.hidden, points), picture)
        }
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: size)
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let page = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        page.beginPDFPage(nil)
        page.draw(try #require(picture.makeImage()), in: media)
        page.setTextDrawingMode(.invisible)
        for line in lines {
            page.textPosition = CGPoint(x: line.x - left, y: line.y + raised)
            CTLineDraw(typeset(line.hidden, points), page)
        }
        page.endPDFPage()
        page.closePDF()
        return try #require(PDFDocument(data: data as Data))
    }

    /// Where `word` is printed in `line` (its glyphs' columns, its line's rows).
    static func print(_ word: String, in line: Line, points: CGFloat) throws -> CGRect {
        let text = line.printed ?? line.hidden, set = typeset(text, points), at = (text as NSString).range(of: word)
        try #require(at.location != NSNotFound, "\(word) is printed in \(text)")
        let x0 = CTLineGetOffsetForStringIndex(set, at.location, nil), x1 = CTLineGetOffsetForStringIndex(set, NSMaxRange(at), nil)
        return CGRect(x: line.x + x0, y: line.y, width: x1 - x0, height: 0.5 * points)
    }

    /// A page's first search, which shows that no words are kept under the
    /// page's key: they would be an earlier page's.
    static func search(_ document: PDFDocument, _ query: String, includeOCR: Bool) async -> [SearchResult] {
        let kept = document.page(at: 0).flatMap { page in
            page.pageRef.map { InkTokenCache.key(page: page, cgPage: $0, visual: page.bounds(for: .cropBox).size) }
        }.map { InkTokenCache.shared.value(for: $0) != nil }
        Swift.print("KEPT session \(InkFitSession.shared.salt), recognition \(includeOCR): \(kept.map { $0 ? "yes" : "no" } ?? "no page")")
        #expect(kept == false, "words are kept for this page before its first search")
        return await PageImageInkFitTests.hits(document, query, includeOCR: includeOCR)
    }

    /// The matches of `query` by the hidden text alone, searched again while
    /// one is degraded (a busy host can leave a fit so), four times at most.
    static func hits(_ document: PDFDocument, _ query: String) async -> [SearchResult] {
        var found = await search(document, query, includeOCR: false)
        for _ in 0..<3 where found.contains(where: \.inkFitDegraded) {
            found = await PageImageInkFitTests.hits(document, query, includeOCR: false)
        }
        return found
    }

    /// The matches by where their hidden text stands, whatever order they were
    /// found in and wherever their boxes reach.
    static func leftToRight(_ found: [SearchResult], count: Int) throws -> [SearchResult] {
        try #require(found.count == count && found.allSatisfy { $0.textLayerRect != nil })
        return found.sorted { ($0.textLayerRect?.midX ?? 0) < ($1.textLayerRect?.midX ?? 0) }
    }

    @Test("Two columns of one name on two rows at single spacing: each match's own box covers its own copy")
    func columnsAndRows() async throws {
        let name = "Maria Jensen", points: CGFloat = 11
        // Written one column after the other, as the columns of a form are.
        let lines = [72, 330].flatMap { x in [700, 687.35].map { y in Line(hidden: name, x: x, y: y) } } as [Line]
        let document = try Self.scan(lines, points: points, raised: 3)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        // In the hidden text's order, which is the lines'.
        try #require(found.count == 4)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        for (index, line) in lines.enumerated() {
            let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: line, points: points), boxes: [boxes[index]])
            #expect(outside.share == 0, "copy \(index + 1): \(outside.share) of its ink is outside its match's box; boxes \(boxes)")
        }
        if PageImageInkFitTests.expectsEveryFitNotDegraded {
            #expect(!found.contains { $0.inkFitDegraded }, "each copy was read, so each match has its own box")
        }
    }

    @Test("A name on two rows, the lower one printed with a wrong letter, and printed once more below without hidden text: the lower one is covered")
    func misprintedRowAboveAPrintOnlyRow() async throws {
        // As many copies hidden as read, but the second read one is the
        // print without hidden text, farther down than any layer drifts.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 72, y: 700), Line(hidden: name, printed: "Varia Jensen", x: 72, y: 687.35),
                     Line(hidden: "", printed: name, x: 72, y: 650)]
        let document = try Self.scan(lines, points: points, raised: 0)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        try #require(found.count == 2)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        for (index, word) in [name, "Varia Jensen"].enumerated() {
            let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(word, in: lines[index], points: points), boxes: boxes)
            #expect(outside.share == 0, "\(word): \(outside.share) of its ink is outside every box; boxes \(boxes)")
        }
    }

    @Test("A name printed on two rows, hidden text on the lower one alone: the lower one is covered", arguments: [0, 3] as [CGFloat])
    func hiddenOnTheLowerRowAlone(raised: CGFloat) async throws {
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: "", printed: name, x: 72, y: 700), Line(hidden: name, x: 72, y: 687.35)]
        let document = try Self.scan(lines, points: points, raised: raised)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        try #require(found.count == 1)
        let box = PageImageInkFitTests.points(found[0].normalizedRect, Self.size)
        let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: lines[1], points: points), boxes: [box])
        #expect(outside.share == 0, "\(outside.share) of its ink is outside the box; box \(box)")
    }

    /// A name on two rows at single spacing, its hidden text `left` points to
    /// the left of the print and `raised` above it: the page, the share of
    /// each print's ink outside every box of the matches found, and outside
    /// its own match's box alone. `lower` is what the lower row prints, where
    /// that differs.
    static func farLayer(left: CGFloat, raised: CGFloat, includeOCR: Bool, lower: String? = nil) async throws
        -> (found: [SearchResult], outside: [Double], own: [Double]) {
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 200, y: 700), Line(hidden: name, printed: lower, x: 200, y: 687.35)]
        let document = try scan(lines, points: points, raised: raised, left: left)
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Self.search(document, name, includeOCR: true) : await hits(document, name)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, size) }
        let words = try lines.map { try print($0.printed ?? name, in: $0, points: points) }
        try #require(boxes.count >= words.count, "each row has a match")
        return (found, try words.map { try PageImageInkFitTests.inkOutside(page, word: $0, boxes: boxes).share },
                try zip(words, boxes).map { try PageImageInkFitTests.inkOutside(page, word: $0, boxes: [$1]).share })
    }

    @Test("A name on two rows whose hidden text lies far to the left of its print, recognition on: both rows are covered",
          arguments: [40, 80, 110] as [CGFloat], [-3, 0, 3] as [CGFloat])
    func farLayerWithRecognition(left: CGFloat, raised: CGFloat) async throws {
        let (found, outside, _) = try await Self.farLayer(left: left, raised: raised, includeOCR: true)
        #expect(found.count >= 2)
        #expect(outside == [0, 0], "the share of each row's ink outside every box; boxes \(found.map(\.normalizedRect))")
    }

    @Test("The same with recognition off: both rows are covered by boxes of their own, or the match says its box is wide",
          arguments: [40, 80, 110] as [CGFloat], [-3, 0, 3] as [CGFloat])
    func farLayerWithoutRecognition(left: CGFloat, raised: CGFloat) async throws {
        let (found, outside, _) = try await Self.farLayer(left: left, raised: raised, includeOCR: false)
        try #require(found.count == 2)
        for (index, share) in outside.enumerated() {
            #expect(share == 0 || found[index].inkFitDegraded, "row \(index + 1): \(share) of its ink is outside, and nothing says so")
        }
        if left == 40, PageImageInkFitTests.expectsEveryFitNotDegraded {
            #expect(outside == [0, 0])
            #expect(!found.contains { $0.inkFitDegraded })
        }
    }

    @Test("Hidden text 80 points to the left and the lower row printed with a wrong letter: the upper row's own box covers it whole",
          arguments: [false, true], [0, 3] as [CGFloat])
    func farLayerOneMisread(includeOCR: Bool, raised: CGFloat) async throws {
        // The hidden name stands twice and was read once, so which print is
        // whose is not known, and both matches get the wide box. That box
        // ends short of the prints; the letters alone would place the upper
        // row's match on its print, so its box holds that place too.
        let (found, outside, own) = try await Self.farLayer(left: 80, raised: raised, includeOCR: includeOCR, lower: "Varia Jensen")
        #expect(found.count == 2, "\(found.map(\.source))")
        let wide = found.map(\.inkFitDegraded)
        #expect(wide == [true, true], "marked as wide: \(wide)")
        #expect(outside == [0, 0], "the share of each row's ink outside every box; boxes \(found.map(\.normalizedRect))")
        #expect(own[0] == 0, "\(own[0]) of the upper row's ink is outside its own box")
        // Its own box alone covers the lower row in part, as it did before
        // copies were counted where the hidden text is level with the print.
        #expect(own[1] > 0.1 && own[1] < 0.4, "\(own[1]) of the lower row's ink is outside its own box")
        // Beside recognition's own results a match stands where its letters
        // put it, on the upper print, not where its wide box reaches: a box
        // that covers part of a recognised row does not take its place.
        let places = found.prefix(raised > 0 ? 2 : 1).map { $0.identityRect ?? $0.normalizedRect }
        #expect(places.allSatisfy { $0.height * Self.size.height < 16 && abs($0.midY * Self.size.height - 704) < 6 }, "\(places)")
    }

    @Test("Two rows, the lower one printed with a wrong letter, hidden text 3 points high: each row's own box covers its own print whole",
          arguments: [false, true])
    func oneRowAlone(includeOCR: Bool) async throws {
        let (found, _, own) = try await Self.farLayer(left: 0, raised: 3, includeOCR: includeOCR, lower: "Varia Jensen")
        #expect(own == [0, 0], "the share of each row's ink outside its own box; boxes \(found.map(\.normalizedRect))")
        let wide = found.prefix(2).map(\.inkFitDegraded)
        #expect(wide == [true, true], "marked as wide: \(wide)")
    }

    @Test("Two near columns, the left one printed with a wrong letter, hidden text far to the left: the right one's own box covers it whole",
          arguments: [8, 11] as [CGFloat])
    func wordsOfTwoPrints(points: CGFloat) async throws {
        // Word by word, the right column's match has its surname's nearest
        // print in the left column, and a box from there to its own first name.
        // In 11-point type that box lies past the drift bound; in small type
        // it does not, and nothing else would refuse it.
        // The right column is written first: so each is a line of its own.
        let name = "Maria Jensen", small = points < 10
        let lines = [Line(hidden: name, x: 360, y: 700), Line(hidden: name, printed: "Varia Jensen", x: small ? 245 : 240, y: 700)]
        let document = try Self.scan(lines, points: points, raised: 0, left: small ? 61 : 95)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        let right = try Self.leftToRight(found, count: 2)[1]
        let box = PageImageInkFitTests.points(right.normalizedRect, Self.size)
        let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: lines[0], points: points), boxes: [box])
        #expect(outside.share == 0, "\(outside.share) of its ink is outside its box \(box)")
        #expect(right.inkFitDegraded, "marked as wide")
    }

    @Test("Three rows 24 points apart, the first printed with a wrong letter, the last without hidden text, 80 points to the left: the second row's own box covers it whole")
    func copyTooFarBelow() async throws {
        // Two hidden copies and two read ones, matched in order: each gets the
        // row below its own, which is too far off to be it.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, printed: "Varia Jensen", x: 200, y: 700), Line(hidden: name, x: 200, y: 676),
                     Line(hidden: "", printed: name, x: 200, y: 652)]
        let document = try Self.scan(lines, points: points, raised: 0, left: 80)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        try #require(found.count == 2)
        let box = PageImageInkFitTests.points(found[1].normalizedRect, Self.size)
        let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: lines[1], points: points), boxes: [box])
        #expect(outside.share == 0, "\(outside.share) of its ink is outside its box \(box)")
        #expect(found[1].inkFitDegraded, "marked as wide")
    }

    @Test("A list of one name, its second row printed with a wrong letter and a later row's name not in the hidden text: the second row is covered by its own box",
          arguments: [["Maria Jensen", "Maria Jensen", ""], ["Maria Jensen", "Maria Jensen", "Maria Jensen", "Maria Jensen", "Maria Jcnsen", "Maria Jensen"]],
          [false, true])
    func countAgreesByChance(hidden: [String], includeOCR: Bool) async throws {
        // As many copies hidden as read, one a row, though not the same rows:
        // the count gives the second row's match the print below its own.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = hidden.enumerated().map {
            Line(hidden: $1, printed: $0 == 1 ? "Varia Jensen" : name, x: 72, y: 700 - 12.65 * CGFloat($0))
        }
        let document = try Self.scan(lines, points: points, raised: 0)
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Self.search(document, name, includeOCR: true) : await Self.hits(document, name)
        try #require(found.count >= hidden.filter { $0 == name }.count)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        for (row, line) in lines.enumerated() {
            let word = try Self.print(line.printed ?? name, in: line, points: points)
            let outside = try PageImageInkFitTests.inkOutside(page, word: word, boxes: boxes)
            #expect(outside.share == 0 || line.hidden != name, "row \(row + 1): \(outside.share) of its ink is outside every box; boxes \(boxes)")
            guard row == 1 else { continue }
            let own = try PageImageInkFitTests.inkOutside(page, word: word, boxes: [boxes[1]])
            #expect(own.share == 0, "\(own.share) of the second row's ink is outside its own box \(boxes[1])")
            #expect(found[1].inkFitDegraded, "marked as wide")
        }
    }

    @Test("A name hidden once and printed on two rows 16 points apart, hidden text 75 points to the left: its own row is covered by its own box",
          arguments: [false, true])
    func hiddenOnceFarToTheLeft(includeOCR: Bool) async throws {
        // Which of the two prints is the hidden one's is not told by the count.
        // Word by word it stands on the right one, but farther along than a
        // word placed without its line may lie; the wide box ends short of it.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 200, y: 700), Line(hidden: "", printed: name, x: 200, y: 684)]
        let document = try Self.scan(lines, points: points, raised: 0, left: 75)
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Self.search(document, name, includeOCR: true) : await Self.hits(document, name)
        let match = try #require(found.first)
        let box = PageImageInkFitTests.points(match.normalizedRect, Self.size)
        let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: lines[0], points: points), boxes: [box])
        #expect(outside.share == 0, "\(outside.share) of its ink is outside its box \(box)")
        #expect(match.inkFitDegraded, "marked as wide")
    }

    @Test("A name misread on one row, and three rows down read right, with one more print of it below without hidden text: the row read right is covered by its own box")
    func countAgreesByChanceFarApart() async throws {
        // Two copies hidden and two read, one a row: the first is matched to a
        // print three rows down, which shows that the count agrees by chance,
        // and so that the second one's match, a row below its own, is wrong too.
        let name = "Maria Jensen", points: CGFloat = 11
        let printed = ["Varia Jensen", "Paid in full", "Sent by post", name, name]
        let hidden = [name, "Paid in full", "Sent by post", name, ""]
        let lines = printed.indices.map { Line(hidden: hidden[$0], printed: printed[$0], x: 72, y: 700 - 12.65 * CGFloat($0)) }
        let document = try Self.scan(lines, points: points, raised: 0)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        try #require(found.count == 2)
        for (match, row) in zip(found, [0, 3]) {
            let box = PageImageInkFitTests.points(match.normalizedRect, Self.size)
            let word = try Self.print(printed[row], in: lines[row], points: points)
            let outside = try PageImageInkFitTests.inkOutside(page, word: word, boxes: [box])
            #expect(outside.share == 0, "row \(row + 1): \(outside.share) of its ink is outside its own box \(box)")
            #expect(match.inkFitDegraded, "row \(row + 1) is marked as wide")
        }
    }

    @Test("Two far columns, the left one printed with a wrong letter, hidden text 210 points to the left: the right one's own box covers it whole")
    func loneCopiesFarToTheLeft() async throws {
        // The right column's hidden name lies nearer the left print than its
        // own, which is too far off to be counted with it, and which its
        // line's letters alone still name.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 470, y: 700), Line(hidden: name, printed: "Varia Jensen", x: 250, y: 700)]
        let document = try Self.scan(lines, points: points, raised: 0, left: 210)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, name)
        let columns = try Self.leftToRight(found, count: 2), right = columns[1]
        let box = PageImageInkFitTests.points(right.normalizedRect, Self.size)
        let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(name, in: lines[0], points: points), boxes: [box])
        #expect(outside.share == 0, "\(outside.share) of its ink is outside its box \(box)")
        #expect(right.inkFitDegraded, "marked as wide")
        // The left one is not its nearest copy: its box stays where it is.
        let left = PageImageInkFitTests.points(columns[0].normalizedRect, Self.size)
        #expect(left.maxX < 470, "\(left)")
    }

    @Test("A named limit: a printed row with no hidden text of its own is covered by no match's box; recognition lists it by itself",
          arguments: [false, true])
    func rowWithoutHiddenText(includeOCR: Bool) async throws {
        // Before copies were counted, the lower match of the other column was
        // placed on this row by mistake, and its own print was left bare. Now
        // each match is on its own print, and nothing marks this row.
        let name = "Maria Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 474, y: 700), Line(hidden: name, x: 474, y: 684),
                     Line(hidden: name, x: 250, y: 700), Line(hidden: "", printed: name, x: 250, y: 684)]
        let document = try Self.scan(lines, points: points, raised: 0)
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Self.search(document, name, includeOCR: true) : await Self.hits(document, name)
        try #require(found.count >= 3)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        for (index, line) in lines.enumerated() {
            let word = try Self.print(name, in: line, points: points)
            let outside = try PageImageInkFitTests.inkOutside(page, word: word, boxes: boxes).share
            if index < 3 || includeOCR {
                #expect(outside == 0, "print \(index + 1): \(outside) of its ink is outside every box; boxes \(boxes)")
            } else {
                #expect(outside > 0.9, "print \(index + 1): \(outside) of its ink is outside every box; boxes \(boxes)")
            }
        }
        if PageImageInkFitTests.expectsEveryFitNotDegraded { #expect(!found.contains { $0.inkFitDegraded }) }
    }

    @Test("A named limit: a surname in two far columns, the left one's first name printed with a wrong letter, hidden text 210 points to the left: the right one is covered by no match's box; recognition lists it by itself",
          arguments: [false, true])
    func surnameOnTheMisreadPrint(includeOCR: Bool) async throws {
        // The right column's hidden name lies nearer the left print, which
        // differs from it by a letter, than its own, and its surname is placed
        // there. The left column's match leaves the right print to that one.
        let name = "Maria Jensen", surname = "Jensen", points: CGFloat = 11
        let lines = [Line(hidden: name, x: 487, y: 700), Line(hidden: name, printed: "Varia Jensen", x: 250, y: 700)]
        let document = try Self.scan(lines, points: points, raised: 0, left: 210)
        let page = try #require(document.page(at: 0))
        let found = includeOCR ? await Self.search(document, surname, includeOCR: true) : await Self.hits(document, surname)
        try #require(found.count >= 2)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        let outside = try lines.map { try PageImageInkFitTests.inkOutside(page, word: try Self.print(surname, in: $0, points: points), boxes: boxes).share }
        #expect(outside[1] == 0, "the left one: \(outside[1]) of its ink is outside every box; boxes \(boxes)")
        if includeOCR {
            #expect(outside[0] == 0, "the right one: \(outside[0]) of its ink is outside every box; boxes \(boxes)")
        } else {
            #expect(outside[0] > 0.9, "the right one: \(outside[0]) of its ink is outside every box; boxes \(boxes)")
        }
    }

    @Test("A surname on two rows whose lower copy is printed with a wrong letter: the lower one is covered too")
    func misprintedSurname() async throws {
        let points: CGFloat = 10
        let lines = [Line(hidden: "Erik Jensen, Oakland", x: 72, y: 700),
                     Line(hidden: "Maria Jensen, Fresno", printed: "Maria Jenscn, Fresno", x: 72, y: 688)]
        let document = try Self.scan(lines, points: points, raised: 2)
        let page = try #require(document.page(at: 0))
        let found = await Self.hits(document, "Jensen")
        #expect(found.count == 2)
        let boxes = found.map { PageImageInkFitTests.points($0.normalizedRect, Self.size) }
        for (line, word) in zip(lines, ["Jensen", "Jenscn"]) {
            let outside = try PageImageInkFitTests.inkOutside(page, word: try Self.print(word, in: line, points: points), boxes: boxes)
            #expect(outside.share == 0, "\(word): \(outside.share) of its ink is outside every box; boxes \(boxes)")
        }
    }
}
