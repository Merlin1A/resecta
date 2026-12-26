import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import Testing

/// One of the made files in TestResources/Forms and what is known of it from
/// the script that made it (Scripts/generate_form_fixtures.py): what the page
/// itself prints, what only a field, an annotation or the document's data
/// holds, and where on the page each is drawn.
struct FormFile: Decodable, Sendable, CustomTestStringConvertible {
    struct Place: Decodable, Sendable {
        let page: Int
        /// Left, bottom, right and top, in the page's own space.
        let rect: [CGFloat]
        var box: CGRect { CGRect(x: rect[0], y: rect[1], width: rect[2] - rect[0], height: rect[3] - rect[1]) }
    }

    let file: String
    let what: String
    let prints: [String]
    let carried: [String]
    let clear: [Place]
    let inked: [Place]
    let refusedAtImport: Bool
    let sha256: String

    var testDescription: String { "\(file): \(what)" }

    static let folder = "TestResources/Forms"

    /// Every row of forms.json; empty when the table cannot be read, which
    /// `FormFilesTests.theTableAndTheFiles` fails on.
    static let all: [FormFile] = {
        guard let url = Bundle.module.url(forResource: "forms", withExtension: "json", subdirectory: folder),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([FormFile].self, from: data)) ?? []
    }()

    func data() throws -> Data {
        try Data(contentsOf: try #require(Bundle.module.url(forResource: file, withExtension: "pdf", subdirectory: Self.folder), "\(file) is bundled"))
    }

    static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
