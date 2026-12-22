import Foundation
import PDFKit
import Testing
import UIKit
import Vision
@testable import RedactionEngine
@testable import ResectaApp

// The accented letters of six languages, each one, small and capital, in a
// name, at three sizes of print, on the pages of a real export, read with the
// accurate reading the Search Re-check and the Detection Sweep use. The
// recognised lines themselves are compared, for two lists (`ReadableLetters`):
// Search takes accents off both sides on such a page, so a letter stays in
// its list unless it was read as one that no longer matches. A person's own
// Scan terms are compared with their accents, so their list keeps a letter
// only when it was read as itself every time. The same pages are read the way
// Text Recognition of Each Page reads them too: a piece of a word beside a box
// is known again only where that reading returns the plain letter.

@Suite("Every accented letter the checks count as read is read back", .serialized, .tags(.search))
@MainActor
struct AccentedLettersReadTests {

    /// One name for each letter asked for.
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
        #expect(Set(Self.names.map(\.letter)).subtracting(ReadableLetters.accented) == ["î", "œ"], "asked for, and in no list")
        #expect(Set(ReadableLetters.accented).isSubset(of: Self.names.map(\.letter)), "one name for each letter of the list")
        #expect(Set(ReadableLetters.accentedAsPrinted).isSubset(of: ReadableLetters.accented))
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
        var asItself: [Character: Int] = [:], asPlain: [Character: Int] = [:], otherAccent: [Character: Int] = [:]
        var asAnother: [Character: [String]] = [:]
        var fastPlain: [Character: Int] = [:], fastOther: [Character: [String]] = [:]
        func plain(_ text: String) -> String { TextNormalizer.foldDiacritics(text).normalized }
        for (index, page) in pages.enumerated() {
            let lines = try await Self.lines(of: file, page: index), fast = try await Self.fastLines(of: file, page: index)
            for (row, entry) in Self.names.enumerated() where !(page.capitals && entry.letter == "ß") {
                let name = printed(entry.name, page.capitals), letter = printed(String(entry.letter), page.capitals)
                let middle = 1 - (60 + CGFloat(row) * 25 + page.size * 0.6) / 792
                let read = lines.filter { abs($0.normalizedRect.midY - middle) < 11 / 792 }.map(\.text).joined(separator: " ")
                // The line's last sign may be lost; it is not asked for here.
                let word = read.replacingOccurrences(of: "Signed by ", with: "").replacingOccurrences(of: " on Monday morning", with: "")
                    .trimmingCharacters(in: CharacterSet(charactersIn: " ."))
                let key = entry.letter
                if word == name {
                    asItself[key, default: 0] += 1
                } else if word == name.replacingOccurrences(of: letter, with: plain(letter)) {
                    asPlain[key, default: 0] += 1
                    print("LETTER PLAIN \(letter) at \(Int(page.size)): \(name) read \(word)")
                } else if plain(word) == plain(name) {
                    otherAccent[key, default: 0] += 1
                    print("LETTER ACCENT \(letter) at \(Int(page.size)): \(name) read \(word)")
                } else {
                    asAnother[key, default: []].append("\(letter) at \(Int(page.size)): \(name) read \(read)")
                }

                // The fast reading's third word, and the letter at this one's
                // place, compared as the rule for pieces compares.
                let quick = fast.filter { abs($0.box.midY - middle) < 11 / 792 }.map(\.text).joined(separator: " ").split(separator: " ")
                let seen = Array(plain(quick.count > 2 ? String(quick[2]) : "").lowercased()), wanted = Array(plain(name).lowercased())
                let place = Array(name).firstIndex(of: Character(letter)) ?? 0
                if seen.count == wanted.count, seen[place] == wanted[place], wanted[place].isASCII {
                    fastPlain[Character(letter), default: 0] += 1
                }
                if seen != wanted {
                    fastOther[Character(letter), default: []].append("\(name) at \(Int(page.size)) read \(quick.joined(separator: " "))")
                }
            }
        }
        for letter in Self.names.map(\.letter) {
            print("LETTER \(letter) as itself \(asItself[letter, default: 0]), without its accent \(asPlain[letter, default: 0]), "
                  + "with another accent \(otherAccent[letter, default: 0]), otherwise \(asAnother[letter, default: []])")
        }
        let counts = [asItself, asPlain, otherAccent].map { $0.values.reduce(0, +) } + [asAnother.values.reduce(0) { $0 + $1.count }]
        print("LETTERS as itself, without its accent, with another accent, otherwise: \(counts)")
        #expect(counts.reduce(0, +) == 165)
        for letter in Self.names.flatMap({ [String($0.letter), $0.letter.uppercased()] }).filter({ $0 != "SS" }).map(Character.init) {
            print("LETTER FAST \(letter) as its plain letter \(fastPlain[letter, default: 0]) of 3, words not the same \(fastOther[letter, default: []])")
        }
        for letter in ReadableLetters.accentedReadPlain + ReadableLetters.accentedReadPlain.uppercased() {
            #expect(fastPlain[letter] == 3, "\(letter) was not returned as its plain letter every time")
        }
        for letter in ReadableLetters.accented { #expect(asAnother[letter] == nil, "\(letter) no longer matches") }
        for letter in ReadableLetters.accentedAsPrinted {
            #expect(asItself[letter] == (letter == "ß" ? 3 : 6), "\(letter) was not read as itself every time")
        }
    }

    /// The accurate reading of one page, as Search makes it. The document is
    /// opened here, so its page is this call's own when it is handed over.
    @concurrent nonisolated private static func lines(of file: URL, page index: Int) async throws -> [OCREngine.TextLine] {
        let document = try #require(PDFDocument(url: file))
        let page = try #require(document.page(at: index))
        return await DocumentSearcher().ocrLines(for: page, pageIndex: index)
    }

    /// The fast reading of one page: Text Recognition of Each Page's own
    /// request, over the picture it takes from the page.
    @concurrent nonisolated private static func fastLines(of file: URL, page index: Int) async throws -> [(text: String, box: CGRect)] {
        let document = try #require(CGPDFDocument(file as CFURL))
        let page = try #require(document.page(at: index + 1))
        let images = VerificationEngine.extractPageImages(from: page).images
        try #require(images.count == 1, "one picture for each page")
        let request = OCRConfiguration.verificationLayer2.makeRequest()
        try VNImageRequestHandler(cgImage: images[0]).perform([request])
        return try #require(request.results).filter { $0.confidence >= VerificationEngine.ocrConfidenceThreshold }
            .compactMap { found in found.topCandidates(1).first.map { (text: $0.string, box: found.boundingBox) } }
    }
}
