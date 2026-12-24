import CoreGraphics
import CoreText
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// One leak planted in an export, and which of the eight checks object to it.
//
// The page prints one boxed name. A leak is planted in one of two places:
// - in the page's picture, after the painter's own readback and before the
//   writer takes the page. The run's record then agrees with the picture, as
//   it would if the painter itself were at fault;
// - in the finished file, with its index and its identifier made whole again,
//   as if the writer had put it there.
// Every other input of the checks is the good run's. A leak counts as seen by
// a check whose row asks to be looked at: failed, needs review, or could not
// verify. A leak no check sees is a named limit of the checks, held here so
// that it cannot grow unnoticed. Every row first asks that the plant changed the
// picture or stands in the file's bytes, or silence would say nothing.

@Suite("Every check on a planted leak", .serialized)
struct PlantedLeakTableTests {

    private typealias Runner = VerificationCorpusRunnerTests

    static let word = "Marisol"
    static let pageSize = CGSize(width: 400, height: 300)

    /// Where the leak is planted.
    enum Place: Sendable {
        /// The good picture, the same page with no box painted, and the box
        /// in the picture's pixels, rows from the bottom.
        case picture(@Sendable (CGContext, _ bare: CGImage, _ box: CGRect) -> Void)
        case file(@Sendable (inout FinishedFile) throws -> Void)
    }

    struct Leak: Sendable, CustomTestStringConvertible {
        let name: String
        let place: Place
        /// What a leak planted in the file adds to the file's bytes.
        var adds: String? = nil
        let seenBy: Set<VerificationLayer>
        /// Checks that may speak or not: whether recognition reads a print this
        /// faint is the system's own, and may differ from one to the next.
        var mayAlsoSee: Set<VerificationLayer> = []
        var testDescription: String { name }
    }

    static let leaks: [Leak] = [
        // Nothing planted: the picture drawn again, the file put together again.
        Leak(name: "control: the picture drawn again", place: .picture { _, _, _ in }, seenBy: []),
        Leak(name: "control: the file put together again", place: .file {
            try $0.setContents(FinishedFile.drawsThePicture($0))
            _ = try $0.put("<< /Length 0 >>\nstream\n\nendstream")
        }, seenBy: []),

        // The picture.
        Leak(name: "the box is not painted", place: .picture { context, bare, box in
            show(bare, in: box, on: context)
        }, seenBy: [.boxFill, .ocrCheck, .searchRecheck]),
        // Box Fill judges whole blocks of 8 by 8 pixels. The paint reaches
        // past the planned box, and its last columns may lie in no whole block.
        Leak(name: "the box ends a block of pixels short", place: .picture { context, bare, box in
            show(bare, in: columns(of: box, from: lastWholeBlock(of: box) - 8), on: context)
        }, seenBy: [.boxFill]),
        Leak(name: "the paint ends short, within its last seven columns", place: .picture { context, bare, box in
            show(bare, in: columns(of: box, from: lastWholeBlock(of: box)), on: context)
        }, seenBy: []),
        Leak(name: "the box is almost black", place: .picture { context, _, box in
            context.setFillColor(CGColor(srgbRed: 6 / 255, green: 6 / 255, blue: 6 / 255, alpha: 1))
            context.fill(box)
        }, seenBy: [.boxFill]),
        Leak(name: "the name shows faintly through the box", place: .picture { context, bare, box in
            context.setAlpha(0.06)
            show(bare, in: box, on: context)
        }, seenBy: [.boxFill], mayAlsoSee: [.ocrCheck, .searchRecheck]),
        Leak(name: "the name is printed again away from the box", place: .picture { context, bare, box in
            let free = CGRect(x: box.minX, y: box.height, width: box.width, height: box.height)
            context.saveGState()
            context.clip(to: free)
            context.draw(bare, in: CGRect(x: 0, y: free.minY - box.minY, width: CGFloat(bare.width), height: CGFloat(bare.height)))
            context.restoreGState()
        }, seenBy: [.ocrCheck, .searchRecheck]),
        Leak(name: "a phone number the scan did not list is printed away from the box", place: .picture { context, _, _ in
            write("Phone 207-555-0161", at: CGPoint(x: 40, y: 90), size: 18, on: context)
        }, seenBy: [.detectionSweep]),

        // The file. Text Recognition's fast reading is given the picture the
        // page stores. Its second, accurate reading opens the page as it is
        // shown, and so has what is drawn over the picture as well.
        Leak(name: "the name is drawn as text over the picture", place: .file {
            try $0.setContents(FinishedFile.drawsThePicture($0) + "\nBT /F1 18 Tf 40 60 Td (\(word)) Tj ET")
            try $0.addToResources("/Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >>")
        }, adds: word, seenBy: [.textExtraction, .ocrCheck, .binaryStringSearch, .searchRecheck, .boxFill]),
        Leak(name: "the name is the document's title", place: .file {
            try $0.addToInformation("/Title (\(word))")
        }, adds: word, seenBy: [.metadataCheck, .binaryStringSearch]),
        Leak(name: "a script runs when the file is opened", place: .file {
            try $0.addToCatalog("/OpenAction << /S /JavaScript /JS (this) >>")
        }, adds: "/OpenAction", seenBy: [.structureCheck, .boxFill]),
        Leak(name: "the name stands in an object no page draws", place: .file {
            _ = try $0.put("<< /Length \(word.utf8.count) >>\nstream\n\(word)\nendstream")
        }, adds: word, seenBy: []),
        Leak(name: "the name is a comment in the page's content", place: .file {
            try $0.setContents(FinishedFile.drawsThePicture($0) + "\n% \(word)")
        }, adds: word, seenBy: []),
    ]

    /// The column where the box's last whole block of 8 pixels ends.
    private static func lastWholeBlock(of box: CGRect) -> CGFloat { (box.maxX / 8).rounded(.down) * 8 }

    /// The box's columns from `first` to its right edge.
    private static func columns(of box: CGRect, from first: CGFloat) -> CGRect {
        CGRect(x: first, y: box.minY, width: box.maxX - first, height: box.height)
    }

    /// Draw the part of `bare` that lies in `area` over the same area.
    private static func show(_ bare: CGImage, in area: CGRect, on context: CGContext) {
        context.saveGState()
        context.clip(to: area)
        context.draw(bare, in: CGRect(x: 0, y: 0, width: bare.width, height: bare.height))
        context.restoreGState()
    }

    /// Print `words` on the picture, black, at a place and a size in points.
    private static func write(_ words: String, at point: CGPoint, size: CGFloat, on context: CGContext) {
        let perPoint = CGFloat(context.width) / pageSize.width
        let font = CTFontCreateWithName("Helvetica" as CFString, size * perPoint, nil)
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: words, attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font]))
        context.textPosition = CGPoint(x: point.x * perPoint, y: point.y * perPoint)
        CTLineDraw(line, context)
    }

    // MARK: - The good run

    /// The run every leak starts from: made once.
    private struct GoodRun: Sendable {
        let source: SendablePDFDocument
        let regions: [Int: [RedactionRegion]]
        let confirmed: RunRecord.Confirmed
        let painted: RasterizeResult
        let bare: CGImage
        let box: CGRect
    }

    private static let good = Task { try await makeGoodRun() }

    private static func makeGoodRun() async throws -> GoodRun {
        let content = "BT /F1 28 Tf 40 220 Td (\(word)) Tj ET BT /F1 18 Tf 40 160 Td (Statement for the second quarter) Tj ET"
        let data = buildRawPDF(objects: [
            PDFObject(id: 1, content: "<< /Type /Catalog /Pages 2 0 R >>"),
            PDFObject(id: 2, content: "<< /Type /Pages /Kids [3 0 R] /Count 1 >>"),
            PDFObject(id: 3, content: "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] /Contents 4 0 R "
                + "/Resources << /Font << /F1 5 0 R >> >> >>"),
            PDFObject(id: 4, content: "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream"),
            PDFObject(id: 5, content: "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>"),
        ], rootId: 1)
        let document = try #require(PDFDocument(data: data))
        let page = try #require(document.page(at: 0))
        let range = ((page.string ?? "") as NSString).range(of: word)
        try #require(range.location != NSNotFound, "the page's text holds the name")
        let rect = try #require(DocumentSearcher().boundingRect(for: range, page: page))
        let regions = [0: [RedactionRegion(id: UUID(), normalizedRect: rect, source: .searchMatch(term: word))]]

        func paint(_ regions: [Int: [RedactionRegion]]) async throws -> (RunRecord.Confirmed, RasterizeResult) {
            let pages = Runner.buildPages(doc: document, effectiveMode: .secureRasterization, regionsByPage: regions,
                                          textLayerStatus: [0: .rich], hasHiddenOCG: false)
            let one = try #require(pages.first)
            return (RunRecord.Confirmed(fillColor: .black, exportDPI: 300, pages: pages.compactMap(\.confirmedPage)),
                    try await PageRasterizer().rasterize(one, dpiCap: 300))
        }
        let (confirmed, painted) = try await paint(regions)
        let bare = try await paint([:]).1.pageOutput.image
        let pixels = try #require(painted.paintedBoxes[0], "the run painted its one box")
        try #require(bare.width == painted.pageOutput.image.width && bare.height == painted.pageOutput.image.height)
        return GoodRun(
            source: SendablePDFDocument(document), regions: regions, confirmed: confirmed, painted: painted, bare: bare,
            box: CGRect(x: pixels.firstColumn, y: pixels.firstRowFromBottom, width: pixels.columns, height: pixels.rows))
    }

    /// The good run's page with the leak planted, written and checked.
    private static func report(_ leak: Leak) async throws -> VerificationReport {
        let run = try await good.value
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("planted-leak-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }

        var image = run.painted.pageOutput.image
        if case .picture(let plant) = leak.place {
            let space = try #require(image.colorSpace)
            let context = try #require(CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.interpolationQuality = .none
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            let before = try #require(context.makeImage()?.dataProvider?.data) as Data
            plant(context, run.bare, run.box)
            image = try #require(context.makeImage())
            let after = try #require(image.dataProvider?.data) as Data
            try #require((before == after) == leak.name.hasPrefix("control"), "a leak changes the picture, a control does not")
        }
        let writer = PDFStreamReconstructor(tempURL: url)
        try await writer.begin(firstPageSize: run.painted.pageOutput.size)
        try await writer.appendPage(PageOutput(image: image, size: run.painted.pageOutput.size, textLayerEntries: nil))
        await writer.finalize()
        var produced = RunRecord.Produced()
        produced.record(run.painted, pageIndex: 0)
        produced.record(writer: await writer.produced)

        if case .file(let plant) = leak.place {
            var file = FinishedFile(bytes: try Data(contentsOf: url))
            if let added = leak.adds {
                try #require(!file.holds(added), "the good file already holds \(added)")
            }
            try plant(&file)
            if let added = leak.adds {
                try #require(file.holds(added), "\(added) was not planted")
            }
            try file.bytes.write(to: url)
            PDFStreamReconstructor.overwriteFileIdentifier(at: url)
        }
        let applied = SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .text(word), options: SearchOptions()), foundCount: 1),
            appliedCount: 1, appliedPages: [0])
        // A scan for phone numbers stands beside the search: the page has none,
        // so what the sweep reads in the output is one the scan did not list.
        let scan = SearchRecheckRequest(
            record: AppliedSearchRecord(query: AppliedSearchQuery(kind: .piiScan(categories: [.phone]), options: SearchOptions()),
                                        foundCount: 0, scanConfiguration: Runner.balancedConfiguration),
            appliedCount: 0, appliedPages: [0])
        return try await Runner.runVerificationSweep(
            outputURL: url, sourcePageCount: 1, regions: run.regions,
            sensitiveTerms: [SensitiveTerm(text: word, requiresTokenBoundary: false)],
            effectiveMode: .secureRasterization, filterDigests: [nil], perPageModes: [.secureRasterization],
            perPageFallbackReasons: [nil], appliedSearches: [applied, scan, Runner.sweepRequest()],
            sourceDocument: run.source, record: RunRecord(confirmed: run.confirmed, produced: produced))
    }

    @Test("Every check has a row in which it must speak")
    func noCheckIsLeftOut() {
        let spoken = Set(Self.leaks.flatMap(\.seenBy))
        #expect(spoken == Set(VerificationLayer.allCases))
    }

    @Test("Each planted leak is seen by the checks its row names, and by no other", .timeLimit(.minutes(5)), arguments: leaks)
    func table(_ leak: Leak) async throws {
        let report = try await Self.report(leak)
        #expect(Set(report.layers.compactMap(\.layer)) == Set(VerificationLayer.allCases), "all eight checks reported")
        let seen = report.layers.filter { $0.status.isFail || $0.status.isAttention || $0.status.isWarn }
        #expect(Set(seen.compactMap(\.layer)).subtracting(leak.mayAlsoSee) == leak.seenBy,
                "\(report.layers.map { "\($0.name): \($0.status) \($0.shortDescription)" })")
    }
}

/// A file the app's writer finished, changed object by object and put
/// together again: a new object stands before the index, and the index and
/// the trailer name it. The writer's index is one table of 20-byte lines.
struct FinishedFile: Sendable {
    var bytes: Data

    struct NotTheWritersForm: Error { let what: String }

    private var text: NSString { get throws {
        guard let text = String(data: bytes, encoding: .isoLatin1) else { throw NotTheWritersForm(what: "text") }
        return text as NSString
    } }

    /// The first group of `pattern`'s first match in `text`.
    private func first(_ pattern: String, in text: NSString) throws -> String {
        let regex = try NSRegularExpression(pattern: pattern)
        guard let match = regex.firstMatch(in: text as String, range: NSRange(location: 0, length: text.length)) else {
            throw NotTheWritersForm(what: pattern)
        }
        return text.substring(with: match.range(at: 1))
    }

    private func number(_ pattern: String, in text: NSString) throws -> Int {
        guard let number = Int(try first(pattern, in: text)) else { throw NotTheWritersForm(what: pattern) }
        return number
    }

    /// The body of object `number`, as its newest copy holds it.
    private func body(_ number: Int) throws -> String {
        let text = try self.text
        let start = text.range(of: "\n\(number) 0 obj", options: .backwards)
        guard start.location != NSNotFound else { throw NotTheWritersForm(what: "object \(number)") }
        let from = start.location + start.length
        let end = text.range(of: "endobj", options: [], range: NSRange(location: from, length: text.length - from))
        guard end.location != NSNotFound else { throw NotTheWritersForm(what: "the end of object \(number)") }
        return text.substring(with: NSRange(location: from, length: end.location - from))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func page() throws -> NSString {
        try body(try number(#"\n(\d+) 0 obj\s*<<\s*/Type\s*/Page[\s/]"#, in: try self.text)) as NSString
    }

    /// Put `body` in the file as a new object, or as object `number`.
    @discardableResult
    mutating func put(_ body: String, as number: Int? = nil) throws -> Int {
        let text = try self.text
        let index = text.range(of: "\nxref\n0 ", options: .backwards)
        guard index.location != NSNotFound else { throw NotTheWritersForm(what: "the index") }
        let at = index.location + 1
        let count = try self.number(#"^xref\n0 (\d+)\n"#, in: text.substring(from: at) as NSString)
        let lines = at + "xref\n0 \(count)\n".utf8.count
        var table = (0..<count).map { text.substring(with: NSRange(location: lines + 20 * $0, length: 20)) }
        let mine = number ?? count
        let object = "\(mine) 0 obj\n\(body)\nendobj\n"
        let line = String(format: "%010d 00000 n \n", at)
        if mine == count { table.append(line) } else { table[mine] = line }
        var tail = text.substring(from: lines + 20 * count)
        for (old, new) in [("/Size \(count)", "/Size \(table.count)"),
                           ("startxref\n\(at)", "startxref\n\(at + object.utf8.count)")] {
            guard tail.components(separatedBy: old).count == 2 else { throw NotTheWritersForm(what: old) }
            tail = tail.replacingOccurrences(of: old, with: new)
        }
        guard let end = (object + "xref\n0 \(table.count)\n" + table.joined() + tail).data(using: .isoLatin1) else {
            throw NotTheWritersForm(what: "the new end")
        }
        bytes = bytes.prefix(at) + end
        return mine
    }

    /// Content that draws the page's one picture over the page, as the writer's does.
    static func drawsThePicture(_ file: FinishedFile) throws -> String {
        let resources = try file.body(try file.number(#"/Resources\s+(\d+) 0 R"#, in: try file.page())) as NSString
        let name = try file.first(#"/XObject\s*<<\s*/(\w+)\s"#, in: resources)
        let size = PlantedLeakTableTests.pageSize
        return "q \(Int(size.width)) 0 0 \(Int(size.height)) 0 0 cm /\(name) Do Q"
    }

    mutating func setContents(_ content: String) throws {
        try put("<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
                as: try number(#"/Contents\s+(\d+) 0 R"#, in: try page()))
    }

    mutating func addToResources(_ entry: String) throws {
        try add(entry, to: try number(#"/Resources\s+(\d+) 0 R"#, in: try page()))
    }

    mutating func addToInformation(_ entry: String) throws {
        try add(entry, to: try number(#"/Info\s+(\d+) 0 R"#, in: try self.text))
    }

    mutating func addToCatalog(_ entry: String) throws {
        try add(entry, to: try number(#"/Root\s+(\d+) 0 R"#, in: try self.text))
    }

    func holds(_ words: String) -> Bool { bytes.range(of: Data(words.utf8)) != nil }

    /// `entry` as the first of object `number`'s dictionary.
    private mutating func add(_ entry: String, to number: Int) throws {
        let old = try body(number)
        guard old.hasPrefix("<<") else { throw NotTheWritersForm(what: "object \(number) is a dictionary") }
        try put("<< \(entry) " + old.dropFirst(2), as: number)
    }
}
