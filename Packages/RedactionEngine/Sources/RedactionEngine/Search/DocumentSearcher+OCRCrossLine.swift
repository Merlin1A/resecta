import Foundation
import OSLog
import PDFKit

// The OCR literal route's one matcher: every literal match on a scanned page
// (Text and Multi-term), within one recognised line or running from the end
// of one line into the next ("Jane" ending one line, "Doe" starting the
// next). It searches the page's recognised lines as Vision read them, joined
// in reading order, one line feed between them, through the literal tier's
// own preparation, where a line feed folds as on a text-layer
// page (to a space, or to nothing after a word's own hyphen). Two lines join only when the next one lies below the
// previous one and their spans across the page overlap: lines of different
// columns never overlap and are kept apart by a character no query holds,
// while an indented first line, a centred line or a short last line joins.
// Below and across are read as the page is displayed, or, on a scan whose
// print runs sideways, upside down or at a slant of more than 3 degrees,
// along the direction the page's print runs: the mean of the lines' own
// directions (each from the centre of its first word box to the centre of
// its last, in page points) that lie within 20 degrees of the mean of all of
// them, set only when at least three lines lie within those 20 degrees. A
// line whose own direction is more than 20 degrees from the page's, such as
// an upright stamp on a sideways scan, joins only as displayed.
// Both sides of the match take the match skeleton (`OCRMatchSkeleton`): the
// confusable classes of Scan's normalizer, so a typed "Suite 100" matches a
// line read "Suite 1OO"; the lines through Scan's confusable correction are
// read too, as typed (a "1D" Vision read for "ID"), a range both readings
// hold kept once; accents fold on both sides, and the query's edge symbols
// are trimmed. A match is boxed on every line it touches (the
// counting rule of a wrapped text-layer match): one result per line, the
// lines of one match sharing one occurrence. Each line's box is the words
// its part of the match covers (Vision's word boxes,
// `OCREngine.TextLine.wordBoxes`), padded as every OCR box is, never the whole
// line; a line part that touches a word with no box of its own falls back to
// the line's box, and the count of such parts is logged. On iOS 27 a space beside a separator inside
// a digit run folds on both sides, and each range comes back to the read
// line's offsets through the fold's map before a word is boxed. The careful
// reading is matched once more with the spaces beside a hyphen closed
// (`OCRSpacing.hyphensClosed`), for what that alone matches. The displayed text is sliced from the
// recognised text itself, what the OCR Check reads. The Search Re-check
// re-runs this searcher on the output, so an instance left printed reads as
// found there too.
private let ocrLiteralLogger = Logger(subsystem: "com.resecta.app", category: "search")
/// A line agrees with a direction when the angle between them is at most 20 degrees.
private let printAgreementCosine = cos(20 * Double.pi / 180)
/// Print is turned when its direction is more than 3 degrees from horizontal.
private let printTurnedCosine = cos(3 * Double.pi / 180)

extension DocumentSearcher {

    /// Whether a phrase may run from the end of `line` into the start of `next`:
    /// `next` lies below `line` and the two lines' spans across the page
    /// overlap (one column).
    nonisolated static func linesJoin(_ line: CGRect, _ next: CGRect) -> Bool {
        next.midY < line.midY && next.minX < line.maxX && line.minX < next.maxX
    }

    /// The direction `line`'s print runs, in page points (`pageSize`, the
    /// displayed page): a unit vector from the centre of its first word box to
    /// the centre of its last, by their order in the line's text; nil for a
    /// line with fewer than two word boxes or whose first and last share a centre.
    nonisolated static func lineDirection(_ line: OCREngine.TextLine, pageSize: CGSize) -> CGVector? {
        let boxes = line.wordBoxes.sorted { $0.range.location < $1.range.location }
        guard boxes.count >= 2, let first = boxes.first?.normalizedRect, let last = boxes.last?.normalizedRect else { return nil }
        return unitVector(CGVector(dx: (last.midX - first.midX) * pageSize.width, dy: (last.midY - first.midY) * pageSize.height))
    }

    /// The direction the page's print runs: the mean of the lines' own
    /// directions that lie within 20 degrees of the mean of all of them, or
    /// nil when fewer than three lines have a direction or fewer than three
    /// lie within those 20 degrees.
    nonisolated static func printDirection(_ lines: [OCREngine.TextLine], pageSize: CGSize) -> CGVector? {
        printDirection(of: lines.map { lineDirection($0, pageSize: pageSize) })
    }

    /// `printDirection(_:pageSize:)` on the lines' own directions.
    nonisolated static func printDirection(of lineDirections: [CGVector?]) -> CGVector? {
        let directions = lineDirections.compactMap { $0 }
        guard directions.count >= 3, let mean = unitSum(directions) else { return nil }
        let agreeing = directions.filter { dot($0, mean) >= printAgreementCosine }
        guard agreeing.count >= 3 else { return nil }
        return unitSum(agreeing)
    }

    /// Whether a phrase may run from the end of `line` into the start of
    /// `next`: today's test as displayed, or, where the page's print
    /// direction is set and more than 3 degrees from horizontal and neither
    /// line's own direction is more than 20 degrees from it, `next` lies
    /// below `line` and their spans overlap, both measured along that
    /// direction in page points.
    nonisolated static func linesJoin(
        _ line: CGRect, _ next: CGRect, lineDirection: CGVector?, nextDirection: CGVector?,
        printDirection: CGVector?, pageSize: CGSize
    ) -> Bool {
        if linesJoin(line, next) { return true }
        guard let along = printDirection, along.dx < printTurnedCosine else { return false }
        for own in [lineDirection, nextDirection] { if let own, dot(own, along) < printAgreementCosine { return false } }
        let scale = CGAffineTransform(scaleX: pageSize.width, y: pageSize.height)
        let a = line.applying(scale), b = next.applying(scale)
        let down = CGVector(dx: along.dy, dy: -along.dx)
        let below = dot(CGVector(dx: b.midX - a.midX, dy: b.midY - a.midY), down) > 0
        func span(_ rect: CGRect) -> (lower: CGFloat, upper: CGFloat) {
            let ends = [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
                        CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY)]
                .map { dot(CGVector(dx: $0.x, dy: $0.y), along) }
            return (ends.min() ?? 0, ends.max() ?? 0)
        }
        let (aSpan, bSpan) = (span(a), span(b))
        let overlap = aSpan.lower < bSpan.upper && bSpan.lower < aSpan.upper
        return below && overlap
    }

    private nonisolated static func dot(_ a: CGVector, _ b: CGVector) -> CGFloat { a.dx * b.dx + a.dy * b.dy }

    private nonisolated static func unitVector(_ v: CGVector) -> CGVector? {
        let length = (v.dx * v.dx + v.dy * v.dy).squareRoot()
        return length > 0 ? CGVector(dx: v.dx / length, dy: v.dy / length) : nil
    }

    private nonisolated static func unitSum(_ vectors: [CGVector]) -> CGVector? {
        unitVector(vectors.reduce(CGVector(dx: 0, dy: 0)) { CGVector(dx: $0.dx + $1.dx, dy: $0.dy + $1.dy) })
    }

    /// The box of the part `local` (UTF-16, in the line's text) of a match on
    /// `line`: the union of the boxes of the words it touches, or nil when any
    /// word it touches has no box of its own, so that word is never left
    /// outside the box (the caller then boxes the whole line).
    nonisolated static func matchedWordsRect(_ line: OCREngine.TextLine, local: NSRange) -> CGRect? {
        let text = line.text
        let touched = OCREngine.wordRanges(in: text).map { NSRange($0, in: text) }
            .filter { NSIntersectionRange($0, local).length > 0 }
        var boxes: [CGRect] = []
        for word in touched {
            guard let box = line.wordBoxes.first(where: { $0.range == word }) else { return nil }
            boxes.append(box.normalizedRect)
        }
        guard let first = boxes.first else { return nil }
        return boxes.dropFirst().reduce(first) { $0.union($1) }
    }

    /// The two readings of a page's recognised lines: as Vision read them,
    /// and through Scan's confusable correction (`OCRTextNormalizer`). The
    /// correction keeps a line's UTF-16 length; a line where it would not
    /// reads raw in both, so one set of line offsets serves both readings and
    /// a range means the same place in either.
    func ocrReadings(_ lines: [OCREngine.TextLine]) -> (raw: [String], corrected: [String]) {
        let raw = lines.map(\.text)
        let corrected = lines.map { line -> String in
            let text = ocrNormalizer.normalize(line.text)
            return text.utf16.count == line.text.utf16.count ? text : line.text
        }
        return (raw, corrected)
    }

    /// A literal match on one recognised line: its result, and the box of the
    /// words it covers as they were read, before the result's padding.
    struct OCRLiteralMatch {
        let result: SearchResult
        let words: CGRect
    }

    /// How the literal matcher reads the spaces beside a separator.
    enum OCRSpacing {
        /// As the result list always has: folded on iOS 27
        /// (`TextNormalizer.foldOCRSeparatorSpacesMapped`), kept on iOS 26.
        case asListed
        /// With the spaces beside a hyphen between two digits closed
        /// (`TextNormalizer.foldOCRHyphenSpacesMapped`), on either: only the
        /// matches a closed space lies inside.
        case hyphensClosed
    }

    /// A page's recognised lines made ready for the literal matcher: all
    /// that does not depend on the word searched for. It holds the lines it
    /// was made from, so a match is boxed on the lines it was read on.
    struct OCRMatchingPage {
        /// One of the two readings (`ocrReadings`), joined, folded for its
        /// spacing and prepared as the literal tier prepares a page.
        struct Reading {
            let text: String
            let offsetMap: [Int]?
            let prepared: SearchCore.PreparedPage
            /// The raw reading matches on the skeleton (the typed digits
            /// against the digits Vision read); the corrected reading matches
            /// as typed (letters Vision read as digits, "1D" for "ID").
            let isSkeleton: Bool
        }
        let lines: [OCREngine.TextLine]
        /// Each line's span in the joined text, in UTF-16 units.
        let spans: [Range<Int>]
        let raw: Reading
        let corrected: Reading
        let options: SearchOptions
        let spacing: OCRSpacing
        /// The raw reading as the context shows it: the separator of two
        /// unjoined lines reads as a space.
        let shown: String
    }

    /// `text` as `spacing` reads it, with the map back to its own offsets.
    /// iOS 27 can read a space beside a separator inside a digit run
    /// ("555- 0147"). There both readings and the query fold it
    /// (`TextNormalizer.foldOCRSeparatorSpacesMapped`), and every range
    /// comes back to the read text's offsets through the fold's map, so a
    /// line's part of a match and its word boxes stay where Vision read
    /// them. iOS 26 reads keep their text.
    nonisolated static func ocrReading(_ text: String, spacing: OCRSpacing) -> (text: String, offsetMap: [Int]?) {
        switch spacing {
        case .asListed:
            if #available(iOS 27, *) { return TextNormalizer.foldOCRSeparatorSpacesMapped(text) }
            return (text, nil)
        case .hyphensClosed: return TextNormalizer.foldOCRHyphenSpacesMapped(text)
        }
    }

    /// `lines` ready for the matcher; nil when no word can match on them:
    /// no line was read, or none has a space to close beside a hyphen.
    func ocrMatchingPage(
        lines: [OCREngine.TextLine], options: SearchOptions, pageSize: CGSize, spacing: OCRSpacing
    ) -> OCRMatchingPage? {
        guard !lines.isEmpty else { return nil }
        let (rawTexts, correctedTexts) = ocrReadings(lines)
        // A line that does not join the next is followed by U+FFFC, which no
        // query holds. The print direction is the page's, from every
        // recognised line.
        let ownDirections = lines.map { Self.lineDirection($0, pageSize: pageSize) }
        let printDirection = Self.printDirection(of: ownDirections)
        var separators: [String] = []
        var spans: [Range<Int>] = []
        var cursor = 0
        for (index, text) in rawTexts.enumerated() {
            let length = (text as NSString).length
            spans.append(cursor..<(cursor + length))
            guard index + 1 < rawTexts.count else { break }
            let joins = Self.linesJoin(
                lines[index].normalizedRect, lines[index + 1].normalizedRect,
                lineDirection: ownDirections[index], nextDirection: ownDirections[index + 1],
                printDirection: printDirection, pageSize: pageSize)
            let separator = joins ? "\n" : "\n\u{FFFC}\n"
            separators.append(separator)
            cursor += length + (separator as NSString).length
        }
        func joinedText(_ texts: [String]) -> String {
            zip(texts, separators + [""]).map { $0 + $1 }.joined()
        }
        let joined = joinedText(rawTexts)
        let rawReading = Self.ocrReading(joined, spacing: spacing)
        let correctedReading = Self.ocrReading(joinedText(correctedTexts), spacing: spacing)
        // Nothing to close on this page: every match is one the list has.
        if spacing == .hyphensClosed, rawReading.offsetMap == nil, correctedReading.offsetMap == nil { return nil }
        let effective = SearchCore.effectiveOptions(OCRMatchSkeleton.options(options), pageText: joined, detectCJK: true)
        func prepared(_ reading: (text: String, offsetMap: [Int]?), skeleton: Bool) -> OCRMatchingPage.Reading {
            let page = SearchCore.preparePage(reading.text, options: effective)
            return OCRMatchingPage.Reading(
                text: reading.text, offsetMap: reading.offsetMap,
                prepared: skeleton ? OCRMatchSkeleton.skeleton(page) : page, isSkeleton: skeleton)
        }
        return OCRMatchingPage(
            lines: lines, spans: spans, raw: prepared(rawReading, skeleton: true),
            corrected: prepared(correctedReading, skeleton: false), options: effective, spacing: spacing,
            shown: rawReading.text.replacingOccurrences(of: "\u{FFFC}", with: " "))
    }

    /// The page's lines ready for the matcher: made anew for each word, or,
    /// with `keepsMatchingPages`, once for all the words asked of the page
    /// (`OCRPageCache.matchingPage`). No line is no page to keep: a read that
    /// failed comes back empty, and the next one can have the page's lines.
    func ocrMatchingPage(
        lines: [OCREngine.TextLine], isFast: Bool, options: SearchOptions, page: PDFPage, pageIndex: Int, spacing: OCRSpacing
    ) -> OCRMatchingPage? {
        guard !lines.isEmpty else { return nil }
        let pageSize = effectiveBounds(page.bounds(for: .cropBox), rotation: page.rotation).size
        guard keepsMatchingPages else {
            return ocrMatchingPage(lines: lines, options: options, pageSize: pageSize, spacing: spacing)
        }
        let key = OCRPageCache.MatchingKey(
            pageIndex: pageIndex, isFast: isFast, spacing: spacing, options: options, pageSize: pageSize)
        return ocrPageCache.matchingPage(for: key) {
            ocrMatchingPage(lines: lines, options: options, pageSize: pageSize, spacing: spacing)
        }
    }

    func ocrLiteralMatches(
        lines: [OCREngine.TextLine], query: String, options: SearchOptions,
        page: PDFPage, pageIndex: Int, term: String
    ) -> [SearchResult] {
        let pageSize = effectiveBounds(page.bounds(for: .cropBox), rotation: page.rotation).size
        return ocrLiteralMatches(
            in: ocrMatchingPage(lines: lines, options: options, pageSize: pageSize, spacing: .asListed),
            query: query, page: page, pageIndex: pageIndex, term: term).map(\.result)
    }

    func ocrLiteralMatches(
        in ready: OCRMatchingPage?, query: String, page: PDFPage, pageIndex: Int, term: String
    ) -> [OCRLiteralMatch] {
        guard let ready else { return [] }
        let (lines, spans, effective, spacing) = (ready.lines, ready.spans, ready.options, ready.spacing)
        let typedQuery = OCRMatchSkeleton.trimmedQuery(query)
        let normalizedQuery = SearchCore.normalizedText(Self.ocrReading(typedQuery, spacing: spacing).text, options: effective)
        guard !normalizedQuery.isEmpty else { return [] }
        // A range both readings hold is kept once.
        func ranges(in reading: OCRMatchingPage.Reading) -> [NSRange] {
            let prepared = reading.prepared
            let typed = reading.isSkeleton ? OCRMatchSkeleton.skeleton(normalizedQuery) : normalizedQuery
            let searchQuery = SearchCore.preparedQuery(normalized: typed, options: effective)
            guard !searchQuery.isEmpty else { return [] }
            return SearchCore.literalSpans(
                in: prepared, query: searchQuery, comparison: [], wholeWord: effective.wholeWord, cap: nil
            ).spans.compactMap { prepared.rawNSRange(of: $0) }
                .compactMap { found in
                    let read = TextNormalizer.unfoldedRange(found, offsetMap: reading.offsetMap)
                    // A closed space inside makes the read range the longer one.
                    return spacing == .hyphensClosed && read.length == found.length ? nil : read
                }
        }
        var seen = Set<NSRange>()
        let matches = (ranges(in: ready.raw) + ranges(in: ready.corrected))
            .filter { seen.insert($0).inserted }
            .sorted { $0.location < $1.location }
        // The shown text is the raw reading as matched, folded where it was.
        let text = ready.raw.text as NSString
        var results: [OCRLiteralMatch] = []
        var lineFallbacks = 0
        for raw in matches {
            let touched = spans.indices.filter { spans[$0].lowerBound < NSMaxRange(raw) && spans[$0].upperBound > raw.location }
            let display = TextNormalizer.foldedRange(raw, offsetMap: ready.raw.offsetMap)
            let matchedText = TextNormalizer.foldWhitespaceRuns(text.substring(with: display))
            let window = contextSnippet(text: ready.shown, matchNSRange: display)
            let occurrence = touched.count > 1 ? UUID() : nil
            for index in touched {
                let lower = max(raw.location, spans[index].lowerBound), upper = min(NSMaxRange(raw), spans[index].upperBound)
                let local = NSRange(location: lower - spans[index].lowerBound, length: upper - lower)
                let words = Self.matchedWordsRect(lines[index], local: local)
                if words == nil { lineFallbacks += 1 }
                let box = words ?? lines[index].normalizedRect
                results.append(OCRLiteralMatch(result: SearchResult(
                    pageIndex: pageIndex,
                    normalizedRect: Self.paddedNormalizedRect(box, in: page),
                    matchedText: matchedText,
                    contextSnippet: window.snippet,
                    source: .ocr(confidence: lines[index].confidence),
                    term: term,
                    matchRangeInSnippet: window.matchRange,
                    occurrenceID: occurrence), words: box))
            }
        }
        if lineFallbacks > 0 {
            ocrLiteralLogger.log("OCR literal match: \(lineFallbacks, privacy: .public) line part(s) boxed by the whole line (no word box)")
        }
        return results
    }
}
