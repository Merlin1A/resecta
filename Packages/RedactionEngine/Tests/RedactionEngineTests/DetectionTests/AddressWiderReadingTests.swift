import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine

/// An address whose written state does not fit its ZIP is dropped, unless a
/// state read from anywhere on the ZIP's line fits it: 1.4.0 read states that
/// way, and an address it listed stays listed, at the score 1.4.0 gave it
/// (`Assembled.confidenceBefore`). Where the state beside the ZIP gives the
/// address a higher score, that one is `confidence`.
@Suite("An address the wider state reading lists stays listed")
struct AddressWiderReadingTests {
    /// The last line's block: the score 1.4.0 gave it (nil where 1.4.0 left
    /// it off) and its score, in hundredths; nil where there is no block.
    static func scores(_ texts: [String]) -> [Int?]? {
        let lines = texts.enumerated().map { i, text in
            OCREngine.TextLine(text: text, normalizedRect: CGRect(x: 0.1, y: 0.8 - 0.025 * Double(i), width: 0.6, height: 0.02), confidence: 1)
        }
        return AddressSpatialAssembler().assemble(lines: lines).first { $0.text.hasSuffix(texts.last!) }
            .map { [$0.confidenceBefore, $0.confidence].map { $0.map { Int(($0 * 100).rounded()) } } }
    }

    @Test("A state named anywhere on the line that fits the ZIP keeps the address", arguments: [
        (["8710 Washington Rd, Springfield, CA 98741"], [60, 60]),
        (["8710 Washington Rd Springfield CA 98741"], [80, 80]),
        (["1391 Washington Pl, Ashland, MA 99226"], [60, 60]),
        (["1391 Washington Pl Ashland MA 99226"], [80, 80]),
        (["12 Main St Maineville OH 03901"], [80, 80]), // "maine" inside a word
        (["98101 Washington Ave Springfield CA 10001"], [80, 80]), // the line's first number is the ZIP
        (["12 Main St Springfield CA 98741"], nil), // no state on the line fits
        (["Washington Hospital", "12 Main St Springfield CA 98741"], nil), // a line above is read only when the ZIP's line names no state
    ] as [([String], [Int?]?)])
    func keptByTheWiderReading(lines: [String], expected: [Int?]?) {
        #expect(Self.scores(lines) == expected)
    }

    @Test("An amount of money under an address is not a ZIP", arguments: [
        (["6616 Oak Dr, Greenville, MA 56832", "1. Wages, tips, other compensation:  $69142.00"], nil),
        (["6616 Oak Dr Greenville MA 56832", "1 Wages tips other compensation 69142.00"], nil),
        (["6616 Oak Dr, Greenville, MA 56832", "Wages $ 69142"], nil),
        (["12 Oak Ave, Seattle, WA 98101", "Wages $98500.00"], [80, 80]), // its state fits: the wider reading lists it
        (["6616 Oak Dr", "Springfield, MA 01103. 5 days"], [80, 80]), // a period and a space: a ZIP
    ] as [([String], [Int?]?)])
    func anAmountIsNotAZIP(lines: [String], expected: [Int?]?) {
        #expect(Self.scores(lines) == expected)
    }

    @Test("A state hyphen-joined on both sides is part of a longer number, and its line's city is checked", arguments: [
        (["Plaintiff is a corporation, Business Registration # 2018-VA-22914 on file"], [45, 45]),
        (["Plaintiff is a corporation Business Registration 2018 VA 22914 on file"], [65, 65]),
        (["12 Main St, Springfield, MA-01103"], [60, 80]),
    ] as [([String], [Int?]?)])
    func aHyphenJoinedNumber(lines: [String], expected: [Int?]?) {
        #expect(Self.scores(lines) == expected)
    }
}
