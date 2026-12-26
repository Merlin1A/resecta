import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// What the import says of each made form file, and whether Share asks about
// text under a mark, as both stand: the counts and lists are the table's
// (the engine tests' TestResources/Forms/forms.json), written down as they
// are today, a radio group counted once for each of its buttons included.

@Suite("Forms and annotations, as the import names them", .serialized, .tags(.importFlow))
@MainActor
struct FormFilesImportTests {

    nonisolated struct Row: Decodable, Sendable, CustomTestStringConvertible {
        let file: String
        let what: String
        let filledFieldsCounted: Int
        let importFindings: [String]
        let shareAsksAboutACover: Bool
        let refusedAtImport: Bool
        var testDescription: String { "\(file): \(what)" }
    }

    nonisolated static let folder = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Packages/RedactionEngine/Tests/RedactionEngineTests/Fixtures/TestResources/Forms")

    nonisolated static let rows: [Row] = {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("forms.json")) else { return [] }
        return (try? JSONDecoder().decode([Row].self, from: data)) ?? []
    }()

    @Test("The table is read") func tableIsRead() { #expect(Self.rows.count == 31) }

    @Test("The import's count and list, and Share's question, for each file", arguments: rows)
    func importAndShare(_ row: Row) async throws {
        let document = DocumentState(), redaction = RedactionState()
        await ImportService.importDocument(
            data: try Data(contentsOf: Self.folder.appendingPathComponent(row.file + ".pdf")), suggestedType: "pdf",
            documentState: document, redactionState: redaction)
        guard !row.refusedAtImport else {
            #expect(document.phaseKind != .editing && document.sourceDocument == nil, "\(row.file) is refused")
            return
        }
        try #require(document.phaseKind == .editing, "\(row.file) opens")
        #expect(document.sourceFilledFormFieldCount == row.filledFieldsCounted, "\(row.file): filled fields")
        #expect(document.sourceAnnotationFindings.map(\.id).sorted() == row.importFindings, "\(row.file): the list")
        let asks = ConcealingAnnotations.pages(in: document.sourceDocument, regions: [:], textLayerStatus: document.textLayerStatus)
        #expect(!asks.isEmpty == row.shareAsksAboutACover, "\(row.file): Share asks about pages \(asks.map { $0 + 1 })")
    }
}
