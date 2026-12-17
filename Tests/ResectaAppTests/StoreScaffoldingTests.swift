import Testing
import Foundation
@testable import ResectaApp

// The persistence scaffolding the file-backed stores share: the lenient
// row wrapper, driven on a scratch type.

@Suite("Store scaffolding")
struct StoreScaffoldingTests {

    private nonisolated struct Row: Codable, Equatable, Sendable {
        let name: String
        let count: Int
    }

    @Test("A lenient decode keeps the rows that decode and parks the ones that do not")
    func lenientRows() throws {
        let json = Data(#"[{"name":"a","count":1},{"name":"b"},{"name":"c","count":3}]"#.utf8)
        let rows = try JSONDecoder().decode([FailableRow<Row>].self, from: json)

        #expect(rows.compactMap(\.value) == [Row(name: "a", count: 1), Row(name: "c", count: 3)])
        #expect(rows.compactMap(\.raw).count == 1)
        // The parked row re-encodes as the JSON it arrived as.
        let parked = try JSONEncoder().encode(rows.compactMap(\.raw)[0])
        let roundTrip = try JSONSerialization.jsonObject(with: parked) as? [String: Any]
        #expect(roundTrip?["name"] as? String == "b")
    }
}
