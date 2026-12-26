import Foundation
import PDFKit

// A page with a text layer that also carries image content (`PageImageCensus`)
// is read on both legs: the text layer, then the recognised text of the page
// image. An OCR result that repeats a text-layer result is dropped; with text
// recognition off, the page is reported once as not fully analysed.
extension DocumentSearcher {

    /// The share of the smaller of two rects their overlap must cover for an
    /// OCR result to read as the same ink as a text-layer result. The smaller
    /// rect: an OCR rect is a whole recognised line, a text-layer rect the match.
    static let hybridOverlapFloor: CGFloat = 0.5

    /// The second leg on a page whose text layer was searched: nothing unless
    /// the page carries image content; with OCR off, the not-analysed signal
    /// (when `reportsWhenOff`); otherwise the OCR leg's results minus those a
    /// text-layer rect already covers. Either way the page's pictures are
    /// reported: required when the census counts them, below the floors when
    /// the page has a picture it does not count, and whether the text is
    /// another app's hidden layer over a page-size picture, or a page the
    /// fit takes because its painting cannot be followed.
    /// A recognised result listed beside the rest (`isAddedBeside`) is
    /// not compared: it takes no text-layer rect from another. Whether it
    /// repeats a text-layer result, Scan tells by its words, after this
    /// (`withWordsNotHeld`), and typed search by its box, before this
    /// (`addingHyphenClosed`).
    func hybridOCRLeg(
        page: PDFPage, pageIndex: Int, textLayerRects: [CGRect], includeOCR: Bool,
        reportsWhenOff: Bool = true, ocr: () async -> [SearchResult]
    ) async -> [SearchResult] {
        guard PageImageCensus.carriesImageContent(page) else {
            if let sink = Self.walkCoverageSink, let cgPage = page.pageRef, PageImageCensus.largestImagePixelArea(of: cgPage) != nil {
                sink(PageSearchCoverage(pageIndex: pageIndex, route: .textLayer, pictures: .belowFloors))
            }
            return []
        }
        if let sink = Self.walkCoverageSink {
            let reason = page.pageRef.flatMap { Self.fitReason(page, cgPage: $0) }
            sink(PageSearchCoverage(pageIndex: pageIndex, route: .textLayer, pictures: .required,
                                    throughAnotherAppsLayer: reason == .anotherAppsText,
                                    paintingNotFollowed: reason == .paintingNotFollowed))
        }
        guard includeOCR else {
            if reportsWhenOff { scannedRegionNotAnalyzedSink?(pageIndex) }
            return []
        }
        let read = await ocr()
        let merged = Self.mergeHybridResults(textLayerRects: textLayerRects, ocr: read.filter { !$0.isAddedBeside })
        return read.filter(\.isAddedBeside).reduce(into: merged) { Self.insertInPageOrder($1, into: &$0) }
    }

    /// The OCR leg's results less those that repeat a text-layer result. An
    /// OCR result repeats a text-layer rect when their overlap covers
    /// `hybridOverlapFloor` of the smaller, or when the text-layer rect's centre
    /// lies inside it. The centre test does not depend on the text-layer rect's
    /// size: a box fitted to the ink, and the drift envelope a page read too
    /// slowly gets (taller than the line, centred where the word should be), both
    /// have their centre on the recognised line. Each text-layer rect accounts
    /// for at most one OCR result, so a second occurrence on the same line, which
    /// the text layer does not hold, keeps its OCR result. Boxes stacked on one
    /// place (`stacked`) account together for one OCR result of the same words:
    /// they cover one printed copy, and the other copy's result is all that
    /// tells it is there. An OCR result whose
    /// box a merge of two readings grew is told by the box its read gave it
    /// (`identityRect`), not the grown one, which can reach over a text-layer
    /// word it does not name. A text-layer match whose box grew to its own
    /// glyphs is told by its box before that growth (`mergeIdentity`), so a
    /// box grown for cover never widens what counts as a repeat along its line.
    /// The text-layer rects go first to the OCR results of the corrected
    /// reading, in their order, exactly as if Scan had read no other way; a
    /// result its uncorrected reading added (Scan's
    /// `isUncorrectedReadingAddition`) meets only the rects they left, so an
    /// addition never takes the rect a corrected result would have taken and
    /// keeps that result listed.
    static func mergeHybridResults(textLayerRects: [CGRect], ocr: [SearchResult]) -> [SearchResult] {
        var unmatched = textLayerRects
        var spent: [(rect: CGRect, by: SearchResult)] = []
        func repeatsAnUnmatchedRect(_ result: SearchResult) -> Bool {
            let identity = result.identityRect ?? result.normalizedRect
            let same = spent.filter { $0.by.piiCategory == result.piiCategory && foldedWords($0.by.matchedText) == foldedWords(result.matchedText) }
            guard let index = unmatched.firstIndex(where: { rect in
                repeatsBox(rect, identity) && !same.contains { stacked($0.rect, rect) }
            }) else { return false }
            spent.append((unmatched.remove(at: index), result))
            return true
        }
        let corrected = ocr.filter { $0.isUncorrectedReadingAddition || !repeatsAnUnmatchedRect($0) }
        return corrected.filter { !$0.isUncorrectedReadingAddition || !repeatsAnUnmatchedRect($0) }
    }

    /// Whether two text-layer rects are one place: they share nine tenths of
    /// what they cover together. Two words of one line never do, nor two rows,
    /// even where each has its drift envelope.
    private static func stacked(_ a: CGRect, _ b: CGRect) -> Bool {
        let shared = a.intersection(b)
        guard !shared.isNull, !shared.isEmpty else { return false }
        let both = shared.width * shared.height
        return both >= 0.9 * (a.width * a.height + b.width * b.height - both)
    }

    /// Whether a text-layer rect and an OCR result's rect are told as one
    /// place by the rule above.
    private static func repeatsBox(_ rect: CGRect, _ ocrRect: CGRect) -> Bool {
        func area(_ rect: CGRect) -> CGFloat { rect.isNull ? 0 : rect.width * rect.height }
        let smaller = min(area(rect), area(ocrRect))
        if smaller > 0 && area(rect.intersection(ocrRect)) >= hybridOverlapFloor * smaller { return true }
        return !rect.isEmpty && ocrRect.contains(CGPoint(x: rect.midX, y: rect.midY))
    }

    /// `merged` with, beside it (`isAddedBeside`), each result of `read` the
    /// merge left out as a repeat although nothing listed holds its words: no
    /// text-layer results at its place, and no OCR result whose box holds its
    /// box (but for a quarter of its height: some boxes are padded by 2 pt and
    /// others not). The merge compares boxes, and a recognised line's box is the whole
    /// line: a text-layer address at its start took the number a picture
    /// shows at its end. Words are compared by their letters and digits,
    /// look-alikes as one (the correction reads "1800" as "IBOO"), the
    /// longest first, so a shorter one inside it is not listed as well. Words
    /// that stand on its lines more than once are held only where the
    /// text-layer results hold as many copies: which of them a result is, its
    /// box does not say. The same is asked of what `read` left out because
    /// the boxes of its results covered it (`coveredByBox`), where those
    /// still listed no longer do. And one `read` lists beside the rest goes
    /// where text-layer results hold its words: it would be listed twice.
    static func withWordsNotHeld(
        _ merged: [SearchResult], of read: RecognisedScan, by textLayer: [(rect: CGRect, words: String)]
    ) -> [SearchResult] {
        func words(of result: SearchResult) -> String { foldedWords(read.words[result.id]?.text ?? result.matchedText) }
        let typed = textLayer.map { (rect: $0.rect, words: foldedWords($0.words)) }
        func isTyped(_ result: SearchResult) -> Bool {
            result.hasBox && copiesHeld(of: words(of: result), in: result.identityRect ?? result.normalizedRect, by: typed)
                >= max(read.words[result.id]?.copies ?? 1, 1)
        }
        let kept = Set(merged.map(\.id)), merged = merged.filter { !$0.isAddedBeside || !isTyped($0) }
        let out = (read.results.filter { !kept.contains($0.id) } + read.coveredByBox.filter { !coveredWhole($0, by: merged) })
            .filter { !isTyped($0) }.map { (result: $0, words: words(of: $0)) }
        var listed = merged.map { (rect: $0.normalizedRect, words: words(of: $0)) }
        return out.sorted { $0.words.count > $1.words.count }.reduce(into: merged) { results, left in
            let box = left.result.normalizedRect, slack = -0.25 * box.height
            if listed.contains(where: { $0.words.contains(left.words) && $0.rect.insetBy(dx: slack, dy: slack).contains(box) }) { return }
            listed.append((box, left.words))
            insertInPageOrder(left.result.addedBeside(true), into: &results)
        }
    }

    /// How many copies of `words` the text-layer results in an OCR result's
    /// `box` hold for certain: those of one result, or of several that share
    /// no place. One that reaches past the box by more than a quarter of its
    /// height can hold a copy of another line, so it counts only where it
    /// covers the box, but for a quarter of the box's height, as a listed row
    /// holds one in `withWordsNotHeld`: a recognised line's box and a typed
    /// block's are not drawn from one edge, and differ by a hair.
    static func copiesHeld(of words: String, in box: CGRect, by textLayer: [(rect: CGRect, words: String)]) -> Int {
        var apart: [CGRect] = [], sum = 0, most = 0
        let slack = -0.25 * box.height
        for typed in textLayer.sorted(by: { $0.rect.width < $1.rect.width }) where repeatsBox(typed.rect, box) {
            guard typed.rect.insetBy(dx: slack, dy: slack).contains(box) || typed.rect.intersection(box).height >= 0.75 * typed.rect.height
            else { continue }
            let copies = words.isEmpty ? 1 : copies(of: words, in: typed.words)
            most = max(most, copies)
            if copies > 0, !apart.contains(where: { $0.intersects(typed.rect) }) {
                apart.append(typed.rect)
                sum += copies
            }
        }
        return max(sum, most)
    }

    /// Words as their letters and digits, look-alikes as one.
    nonisolated static func foldedWords(_ words: String) -> String {
        String(words.lowercased().compactMap { $0.isLetter || $0.isNumber ? OCRMatchSkeleton.symbols[$0] ?? $0 : nil })
    }

    /// How often `words` stand in `text`, both folded.
    nonisolated private static func copies(of words: String, in text: String) -> Int {
        var count = 0, from = text.startIndex
        while !words.isEmpty, let found = text.range(of: words, range: from..<text.endIndex) {
            count += 1
            from = text.index(after: found.lowerBound)
        }
        return count
    }

    /// How often `words` stand in those `characters` of `text`, compared as
    /// `withWordsNotHeld` compares them.
    nonisolated static func copies(of words: String, in characters: IndexSet, of text: NSString) -> Int {
        copies(of: foldedWords(words), in: foldedWords(characters.rangeView.map { text.substring(with: NSRange($0)) }.joined()))
    }

    /// Yields `results` until the result cap: the one capped emission every
    /// routing site shares. The cap counts occurrences, not rows: a match
    /// over several lines, or across a page break, is listed whole or not at
    /// all. The one exception: a piece with no box is an occurrence of its
    /// own (`occurrenceKey`), so a match across a page break with one part
    /// boxed and one not counts as two, and either may fall past the cap.
    /// A piece of an occurrence this call has begun is always yielded; a
    /// new occurrence is begun only under the cap, and `total` counts it once.
    /// Every piece of an occurrence arrives in one call (a page's results, its
    /// recognised lines, or both sides of a page break together).
    func emitCapped(
        _ results: [SearchResult], into continuation: AsyncStream<SearchResult>.Continuation, total: inout Int
    ) {
        var begun = Set<UUID>()
        for result in results {
            let key = Self.occurrenceKey(result)
            if !begun.contains(key) {
                if total >= Self.resultCap { continue }
                begun.insert(key)
                total += 1
            }
            continuation.yield(result)
        }
    }

    /// The occurrence a result belongs to, keyed as the result list keys it:
    /// a piece with a box by its occurrence, a piece with no box on its own.
    static func occurrenceKey(_ result: SearchResult) -> UUID {
        result.hasBox ? (result.occurrenceID ?? result.id) : result.id
    }

    /// Scan's capped emission: as `emitCapped`, counting occurrences, except
    /// that an occurrence the uncorrected reading added counts toward a limit
    /// of its own (`additions`), never toward `total`, so an addition never
    /// takes the place of a result the corrected reading gives on this page
    /// or a later one. So does a result listed beside the rest (`added`), and
    /// one found only without its accents (`withoutAccents`).
    /// A new one past its own limit is dropped and the page goes on; a
    /// piece of an occurrence this call has begun is always yielded.
    func emitCappedScan(
        _ results: [SearchResult], into continuation: AsyncStream<SearchResult>.Continuation,
        total: inout Int, additions: inout Int, added: inout Int, withoutAccents: inout Int
    ) {
        var begun = Set<UUID>()
        for result in results {
            let key = Self.occurrenceKey(result)
            if !begun.contains(key) {
                switch result.scanLimit {
                case .listed:
                    if total >= Self.resultCap { continue }
                    total += 1
                case .uncorrectedReading:
                    if additions >= Self.resultCap { continue }
                    additions += 1
                case .addedBeside:
                    if added >= Self.resultCap { continue }
                    added += 1
                case .withoutAccents:
                    if withoutAccents >= Self.resultCap { continue }
                    withoutAccents += 1
                }
                begun.insert(key)
            }
            continuation.yield(result)
        }
    }
}
