import CoreGraphics
import CryptoKit
import Foundation
import Testing
@testable import RedactionEngine

/// The assembler reads an address's state from the word or name just before
/// the ZIP, and tries state names in a fixed order. Before this, a state's
/// name anywhere on the ZIP's line won ("Kansas City, MO 64108" read KS), the
/// first capital two-letter code won ("LA MESA CA 91942" read LA), and which
/// of two names won ("Charleston, West Virginia") changed from launch to
/// launch. Each misread state disagreed with the ZIP and the address was
/// dropped. Every five-digit number on the line is a ZIP candidate: the one
/// with a state beside it wins, a comma or period between them is stepped
/// over, and only a state beside the ZIP can drop the address.
@Suite("Address state beside the ZIP")
struct AddressStateBesideZIPTests {
    // MARK: - The quoted lines

    @Test("The state is the code or name beside the ZIP", arguments: [
        ("LA MESA CA 91942", "CA"),
        ("LA CROSSE WI 54601", "WI"),
        ("MT VERNON NY 10550", "NY"),
        ("DE PERE WI 54115", "WI"),
        ("12 ELM CT PEORIA IL 61602", "IL"),
        ("300 5TH ST NE MINNEAPOLIS MN 55413", "MN"),
        ("KANSAS CITY MO 64111", "MO"),
        ("WASHINGTON DC 20001", "DC"),
        ("9 WASHINGTON ST BOSTON MA 02108", "MA"),
        ("Washington, DC 20001", "DC"),
        ("Kansas City, MO 64108", "MO"),
        ("Port Washington, NY 11050", "NY"),
        ("Indiana, PA 15701", "PA"),
        ("233 S Michigan Ave, Chicago, IL 60604", "IL"),
        ("Kansas City, Missouri 64108", "MO"),
        ("Charleston, West Virginia 25301", "WV"),
        ("CHARLESTON WEST VIRGINIA 25301", "WV"),
        ("Little Rock, Arkansas 72201", "AR"),
        ("Peoria, Illinois 61602", "IL"),
        ("Springfield  IL\t62704-1234", "IL"),
    ])
    func besideTheZIP(line: String, state: String) {
        #expect(AddressSpatialAssembler.findState(in: line) == state)
    }

    @Test("Without a state beside the ZIP, names are tried longest first, then the first code", arguments: [
        ("Charleston West Virginia", "WV"),
        ("Little Rock Arkansas", "AR"),
        ("Boise ID", "ID"),
        ("Order 4417", nil),
    ] as [(String, String?)])
    func fixedOrderElsewhere(line: String, state: String?) {
        #expect(AddressSpatialAssembler.findState(in: line) == state)
    }

    /// A comma or period between the state and the ZIP is stepped over, and
    /// the ZIP is the number with a state beside it, not the first one on the
    /// line. An abbreviated name such as "Ill." is still not read.
    @Test("A comma or period beside the ZIP is stepped over", arguments: [
        ("Washington, D.C. 20001", "20001", "DC"),
        ("Columbus, OH, 43215", "43215", "OH"),
        ("PO Box 30417, Tucson, AZ 85751", "85751", "AZ"),
        ("Peoria, Ill. 61602", "61602", nil),
    ] as [(String, String, String?)])
    func steppedOver(line: String, zip: String, state: String?) {
        let reading = AddressSpatialAssembler.zipAndState(in: line)
        #expect(reading?.digits == zip && reading?.state == state)
        #expect(AddressSpatialAssembler.findState(in: line) == state)
    }

    @Test("The state's code is given where it is printed, its periods included", arguments: [
        ("Seattle, WA, 98101", "WA"),
        ("Washington, D.C. 20001", "D.C."),
        ("Washington, D.C, 20001", "D.C"),
        ("Richmond, Virginia 23220", nil), // a name, not a code
    ] as [(String, String?)])
    func printedCode(line: String, code: String?) throws {
        let reading = try #require(AddressSpatialAssembler.zipAndState(in: line))
        #expect(reading.printedCode.map { (line as NSString).substring(with: $0) } == code)
    }

    /// Each ZIP reads only the words just before it. Read from the line's
    /// start for each ZIP, 4,000 numbers took over 7 seconds.
    @Test("A line of thousands of numbers is read once, not once for each number", arguments: ["12345 ", "WA 98101 ", "word 12345 "])
    func aLineOfManyNumbers(unit: String) {
        let line = String(repeating: unit, count: 8_000)
        let took = ContinuousClock().measure { _ = AddressSpatialAssembler.zipAndState(in: line) }
        #expect(took < .seconds(5), "\(took)")
    }

    // MARK: - The vectors

    struct Vector: Decodable {
        struct Line: Decodable { let text: String; let x, y, w, h: Double }
        struct Block: Decodable { let kept: Bool; let confidence: Double? }
        struct Rule: Decodable { let zip: String; let state: String?; let findState: String?; let kept: Bool; let confidence: Double? }
        let type: String
        let text: String?
        let id: String?
        let group: String?
        let lines: [Line]?
        let afterState: String?
        let afterBlock: Block?
        let afterRule: Rule?

        enum Keys: String, CodingKey { case type, text, id, group, lines, after }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            type = try c.decode(String.self, forKey: .type)
            text = try c.decodeIfPresent(String.self, forKey: .text)
            id = try c.decodeIfPresent(String.self, forKey: .id)
            group = try c.decodeIfPresent(String.self, forKey: .group)
            lines = try c.decodeIfPresent([Line].self, forKey: .lines)
            afterBlock = try type == "block" ? c.decode(Block.self, forKey: .after) : nil
            afterRule = try type == "rule" ? c.decode(Rule.self, forKey: .after) : nil
            afterState = try type == "findState" ? c.decodeIfPresent(String.self, forKey: .after) : nil
        }
    }

    static let vectorsSHA256 = "9d10d7db24f4bbb4977e7ff04e8e764cd314a8db783e6dac2417eb2aa38d100d"

    static func vectors() throws -> [Vector] {
        let url = try #require(Bundle.module.url(forResource: "address-state-beside-zip-vectors", withExtension: "jsonl",
                                                 subdirectory: "TestResources"))
        let raw = try Data(contentsOf: url)
        #expect(SHA256.hash(data: raw).map { String(format: "%02x", $0) }.joined() == vectorsSHA256)
        return try String(decoding: raw, as: UTF8.self).split(separator: "\n").map {
            try JSONDecoder().decode(Vector.self, from: Data($0.utf8))
        }
    }

    @Test("208 ZIP lines give the state the rule names")
    func stateVectors() throws {
        let lines = try Self.vectors().filter { $0.type == "findState" }
        #expect(lines.count == 208)
        for v in lines {
            let text = try #require(v.text)
            #expect(AddressSpatialAssembler.findState(in: text) == v.afterState, "\(text)")
        }
    }

    @Test("70 blocks are returned or dropped as the rule names, at its confidence")
    func blockVectors() throws {
        let blocks = try Self.vectors().filter { $0.type == "block" }
        #expect(blocks.count == 70)
        let assembler = AddressSpatialAssembler()
        var keptByGroup: [String: Int] = [:]
        for v in blocks {
            let block = try Self.block(#require(v.lines), from: assembler)
            let expected = try #require(v.afterBlock)
            #expect((block != nil) == expected.kept, "\(v.id ?? "?")")
            if let block, let confidence = expected.confidence {
                #expect(abs((block.confidence) - confidence) < 0.0005, "\(v.id ?? "?")")
            }
            if block != nil { keptByGroup[v.group ?? "?", default: 0] += 1 }
        }
        // Every block the rule cures is returned, the blocks it newly returns
        // stay returned, and the still-dropped ones stay dropped. Two blocks
        // print a state their ZIP disagrees with: the wider reading returns
        // them, because a street called Washington matches the ZIP's state.
        // Three blocks are returned now that the ZIP is the number with a
        // state beside it, and two at 0.55 now that a state elsewhere on the
        // line no longer drops a number read as the ZIP.
        #expect(keptByGroup["cured"] == 42)
        #expect(keptByGroup["varied by launch, now kept"] == 9)
        #expect(keptByGroup["newly kept (a business)"] == 8)
        #expect(keptByGroup["newly kept (a shipping line)"] == 1)
        #expect(keptByGroup["newly kept (the ZIP beside its state)"] == 3)
        #expect(keptByGroup["newly kept at 0.55 (a number read as the ZIP)"] == 2)
        #expect(keptByGroup["still dropped"] == nil)
        #expect(keptByGroup["kept by the wider reading"] == 2)
    }

    static func block(_ given: [Vector.Line], from assembler: AddressSpatialAssembler) -> AddressSpatialAssembler.Assembled? {
        let lines = given.map {
            OCREngine.TextLine(text: $0.text, normalizedRect: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h), confidence: 1.0)
        }
        let zipLine = given.last?.text ?? ""
        return assembler.assemble(lines: lines).first { $0.text == zipLine || $0.text.hasSuffix(", " + zipLine) }
    }

    @Test("42 lines give the ZIP beside a state, and are returned or dropped as the rule names")
    func ruleVectors() throws {
        let rows = try Self.vectors().filter { $0.type == "rule" }
        #expect(rows.count == 42)
        let assembler = AddressSpatialAssembler()
        for v in rows {
            let given = try #require(v.lines)
            let zipLine = try #require(given.last).text
            let expected = try #require(v.afterRule)
            let reading = AddressSpatialAssembler.zipAndState(in: zipLine)
            #expect(reading?.digits == expected.zip, "\(v.id ?? "?")")
            #expect(reading?.state == expected.state, "\(v.id ?? "?")")
            #expect(AddressSpatialAssembler.findState(in: zipLine) == expected.findState, "\(v.id ?? "?")")
            let block = Self.block(given, from: assembler)
            #expect((block != nil) == expected.kept, "\(v.id ?? "?")")
            if let block, let confidence = expected.confidence {
                #expect(abs((block.confidence) - confidence) < 0.0005, "\(v.id ?? "?")")
            }
        }
    }
}
