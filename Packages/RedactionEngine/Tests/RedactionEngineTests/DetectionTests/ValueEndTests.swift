import Foundation
import Testing
@testable import RedactionEngine

/// Where a value ends on the line it is printed on. A licence or passport
/// number, or an e-mail address, is matched whole: to its last character, a
/// letter or a further group too, and an address from its first. What stands
/// beside it on the line is not taken.
@Suite("Where a printed value starts and ends")
struct ValueEndTests {

    struct Line: Sendable, CustomTestStringConvertible {
        let text: String
        let kind: RedactionRegion.PIIKind
        let value: String
        var testDescription: String { text.debugDescription }

        init(_ text: String, _ kind: RedactionRegion.PIIKind, _ value: String) {
            self.text = text
            self.kind = kind
            self.value = value
        }
    }

    static let whole = [
        Line("DL: 8205059A", .driversLicense, "8205059A"),
        Line("Driver's License: V5527-7304-4172-06", .driversLicense, "V5527-7304-4172-06"),
        Line("DL: S1234 56789 01234", .driversLicense, "S1234 56789 01234"),
        Line("DL: 0312345200141", .driversLicense, "0312345200141"),
        Line("Passport No: P1234567A", .passport, "P1234567A"),
        Line("Write to o'brien@example.com today", .email, "o'brien@example.com"),
        Line("Write to o\u{2019}brien@example.com today", .email, "o\u{2019}brien@example.com"),
        Line("Write to andr\u{00E9}.b@example.com today", .email, "andr\u{00E9}.b@example.com"),
        Line("Write to andre\u{0301}.b@example.com today", .email, "andre\u{0301}.b@example.com"),
        Line("Write to smith&jones@example.com today", .email, "smith&jones@example.com"),
    ]

    static let beside = [
        // Three letters in a row are a word, printed with no space before it.
        Line("DL: D1234567Exp 09/28", .driversLicense, "D1234567"),
        Line("DL: D1234567 Exp 09/28", .driversLicense, "D1234567"),
        Line("DL: D1234567, State: CA", .driversLicense, "D1234567"),
        Line("DL: D1234567. She drove", .driversLicense, "D1234567"),
        Line("DL: 1234567 lbs", .driversLicense, "1234567"),
        Line("DL: D1234567/ID 445", .driversLicense, "D1234567"),
        // After a hyphen: a state, a class, a date.
        Line("DL: D1234567-CA", .driversLicense, "D1234567"),
        Line("DL: D1234567-Class C", .driversLicense, "D1234567"),
        Line("DL: D1234567-05/14/2030", .driversLicense, "D1234567"),
        // After a space: a date, a phone number, an address, two ZIP codes.
        Line("DL: D1234567 05/14/2030", .driversLicense, "D1234567"),
        Line("DL: D1234567 206-555-0134", .driversLicense, "D1234567"),
        Line("DL: S1234 56789 01/02/1990", .driversLicense, "S1234"),
        Line("DL: S1234 56789 Main St", .driversLicense, "S1234"),
        Line("DL: D1234567 62704 10001", .driversLicense, "D1234567"),
        Line("DL: D1234567\n8205059", .driversLicense, "D1234567"),
        Line("Passport No: P1234567 USA", .passport, "P1234567"),
        Line("Passport No: P1234567USA", .passport, "P1234567"),
        Line("Passport No: P1234567, issued", .passport, "P1234567"),
        Line("Passport No: P1234567-05", .passport, "P1234567"),
        Line("Passport No: P1234567 A visa", .passport, "P1234567"),
        Line("'bob@example.com'", .email, "bob@example.com"),
        Line("\u{2018}bob@example.com\u{2019}", .email, "bob@example.com"),
        Line("Ann's bob@example.com", .email, "bob@example.com"),
        Line("Email:bob@example.com", .email, "bob@example.com"),
        Line("A/bob@example.com", .email, "bob@example.com"),
        Line("rock & roll bob@example.com", .email, "bob@example.com"),
        Line("\u{90AE}\u{7BB1}bob@example.com", .email, "bob@example.com"),
        // Over the longest an address may be with the signs before it, and an
        // address without them.
        Line(String(repeating: "a&", count: 130) + "bob@example.com", .email, "bob@example.com"),
    ]

    @Test("A match holds the value from its first character to its last", arguments: whole)
    func holdsTheWholeValue(line: Line) async {
        await Self.expectValue(of: line)
    }

    @Test("A match takes nothing of what stands beside the value", arguments: beside)
    func takesNothingBeside(line: Line) async {
        await Self.expectValue(of: line)
    }

    static func expectValue(of line: Line) async {
        let matches = await PIIDetector(nameGazetteer: nil).detect(in: line.text, doctype: nil).filter { $0.kind == line.kind }
        #expect(matches.map(\.text) == [line.value])
        // The box is made from the range, so it ends where the text does.
        let covered = matches.map { (line.text as NSString).substring(with: $0.range) }
        #expect(covered.allSatisfy { $0.hasSuffix(line.value) }, "\(covered)")
    }
}
