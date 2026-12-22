import Foundation
import PDFKit
import Testing
import UIKit
import Vision
@testable import RedactionEngine
@testable import ResectaApp

// The accented letters of six languages, each one, small and capital, in a
// name, at three sizes of print, on the pages of a real export, read with the
// accurate reading the Search Re-check and the Detection Sweep use. Search
// takes accents off both sides on such a page, so a letter stays in its list
// (`ReadableLetters.accented`) unless it was read as another one. The letter
// itself is judged, at its place in the name: a sign misread elsewhere in the
// line, or a small letter for a capital, says nothing about it. The same pages
// are read the way Text Recognition of Each Page reads them too: a piece of a
// word beside a box is known again only where that reading returns the plain
// letter.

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

    /// What `word` holds where `name` holds `letter`, in small letters: at the
    /// same place in a word as long as the name, else between the letters that
    /// stand before and after it. Nil where neither tells.
    static func whatCameBack(for letter: Character, of name: String, in word: String) -> String? {
        let name = Array(name.lowercased()), word = Array(word.lowercased())
        guard let place = name.firstIndex(of: Character(letter.lowercased())) else { return nil }
        if word.count == name.count { return String(word[place]) }
        func plain(_ letters: ArraySlice<Character>) -> [Character] { letters.flatMap { Array(TextNormalizer.foldDiacritics(String($0)).normalized) } }
        let after = name.count - place - 1
        guard word.count >= place + after, plain(word.prefix(place)) == plain(name.prefix(place)),
              plain(word.suffix(after)) == plain(name.suffix(after)) else { return nil }
        return String(word[place..<(word.count - after)])
    }

    @Test("The letter is judged at its place in the name, whatever stands round it")
    func whatCameBackForALetter() {
        func read(_ letter: Character, _ name: String, _ word: String) -> String? { Self.whatCameBack(for: letter, of: name, in: word) }
        #expect(read("í", "García", "García") == "í" && read("Í", "GARCÍA", "GARCiA") == "i" && read("À", "PÀMIES", "PAMIEs") == "a")
        #expect(read("ã", "Falcão", "ralcao") == "a", "the first letter was misread, not this one")
        #expect(read("î", "Benoît", "Benoft") == "f" && read("û", "Bûcher", "Bücher") == "ü")
        #expect(read("ß", "Weiß", "Weiss") == "ss" && read("œ", "Lacœur", "Lacur") == "")
        #expect(read("í", "García", "") == nil && read("í", "García", "Gar") == nil && read("í", "García", "Garrcla") == nil)
    }

    @Test("Small and capital, at 8, 11 and 16 points, on exported pages", .timeLimit(.minutes(5)))
    func everyLetterIsReadBack() async throws {
        #expect(Set(Self.names.map(\.letter)).subtracting(ReadableLetters.accented) == ["î", "œ"], "asked for, and in no list")
        #expect(Set(ReadableLetters.accented).isSubset(of: Self.names.map(\.letter)), "one name for each letter of the list")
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
                // The name is the line's third word.
                let words = read.split(separator: " "), key = entry.letter, small = String(key)
                let back = Self.whatCameBack(for: Character(letter), of: name, in: words.count > 2 ? String(words[2]) : "")
                if back == small {
                    asItself[key, default: 0] += 1
                } else if back == plain(small) {
                    asPlain[key, default: 0] += 1
                    print("LETTER PLAIN \(letter) at \(Int(page.size)): \(name) read \(words[2])")
                } else if let back, plain(back) == plain(small) {
                    otherAccent[key, default: 0] += 1
                    print("LETTER ACCENT \(letter) at \(Int(page.size)): \(name) read \(words[2])")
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
                  + "with another accent \(otherAccent[letter, default: 0]), as another letter \(asAnother[letter, default: []])")
        }
        let counts = [asItself, asPlain, otherAccent].map { $0.values.reduce(0, +) } + [asAnother.values.reduce(0) { $0 + $1.count }]
        print("LETTERS as itself, without its accent, with another accent, as another letter: \(counts)")
        #expect(counts.reduce(0, +) == 165)
        for letter in Self.names.flatMap({ [String($0.letter), $0.letter.uppercased()] }).filter({ $0 != "SS" }).map(Character.init) {
            print("LETTER FAST \(letter) as its plain letter \(fastPlain[letter, default: 0]) of 3, words not the same \(fastOther[letter, default: []])")
        }
        for letter in ReadableLetters.accentedReadPlain + ReadableLetters.accentedReadPlain.uppercased() {
            #expect(fastPlain[letter] == 3, "\(letter) was not returned as its plain letter every time")
        }
        for letter in ReadableLetters.accented { #expect(asAnother[letter] == nil, "\(letter) no longer matches: \(asAnother[letter, default: []])") }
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
