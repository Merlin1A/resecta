import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// Whether a box's first move or resize starts from its start rectangle
// (`FirstEdit.applies(to:)`), over every source and every mix of the
// region's three marks as an encoded region can hold them. It is true
// exactly for a box not drawn by hand that is still anchored to the text it
// was placed from, or that was placed from the page's picture and is not
// yet moved or resized. A face is a box placed from the picture.

@Suite("The first edit's guard over a region's marks")
struct FirstEditGuardTests {

    static func region(_ source: RedactionRegion.Source, placed: Bool, anchored: Bool, edited: Bool) throws
        -> RedactionRegion {
        let made = RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.2, y: 0.5, width: 0.1, height: 0.02),
                                   source: source)
        var object = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(made)) as? [String: Any])
        object["placedFromPageText"] = placed
        object["textAnchored"] = anchored
        object["editedByHand"] = edited
        return try JSONDecoder().decode(RedactionRegion.self, from: JSONSerialization.data(withJSONObject: object))
    }

    static let sources: [(name: String, source: RedactionRegion.Source)] = [
        ("drawn by hand", .manual), ("recognised text", .searchMatch(term: "8043")), ("a face", .detectedFace),
    ]

    @Test("True exactly for a box not drawn by hand that is anchored, or placed from the picture and not yet edited")
    func overEveryMixOfTheMarks() throws {
        var count = 0
        for (name, source) in Self.sources {
            for placed in [false, true] {
                for anchored in [false, true] {
                    for edited in [false, true] {
                        let r = try Self.region(source, placed: placed, anchored: anchored, edited: edited)
                        let notByHand: Bool = if case .manual = source { false } else { true }
                        let expected = notByHand
                            && (r.textAnchored || !(r.placedFromPageText || r.editedByHand))
                        #expect(FirstEdit.applies(to: r) == expected,
                                "\(name): placed \(r.placedFromPageText), anchored \(r.textAnchored), edited \(r.editedByHand)")
                        count += 1
                    }
                }
            }
        }
        #expect(count == 24)
    }

    @Test("A picture box applies until it is edited; a face is a picture box; a box by hand never applies")
    func theNamedBoxes() throws {
        let picture = try Self.region(.searchMatch(term: "8043"), placed: false, anchored: false, edited: false)
        #expect(FirstEdit.applies(to: picture))
        var edited = picture
        edited.editedByHand = true
        #expect(!FirstEdit.applies(to: edited), "an edited picture box edits from its own rectangle")
        let face = try Self.region(.detectedFace, placed: false, anchored: false, edited: false)
        #expect(FirstEdit.applies(to: face))
        let anchored = try Self.region(.searchMatch(term: "delia"), placed: true, anchored: true, edited: false)
        #expect(FirstEdit.applies(to: anchored))
        let textEdited = try Self.region(.searchMatch(term: "delia"), placed: true, anchored: false, edited: true)
        #expect(!FirstEdit.applies(to: textEdited))
        let byHand = try Self.region(.manual, placed: false, anchored: false, edited: false)
        #expect(!FirstEdit.applies(to: byHand))
    }
}
