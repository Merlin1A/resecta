import Foundation
import PDFKit
import Testing
import UIKit
@testable import RedactionEngine
@testable import ResectaApp

// The accented letters the checks count as read (`ReadableLetters`), each
// one, small and capital, in a name, at three sizes of print, on the pages
// of a real export, read with the accurate reading the Search Re-check and
// the Detection Sweep use. The recognised lines themselves are compared:
// Search takes accents off both sides on such a page, so a match there does
// not show that the accent was read. A letter read as another one leaves the
// list; one read without its accent stays, since Search still matches it.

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

        // Each line's word, told apart by the line's height on the page.
        var asItself: [Character: Int] = [:], asPlain: [Character: Int] = [:], asAnother: [String] = []
        for (index, page) in pages.enumerated() {
            let lines = try await Self.lines(of: file, page: index)
            for (row, entry) in Self.names.enumerated() where !(page.capitals && entry.letter == "ß") {
                let name = printed(entry.name, page.capitals), letter = printed(String(entry.letter), page.capitals)
                let middle = 1 - (60 + CGFloat(row) * 25 + page.size * 0.6) / 792
                let read = lines.filter { abs($0.normalizedRect.midY - middle) < 11 / 792 }.map(\.text).joined(separator: " ")
                let word = read.replacingOccurrences(of: "Signed by ", with: "").replacingOccurrences(of: " on Monday morning.", with: "")
                let key = Character(letter)
                if word == name {
                    asItself[key, default: 0] += 1
                } else if word == name.replacingOccurrences(of: letter, with: TextNormalizer.foldDiacritics(letter).normalized) {
                    asPlain[key, default: 0] += 1
                } else {
                    asAnother.append("\(letter) at \(Int(page.size)): \(name) read \(read)")
                }
            }
        }
        for letter in Set(asItself.keys).union(asPlain.keys).sorted() {
            print("LETTER \(letter) as itself \(asItself[letter, default: 0]), without its accent \(asPlain[letter, default: 0])")
        }
        for line in asAnother { print("LETTER OTHER \(line)") }
        let read = asItself.values.reduce(0, +), plain = asPlain.values.reduce(0, +)
        print("LETTERS as itself \(read), without its accent \(plain), otherwise \(asAnother.count)")
        #expect(read + plain + asAnother.count == 165)
        #expect(asAnother.isEmpty, "\(asAnother)")
    }

    /// The accurate reading of one page, as Search makes it. The document is
    /// opened here, so its page is this call's own when it is handed over.
    @concurrent nonisolated private static func lines(of file: URL, page index: Int) async throws -> [OCREngine.TextLine] {
        let document = try #require(PDFDocument(url: file))
        let page = try #require(document.page(at: index))
        return await DocumentSearcher().ocrLines(for: page, pageIndex: index)
    }
}
