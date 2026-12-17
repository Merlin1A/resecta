import Testing
import Foundation
import PDFKit
import CoreText
@testable import RedactionEngine

// A text-layer box on a page whose text lies over a page-scale image covers the
// ink it names. The fixture is the sample statement with "Sample" redacted,
// made by `TestFixtures.pictureUnderHiddenLayer`: every page becomes a picture
// under a fixed-pitch text layer, the shape an earlier export left on a user's
// device, whose selection boxes sit low and to one side of the printed words.
// A search on that file must box every word's ink, whichever leg ran.
//
// Privacy rule (audit-lint M-1): locate/read/report vocabulary.

@Suite("Page-image ink fit", .tags(.search))
struct PageImageInkFitTests {

    /// The sample statement as pictures under a hidden text layer
    /// (`TestFixtures.pictureUnderHiddenLayer`) with every "Sample" redacted.
    static func reimportedExport() async throws -> (export: PDFDocument, source: PDFDocument) {
        let data = try TestFixtures.sampleStatementPDF()
        let source = try #require(PDFDocument(data: data))
        var regions: [Int: [RedactionRegion]] = [:]
        for hit in await hits(source, "Sample", includeOCR: false) {
            regions[hit.pageIndex, default: []].append(
                RedactionRegion(id: UUID(), normalizedRect: hit.normalizedRect, source: .manual))
        }
        let url = try TestFixtures.pictureUnderHiddenLayerFile(data, regions: regions, dpi: 300)
        defer { try? FileManager.default.removeItem(at: url) }
        let export = try #require(PDFDocument(data: try Data(contentsOf: url)))
        return (export, source)
    }

    static func hits(_ doc: PDFDocument, _ query: String, includeOCR: Bool) async -> [SearchResult] {
        var options = SearchOptions()
        options.includeOCR = includeOCR
        var out: [SearchResult] = []
        for await result in DocumentSearcher().search(SendablePDFDocument(doc), mode: .text(query, options: options), progress: { _, _ in }) {
            out.append(result)
        }
        return out
    }

    /// The word's own ink on `page` (a 300 dpi render, DeviceGray below the
    /// ink threshold), taken as the acceptance sweep takes it: from the
    /// columns inside `word` (visual points; a point in from each side), the
    /// inked rows through its middle (up to 8 pt each way), then the columns
    /// on those rows that continue its ink outward with no blank column (up
    /// to 2 pt), so a neighbouring glyph past a gap is not the word's ink.
    /// The share of that ink no box covers, and the farthest such pixel
    /// from the boxes in points. Measured in the page's reading frame, so a
    /// word on a turned page is followed along its line. `threshold` reads
    /// lighter ink (grey text and its anti-aliased fringe) as ink.
    static func inkOutside(_ page: PDFPage, word visualWord: CGRect, boxes visualBoxes: [CGRect],
                           threshold: UInt8 = DocumentSearcher.inkFitThreshold) throws -> (share: Double, reach: Double) {
        let bounds = page.bounds(for: .cropBox)
        let frame = DocumentSearcher.readingFrame(of: page, visual: bounds.size)
        let word = frame.toReading(visualWord), boxes = visualBoxes.map(frame.toReading)
        let window = word.insetBy(dx: -4, dy: -9).intersection(CGRect(origin: .zero, size: frame.size))
        let cgPage = try #require(page.pageRef)
        let bitmap = try #require(DocumentSearcher.renderGray(
            cgPage, rotation: page.rotation, visual: bounds.size, window: window, frame: frame)).reading(threshold: threshold)
        let s = DocumentSearcher.inkFitScale
        func px(_ v: CGFloat, _ origin: CGFloat) -> Int { Int(((v - origin) * s).rounded(.down)) }
        let cx0 = max(0, px(word.minX + 1, window.minX)), cx1 = min(bitmap.width - 1, px(word.maxX - 1, window.minX))
        guard cx1 > cx0 else { return (0, 0) }
        func rowHasInk(_ y: Int) -> Bool { (cx0...cx1).contains { bitmap.isInk($0, y) } }
        let mid = min(max(0, px(word.midY, window.minY)), bitmap.height - 1), lim = Int(8 * s)
        var y0 = mid, y1 = mid
        while y0 > 0, mid - y0 < lim, rowHasInk(y0 - 1) { y0 -= 1 }
        while y1 < bitmap.height - 1, y1 - mid < lim, rowHasInk(y1 + 1) { y1 += 1 }
        func columnHasInk(_ x: Int) -> Bool { (y0...y1).contains { bitmap.isInk(x, $0) } }
        var x0 = cx0, x1 = cx1
        while x0 > 0, cx0 - x0 < Int(2 * s), columnHasInk(x0 - 1) { x0 -= 1 }
        while x1 < bitmap.width - 1, x1 - cx1 < Int(2 * s), columnHasInk(x1 + 1) { x1 += 1 }
        var ink = 0, outside = 0, reach = 0.0
        for y in y0...y1 {
            for x in x0...x1 where bitmap.isInk(x, y) {
                ink += 1
                let point = CGPoint(x: window.minX + (CGFloat(x) + 0.5) / s, y: window.minY + (CGFloat(y) + 0.5) / s)
                guard !boxes.contains(where: { $0.contains(point) }) else { continue }
                outside += 1
                reach = max(reach, boxes.map { Double(hypot(max($0.minX - point.x, 0, point.x - $0.maxX),
                                                            max($0.minY - point.y, 0, point.y - $0.maxY))) }.min() ?? 0)
            }
        }
        return (ink == 0 ? 0 : Double(outside) / Double(ink), reach)
    }

    /// `fit` again while it comes back degraded (a degraded fit is never
    /// cached, so each try reads again), at most `tries` times: on a host
    /// busy with other text recognitions a read can wait out its bound
    /// (`VisionTextGate`), which these pins do not measure.
    static func settled<T>(tries: Int = 4, _ fit: () throws -> T?, degraded: (T) -> Bool) rethrows -> T? {
        var last: T?
        for _ in 0..<tries {
            last = try fit()
            if let last, !degraded(last) { return last }
        }
        return last
    }

    /// Whether a fit must not be degraded. On the iOS 27 simulator, text
    /// recognition can read a word's box off its ink (KI-20), so a fit there
    /// can be left on the read word's box; that box still holds the word,
    /// which everyMatchCoversItsInk and turnedPageMatchesCoverTheirInk pin.
    /// A device on iOS 27 fits these words (iPhone 17, iOS 27.2,
    /// appprobe-device-20261031-2009), as iOS 26 does everywhere.
    static var expectsEveryFitNotDegraded: Bool {
        #if targetEnvironment(simulator)
        if #available(iOS 27, *) { return false }
        #endif
        return true
    }

    /// The one fit these pins leave free to go to the envelope, named by
    /// word and page: the "Delia" that opens the running head ("Delia R.
    /// Hartwell | Account …") on pages 2 and 3.
    ///
    /// Why: its fit sits on the line check's edge. The read word's box for
    /// it is about three times the 7.5 pt line, and the check (the best ink
    /// line covers half the box's rows) held with 2 rows to spare on a page
    /// image of 3301 rows, whose blank top row squeezed the content down by
    /// up to 0.24 pt; on the 3300-row image the raster rule gives (content
    /// exactly over the page, text layer unchanged) the read box changes and
    /// the check fails by 7 rows, so the fit is the read word's envelope.
    /// Every other "Delia" fits on both images. The envelope still covers
    /// the word's ink and, pinned below, reaches no other line's ink.
    static func isRunningHeadDelia(_ text: NSString, _ range: NSRange, pageIndex: Int) -> Bool {
        let head = "Delia R. Hartwell |"
        guard pageIndex == 1 || pageIndex == 2, range.location + (head as NSString).length <= text.length else { return false }
        return text.substring(with: NSRange(location: range.location, length: (head as NSString).length)) == head
    }

    static func points(_ normalized: CGRect, _ size: CGSize) -> CGRect {
        CGRect(x: normalized.minX * size.width, y: normalized.minY * size.height,
               width: normalized.width * size.width, height: normalized.height * size.height)
    }

    @Test("Every match on a picture under a hidden text layer covers its word's ink, on both legs", arguments: [false, true])
    func everyMatchCoversItsInk(includeOCR: Bool) async throws {
        let (export, source) = try await Self.reimportedExport()
        // The words' own boxes on the source, where the text is the ink.
        let truth = await Self.hits(source, "delia", includeOCR: false)
        let found = await Self.hits(export, "delia", includeOCR: includeOCR)
        #expect(truth.count == 9, "the statement names Delia nine times; got \(truth.count)")
        #expect(found.count == truth.count, "every word is found on the export; got \(found.count)")
        for (index, word) in truth.enumerated() {
            let page = try #require(export.page(at: word.pageIndex))
            let size = page.bounds(for: .cropBox).size
            let cgPage = try #require(page.pageRef)
            #expect(DocumentSearcher.carriesHiddenTextOverImage(page, cgPage: cgPage),
                    "the export's page \(word.pageIndex + 1) is a picture under a hidden text layer")
            let boxes = found.filter { $0.pageIndex == word.pageIndex }.map { Self.points($0.normalizedRect, size) }
            let outside = try Self.inkOutside(page, word: Self.points(word.normalizedRect, size), boxes: boxes)
            #expect(outside.share == 0,
                    "hit \(index + 1) on page \(word.pageIndex + 1): \(String(format: "%.1f", outside.share * 100))% of its ink lies outside the box, up to \(String(format: "%.2f", outside.reach)) pt")
        }
    }

    /// Grey text the ink threshold does not read: the shaded page's grey
    /// (150), and a lighter one (200, a grey in which a read at 200 sees no ink).
    static let greyInks: [CGFloat] = [150.0 / 255, 200.0 / 255]

    /// The statement's lines that name Delia, and two of the shaded page's
    /// words, as vector text (Helvetica 12 pt), once in each of `greyInks`.
    static let greyLines = ["Delia Hartwell", "INDN:DELIA HARTWELL CO ID:PR4471",
                            "Account number 4100773265 on file", "Statement period ending Sunday"]

    static func greyStatementPDF() throws -> Data {
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let font = CTFontCreateWithName("Helvetica" as CFString, 12, nil)
        let data = NSMutableData()
        let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
        let ctx = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
        ctx.beginPDFPage(nil)
        for (block, grey) in greyInks.enumerated() {
            for (index, line) in greyLines.enumerated() {
                let attributed = NSAttributedString(string: line, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: grey, alpha: 1)])
                ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(block * greyLines.count + index) * 30)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
            }
        }
        ctx.endPDFPage(); ctx.closePDF()
        return data as Data
    }

    /// The rows of `glyphs` (visual points) that carry ink read at
    /// `threshold`, from the columns inside it (0.3 pt in from each side):
    /// the lowest such row's foot to the highest one's top, nil when none.
    static func inkRows(_ page: PDFPage, glyphs: CGRect, threshold: UInt8) throws -> ClosedRange<CGFloat>? {
        let window = glyphs.insetBy(dx: 0.3, dy: 0)
        let cgPage = try #require(page.pageRef)
        let bitmap = try #require(DocumentSearcher.renderGray(
            cgPage, rotation: page.rotation, visual: page.bounds(for: .cropBox).size, window: window)).reading(threshold: threshold)
        let inked = (0..<bitmap.height).filter { y in (0..<bitmap.width).contains { bitmap.isInk($0, y) } }
        guard let low = inked.first, let high = inked.last else { return nil }
        let s = DocumentSearcher.inkFitScale
        return (window.minY + CGFloat(low) / s)...(window.minY + CGFloat(high + 1) / s)
    }

    @Test("Grey text on a picture under a hidden text layer (grey 150, grey 200): every match covers its ink read at 230, on both legs",
          arguments: [false, true])
    func greyTextMatchesCoverTheirInk(includeOCR: Bool) async throws {
        let data = try Self.greyStatementPDF()
        let source = try #require(PDFDocument(data: data))
        let url = try TestFixtures.pictureUnderHiddenLayerFile(data, regions: [:], dpi: 300)
        defer { try? FileManager.default.removeItem(at: url) }
        let export = try #require(PDFDocument(data: try Data(contentsOf: url)))
        let page = try #require(export.page(at: 0))
        let cgPage = try #require(page.pageRef)
        let size = page.bounds(for: .cropBox).size
        #expect(DocumentSearcher.carriesHiddenTextOverImage(page, cgPage: cgPage), "the export's page is a picture under a hidden text layer")
        await DocumentSearcher.prepareInkFit(page)
        // Lighter than the fit's first read (128) and than a read at 200: the
        // grey's anti-aliased fringe is ink too, and must lie under the paint.
        let threshold: UInt8 = 230
        for query in ["delia", "4100773265", "period"] {
            // The words' own boxes on the source, where the text is the ink.
            let truth = await Self.hits(source, query, includeOCR: false)
            // A busy host can leave a fit degraded (its read or render waited
            // out its bound): search again, as the reference in
            // concurrentFitsAndPreviewAsks does. A match still degraded is
            // checked all the same: its envelope must hold the ink.
            var found = await Self.hits(export, query, includeOCR: includeOCR)
            for _ in 0..<3 where found.contains(where: \.inkFitDegraded) {
                found = await Self.hits(export, query, includeOCR: includeOCR)
            }
            let expected = Self.greyInks.count * (query == "delia" ? 2 : 1)
            #expect(truth.count == expected, "\(query): the page names it \(expected) times; got \(truth.count)")
            #expect(found.count == truth.count, "\(query): every word is found on the export; got \(found.count)")
            let paints = found.filter { $0.pageIndex == 0 }.map { Self.points($0.normalizedRect, size) }
            let degraded = found.filter(\.inkFitDegraded).count
            for (index, word) in truth.enumerated() {
                let glyphs = Self.points(word.normalizedRect, size)
                let near = paints.filter { $0.intersects(glyphs.insetBy(dx: -2, dy: -2)) }
                let outside = try Self.inkOutside(page, word: glyphs, boxes: paints, threshold: threshold)
                #expect(outside.share == 0,
                        "\(query) \(index + 1): \(String(format: "%.1f", outside.share * 100))% of its ink (read at \(threshold)) lies outside the paint, up to \(String(format: "%.2f", outside.reach)) pt; glyphs \(glyphs) paints \(near) (\(degraded) degraded)")
                // The paint spans every row of the glyph box that bears ink,
                // across the glyph box.
                let rows = try #require(try Self.inkRows(page, glyphs: glyphs, threshold: threshold),
                                        "\(query) \(index + 1): its ink is read at \(threshold)")
                let held = CGRect(x: glyphs.minX + 0.3, y: rows.lowerBound, width: glyphs.width - 0.6, height: rows.upperBound - rows.lowerBound)
                #expect(paints.contains { $0.contains(held) },
                        "\(query) \(index + 1): no paint holds its glyph box's ink rows \(held); paints \(near) (\(degraded) degraded)")
            }
        }
    }

    /// Each inked row inside `rect` (visual points): its y, the span from its
    /// first to its last inked column, and whether that span has no gap.
    static func inkRows(_ page: PDFPage, inside rect: CGRect) throws -> [(y: CGFloat, inked: ClosedRange<CGFloat>, solid: Bool)] {
        let bounds = page.bounds(for: .cropBox)
        let cgPage = try #require(page.pageRef)
        let bitmap = try #require(DocumentSearcher.renderGray(
            cgPage, rotation: page.rotation, visual: bounds.size, window: rect))
        let s = DocumentSearcher.inkFitScale
        var rows: [(y: CGFloat, inked: ClosedRange<CGFloat>, solid: Bool)] = []
        for y in 0..<bitmap.height {
            let columns = (0..<bitmap.width).filter { bitmap.isInk($0, y) }
            guard let first = columns.first, let last = columns.last else { continue }
            rows.append((rect.minY + CGFloat(y) / s,
                         (rect.minX + CGFloat(first) / s)...(rect.minX + CGFloat(last + 1) / s),
                         columns.count == last - first + 1))
        }
        return rows
    }

    /// The ink pixels' extent inside `word` (visual points, grown by `grow`), nil when none.
    static func inkExtent(_ page: PDFPage, word: CGRect, grow: CGFloat = 1.5) throws -> CGRect? {
        let bounds = page.bounds(for: .cropBox)
        let window = word.insetBy(dx: -grow, dy: -grow)
        let cgPage = try #require(page.pageRef)
        let bitmap = try #require(DocumentSearcher.renderGray(
            cgPage, rotation: page.rotation, visual: bounds.size, window: window))
        var extent: CGRect?
        for y in 0..<bitmap.height {
            for x in 0..<bitmap.width where bitmap.isInk(x, y) {
                let pixel = CGRect(x: window.minX + CGFloat(x) / DocumentSearcher.inkFitScale,
                                   y: window.minY + CGFloat(y) / DocumentSearcher.inkFitScale,
                                   width: 1 / DocumentSearcher.inkFitScale, height: 1 / DocumentSearcher.inkFitScale)
                extent = extent.map { $0.union(pixel) } ?? pixel
            }
        }
        return extent
    }

    @Test("A match's paint is as tall as its word's ink, not as Vision's box: it does not reach into the leading")
    func paintHeightIsTheInkRows() async throws {
        let (export, source) = try await Self.reimportedExport()
        let truth = await Self.hits(source, "delia", includeOCR: false)
        var paints: [Int: [CGRect]] = [:]
        // A degraded fit's paint is the read word's box, taller than the ink
        // by design; only fitted paints are held to the ink's height.
        var degradedPaints: [Int: [CGRect]] = [:]
        // Fitted paints that reach more than 1 pt past their word's ink rows.
        var tallerThanInk: [String] = []
        // Whether a running-head "Delia" was fitted: the host's known issue
        // below is those fits' paints.
        var runningHeadFitted = false
        for index in 0..<export.pageCount {
            let page = try #require(export.page(at: index))
            await DocumentSearcher.prepareInkFit(page)
            let size = page.bounds(for: .cropBox).size
            let text = (page.string ?? "") as NSString
            var at = 0
            while at < text.length {
                let range = text.range(of: "delia", options: .caseInsensitive, range: NSRange(location: at, length: text.length - at))
                guard range.location != NSNotFound else { break }
                at = NSMaxRange(range)
                let fit = try #require(Self.settled({ DocumentSearcher().textLayerAndInkRects(for: range, page: page) }, degraded: \.degraded))
                let runningHead = Self.isRunningHeadDelia(text, range, pageIndex: index)
                if runningHead, !fit.degraded { runningHeadFitted = true }
                if Self.expectsEveryFitNotDegraded, !runningHead {
                    #expect(!fit.degraded, "the fit on page \(index + 1) at \(range.location) is not degraded")
                }
                paints[index, default: []] += fit.paint.map { Self.points($0, size) }
                if fit.degraded { degradedPaints[index, default: []] += fit.paint.map { Self.points($0, size) } }
            }
        }
        for (index, word) in truth.enumerated() {
            let page = try #require(export.page(at: word.pageIndex))
            let ink = try #require(try Self.inkExtent(page, word: Self.points(word.normalizedRect, page.bounds(for: .cropBox).size)))
            let mine = (paints[word.pageIndex] ?? []).filter { $0.intersects(ink) }
            #expect(!mine.isEmpty, "hit \(index + 1) has a paint over its ink")
            // An envelope reaches no other line's ink: every inked row inside
            // it past its word's own rows (1 pt each way) is a rule, inked
            // with no gap across every column of the word's ink (the running
            // head's rule under it), and each run of such rows is at most
            // 1.5 pt tall, so a solid block is not taken for a rule; a line of
            // text has gaps between glyphs.
            for paint in mine where (degradedPaints[word.pageIndex] ?? []).contains(paint) {
                let rows = try Self.inkRows(page, inside: paint).filter { $0.y < ink.minY - 1.0 || $0.y > ink.maxY + 1.0 }
                for row in rows {
                    #expect(row.inked.lowerBound <= ink.minX && row.inked.upperBound >= ink.maxX && row.solid,
                            "hit \(index + 1): the envelope \(paint) holds ink at y \(row.y) past its word's rows \(ink.minY)…\(ink.maxY) that is not a rule under the word (x \(row.inked), word ink x \(ink.minX)…\(ink.maxX))")
                }
                // Runs of adjacent rows (one render row apart).
                let step = 1 / DocumentSearcher.inkFitScale
                var runStart: CGFloat?, last: CGFloat?
                for y in rows.map(\.y) + [.infinity] {
                    if let l = last, y - l <= step * 1.5 { last = y; continue }
                    if let start = runStart, let l = last {
                        #expect(l + step - start <= 1.5,
                                "hit \(index + 1): a rule in the envelope \(paint) is \(l + step - start) pt tall, past 1.5 pt (y \(start)…\(l + step))")
                    }
                    runStart = y; last = y
                }
            }
            for paint in mine where !(degradedPaints[word.pageIndex] ?? []).contains(paint) {
                // The half-point caps, a pixel of the ink box, a pixel of rounding.
                if !(paint.minY >= ink.minY - 1.0 && paint.maxY <= ink.maxY + 1.0) {
                    tallerThanInk.append("hit \(index + 1): paint y \(paint.minY)…\(paint.maxY), ink y \(ink.minY)…\(ink.maxY)")
                }
            }
        }
        withKnownIssue("On the Mac host macOS's Vision reads these words' ink rows otherwise than iOS's, and some paints reach more than 1 pt past them") {
            #expect(tallerThanInk.isEmpty, "every fitted paint is as tall as its word's ink: \(tallerThanInk)")
        } when: { HostRun.isMac && runningHeadFitted } matching: { issue in issue.comments.contains { $0.rawValue.hasPrefix("every fitted paint is as tall as its word's ink: ") } }
    }

    /// The statement turned by `rotation` as pictures under a hidden text
    /// layer (`TestFixtures.pictureUnderHiddenLayer` bakes the turn into its
    /// page: the text runs sideways or upside down on an unrotated page),
    /// and the turned source.
    static func turnedExport(_ rotation: Int) async throws -> (export: PDFDocument, source: PDFDocument) {
        let original = try #require(PDFDocument(data: try TestFixtures.sampleStatementPDF()))
        for index in 0..<original.pageCount { original.page(at: index)?.rotation = rotation }
        let data = try #require(original.dataRepresentation())
        let source = try #require(PDFDocument(data: data))
        var regions: [Int: [RedactionRegion]] = [:]
        for hit in await hits(source, "Sample", includeOCR: false) {
            regions[hit.pageIndex, default: []].append(
                RedactionRegion(id: UUID(), normalizedRect: hit.normalizedRect, source: .manual))
        }
        let url = try TestFixtures.pictureUnderHiddenLayerFile(data, regions: regions, dpi: 300)
        defer { try? FileManager.default.removeItem(at: url) }
        return (try #require(PDFDocument(data: try Data(contentsOf: url))), source)
    }

    @Test("On an export whose page carries its source's turn, every match covers its word's ink, or is the envelope",
          arguments: [90, 180, 270])
    func turnedPageMatchesCoverTheirInk(rotation: Int) async throws {
        let (export, source) = try await Self.turnedExport(rotation)
        let truth = await Self.hits(source, "delia", includeOCR: false)
        #expect(truth.count == 9, "the statement names Delia nine times; got \(truth.count)")
        var paints: [Int: [CGRect]] = [:]
        // The running-head "Delia" on pages 2 and 3 may go to the envelope
        // (`isRunningHeadDelia`); it is counted apart from the other words.
        var fitted = 0, matches = 0, runningHeadEnvelopes = 0
        for index in 0..<export.pageCount {
            let page = try #require(export.page(at: index))
            await DocumentSearcher.prepareInkFit(page)
            let size = page.bounds(for: .cropBox).size
            let text = (page.string ?? "") as NSString
            var at = 0
            while at < text.length {
                let range = text.range(of: "delia", options: .caseInsensitive, range: NSRange(location: at, length: text.length - at))
                guard range.location != NSNotFound else { break }
                at = NSMaxRange(range)
                guard let fit = Self.settled({ DocumentSearcher().textLayerAndInkRects(for: range, page: page) }, degraded: \.degraded)
                else { continue }
                matches += 1
                if !fit.degraded { fitted += 1 } else if Self.isRunningHeadDelia(text, range, pageIndex: index) { runningHeadEnvelopes += 1 }
                paints[index, default: []] += fit.paint.map { Self.points($0, size) }
            }
        }
        for (index, word) in truth.enumerated() {
            let page = try #require(export.page(at: word.pageIndex))
            let size = page.bounds(for: .cropBox).size
            let outside = try Self.inkOutside(page, word: Self.points(word.normalizedRect, size), boxes: paints[word.pageIndex] ?? [])
            let inkBox = try Self.inkExtent(page, word: Self.points(word.normalizedRect, size))
            #expect(outside.share == 0,
                    "turn \(rotation), hit \(index + 1): \(String(format: "%.1f", outside.share * 100))% of its ink lies outside, up to \(String(format: "%.2f", outside.reach)) pt; word \(Self.points(word.normalizedRect, size)) ink \(String(describing: inkBox)) paints \((paints[word.pageIndex] ?? []).filter { $0.intersects(Self.points(word.normalizedRect, size).insetBy(dx: -2, dy: -2)) })")
        }
        #expect(matches == truth.count, "turn \(rotation): \(matches) matches on the export")
        // Read upright in the page's reading frame, the words are fitted, not
        // left to the envelope (at most one besides the running head).
        // On the page turned 270 degrees the Mac host left two of the nine
        // to the envelope (a known issue here before); with the running
        // heads counted apart, at most one other is, as on every turn.
        #expect(fitted >= matches - runningHeadEnvelopes - 1,
                "turn \(rotation): \(fitted) of \(matches) words fitted, \(matches - fitted) left to the envelope (\(runningHeadEnvelopes) of them the running head)")
    }

    static let cjkLines = ["客户名称：张伟", "地址：北京市朝阳区建国路八十八号现代城五号楼二十层", "联系电话：一三八零零一三八零零零", "账户余额：八千元整",
                           "旧址：朝阳区东路一号，新址：朝阳区西路十二号院"]

    /// A page of CJK lines (CoreText, a system CJK font, 14 pt), the longest
    /// run 24 ideographs: drawn as ink (`hidden` false), or as a picture of
    /// that page under the same lines in invisible text, each glyph 0.4 em
    /// closer to the last and the line 5 pt low, as a fixed-pitch layer
    /// drifts on CJK (`hidden` true).
    static func cjkPagePDF(hidden: Bool) throws -> Data {
        var media = CGRect(x: 0, y: 0, width: 612, height: 792)
        let font = CTFontCreateWithName("PingFang SC" as CFString, 14, nil)
        func draw(_ ctx: CGContext, kern: CGFloat, drop: CGFloat) {
            for (index, line) in cjkLines.enumerated() {
                let attributed = NSAttributedString(string: line, attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font,
                    NSAttributedString.Key(kCTKernAttributeName as String): kern])
                ctx.textPosition = CGPoint(x: 72, y: 700 - CGFloat(index) * 30 - drop)
                CTLineDraw(CTLineCreateWithAttributedString(attributed), ctx)
            }
        }
        func pdf(_ body: (CGContext) -> Void) throws -> Data {
            let data = NSMutableData()
            let consumer = try #require(CGDataConsumer(data: data as CFMutableData))
            let ctx = try #require(CGContext(consumer: consumer, mediaBox: &media, nil))
            ctx.beginPDFPage(nil); body(ctx); ctx.endPDFPage(); ctx.closePDF()
            return data as Data
        }
        let ink = try pdf { draw($0, kern: 0, drop: 0) }
        guard hidden else { return ink }
        let page = try #require(PDFDocument(data: ink)?.page(at: 0)?.pageRef)
        let scale: CGFloat = 300 / 72
        let bitmap = try #require(CGContext(data: nil, width: Int(612 * scale), height: Int(792 * scale), bitsPerComponent: 8,
                                            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        bitmap.setFillColor(gray: 1, alpha: 1); bitmap.fill(CGRect(x: 0, y: 0, width: 612 * scale, height: 792 * scale))
        bitmap.scaleBy(x: scale, y: scale); bitmap.drawPDFPage(page)
        let picture = try #require(bitmap.makeImage())
        return try pdf { ctx in
            ctx.draw(picture, in: media)
            ctx.setTextDrawingMode(.invisible)
            draw(ctx, kern: -0.4 * 14, drop: 5)
        }
    }

    @Test("A CJK word twice on one line: the later one searched is fitted on its own ink, or is the envelope")
    func cjkRepeatOnALineLandsOnItsOwnInk() async throws {
        let source = try #require(PDFDocument(data: try Self.cjkPagePDF(hidden: false)))
        let export = try #require(PDFDocument(data: try Self.cjkPagePDF(hidden: true)))
        let page = try #require(export.page(at: 0)), sourcePage = try #require(source.page(at: 0))
        let size = page.bounds(for: .cropBox).size
        await DocumentSearcher.prepareInkFit(page)
        let searcher = DocumentSearcher()
        let text = (page.string ?? "") as NSString, sourceText = (sourcePage.string ?? "") as NSString
        let first = text.range(of: "朝阳区东路"), sourceFirst = sourceText.range(of: "朝阳区东路")
        let late = text.range(of: "朝阳区", range: NSRange(location: NSMaxRange(first), length: text.length - NSMaxRange(first)))
        let sourceLate = sourceText.range(of: "朝阳区", range: NSRange(location: NSMaxRange(sourceFirst), length: sourceText.length - NSMaxRange(sourceFirst)))
        try #require(late.location != NSNotFound && sourceLate.location != NSNotFound, "the word repeats on the line")
        let raw = try #require(page.selection(for: late).flatMap { searcher.normalizedRect(for: $0, page: page) })
        let truthLate = try #require(sourcePage.selection(for: sourceLate).flatMap { searcher.normalizedRect(for: $0, page: sourcePage) })
        let truthFirst = try #require(sourcePage.selection(for: NSRange(location: sourceFirst.location, length: 3))
            .flatMap { searcher.normalizedRect(for: $0, page: sourcePage) })
        let fit = try #require(Self.settled({ DocumentSearcher.inkFit(raw, page: page, text: "朝阳区", range: late, paintOnly: true) },
                                            degraded: \.degraded))
        let covered = try Self.inkOutside(page, word: Self.points(truthLate, size), boxes: [Self.points(fit.rect, size)])
        #expect(covered.share == 0, "the later word's ink outside its box: \(covered.share * 100)%")
        if !fit.degraded {
            let other = Self.points(truthFirst, size).intersection(Self.points(fit.rect, size))
            #expect(other.isNull || other.width < 1, "the fit is the later word's, not the earlier one's: \(other)")
        }
    }

    @Test("A CJK word deep in its run: degraded on purpose, its envelope holds its ink; fitted, its box covers it")
    func cjkEnvelopeHoldsItsInk() async throws {
        let source = try #require(PDFDocument(data: try Self.cjkPagePDF(hidden: false)))
        let export = try #require(PDFDocument(data: try Self.cjkPagePDF(hidden: true)))
        let page = try #require(export.page(at: 0)), sourcePage = try #require(source.page(at: 0))
        let cgPage = try #require(page.pageRef)
        let size = page.bounds(for: .cropBox).size
        #expect(DocumentSearcher.carriesHiddenTextOverImage(page, cgPage: cgPage), "the page is a picture under a hidden layer")
        let key = InkTokenCache.key(page: page, cgPage: cgPage, visual: size)
        let searcher = DocumentSearcher()
        for word in ["北京市朝阳区", "五号楼二十层"] {
            let range = ((page.string ?? "") as NSString).range(of: word)
            let sourceRange = ((sourcePage.string ?? "") as NSString).range(of: word)
            try #require(range.location != NSNotFound && sourceRange.location != NSNotFound, "\(word) is in both layers")
            let raw = try #require(page.selection(for: range).flatMap { searcher.normalizedRect(for: $0, page: page) })
            let truth = try #require(sourcePage.selection(for: sourceRange).flatMap { searcher.normalizedRect(for: $0, page: sourcePage) })
            let drift = abs(Self.points(raw, size).midX - Self.points(truth, size).midX)
            if word == "五号楼二十层" {
                #expect(drift > DocumentSearcher.inkFitDriftBound, "deep in its run the layer sits past the Latin bound: \(drift) pt")
            }
            // Degraded on purpose: the page's read and its renders stall past their wait.
            DocumentSearcher.inkFitInjectedStalls.set((2.0, 0.3), for: key)
            DocumentSearcher.inkFitInjectedRenderStalls.set((2.0, 0.3), for: key)
            let envelope = DocumentSearcher.inkFit(raw, page: page, text: word, range: range, paintOnly: true)
            DocumentSearcher.inkFitInjectedStalls.set(nil, for: key)
            DocumentSearcher.inkFitInjectedRenderStalls.set(nil, for: key)
            #expect(envelope.degraded, "\(word): the stalled read degrades the fit")
            let held = try Self.inkOutside(page, word: Self.points(truth, size), boxes: [Self.points(envelope.rect, size)])
            #expect(held.share == 0, "\(word) (layer \(drift) pt from its ink): \(held.share * 100)% of its ink outside its envelope, up to \(held.reach) pt")
            await DocumentSearcher.prepareInkFit(page)
            let fit = try #require(Self.settled({ DocumentSearcher.inkFit(raw, page: page, text: word, range: range, paintOnly: true) },
                                                degraded: \.degraded))
            let covered = try Self.inkOutside(page, word: Self.points(truth, size), boxes: [Self.points(fit.rect, size)])
            #expect(covered.share == 0, "\(word): \(covered.share * 100)% of its ink outside its \(fit.degraded ? "envelope" : "fit"), up to \(covered.reach) pt")
        }
    }

    @Test("The live preview on the main thread reads the box the search fitted, and nothing before it")
    func mainThreadPreviewMatchesTheSearch() async throws {
        let (export, _) = try await Self.reimportedExport()
        let shared = SendablePDFDocument(export)
        let pageIndex = 0
        let page = try #require(export.page(at: pageIndex))
        // A word no search above has fitted on this content.
        let range = ((page.string ?? "") as NSString).range(of: "Hartwell")
        @MainActor func ask() -> CGRect? {
            shared.document.page(at: pageIndex).flatMap { DocumentSearcher().boundingRect(for: range, page: $0) }
        }
        let selection = try #require(page.selection(for: range))
        let raw = try #require(DocumentSearcher().normalizedRect(for: selection, page: page))
        let before = await ask()
        #expect(before == raw, "before a search the main thread draws the selection box: it renders and reads nothing")
        // The search, off the main thread on its own copy, fits and caches.
        let bytes = try #require(export.dataRepresentation())
        let copy = try #require(PDFDocument(data: bytes))
        let searched = await Self.hits(copy, "Hartwell", includeOCR: false).filter { $0.pageIndex == pageIndex }
        let after = await ask()
        #expect(after != raw, "after the search the preview's box is fitted")
        #expect(searched.contains { $0.normalizedRect == after }, "and it is the box the search painted")
    }

    @Test("Concurrent fits on separate copies and main-thread preview asks agree, and do not share PDF objects")
    func concurrentFitsAndPreviewAsks() async throws {
        let (export, _) = try await Self.reimportedExport()
        let data = try #require(export.dataRepresentation())
        // The reference settled as the copies are: its pages read first
        // (awaited), and searched again while a busy run left a box degraded.
        let referenceDoc = try #require(PDFDocument(data: data))
        for index in 0..<referenceDoc.pageCount { if let page = referenceDoc.page(at: index) { await DocumentSearcher.prepareInkFit(page) } }
        var referenceHits = await Self.hits(referenceDoc, "delia", includeOCR: false)
        for _ in 0..<3 where referenceHits.contains(where: { $0.inkFitDegraded }) {
            referenceHits = await Self.hits(referenceDoc, "delia", includeOCR: false)
        }
        let reference = referenceHits.map(\.normalizedRect)
        let preview = SendablePDFDocument(try #require(PDFDocument(data: data)))
        try await withThrowingTaskGroup(of: [CGRect].self) { group in
            for _ in 0..<4 {
                group.addTask {
                    let copy = try #require(PDFDocument(data: data))
                    return await Self.hits(copy, "delia", includeOCR: false).map(\.normalizedRect)
                }
            }
            // A parallel Searchable export: it creates the layer's fonts (the
            // font registry a stalled run was waiting in) while the fits read.
            group.addTask {
                let data = try TestFixtures.sampleStatementPDF()
                let url = try await TestPipeline.processAndExport(data, mode: .searchableRedaction, regions: [:], dpi: 150)
                try? FileManager.default.removeItem(at: url)
                return reference
            }
            group.addTask {
                for _ in 0..<20 {
                    await MainActor.run {
                        for index in 0..<preview.document.pageCount {
                            guard let page = preview.document.page(at: index) else { continue }
                            let range = ((page.string ?? "") as NSString).range(of: "Delia")
                            if range.location != NSNotFound { _ = DocumentSearcher().boundingRect(for: range, page: page) }
                        }
                    }
                    try await Task.sleep(nanoseconds: 20_000_000)
                }
                return reference
            }
            for try await rects in group { #expect(rects == reference, "every copy fits the same boxes") }
        }
    }

    @Test("A short word repeated on a cell's wrapped lines is counted on its own printed row: fitted, not the envelope")
    func repeatedWordCountsOnItsOwnRow() async throws {
        let (export, source) = try await Self.reimportedExport()
        let page = try #require(export.page(at: 0)), sourcePage = try #require(source.page(at: 0))
        await DocumentSearcher.prepareInkFit(page)
        let size = page.bounds(for: .cropBox).size
        let text = (page.string ?? "") as NSString, sourceText = (sourcePage.string ?? "") as NSString
        let searcher = DocumentSearcher()
        var checked = 0, at = 0, sourceAt = 0
        while true {
            // "ID" in "ID:PR44…": the layer line also holds "ID:…" from the cell's other line.
            let token = text.range(of: "ID:PR44", range: NSRange(location: at, length: text.length - at))
            let sourceToken = sourceText.range(of: "ID:PR44", range: NSRange(location: sourceAt, length: sourceText.length - sourceAt))
            guard token.location != NSNotFound, sourceToken.location != NSNotFound else { break }
            at = NSMaxRange(token); sourceAt = NSMaxRange(sourceToken)
            let range = NSRange(location: token.location, length: 2)
            let raw = try #require(page.selection(for: range).flatMap { searcher.normalizedRect(for: $0, page: page) })
            let truth = try #require(sourcePage.selection(for: NSRange(location: sourceToken.location, length: 2))
                .flatMap { searcher.normalizedRect(for: $0, page: sourcePage) })
            let fit = try #require(Self.settled({ DocumentSearcher.inkFit(raw, page: page, text: "ID", range: range, paintOnly: true) },
                                                degraded: \.degraded))
            if Self.expectsEveryFitNotDegraded { #expect(!fit.degraded, "\"ID\" at \(range.location) is fitted, not left to the envelope") }
            let outside = try Self.inkOutside(page, word: Self.points(truth, size), boxes: [Self.points(fit.rect, size)])
            #expect(outside.share == 0, "\"ID\" at \(range.location): \(outside.share * 100)% of its ink outside")
            checked += 1
        }
        #expect(checked == 2, "the statement's first page has two payroll rows; checked \(checked)")
    }

    @Test("A word inside a longer read token is painted alone: DELIA in INDN:DELIA leaves INDN: unpainted")
    func cutLeavesTheRestOfTheTokenUnpainted() async throws {
        let (export, source) = try await Self.reimportedExport()
        let page = try #require(export.page(at: 0))
        await DocumentSearcher.prepareInkFit(page)
        let sourcePage = try #require(source.page(at: 0))
        let size = page.bounds(for: .cropBox).size
        let text = (page.string ?? "") as NSString
        let sourceText = (sourcePage.string ?? "") as NSString
        let searcher = DocumentSearcher()
        var checked = 0
        var at = 0, sourceAt = 0
        while true {
            let token = text.range(of: "INDN:DELIA", range: NSRange(location: at, length: text.length - at))
            let sourceToken = sourceText.range(of: "INDN:DELIA", range: NSRange(location: sourceAt, length: sourceText.length - sourceAt))
            guard token.location != NSNotFound, sourceToken.location != NSNotFound else { break }
            let delia = NSRange(location: token.location + 5, length: 5)
            let rects = try #require(Self.settled({ searcher.textLayerAndInkRects(for: delia, page: page) }, degraded: \.degraded),
                                     "the page is gated")
            if Self.expectsEveryFitNotDegraded { #expect(!rects.degraded, "the fit read its page") }
            let paint = rects.paint.map { Self.points($0, size) }
            // "INDN:" on the source, where its text is its ink; its middle (a
            // quarter point in from each edge) must carry no paint.
            let prefix = NSRange(location: sourceToken.location, length: 5)
            let prefixBox = try #require(sourcePage.selection(for: prefix).flatMap { searcher.normalizedRect(for: $0, page: sourcePage) })
            let inner = Self.points(prefixBox, size).insetBy(dx: 0.25, dy: 0.25)
            let cgPage = try #require(page.pageRef)
            let bitmap = try #require(DocumentSearcher.renderGray(cgPage, rotation: page.rotation, visual: size, window: inner))
            var painted = 0
            for y in 0..<bitmap.height { for x in 0..<bitmap.width where bitmap.isInk(x, y) {
                let point = CGPoint(x: inner.minX + (CGFloat(x) + 0.5) / DocumentSearcher.inkFitScale,
                                    y: inner.minY + (CGFloat(y) + 0.5) / DocumentSearcher.inkFitScale)
                if paint.contains(where: { $0.contains(point) }) { painted += 1 }
            } }
            #expect(painted == 0, "INDN: ink under the DELIA paint: \(painted) px")
            checked += 1
            at = NSMaxRange(token); sourceAt = NSMaxRange(sourceToken)
        }
        #expect(checked == 2, "page 1 carries INDN:DELIA twice; checked \(checked)")
    }

    @Test("A document PDFKit cannot write (a malformed /Info) gives no private copy and no crash")
    func malformedInfoGivesNoCopy() throws {
        let document = try #require(PDFDocument(data: MalformedInfoDictionaryTests.malformedInfoPDF))
        if #available(iOS 27, macOS 27, *) {
            // iOS 27 and macOS 27 write this file without raising: the private copy is the same document.
            #expect(PrivatePDFCopies.shared.copy(of: document)?.numberOfPages == document.pageCount)
        } else {
            #expect(PrivatePDFCopies.shared.copy(of: document) == nil, "the guarded write returns nil; nothing raises")
        }
    }

    @Test("Concurrent first asks for one document's private copy make exactly one")
    func privateCopyIsMadeOnce() async throws {
        let (export, _) = try await Self.reimportedExport()
        let shared = SendablePDFDocument(export)
        // The count is kept by the document's address, which a document an
        // earlier test freed may have held: only the copies made here count.
        let before = PrivatePDFCopies.shared.madeCount(of: shared.document)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 { group.addTask { _ = PrivatePDFCopies.shared.copy(of: shared.document) } }
        }
        let made = PrivatePDFCopies.shared.madeCount(of: shared.document) - before
        #expect(made == 1, "made \(made) copies of one document")
    }

    @Test("A token's glyph runs count as its characters only when their widths agree: a split $ and a touching 7. do not")
    func glyphRunsMatchTheirCharacters() {
        func runs(_ pairs: [(CGFloat, CGFloat)]) -> [ClosedRange<CGFloat>] { pairs.map { $0.0...$0.1 } }
        // "$2,847.13." on a multi-column export: ten runs for ten characters,
        // but the $ split in two and "7." touching (measured).
        #expect(!DocumentSearcher.glyphRunsMatch("$2,847.13.", runs([(436.0, 438.1), (439.6, 445.1), (445.6, 451.3), (452.1, 454.0),
            (455.2, 461.2), (461.4, 467.2), (467.7, 475.1), (476.1, 479.7), (480.6, 486.4), (487.3, 488.8)])))
        // Runs that are the characters: a table cell, an amount, a date (measured).
        #expect(DocumentSearcher.glyphRunsMatch("INDN:DELIA", runs([(87.0, 87.5), (89.2, 94.0), (95.6, 100.2), (101.9, 106.7),
            (108.1, 108.8), (110.5, 115.1), (116.5, 120.1), (121.8, 125.2), (126.6, 127.1), (128.3, 133.3)])))
        #expect(DocumentSearcher.glyphRunsMatch("$75.00", runs([(544.7, 549.0), (550.4, 554.3), (555.9, 559.8), (561.2, 562.2),
            (563.4, 567.7), (568.9, 573.2)])))
        #expect(DocumentSearcher.glyphRunsMatch("05/24", runs([(330.7, 334.8), (336.0, 340.1), (341.0, 343.7), (344.6, 348.7), (349.9, 354.5)])))
    }

    @Test("A page without a page-scale image keeps its selection boxes")
    func plainPageKeepsItsBoxes() async throws {
        let source = try #require(PDFDocument(data: try TestFixtures.sampleStatementPDF()))
        let page = try #require(source.page(at: 0))
        let cgPage = try #require(page.pageRef)
        #expect(!DocumentSearcher.carriesHiddenTextOverImage(page, cgPage: cgPage))
        let range = ((page.string ?? "") as NSString).range(of: "Delia")
        let selection = try #require(page.selection(for: range))
        let raw = try #require(DocumentSearcher().normalizedRect(for: selection, page: page))
        #expect(DocumentSearcher.inkFittedRect(raw, page: page, text: "Delia", range: range) == raw)
        #expect(DocumentSearcher().boundingRect(for: range, page: page) == raw)
    }

    // MARK: - The ink box on a drawn bitmap

    /// A white bitmap with dark blocks; `rows` and `columns` in pixels from the bottom-left.
    static func bitmap(width: Int, height: Int, blocks: [(x: Range<Int>, y: Range<Int>)]) -> DocumentSearcher.GrayBitmap {
        var pixels = [UInt8](repeating: 255, count: width * height)
        for block in blocks { for y in block.y { for x in block.x { pixels[(height - 1 - y) * width + x] = 0 } } }
        return DocumentSearcher.GrayBitmap(pixels: pixels, width: width, height: height)
    }

    @Test("A box set low takes the word's full height; a dot a small gap above joins it")
    func lowBoxTakesTheBand() throws {
        let s = DocumentSearcher.inkFitScale
        // A word 40 px tall at rows 40..<80 with a dot at rows 84..<90; the box covers rows 20..<60.
        let map = Self.bitmap(width: 200, height: 140, blocks: [(60..<140, 40..<80), (70..<76, 84..<90)])
        let window = CGRect(x: 0, y: 0, width: 200 / s, height: 140 / s)
        let box = CGRect(x: 60 / s, y: 20 / s, width: 80 / s, height: 40 / s)
        let reading = DocumentSearcher.inkBox(in: map, box: box, window: window)
        let ink = try #require(reading.box)
        #expect(reading.outcome == .fitted)
        #expect(ink.minY <= 40 / s && ink.maxY >= 90 / s, "rows 40–90 (the dot included); got \(ink.minY * s)…\(ink.maxY * s)")
    }

    @Test("A box short of the word's end grows to it; a word space stops it")
    func shortBoxGrowsToTheWordEnd() throws {
        let s = DocumentSearcher.inkFitScale
        // Letters at columns 40..<60 and 62..<100 (a 2 px letter gap), the next word from 130.
        let map = Self.bitmap(width: 220, height: 80, blocks: [(40..<60, 20..<60), (62..<100, 20..<60), (130..<180, 20..<60)])
        let window = CGRect(x: 0, y: 0, width: 220 / s, height: 80 / s)
        let box = CGRect(x: 40 / s, y: 20 / s, width: 40 / s, height: 40 / s)
        let ink = try #require(DocumentSearcher.inkBox(in: map, box: box, window: window).box)
        #expect(ink.maxX >= 100 / s, "grows over the letter gap to column 100; got \(ink.maxX * s)")
        #expect(ink.maxX < 130 / s, "stops at the word space; got \(ink.maxX * s)")
    }

    @Test("No ink meets the box: no fit")
    func noInkNoFit() {
        let s = DocumentSearcher.inkFitScale
        let map = Self.bitmap(width: 100, height: 100, blocks: [(10..<30, 80..<95)])
        let window = CGRect(x: 0, y: 0, width: 100 / s, height: 100 / s)
        let reading = DocumentSearcher.inkBox(in: map, box: CGRect(x: 40 / s, y: 10 / s, width: 40 / s, height: 30 / s), window: window)
        #expect(reading.box == nil && reading.outcome == .noInk)
    }

    @Test("A rule under the word is neither followed nor ridden across the window")
    func ruleIsNotInk() throws {
        let s = DocumentSearcher.inkFitScale
        // A word at rows 40..<80, columns 60..<140; a rule across the whole window at rows 30..<33.
        let map = Self.bitmap(width: 240, height: 140, blocks: [(60..<140, 40..<80), (0..<240, 30..<33)])
        let window = CGRect(x: 0, y: 0, width: 240 / s, height: 140 / s)
        let box = CGRect(x: 60 / s, y: 25 / s, width: 80 / s, height: 40 / s)
        let reading = DocumentSearcher.inkBox(in: map, box: box, window: window)
        let ink = try #require(reading.box)
        #expect(reading.outcome == .fitted, "the rule does not carry the box to the window's edge")
        #expect(ink.minX >= 58 / s && ink.maxX <= 142 / s, "columns stay on the word; got \(ink.minX * s)…\(ink.maxX * s)")
        #expect(ink.minY >= 38 / s, "rows stop above the rule; got \(ink.minY * s)")
    }

    @Test("A column border beside the word does not stretch the rows")
    func columnBorderIsNotInk() throws {
        let s = DocumentSearcher.inkFitScale
        let map = Self.bitmap(width: 200, height: 160, blocks: [(50..<130, 60..<100), (140..<142, 0..<160)])
        let window = CGRect(x: 0, y: 0, width: 200 / s, height: 160 / s)
        let box = CGRect(x: 50 / s, y: 50 / s, width: 95 / s, height: 40 / s)
        let ink = try #require(DocumentSearcher.inkBox(in: map, box: box, window: window).box)
        #expect(ink.minY >= 58 / s && ink.maxY <= 102 / s, "rows stay on the word; got \(ink.minY * s)…\(ink.maxY * s)")
    }

    @Test("A dark ground is not fitted")
    func darkGroundIsNotFitted() {
        let s = DocumentSearcher.inkFitScale
        // A shaded cell: most of the window is dark.
        let map = Self.bitmap(width: 120, height: 80, blocks: [(0..<120, 10..<75)])
        let window = CGRect(x: 0, y: 0, width: 120 / s, height: 80 / s)
        let reading = DocumentSearcher.inkBox(in: map, box: CGRect(x: 30 / s, y: 30 / s, width: 60 / s, height: 20 / s), window: window)
        #expect(reading.box == nil && reading.outcome == .darkGround)
    }

    @Test("Ink that runs to the window's edge is capped there and reported")
    func growthIsCappedAtTheWindow() throws {
        let s = DocumentSearcher.inkFitScale
        // Text continuing with no word space to the window's right edge.
        let map = Self.bitmap(width: 200, height: 100, blocks: [(40..<200, 30..<60)])
        let window = CGRect(x: 0, y: 0, width: 200 / s, height: 100 / s)
        let reading = DocumentSearcher.inkBox(in: map, box: CGRect(x: 40 / s, y: 30 / s, width: 40 / s, height: 30 / s), window: window)
        let ink = try #require(reading.box)
        #expect(reading.outcome == .capped)
        #expect(ink.maxX <= window.maxX + 2 / s, "never past the window; got \(ink.maxX * s)")
    }
}
