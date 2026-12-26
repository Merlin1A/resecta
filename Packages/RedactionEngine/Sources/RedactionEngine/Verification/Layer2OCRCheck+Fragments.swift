import CoreGraphics

// The OCR Check's fragments as values. The check has one outcome for a page
// and one row for the export, and a whole redacted term still readable leads
// both. A part of a term left beside a box, on that page or another, is
// kept here with its term, its page and the letters read, so the results can
// name it beside the whole term. Nothing here decides an outcome.

extension VerificationEngine {

    /// The fragments on one page, under the classifier's own hits, regions,
    /// confidence gate and term filter: in the order of the lines, then of
    /// the terms, each term once for the same letters.
    static func fragments(
        hits: [OCRHit], pageRegions: [RedactionRegion], sensitiveTerms: [SensitiveTerm], pageIndex: Int
    ) -> [TermFragment] {
        let validTerms = sensitiveTerms.filter { AhoCorasick.isSearchableTerm($0.text) }
        var read: [TermFragment] = []
        for hit in hits {
            guard hit.confidence >= sensitiveTermFailConfidenceThreshold,
                  let text = hit.text else { continue }
            let boxes = inRegionCandidateBoxes(of: hit)
            guard boxes.contains(where: { !boxLiesInRegion($0, of: pageRegions) }) else { continue }
            // Both rules read a region on the line itself or on the next one.
            let near = pageRegions.filter {
                $0.normalizedRect.minY - hit.box.maxY <= hit.box.height && hit.box.minY - $0.normalizedRect.maxY <= hit.box.height
            }
            guard !near.isEmpty else { continue }
            for term in validTerms {
                let letters = fragmentLettersBesideRegion(text: text, box: hit.box, term: term, pageRegions: near)
                    + fragmentLettersAcrossLineBreak(hit: hit, text: text, hits: hits, term: term, pageRegions: near)
                for piece in letters {
                    let fragment = TermFragment(termText: term.text, page: pageIndex, letters: lettersAlone(piece))
                    if !read.contains(fragment) { read.append(fragment) }
                }
            }
        }
        return read
    }

    /// One page's outcome with the words and the fragments its row names,
    /// all read from the SAME hits, regions and terms the classifier saw, so
    /// the names the results row shows are exactly the matches behind the
    /// verdict. `page` is 1-based, as every outcome's is.
    static func pageResult(
        page: Int, hits: [OCRHit], pageRegions: [RedactionRegion], sensitiveTerms: [SensitiveTerm], effectiveMode: PipelineMode
    ) -> PageOCRResult {
        let classification = classifyPageOCR(hits: hits, pageRegions: pageRegions, sensitiveTerms: sensitiveTerms)
        let bucket = pageBucket(for: classification, effectiveMode: effectiveMode)
        switch bucket {
        case .sensitiveTermOutsideRegions:
            let whole = outsideRegionTermTexts(hits: hits, pageRegions: pageRegions, sensitiveTerms: sensitiveTerms)
            let beside = fragments(hits: hits, pageRegions: pageRegions, sensitiveTerms: sensitiveTerms, pageIndex: page - 1)
            return PageOCRResult(page, bucket, reviewTermTexts: whole,
                                 fragments: fragments(beside, withoutWholeTerms: [page - 1: whole]))
        case .sensitiveTermFragmentBesideRegion:
            let read = fragments(hits: hits, pageRegions: pageRegions, sensitiveTerms: sensitiveTerms, pageIndex: page - 1)
            return PageOCRResult(page, bucket, reviewTermTexts: termTexts(of: read), fragments: read)
        default:
            return PageOCRResult(page, bucket)
        }
    }

    /// The fragments of the whole export for a row with `status`: every
    /// page's, in page order whatever order the pages finished in, on a row
    /// that needs review. A failure is about a box that shows its text, and
    /// carries none.
    static func fragments(of pages: [PageOCRResult], beside status: VerificationStatus) -> [TermFragment] {
        guard status.isAttention else { return [] }
        return pages.sorted { $0.outcome.page < $1.outcome.page }.flatMap(\.fragments)
    }

    /// One place on a page is named once: a fragment whose letters are a
    /// whole term already named on its page is that term. "Jensen" printed
    /// beside a box over "Maria" also ends "Maria Jensen". `wholeTerms` by
    /// 0-based page.
    static func fragments(_ fragments: [TermFragment], withoutWholeTerms wholeTerms: [Int: [String]]) -> [TermFragment] {
        let named = wholeTerms.mapValues { Set($0.map { lettersAlone(fragmentFold($0)) }) }
        return fragments.filter { named[$0.page]?.contains($0.letters) != true }
    }

    /// The terms the fragments are parts of, each once, in order.
    static func termTexts(of fragments: [TermFragment]) -> [String] {
        var seen = Set<String>()
        return fragments.map(\.termText).filter { seen.insert($0).inserted }
    }

    /// Folded characters as one string, without the line breaks a term of
    /// two lines holds.
    private static func lettersAlone(_ characters: [Character]) -> String {
        String(characters.filter { !$0.isWhitespace })
    }
}
