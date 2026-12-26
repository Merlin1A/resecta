import CoreGraphics
import Foundation

// Scan reads a scanned page's recognised lines through a confusable
// correction (`OCRTextNormalizer`) so that "1OO-23-4567" reads as a number.
// The same correction turns a number written only in the digits 0, 1, 5
// and 8 into letters on a line whose label is letters: "Call 515-555-0181"
// reads "Call SIS-SSS-OIBI", and no detector sees a phone. Scan therefore
// also reads each line as Vision read it, and adds a result of that reading
// where the corrected reading's results do not hold it. The corrected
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
        var result: SearchResult
        let range: NSRange
        /// The text of its whole range: the overlap step can give a match a
        /// wider range than its own text (`withWordsNotHeld`).
        var words = ""
        /// How often those words stand on the lines it is on (`copies`).
        var copies = 1
        /// The letters and digits it holds in that text: those of its range,
        /// or of its lines where it is an address with no range.
        var characters = IndexSet()
    }

    /// What Scan lists of a recognised page, and by result the words of the
    /// whole range each one stands for and how often they stand on its
    /// lines. `coveredByBox` is what it leaves out only because other results
    /// of the page cover it: by their boxes, with the uncorrected ones among
    /// them, or where the corrected and the fast read's matches are merged
    /// and one stands for another. Where typed text is listed as well, some of
    /// those go as repeats (`withWordsNotHeld`).
    struct RecognisedScan {
        var results: [SearchResult] = []
        var coveredByBox: [SearchResult] = []
        var words: [UUID: (text: String, copies: Int)] = [:]
        /// The person's own terms found only without their accents, beside
        /// all of the above (`addingWithoutAccents`).
        var withoutAccents: [FoundWithoutAccents] = []

        /// All that Scan lists of a page with no typed text.
        var listed: [SearchResult] { DocumentSearcher.addingWithoutAccents(withoutAccents, to: results) }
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

    /// A recognised page's results from the readings Scan made of it: the
    /// corrected reading's, the uncorrected reading's (empty when it was not
    /// run) and the fast read's (iOS 27, else empty). First the page's list:
    /// the corrected results merged with the fast ones (`unionFastOCRResults`),
    /// and each uncorrected one that lies on no corrected one
    /// (`addingUncorrectedOnly`). Then, beside it and changing none of it
    /// (`isAddedBeside`), the results those rules leave out although the page's
    /// results do not hold them whole:
    /// - those the overlap step left out on either read (`matchesLeftOut`),
    ///   the fast read's merged with the corrected one's as the list's are,
    ///   but none that the list holds with the uncorrected results in it;
    /// - an uncorrected result with a letter or digit that no corrected
    ///   result holds (for an address with no range: on a line, of `lines`,
    ///   that none touches): sharing one character is no reason to lose the
    ///   rest. The correction keeps every letter and digit one, and its place.
    /// The fast read's characters are not the accurate read's: such results
    /// are compared by their boxes, and one is left out only where results of
    /// its term together cover its whole box.
    nonisolated static func mergedReadings(
        corrected: [OCRScanHit], uncorrected: [OCRScanHit], fast: [OCRScanHit], lines: [NSRange]
    ) -> RecognisedScan {
        func split(_ hits: [OCRScanHit]) -> (listed: [OCRScanHit], added: [OCRScanHit]) {
            (hits.filter { !$0.result.isAddedBeside }, hits.filter(\.result.isAddedBeside))
        }
        let accurate = split(corrected), fastRead = split(fast)
        let union = unionFastOCRResults(accurate: accurate.listed.map(\.result), fast: fastRead.listed.map(\.result))
        let correctedIDs = Set(corrected.map(\.result.id))
        let page = addingUncorrectedOnly(
            uncorrectedReadingOnly(split(uncorrected).listed, besides: accurate.listed),
            to: union, fastOnly: union.filter { !correctedIDs.contains($0.id) })

        func characters(of hit: OCRScanHit) -> IndexSet {
            hit.characters.isEmpty ? IndexSet(hit.range) : hit.characters
        }
        /// What `hits` hold together: their characters, and for an address
        /// with no range the whole lines they touch.
        func held(by hits: [OCRScanHit]) -> (characters: IndexSet, lines: IndexSet) {
            let held = hits.reduce(into: IndexSet()) { $0.formUnion(characters(of: $1)) }
            return (held, wholeLines(lines, touchedBy: held))
        }
        func isHeld(_ hit: OCRScanHit, _ held: (characters: IndexSet, lines: IndexSet)) -> Bool {
            let own = characters(of: hit)
            return !own.isEmpty && (hit.range.length > 0 ? held.characters : held.lines).isSuperset(of: own)
        }
        let onPage = Set(page.map(\.id)), byListed = held(by: accurate.listed)
        let byPage = held(by: accurate.listed + uncorrected.filter { onPage.contains($0.result.id) })
        // One the corrected list holds and that is listed all the same stays
        // (`isCodeOfState`).
        let accurateAdded = accurate.added.map { (result: $0.result, isCovered: !isHeld($0, byListed) && isHeld($0, byPage)) }
        var beside = accurateAdded.filter { !$0.isCovered }.map(\.result)
        let fastAdded = fastRead.added.map { [beside] in (result: $0.result, isCovered: coveredWhole($0.result, by: page + beside)) }
        beside = unionFastOCRResults(accurate: beside, fast: fastAdded.filter { !$0.isCovered }.map(\.result))
        // Those found covered, and those the merges with the fast read made
        // one with another or let give way to it.
        let inLists = Set((union + beside).map(\.id))
        var coveredByBox = (corrected + fast).map(\.result).filter { !inLists.contains($0.id) }
        let read = union + beside
        let fastOnly = read.filter { !correctedIDs.contains($0.id) }
        let byCorrected = held(by: corrected)
        for hit in uncorrected where !onPage.contains(hit.result.id) && !isHeld(hit, byCorrected) {
            var marked = hit.result
            marked.isUncorrectedReadingAddition = true
            let isCovered = coveredWhole(hit.result, by: characters(of: hit).isEmpty ? read : fastOnly)
            if isCovered { coveredByBox.append(marked) } else { beside.append(marked) }
        }
        return RecognisedScan(
            results: beside.reduce(into: page) { insertInPageOrder($1.addedBeside(true), into: &$0) },
            coveredByBox: coveredByBox,
            words: Dictionary((corrected + uncorrected + fast).map {
                ($0.result.id, ($0.words.isEmpty ? $0.result.matchedText : $0.words, $0.copies))
            }, uniquingKeysWith: { first, _ in first }))
    }

    /// Whether `results` of `result`'s own term together cover its whole box;
    /// for one with no box, whether one of them has no box and its text.
    nonisolated static func coveredWhole(_ result: SearchResult, by results: [SearchResult]) -> Bool {
        let same = results.filter { $0.term == result.term && $0.hasBox == result.hasBox }
        guard result.hasBox else { return same.contains { $0.matchedText == result.matchedText } }
        // What of the box is still open, as rectangles.
        var open = [result.normalizedRect]
        for rect in same.map(\.normalizedRect) {
            open = open.flatMap { part -> [CGRect] in
                let shared = part.intersection(rect)
                guard !shared.isNull, shared.width > 0, shared.height > 0 else { return [part] }
                return [
                    CGRect(x: part.minX, y: part.minY, width: shared.minX - part.minX, height: part.height),
                    CGRect(x: shared.maxX, y: part.minY, width: part.maxX - shared.maxX, height: part.height),
                    CGRect(x: shared.minX, y: part.minY, width: shared.width, height: shared.minY - part.minY),
                    CGRect(x: shared.minX, y: shared.maxY, width: shared.width, height: part.maxY - shared.maxY),
                ].filter { $0.width > 1e-9 && $0.height > 1e-9 }
            }
        }
        return open.isEmpty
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
