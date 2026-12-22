import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// The accented letters the checks count as read (`ReadableLetters`) are read:
// each one, small and capital, in a name, at three sizes of print, on the
// pages of a real export, by the reading the Search Re-check and the
// Detection Sweep use. A letter that is not read back leaves the list.

@Suite("Every accented letter the checks count as read is read back", .serialized, .tags(.search))
@MainActor
struct AccentedLettersReadTests {

    /// One name for each letter of the list.
    static let names: [(letter: Character, name: String)] = [
        ("à", "Pàmies"), ("á", "Sánchez"), ("â", "Châtel"), ("ã", "Falcão"), ("ä", "Jäger"), ("ç", "Gonçalves"),
        ("è", "Carrère"), ("é", "Pérez"), ("ê", "Lefêvre"), ("ë", "Raphaël"), ("ì", "Forlì"), ("í", "García"),
        ("î", "Benoît"), ("ï", "Loïc"), ("ñ", "Muñoz"), ("ò", "Nicolò"), ("ó", "López"), ("ô", "Antônio"),
        ("õ", "Simões"), ("ö", "Schröder"), ("ù", "Cantù"), ("ú", "Raúl"), ("û", "Bûcher"), ("ü", "Müller"),
        ("ÿ", "Croÿ"), ("ß", "Weiß"), ("æ", "Lætitia"), ("œ", "Lacœur"),
    ]
    static let sizes: [CGFloat] = [8, 11, 16]

    @Test("Small and capital, at 8, 11 and 16 points, on exported pages", .timeLimit(.minutes(5)))
    func everyLetterIsReadBack() async throws {
        #expect(String(Self.names.map { $0.letter }).sorted() == ReadableLetters.accented.sorted(), "one name for each letter")
        #expect(Self.names.allSatisfy { $0.name.contains($0.letter) })

        // Six pages: each size as written, then in capitals. "ß" has no
        // capital in these names' print, so WEISS is asked nowhere.
        let pages = Self.sizes.flatMap { size in [false, true].map { (size: size, capitals: $0) } }
        func printed(_ name: String, _ capitals: Bool) -> String { capitals ? name.uppercased() : name }
        let data = UIGraphicsPDFRenderer(bounds: CGRect(x: 0, y: 0, width: 612, height: 792)).pdfData { context in
            for page in pages {
                context.beginPage()
                let look: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: page.size), .foregroundColor: UIColor.black]
                for (row, entry) in Self.names.enumerated() {
                    ("Signed by \(printed(entry.name, page.capitals)) on Monday morning." as NSString)
                        .draw(at: CGPoint(x: 72, y: 60 + CGFloat(row) * 25), withAttributes: look)
                }
            }
        }
        let loaded = try await PDFImportLoader().load(.bytes(data, declaredType: "pdf", door: .files), password: nil, limits: .standard)
        let coord = makeLoadedCoordinator(document: loaded.document.document)
        coord.documentState.textLayerStatus = loaded.facts.textLayerStatus
        // One box in an empty corner, so that the run makes a file.
        coord.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.8, y: 0.02, width: 0.1, height: 0.02), source: .manual),
            page: 0, undoManager: nil)
        coord.runFullPipeline(documentOverride: nil)
        await (try #require(coord.documentState.activePipelineTask, "the run started")).value
        let file = try #require(coord.redactionState.outputURL, "the run made a file")
        let exported = try #require(PDFDocument(url: file))
        try #require(exported.pageCount == pages.count && (exported.page(at: 0)?.string ?? "").isEmpty, "six pages, pictures alone")

        // Read as the shared output pass reads: one request on every page.
        let words = Set(Self.names.map { $0.name } + Self.names.filter { $0.letter != "ß" }.map { $0.name.uppercased() })
        let observed = try await OutputRecheck().observe(
            outputDocument: SendablePDFDocument(exported),
            requests: [SearchRecheckRequest(
                record: AppliedSearchRecord(
                    query: AppliedSearchQuery(kind: .multiTerm(words.sorted()), options: SearchOptions(caseSensitive: true, wholeWord: true)),
                    foundCount: 0),
                appliedCount: 0, appliedPages: [])])
        try #require(observed.count == pages.count)
        var missed: [String] = [], read = 0
        for (page, observation) in zip(pages, observed) {
            #expect(observation.route == .ocr)
            for entry in Self.names where !(page.capitals && entry.letter == "ß") {
                if (observation.counts[0]?.perTerm[printed(entry.name, page.capitals)] ?? 0) > 0 {
                    read += 1
                } else {
                    missed.append("\(printed(entry.name, page.capitals)) at \(Int(page.size))")
                }
            }
        }
        print("LETTERS read \(read), not read \(missed.count): \(missed.joined(separator: ", "))")
        #expect(read + missed.count == 165)
        #expect(missed.isEmpty, "\(missed)")
    }
}
