import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

// Which printed copy a hidden line is fitted to, when the page holds the line
// more than once (`DocumentSearcher.lineCopies`), and when a single word is
// left unplaced because one of its copies was misread (`tokenBox`). Pages are
// made of lines with a print and a hidden copy, the hidden one moved by
// `shift` points from it (below the print where negative).

@Suite("Ink fit: a repeated line's copies are matched in order")
struct InkFitCopiesTests {
    typealias Search = DocumentSearcher

    static let name = "Maria Jensen"
    static let pitch: CGFloat = 12.65

    struct Line {
        let text: String
        let x: CGFloat
        /// The bottom of the hidden line's print, were it not moved.
        let y: CGFloat
        /// What was read in its place, where that differs.
        var read: String?
        /// How far its print stands above `y`.
        var raised: CGFloat = 0
        /// How far its print stands right of `x`.
        var along: CGFloat = 0
        var print: CGRect { CGRect(x: x + along, y: y + raised, width: CGFloat(text.count) * 5, height: 10) }
    }

    /// A page of `lines`, 5 pt a character: its text, its read words, and the
    /// boxes of its hidden characters, a line tall.
    struct Page {
        let lines: [Line]
        let text: NSString
        let tokens: [Search.InkToken]
        let layer: InkLayerText
        let shift: CGFloat
        private let starts: [Int]

        init(_ lines: [Line], shift: CGFloat = 0) {
            self.lines = lines
            self.shift = shift
            text = lines.map { $0.text + "\n" }.joined() as NSString
            tokens = lines.enumerated().flatMap { index, line in
                InkFitOrdinalTests.row((line.read ?? line.text).components(separatedBy: " "), x: line.print.minX, y: line.print.minY, line: index)
            }
            layer = InkLayerText(text)
            var at = 0
            starts = lines.map { line in defer { at += line.text.utf16.count + 1 }; return at }
        }

        func hidden(_ line: Int, from first: Int = 0, count: Int) -> CGRect {
            CGRect(x: lines[line].x + CGFloat(first) * 5, y: lines[line].y + 5 + shift - pitch / 2,
                   width: CGFloat(count) * 5, height: pitch)
        }
        func layerBox(_ index: Int) -> CGRect? {
            starts.lastIndex { $0 <= index }.map { hidden($0, from: index - starts[$0], count: 1) }
        }

        /// The read box line `line`'s match of `word` is placed on, by its line.
        func aligned(_ line: Int, _ word: String = name) throws -> CGRect? {
            let at = (lines[line].text as NSString).range(of: word)
            try #require(at.location != NSNotFound)
            var model: Search.InkLineModel?
            return Search.alignedBox(range: NSRange(location: starts[line] + at.location, length: at.length), pageText: text,
                                     near: hidden(line, from: at.location, count: at.length), tokens: tokens,
                                     layer: layer, layerBox: layerBox, model: &model)?.rect
        }
        /// Where the letters alone put line `line`'s match of the name, and
        /// whether it is the copy that holds that print in its wide box.
        func byLetters(_ line: Int) throws -> (print: CGRect, holds: Bool) {
            let at = (lines[line].text as NSString).range(of: name)
            try #require(at.location != NSNotFound)
            let range = NSRange(location: starts[line] + at.location, length: at.length)
            var model: Search.InkLineModel?
            let placed = Search.alignedBox(range: range, pageText: text, near: hidden(line, from: at.location, count: at.length),
                                           tokens: tokens, lettersAlone: true, model: &model)
            let print = try #require(placed?.rect, "the letters name a print")
            return (print, Search.isNearest(range, to: print, pageText: text, tokens: tokens, layer: layer, layerBox: layerBox))
        }
        /// The read box line `line`'s `word` is placed on without its line.
        func placed(_ line: Int, _ word: String) throws -> CGRect? {
            let at = (lines[line].text as NSString).range(of: word)
            try #require(at.location != NSNotFound)
            return Search.tokenBox(for: word, near: hidden(line, from: at.location, count: at.length), tokens: tokens,
                                   layer: layer, layerBox: layerBox)?.rect
        }
    }

    static func rows(_ count: Int) -> [Line] {
        (0..<count).map { Line(text: name, x: 72, y: 700 - CGFloat($0) * pitch) }
    }

    // MARK: - A line's copies

    @Test("Ten equal rows, the hidden text 7 points below or above its print: each box is on its own row", arguments: [-7, 0, 7] as [CGFloat])
    func tenRows(shift: CGFloat) throws {
        let page = Page(Self.rows(10), shift: shift)
        for line in page.lines.indices {
            let placed = try #require(try page.aligned(line), "row \(line + 1) is placed")
            #expect(placed == page.lines[line].print, "row \(line + 1)")
        }
    }

    @Test("Rows of two columns are matched along each row, then down the page")
    func twoByThree() throws {
        let page = Page((0..<3).flatMap { row in
            [72, 180].map { Line(text: Self.name, x: $0, y: 700 - CGFloat(row) * Self.pitch) }
        }, shift: -3)
        for line in page.lines.indices {
            let placed = try #require(try page.aligned(line), "copy \(line + 1) is placed")
            #expect(placed == page.lines[line].print, "copy \(line + 1)")
        }
    }

    @Test("One of four rows misread: none is placed, for which one was missed is not known", arguments: 0..<4)
    func oneRowMisread(misread: Int) throws {
        var lines = Self.rows(4)
        lines[misread].read = "Varia Jensen"
        let page = Page(lines)
        for line in lines.indices { #expect(try page.aligned(line) == nil, "row \(line + 1)") }
    }

    @Test("As many copies read as hidden, but standing in other rows: none is placed")
    func otherRows() throws {
        // The right column's print stands half a row above its hidden text, so
        // the four prints read in four rows and the hidden copies in two.
        let page = Page((0..<2).flatMap { row in
            [(72, 0), (180, 6.5)].map { x, raised in
                Line(text: Self.name, x: x, y: 700 - CGFloat(row) * Self.pitch, raised: raised)
            }
        } as [Line])
        for line in page.lines.indices { #expect(try page.aligned(line) == nil, "copy \(line + 1)") }
    }

    @Test("A line hidden once and printed on two rows is never placed on the other row's print", arguments: [-7, 0, 3, 7] as [CGFloat], [-pitch, pitch])
    func hiddenOncePrintedTwice(shift: CGFloat, other: CGFloat) throws {
        // The other print, a row above or below, has no hidden text.
        let lines = [Line(text: Self.name, x: 72, y: 700), Line(text: "", x: 72, y: 700 + other, read: Self.name)]
        let page = Page(lines, shift: shift)
        for box in [try page.aligned(0), try page.placed(0, Self.name)] {
            #expect(box == nil || box == lines[0].print, "placed at \(String(describing: box))")
        }
        // The same print far below is no rival: placed on its own.
        let far = [lines[0], Line(text: "", x: 72, y: 300, read: Self.name)]
        #expect(try Page(far, shift: shift).aligned(0) == far[0].print)
    }

    @Test("A copy far from the others is not counted with them")
    func farCopy() throws {
        // Two rows, and the same line 300 points down, misread there.
        var lines = Self.rows(2)
        lines.append(Line(text: Self.name, x: 72, y: 400, read: "Varia Jensen"))
        let page = Page(lines, shift: -3)
        for line in 0..<2 { #expect(try page.aligned(line) == lines[line].print, "row \(line + 1)") }
        #expect(try page.aligned(2) == nil, "its first letter was misread, so its whole line is not placed")
        let surname = try #require(try page.aligned(2, "Jensen"), "its surname was read")
        #expect(surname == CGRect(x: 72 + 6 * 5, y: 400, width: 30, height: 10))
    }

    @Test("The same line in two far columns, one misread: its surname is placed on its own print, never on the other", arguments: [0, 1])
    func farColumns(misread: Int) throws {
        let lines = [72, 330].enumerated().map { index, x in
            Line(text: Self.name, x: x, y: 600, read: index == misread ? "Varia Jensen" : nil)
        }
        let page = Page(lines)
        #expect(try page.aligned(misread) == nil, "its first letter was misread")
        for line in 0..<2 {
            #expect(try page.aligned(line, "Jensen")?.minX == lines[line].x + 30, "copy \(line + 1)")
        }
    }

    @Test("The same line in two far columns, both misread: each surname is placed on its own print")
    func farColumnsBothMisread() throws {
        let lines = [72, 330].map { Line(text: Self.name, x: $0, y: 600, read: "Varia Jensen") }
        let page = Page(lines)
        for line in 0..<2 {
            #expect(try page.aligned(line, "Jensen")?.minX == lines[line].x + 30, "copy \(line + 1)")
        }
    }

    @Test("A line whose hidden text sits 130 points left of its print, past its drift bound, is placed on it, with the same line far below or without")
    func loneCopyFarAlong() throws {
        let drifted = Line(text: Self.name, x: 72, y: 700, along: 130)
        for lines in [[drifted], [drifted, Line(text: Self.name, x: 72, y: 300)]] {
            #expect(try Page(lines).aligned(0) == drifted.print, "\(lines.count) on the page")
        }
        // Its first letter misread: the surname still is.
        let misread = Line(text: Self.name, x: 72, y: 700, read: "Varia Jensen", along: 130)
        #expect(try Page([misread, Line(text: Self.name, x: 72, y: 300)]).aligned(0, "Jensen")?.minX == 72 + 130 + 30)
    }

    @Test("Where the hidden text's places are not known, copies in two columns whose rows do not line up are not placed")
    func unknownPlaces() throws {
        let page = Page((0..<2).flatMap { row in
            [(72, 0), (180, 6.5)].map { x, raised in
                Line(text: Self.name, x: x, y: 700 - CGFloat(row) * Self.pitch, raised: raised)
            }
        } as [Line])
        for (start, line) in zip([0, 13, 26, 39], page.lines.indices) {
            var model: Search.InkLineModel?
            #expect(Search.alignedBox(range: NSRange(location: start, length: 12), pageText: page.text, near: page.hidden(line, count: 12),
                                      tokens: page.tokens, model: &model) == nil, "copy \(line + 1)")
        }
    }

    // MARK: - A copy that cannot be told

    @Test("Of two copies the letters put on one print, the nearer one alone holds it: in two near columns, and on two rows with the hidden text high")
    func nearestHoldsThePrint() throws {
        let columns = Page([72, 180].map { Line(text: Self.name, x: $0, y: 700, read: $0 == 180 ? "Varia Jensen" : nil) })
        let rows = Page([700, 700 - Self.pitch].map { Line(text: Self.name, x: 72, y: $0, read: $0 == 700 ? nil : "Varia Jensen") }, shift: 3)
        for page in [columns, rows] {
            #expect(try page.aligned(0) == nil && page.aligned(1) == nil, "neither copy can be told")
            let first = try page.byLetters(0), second = try page.byLetters(1)
            #expect(first.print == page.lines[0].print && second.print == page.lines[0].print, "the letters put both on the one read right")
            #expect(first.holds && !second.holds)
        }
    }

    @Test("Rows a line height apart, half way between two prints: each print the letters name is held by a copy")
    func namedPrintsAreHeld() throws {
        // Which of two prints such a copy takes, a rounding decides: a copy
        // never leaves a print to one whose answer hangs on that.
        let page = Page([(250, 0), (554, 2)].flatMap { x, misread in
            (0..<5).map { Line(text: Self.name, x: x - 200, y: 700 - CGFloat($0) * Self.pitch, read: $0 == misread ? "Varia Jensen" : nil, along: 200) }
        })
        let placed = try page.lines.indices.map { try page.byLetters($0) }
        for print in placed.map(\.print) {
            #expect(placed.contains { $0.holds && $0.print == print }, "no copy holds \(print)")
        }
    }

    @Test("A box from one print's first word to the next print's last is not taken for either print")
    func stitchedWordsAreNoPrint() {
        let print = CGRect(x: 442, y: 641, width: 60, height: 10)
        #expect(!Search.onePlace(CGRect(x: 472, y: 641, width: 188, height: 10), print))
        #expect(Search.onePlace(print.insetBy(dx: -5, dy: -1), print), "a little wider is the same print")
    }

    @Test("As many copies hidden as read, one of them matched three rows down: no copy of the group is taken at the count's word")
    func farPairDoubtsTheGroup() throws {
        let rows: [(CGFloat, String?)] = [(0, "Varia Jensen"), (3, nil)]
        func group(printBelow: CGFloat) throws -> [Bool] {
            let page = Page(rows.map { Line(text: Self.name, x: 72, y: 700 - $0.0 * Self.pitch, read: $0.1) })
            let tokens = page.tokens + InkFitOrdinalTests.row(["Maria", "Jensen"], x: 72, y: 700 - printBelow * Self.pitch, line: 9)
            return try page.lines.indices.map { line in
                let range = NSRange(location: line * 13, length: 12)
                guard case .own(_, let among) = Search.lineCopies(at: page.text.lineRange(for: range), layer: InkLayerText(page.text),
                                                                  tokens: tokens, layerBox: page.layerBox)
                else { throw Missing.count }
                return among.isEmpty
            }
        }
        #expect(try group(printBelow: 4) == [true, true], "the first copy's print lies three rows down")
        #expect(try group(printBelow: 1) == [false, false], "each print is a row off at most")
    }
    enum Missing: Error { case count }

    // MARK: - A word placed without its line

    @Test("A surname on two rows, the lower one misread: it is not placed on the upper row's", arguments: [0, 1, 2, 4] as [CGFloat])
    func wordMisreadOnItsRow(shift: CGFloat) throws {
        var lines = [Line(text: "Erik Jensen, Oakland", x: 72, y: 712), Line(text: "Maria Jensen, Fresno", x: 72, y: 700)]
        #expect(try Page([lines[1]], shift: shift).placed(0, "Jensen") != nil, "alone on the page it is placed")
        lines[1].read = "Maria Jenscn, Fresno"
        #expect(try Page(lines, shift: shift).placed(1, "Jensen") == nil)
    }

    @Test("A surname on two rows far apart, the far one misread: the one that was read is still placed")
    func wordFarCopyMisread() throws {
        let lines = [Line(text: "Erik Jensen, Oakland", x: 72, y: 700),
                     Line(text: "Maria Jensen, Fresno", x: 72, y: 400, read: "Maria Jenscn, Fresno")]
        #expect(try Page(lines).placed(0, "Jensen") != nil)
    }

    // MARK: - The pieces

    @Test("A text is found where whole words join to it, and nowhere inside a word")
    func wholeWords() {
        #expect(Search.runs(of: "mar1ajensen", in: ["mar1a", "jensen", "mar1a", "jensen"]) == [0...1, 2...3])
        #expect(Search.runs(of: "000", in: ["1000", "000", "00", "0"]) == [1...1, 2...3])
        #expect(Search.runs(of: "jensen", in: ["jensensen", "jen"]).isEmpty)
    }
}
