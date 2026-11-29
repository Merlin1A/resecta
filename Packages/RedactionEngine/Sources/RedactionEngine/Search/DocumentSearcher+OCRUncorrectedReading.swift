import CoreGraphics
import Foundation

// Scan reads a scanned page's recognised lines through a confusable
// correction (`OCRTextNormalizer`) so that "1OO-23-4567" reads as a number.
// The same correction turns a number written only in the digits 0, 1, 5
// and 8 into letters on a line whose label is letters: "Call 515-555-0181"
// reads "Call SIS-SSS-OIBI", and no detector sees a phone. Scan therefore
// also reads each line as Vision read it, and adds a result of that reading
// only where no result of the corrected reading lies. The corrected
// reading's results, their text and their counts stay as they were.
extension DocumentSearcher {

    /// Turns the uncorrected reading on or off for future scans. The
    /// coverage check's re-run turns it off: a match only that reading lists
    /// could otherwise excuse a box that drifted off the match it was placed
    /// for, and its extra results could move the result limit earlier.
    public func setReadsUncorrectedOCRLine(_ on: Bool) {
        readsUncorrectedOCRLine = on
    }

    /// One Scan result on a recognised page, with the UTF-16 range in the
    /// page's joined text that it was found at.
    struct OCRScanHit {
        let result: SearchResult
        let range: NSRange
    }

    /// The page's lines as Vision read them, laid out exactly as the
    /// corrected page is (the same line starts, boxes and confidences), so a
    /// range means the same place in either reading. The correction keeps a
    /// line's UTF-16 length; a line where it would not reads corrected in
    /// both. Nil when the correction changed no line, so the second reading
    /// would list what the first did, and when the two do not describe the
    /// same lines.
    nonisolated static func uncorrectedOCRPage(
        _ lines: [OCREngine.TextLine],
        alongside corrected: OCRPageCache.NormalizedPage
    ) -> OCRPageCache.NormalizedPage? {
        guard lines.count == corrected.entries.count else { return nil }
        var changed = false
        var concat = ""
        var entries: [OCRPageCache.NormalizedLineEntry] = []
        entries.reserveCapacity(lines.count)
        for (line, entry) in zip(lines, corrected.entries) {
            let sameLength = line.text.utf16.count == entry.normalizedText.utf16.count
            let text = sameLength ? line.text : entry.normalizedText
            if text != entry.normalizedText { changed = true }
            entries.append(OCRPageCache.NormalizedLineEntry(
                start: entry.start,
                normalizedText: text,
                normalizedRect: entry.normalizedRect,
                confidence: entry.confidence
            ))
            concat += text + "\n"
        }
        guard changed, concat.utf16.count == corrected.concatenated.utf16.count else { return nil }
        return OCRPageCache.NormalizedPage(concatenated: concat, entries: entries)
    }

    /// The uncorrected reading's results that lie on none of the corrected
    /// reading's, in page order.
    nonisolated static func uncorrectedReadingOnly(
        _ uncorrected: [OCRScanHit], besides corrected: [OCRScanHit]
    ) -> [SearchResult] {
        uncorrected.filter { hit in !corrected.contains(where: { lieTogether($0, hit) }) }.map(\.result)
    }

    /// The page's results as they stand (the corrected reading's, merged with
    /// the fast read's where it ran), unchanged and in their order, with each
    /// uncorrected-only result placed among them in page order and marked as
    /// an addition, which the result limit does not count. An addition
    /// the fast read already listed (a result only the fast read made, of the
    /// same term, whose box overlaps it by half the smaller box; or of the
    /// same term and text with no box) is not added again.
    nonisolated static func addingUncorrectedOnly(
        _ additions: [SearchResult], to results: [SearchResult], fastOnly: [SearchResult]
    ) -> [SearchResult] {
        var out = results
        for addition in additions where !fastOnly.contains(where: { listedAlready(addition, by: $0) }) {
            var marked = addition
            marked.isUncorrectedReadingAddition = true
            insertInPageOrder(marked, into: &out)
        }
        return out
    }

    /// Whether `listed` already stands for `addition`: one term, and boxes
    /// overlapping by half the smaller (the fast merge's own test), or no box
    /// on either and one text.
    nonisolated static func listedAlready(_ addition: SearchResult, by listed: SearchResult) -> Bool {
        guard addition.term == listed.term else { return false }
        if addition.hasBox, listed.hasBox {
            return overlapsHalfTheSmaller(addition.normalizedRect, listed.normalizedRect)
        }
        return !addition.hasBox && !listed.hasBox && addition.matchedText == listed.matchedText
    }

    /// Whether two results lie on the same place: their ranges share a
    /// character, or, for a result with no range of its own in the joined
    /// text (an address assembled from separate lines), they are of one term
    /// and their boxes meet. A number on a line of an address block is not
    /// the address, so it is not held back by the address's box.
    nonisolated static func lieTogether(_ a: OCRScanHit, _ b: OCRScanHit) -> Bool {
        if a.range.length > 0, b.range.length > 0 {
            return NSIntersectionRange(a.range, b.range).length > 0
        }
        return a.result.term == b.result.term && a.result.normalizedRect.intersects(b.result.normalizedRect)
    }
}
