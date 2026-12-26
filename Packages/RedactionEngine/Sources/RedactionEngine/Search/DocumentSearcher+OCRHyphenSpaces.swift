import CoreGraphics
import Foundation
import PDFKit

// Text recognition can put a space beside a hyphen inside a number where the
// page prints none: the careful reading most often on both sides of it
// ("502 - 19-7438"), so a typed "502-19-7438" did not match its line. Typed
// search (Text and Multi-term) therefore matches the careful reading once
// more with those spaces closed (`TextNormalizer.foldOCRHyphenSpacesMapped`)
// and lists what only that matches, beside the rest (`isAddedBeside`). The
// results it always listed keep their rows, boxes, order and limit.
extension DocumentSearcher {

    /// The page's results as they stand, with each match of `closed` placed
    /// among them in page order and marked as listed beside them, unless it is
    /// wholly covered already: by them, or, on a page that has a text layer,
    /// by that layer's results (`layerRects`). Each is asked alone, as the
    /// merge with the layer can still leave one of the page's results out. A
    /// match over two lines is one: when any of its lines is not covered, all
    /// of it is listed.
    nonisolated static func addingHyphenClosed(
        _ closed: [OCRLiteralMatch], to listed: [SearchResult], layerRects: [CGRect], pageSize: CGSize
    ) -> [SearchResult] {
        let uncovered = Set(closed.filter { match in
            let rects = listed.filter { $0.hasBox && $0.term == match.result.term }.map(\.normalizedRect)
            return ![rects, layerRects].contains { coversWords(match.words, by: $0, pageSize: pageSize) }
        }.map { occurrenceKey($0.result) })
        return closed.filter { uncovered.contains(occurrenceKey($0.result)) }.reduce(into: listed) { results, match in
            insertInPageOrder(match.result.addedBeside(true), into: &results)
        }
    }

    /// Typed search's capped emission: Scan's (`emitCappedScan`), where no
    /// result is an addition of the uncorrected reading or a person's own
    /// term. A match listed beside the rest counts toward a limit of its own
    /// (`added`), so it never takes the place of one the search always gave.
    func emitCapped(
        _ results: [SearchResult], into continuation: AsyncStream<SearchResult>.Continuation,
        total: inout Int, added: inout Int
    ) {
        var additions = 0, withoutAccents = 0
        emitCappedScan(results, into: continuation, total: &total, additions: &additions, added: &added, withoutAccents: &withoutAccents)
    }

    /// Whether `rects` together cover `words`, the box of the words a match
    /// touches before any padding, from end to end along its line, to within
    /// the 2 pt a recognised box is padded by. A rect counts where it holds at
    /// least half the line's height: two readings of one line, or a reading
    /// and a text layer, differ by a few points in the height they give it.
    nonisolated static func coversWords(_ words: CGRect, by rects: [CGRect], pageSize: CGSize) -> Bool {
        let scale = CGAffineTransform(scaleX: pageSize.width, y: pageSize.height)
        let box = words.applying(scale)
        // Along the line: the longer side, so a line of a sideways scan reads up the page.
        let across = box.width >= box.height
        func along(_ r: CGRect) -> (low: CGFloat, high: CGFloat) { across ? (r.minX, r.maxX) : (r.minY, r.maxY) }
        func thick(_ r: CGRect) -> CGFloat { across ? r.height : r.width }
        let target = along(box), slack: CGFloat = 2
        var reached = target.low + slack
        let holding = rects.map { $0.applying(scale) }.filter { rect in
            let shared = rect.intersection(box)
            return !shared.isNull && thick(shared) >= 0.5 * thick(box)
        }.map(along).sorted { $0.low < $1.low }
        guard !holding.isEmpty else { return false }
        for span in holding where span.low <= reached { reached = max(reached, span.high) }
        return reached >= target.high - slack
    }
}
