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
/// dropped.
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

    /// Limits kept on purpose, so that a later change to them is seen: a
    /// comma or period between the state and the ZIP is not stepped over,
    /// and the ZIP is still the first five-digit number on the line.
    @Test("What the rule leaves as it was", arguments: [
        ("Washington, D.C. 20001", "WA"),
        ("Columbus, OH, 43215", "OH"),
        ("PO Box 30417, Tucson, AZ 85751", "AZ"),
        ("Peoria, Ill. 61602", nil),
    ] as [(String, String?)])
    func leftAsItWas(line: String, state: String?) {
        #expect(AddressSpatialAssembler.findState(in: line) == state)
    }

    // MARK: - The vectors

    struct Vector: Decodable {
        struct Line: Decodable { let text: String; let x, y, w, h: Double }
        struct Block: Decodable { let kept: Bool; let confidence: Double? }
        let type: String
        let text: String?
        let id: String?
        let group: String?
        let lines: [Line]?
        let afterState: String?
        let afterBlock: Block?

        enum Keys: String, CodingKey { case type, text, id, group, lines, after }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            type = try c.decode(String.self, forKey: .type)
            text = try c.decodeIfPresent(String.self, forKey: .text)
            id = try c.decodeIfPresent(String.self, forKey: .id)
            group = try c.decodeIfPresent(String.self, forKey: .group)
            lines = try c.decodeIfPresent([Line].self, forKey: .lines)
            if type == "block" {
                afterBlock = try c.decode(Block.self, forKey: .after)
                afterState = nil
            } else {
                afterState = try c.decodeIfPresent(String.self, forKey: .after)
                afterBlock = nil
            }
        }
    }

    static let vectorsSHA256 = "6fc42b4948003b264c1c65d5a3b1bbec1cca5a8372b0bebc99c29626afa31def"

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
        var droppedIDs: Set<String> = []
        for v in blocks {
            let given = try #require(v.lines)
            let lines = given.map {
                OCREngine.TextLine(text: $0.text, normalizedRect: CGRect(x: $0.x, y: $0.y, width: $0.w, height: $0.h),
                                   confidence: 1.0)
            }
            let zipLine = try #require(given.last).text
            let block = assembler.assemble(lines: lines).first { $0.text == zipLine || $0.text.hasSuffix(", " + zipLine) }
            let expected = try #require(v.afterBlock)
            #expect((block != nil) == expected.kept, "\(v.id ?? "?")")
            if let block, let confidence = expected.confidence {
                #expect(abs(block.confidence - confidence) < 0.0005, "\(v.id ?? "?")")
            }
            if block != nil { keptByGroup[v.group ?? "?", default: 0] += 1 } else { droppedIDs.insert(v.id ?? "?") }
        }
        // Every block the rule cures is returned, the blocks it newly returns
        // stay returned, and the still-dropped ones stay dropped. Two blocks
        // the old reading returned are dropped: each prints a state its ZIP
        // disagrees with, and was returned only because a street called
        // Washington matched the ZIP's state.
        #expect(keptByGroup["cured"] == 42)
        #expect(keptByGroup["varied by launch, now kept"] == 9)
        #expect(keptByGroup["newly kept (a business)"] == 8)
        #expect(keptByGroup["newly kept (a shipping line)"] == 1)
        #expect(keptByGroup["still dropped"] == nil)
        #expect(keptByGroup["lost"] == nil)
        #expect(Set(blocks.filter { $0.group == "lost" }.compactMap(\.id)) == ["g8-court_000090", "g8-financial_000295"])
        #expect(droppedIDs.isSuperset(of: ["g8-court_000090", "g8-financial_000295"]))
    }
}
