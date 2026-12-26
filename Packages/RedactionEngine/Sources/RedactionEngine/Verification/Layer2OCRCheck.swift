import Foundation
import PDFKit
import Vision
import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

// Layer 2 (OCR on Output), the check half: the observation and verdict types, the
// pure per-page classifier and its geometry, the term-containment rules, and the
// page-image and JPEG-stream extraction helpers. Moved whole from VerificationEngine.swift;
// no line inside a moved body changes.

extension VerificationEngine {

    // MARK: - Layer 2: OCR on Output

    /// A single Layer-2 OCR observation, reduced to a plain value type so the
    /// classification logic is unit-testable without Vision. Boxes are normalized
    /// (0–1, **bottom-left origin**) — the SAME convention as
    /// `RedactionRegion.normalizedRect` (`RedactionRegion.swift:33`). The Vision
    /// `boundingBox` → region mapping is the IDENTITY, NOT a y-flip (pinned
    /// by the coordinate-convention guard tests).
    /// Part A: per-box, full-RGB fill statistics for the chroma-aware
    /// fill-consistency guard. Computed over the IN-REGION PORTION of the box
    /// (box ∩ region-rect, Option A — see `enrichWithFillSamples`) against the
    /// region's self-calibrated fill colour. All values are 0…1; distance is the
    /// per-channel (Chebyshev) RGB distance from the fill, so a coloured glyph
    /// whose luminance ≈ the fill (e.g. navy on black) still reads as contrast — a
    /// luminance-only test would mis-classify it as fill. See `isFillConsistent` /
    /// `boxFillSample`.
    struct BoxFillSample: Sendable {
        /// Share of SAMPLED pixels (the in-region portion, box ∩ region-rect)
        /// within `fillDistance` of the fill colour.
        let fillFraction: CGFloat
        /// Share at/over `contrastDistance`. The contrast band reaches DOWN to at
        /// least the fill band's edge (`contrastDistance <= fillDistance`), so no
        /// pixel falls in a gap between the two (the no-dead-zone invariant).
        let contrastFraction: CGFloat
        /// Largest single-pixel distance from the fill — the outlier floor: the
        /// dark/contrasting core of any real glyph deviates strongly even when it
        /// is too thin to move `contrastFraction`.
        let maxDeviation: CGFloat
    }

    struct OCRHit: Sendable {
        /// Line-level observation box; the conservative intersection fallback.
        let box: CGRect
        /// Per-word boxes when obtainable; empty → use `box`.
        let wordBoxes: [CGRect]
        /// Top-candidate recognized string, for sensitive-term matching.
        let text: String?
        /// Observation confidence (already ≥ `ocrConfidenceThreshold` for any
        /// constructed hit); re-checked against the FAIL gate at classification.
        let confidence: Float
        /// Part A: per-box full-RGB fill samples, index-PARALLEL to
        /// `inRegionCandidateBoxes(of:)`. EMPTY ⇒ fill is unknown ⇒ the classifier
        /// excludes nothing and behaves exactly as before (keeps the pure
        /// classifier unit tests, which never set this, unaffected).
        let boxFill: [BoxFillSample]

        /// `boxFill` defaults to empty so every existing construction
        /// (`OCRHit(box:wordBoxes:text:confidence:)`) is unchanged; only the
        /// fill-sampling site supplies it.
        init(box: CGRect, wordBoxes: [CGRect], text: String?, confidence: Float,
             boxFill: [BoxFillSample] = []) {
            self.box = box
            self.wordBoxes = wordBoxes
            self.text = text
            self.confidence = confidence
            self.boxFill = boxFill
        }
    }

    /// Per-page Layer-2 verdict. Classified per page with priority
    /// `sensitiveTermInRegion > textInRegion > sensitiveTermOutsideRegions >
    /// sensitiveTermFragmentBesideRegion > fillArtifactInRegion >
    /// textOutsideRegionsOnly > none`: on one page a redacted term read
    /// whole or in part outside every box outranks the fill-artifact note,
    /// so a surviving occurrence is never folded into a note the report
    /// aggregate reads as a pass. The cross-page layer fold
    /// (`foldLayer2PageOutcomes`) keeps the same order — see the
    /// priority-fold comment there.
    /// `fillArtifactInRegion` (Part A) is an in-region OCR hit proven to be a
    /// Vision hallucination off the SOLID fill — it DEMOTES the would-be
    /// FAIL/WARN to an informational note, and never silences a hit: it
    /// outranks `textOutsideRegionsOnly` in both orders, so a page carrying it
    /// can never fold to a clean PASS. `sensitiveTermOutsideRegions` marks a
    /// page where a sensitive term — the matched text of a region the user
    /// applied — is readable OUTSIDE every region: the redaction itself is
    /// intact, but an un-redacted occurrence of the term survives.
    /// `pageBucket(for:effectiveMode:)` maps it to its own bucket on BOTH
    /// page modes and the fold reports ATTENTION with the matched term texts
    /// (`outsideRegionTermTexts`) threaded to the results row — the tier
    /// Layer 3 and the Search Re-check give the same condition; the user's
    /// remedy is a text search. `textOutsideRegionsOnly` is the page's own
    /// un-redacted content and stays informational.
    /// `textInRegionAndSensitiveTermOutsideRegions` carries both signals of
    /// one page: the page's mode picks the stronger one (a rasterized page's
    /// in-region text FAILs; on a Searchable page the term's ATTENTION
    /// outranks the in-region WARN).
    /// `sensitiveTermFragmentBesideRegion` marks a page where a FRAGMENT of
    /// a sensitive term — at least three characters that begin or end the
    /// term, never the whole of it — is read at the edge of a redaction
    /// box: a line of text ending with the start of the term right before a
    /// box, or beginning with its end right after one. That is the shape a
    /// box placed short of its glyphs leaves (the uncovered glyphs stay
    /// printed beside the fill) — or, for a search's box that ends or opens
    /// its line, the term's whole words on the line next to it (a match
    /// wrapped onto two lines with one line boxed). ATTENTION with the term texts; the Search
    /// Re-check's coverage check is the geometric FAIL for the same box.
    /// `textInRegionAndSensitiveTermFragmentBesideRegion` carries that
    /// fragment beside the page's in-region text, the way the whole-term
    /// pair does: the page's mode picks the stronger one. The fragment arm
    /// is never masked by the fill-artifact note: a page with both reports
    /// the fragment.
    enum PageOCRFinding: Sendable, Equatable {
        case sensitiveTermInRegion
        case textInRegion
        case textInRegionAndSensitiveTermOutsideRegions
        case textInRegionAndSensitiveTermFragmentBesideRegion
        case fillArtifactInRegion
        case sensitiveTermOutsideRegions
        case sensitiveTermFragmentBesideRegion
        case textOutsideRegionsOnly
        case none
    }

    /// Builds the Layer-2 region set through the SAME admission
    /// the fill path uses (`RunInputs.pageData`): drop every region admission
    /// refuses (`RedactionRegion.isAdmitted`), clamp survivors.
    /// Painter and verifier then see one region set — a sliver the
    /// engine refuses to fill never produces a Layer-2 WARN/FAIL describing a
    /// region that was never redacted.
    static func layer2RegionSnapshot(_ regions: [RedactionRegion]) -> [RedactionRegion] {
        regions.compactMap { region in
            guard RedactionRegion.isAdmitted(normalizedRect: region.normalizedRect) else { return nil }
            var clamped = region
            clamped.normalizedRect = region.normalizedRect.clampedToNormalized()
            return clamped
        }
    }

    /// Pure Layer-2 classifier. An OCR hit is "in region" when any of
    /// its boxes has at least `inRegionCoverageThreshold` of its own area inside
    /// a region's `normalizedRect` (identity space) — meaningful containment, not
    /// a sliver edge touch. FAIL when a sensitive term is
    /// readable inside a redacted region; WARN for any other in-region text; text
    /// only outside regions is the page's own (un-redacted) content. No Vision
    /// dependency — fully unit-testable.
    /// `[String]` compatibility overload: bare string terms keep their
    /// substring semantics (no boundary flag), exactly the pre-model behavior.
    @_disfavoredOverload
    static func classifyPageOCR(
        hits: [OCRHit],
        pageRegions: [RedactionRegion],
        sensitiveTerms: [String]
    ) -> PageOCRFinding {
        classifyPageOCR(
            hits: hits, pageRegions: pageRegions,
            sensitiveTerms: sensitiveTerms.map { SensitiveTerm(text: $0) })
    }

    static func classifyPageOCR(
        hits: [OCRHit],
        pageRegions: [RedactionRegion],
        sensitiveTerms: [SensitiveTerm]
    ) -> PageOCRFinding {
        // Mirrors Layer 3's length filter (shared
        // `AhoCorasick.isSearchableTerm`). The memo's "filtered upstream ≥4"
        // cited spec text, not code — this helper receives raw terms.
        let validTerms = sensitiveTerms.filter { AhoCorasick.isSearchableTerm($0.text) }
        let words = validTerms.map(ComparedTerm.init)

        var sawTextInRegion = false
        var sawFillArtifactInRegion = false
        var sawSensitiveTermOutsideRegions = false
        var sawSensitiveTermFragmentBesideRegion = false
        var sawTextOutsideRegions = false

        for hit in hits {
            // Intersect WORD-level boxes when obtainable so a line
            // observation spanning a filled region (e.g. "John █████ Doe") does
            // not false-intersect on the survivors; fall back to the line box.
            // Part A: `boxFill` is index-parallel to these boxes (empty ⇒ unknown).
            let boxes = inRegionCandidateBoxes(of: hit)
            let samples = hit.boxFill
            let line = hit.text.map(ComparedLine.init)

            var hitHasReadableInRegionBox = false
            var hitHasFillArtifactInRegionBox = false
            var hitHasOutOfRegionBox = false
            // A fill-demoted box that still reaches outside every region
            // (`straddleOutsideFraction`): its line is read for the whole
            // term too, so an occurrence printed past the box's edge is never
            // folded into the fill note.
            var hitHasStraddleOutside = false

            for (index, box) in boxes.enumerated() {
                // One word box over the bar pulls the hit in — the shared
                // predicate (`boxLiesInRegion`) requires MEANINGFUL
                // containment.
                let inRegion = boxLiesInRegion(box, of: pageRegions)
                if inRegion {
                    // Part A: distinguish a fill artifact (Vision read a token off
                    // the SOLID bar — full-RGB fill-consistent on its in-region portion) from
                    // readable in-region ink. A fill-consistent box is DEMOTED (it
                    // raises only the fill-artifact signal below, which can never be
                    // a clean PASS), never silenced. Unknown sample (empty boxFill)
                    // ⇒ treat as readable — exactly today's behaviour.
                    let fillConsistent = index < samples.count && isFillConsistent(samples[index])
                    if fillConsistent {
                        hitHasFillArtifactInRegionBox = true
                        if outsideFraction(of: box, regions: pageRegions) >= straddleOutsideFraction {
                            hitHasStraddleOutside = true
                        }
                    } else {
                        hitHasReadableInRegionBox = true
                    }
                } else {
                    // The hit's own (un-redacted) content, or the out-of-rect strokes
                    // of a straddle hit. Evaluated per box, so a demoted in-region
                    // box never short-circuits the hit and masks a sibling box that
                    // is genuinely outside every region (demote-never-silence).
                    sawTextOutsideRegions = true
                    hitHasOutOfRegionBox = true
                }
            }

            // A hit with readable strokes outside every region whose text matches
            // a sensitive term (same confidence gate and term filter as the
            // in-region FAIL above): the term the user redacted is still readable
            // somewhere on the page. `pageBucket(for:effectiveMode:)` maps the
            // signal to its own bucket on both page modes and the fold reports
            // ATTENTION; `outsideRegionTermTexts` re-walks the same geometry for
            // the term texts the results row names.
            if hitHasOutOfRegionBox || hitHasStraddleOutside,
               hit.confidence >= sensitiveTermFailConfidenceThreshold,
               let line, words.contains(where: { containsTerm(line, $0) }) {
                sawSensitiveTermOutsideRegions = true
            }
            // The same hit read at a box's edge with a fragment of a term:
            // the start of the term ending the line before a box, or its end
            // beginning the line after one — on the box's own line, or on
            // the line next to a search's box that ends or opens its line.
            if hitHasOutOfRegionBox,
               hit.confidence >= sensitiveTermFailConfidenceThreshold,
               let text = hit.text,
               validTerms.contains(where: {
                   fragmentBesideRegion(text: text, box: hit.box, term: $0, pageRegions: pageRegions)
                       || fragmentAcrossLineBreak(hit: hit, text: text, hits: hits, term: $0, pageRegions: pageRegions)
               }) {
                sawSensitiveTermFragmentBesideRegion = true
            }

            if hitHasReadableInRegionBox {
                sawTextInRegion = true
                // FAIL only when a known sensitive term is readable inside the
                // region AND the hit clears the FAIL confidence gate. A
                // purely fill-consistent hit never reaches here, so a token
                // hallucinated off the bar that happens to match a term cannot FAIL
                // — there is no readable ink to leak.
                if hit.confidence >= sensitiveTermFailConfidenceThreshold,
                   let line, words.contains(where: { containsTerm(line, $0) }) {
                    return .sensitiveTermInRegion   // fail outranks every other case
                }
            } else if hitHasFillArtifactInRegionBox {
                sawFillArtifactInRegion = true
            }
        }

        if sawTextInRegion {
            if sawSensitiveTermOutsideRegions { return .textInRegionAndSensitiveTermOutsideRegions }
            if sawSensitiveTermFragmentBesideRegion { return .textInRegionAndSensitiveTermFragmentBesideRegion }
            return .textInRegion
        }
        // A whole surviving occurrence says more than a fragment, and both
        // say more than the fill note: a page that carries a readable
        // occurrence of a redacted term beside a fill artifact reports the
        // term (ATTENTION), never the note (INFO) — the aggregate counts a
        // note as a pass, so the fill note masking the term read as a PASS
        // on an output where the term was still readable. The fill note
        // keeps its place ahead of the page's own outside text only.
        if sawSensitiveTermOutsideRegions { return .sensitiveTermOutsideRegions }
        if sawSensitiveTermFragmentBesideRegion { return .sensitiveTermFragmentBesideRegion }
        if sawFillArtifactInRegion { return .fillArtifactInRegion }
        if sawTextOutsideRegions { return .textOutsideRegionsOnly }
        return .none
    }

    /// The residue length from which the edge rule reads the END of the OCR
    /// line as the fragment: three characters (the shared searchable-term
    /// floor). A shorter residue — one or two characters, or the fragment of
    /// a three-character term — counts only when it is the WHOLE word beside
    /// the box, so a line that merely ends in a letter of the term is not a
    /// fragment. Never the whole term (that is `containsTerm`'s case).
    static let fragmentMinimumLength = 3

    /// The separators the fragment comparison ignores on both sides: a
    /// space, the hyphens, the soft hyphen and the zero-width characters —
    /// the marks a box edge, a line break or OCR may add or drop.
    static let fragmentSeparators: Set<Character> = Set<Character>([
        " ", "\u{00A0}", "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}",
    ]).union(TextNormalizer.breakMarks.map(Character.init))

    /// `text` in the search path's normalized form, with quotes and dashes made
    /// plain as Search makes them, lowercased, minus the separators and the
    /// accents. The fast reading returns no accents, so the "unez" it reads
    /// beside a box is a piece of "Núñez", and a piece of a name read with a
    /// straight apostrophe is a piece of the name stored with a curly one. The
    /// whole term is `containsTerm`'s case, which keeps the accents.
    static func fragmentFold(_ text: String) -> [Character] {
        let lowered = TextNormalizer.normalizeSmartPunctuation(TextNormalizer.normalize(text)).lowercased()
        let plain = lowered.utf8.allSatisfy { $0 < 0x80 } ? lowered : TextNormalizer.foldDiacritics(lowered).normalized
        return plain.filter { !fragmentSeparators.contains($0) }
    }

    /// A fragment of `term` at the edge of a box: `text` (the OCR line, in
    /// the search path's normalized form, case-insensitive, separators
    /// ignored on both sides) ENDS with a proper prefix of the term and the
    /// line's box ends within one line height before a region it overlaps
    /// vertically, or BEGINS with a proper suffix of the term and the box
    /// begins within one line height after such a region. A residue shorter
    /// than `fragmentMinimumLength` must be the whole word beside the box.
    /// Boxes and regions share the normalized bottom-left space.
    ///
    /// Where a region stands is asked first: it needs no text, and most lines
    /// of a page have no region at either end.
    static func fragmentBesideRegion(
        text: String, box: CGRect, term: SensitiveTerm, pageRegions: [RedactionRegion]
    ) -> Bool {
        !fragmentLettersBesideRegion(text: text, box: box, term: term, pageRegions: pageRegions).isEmpty
    }

    /// The same question answered with the letters read there, folded: one
    /// entry for each side of a box where a fragment of `term` stands, the
    /// longest that fits, and none when there is no fragment. A line that
    /// ends or begins with the whole term has the whole term standing there,
    /// so that is the entry: "555-555-5555" also ends with a part of itself.
    static func fragmentLettersBesideRegion(
        text: String, box: CGRect, term: SensitiveTerm, pageRegions: [RedactionRegion]
    ) -> [[Character]] {
        let region = regionAtTheEnds(of: box, among: pageRegions)
        guard region.after || region.before else { return [] }
        let normalizedLine = TextNormalizer.normalize(text).lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let line = fragmentFold(normalizedLine)
        let whole = fragmentFold(term.text)
        guard whole.count >= 2, !line.isEmpty else { return [] }
        let longest = min(line.count, whole.count - 1)
        guard longest >= 1 else { return [] }
        let words = normalizedLine.split(whereSeparator: { $0.isWhitespace }).map { fragmentFold(String($0)) }.filter { !$0.isEmpty }
        let lastWord = words.last ?? []
        let firstWord = words.first ?? []
        // The length of the fragment at each end of the line; 0 for none.
        var prefixLength = 0
        var suffixLength = 0
        for length in stride(from: longest, through: 1, by: -1) {
            let prefix = whole.prefix(length)
            let suffix = whole.suffix(length)
            if prefixLength == 0, line.suffix(length).elementsEqual(prefix),
               length >= fragmentMinimumLength || lastWord.elementsEqual(prefix) {
                prefixLength = length
            }
            if suffixLength == 0, line.prefix(length).elementsEqual(suffix),
               length >= fragmentMinimumLength || firstWord.elementsEqual(suffix) {
                suffixLength = length
            }
            if prefixLength > 0 && suffixLength > 0 { break }
        }
        var letters: [[Character]] = []
        if prefixLength > 0, region.after {
            letters.append(line.suffix(whole.count).elementsEqual(whole) ? whole : Array(whole.prefix(prefixLength)))
        }
        if suffixLength > 0, region.before {
            letters.append(line.prefix(whole.count).elementsEqual(whole) ? whole : Array(whole.suffix(suffixLength)))
        }
        return letters
    }

    /// At which ends of a line's box a region stands: one that overlaps it
    /// vertically by half its height or more and lies within one line height
    /// of that end. `after` is the end of the line, `before` its beginning.
    static func regionAtTheEnds(of box: CGRect, among pageRegions: [RedactionRegion]) -> (after: Bool, before: Bool) {
        guard box.height > 0 else { return (false, false) }
        let reach = box.height
        var found = (after: false, before: false)
        for region in pageRegions {
            let rect = region.normalizedRect
            let verticalOverlap = min(box.maxY, rect.maxY) - max(box.minY, rect.minY)
            guard verticalOverlap >= box.height * 0.5 else { continue }
            if rect.minX - box.maxX <= reach && rect.minX - box.maxX >= -reach { found.after = true }
            if box.minX - rect.maxX <= reach && box.minX - rect.maxX >= -reach { found.before = true }
        }
        return found
    }

    /// Display-only companion for a page classified
    /// `.sensitiveTermFragmentBesideRegion`: the terms whose fragment the
    /// edge rule read, under the same hits, regions, gate and filter.
    static func fragmentTermTexts(
        hits: [OCRHit],
        pageRegions: [RedactionRegion],
        sensitiveTerms: [SensitiveTerm]
    ) -> [String] {
        termTexts(of: fragments(hits: hits, pageRegions: pageRegions, sensitiveTerms: sensitiveTerms, pageIndex: 0))
    }

    /// The one in-region predicate for a Layer-2 OCR box: MEANINGFUL
    /// containment — at least `inRegionCoverageThreshold` of the box's own
    /// area inside a region's `normalizedRect` — never an any-overlap edge
    /// touch. A still-visible word whose box clips a mid-line region's edge
    /// by a sliver is not in-region; a box substantially inside (a paint
    /// miss) still is. Shared by `classifyPageOCR` and `outsideRegionTermTexts`
    /// so the verdict and the term texts read the SAME geometry.
    /// The share of a box's own area a fill-demoted box may keep outside
    /// every region before its line is read for the whole term as well
    /// (2026-10-22): above it the box reaches past the bar's edge into
    /// printed space — a sample of the in-region portion alone would fold a
    /// term printed there into the fill note, which counts as a pass. Below
    /// it is the rounding sliver a hallucination box leaves at the bar's edge.
    static let straddleOutsideFraction: CGFloat = 0.10

    /// The share of `box` outside every region: one minus its largest
    /// coverage by any one region. 0 for a degenerate box.
    static func outsideFraction(of box: CGRect, regions: [RedactionRegion]) -> CGFloat {
        guard box.width > 0, box.height > 0 else { return 0 }
        let inside = regions.map { coverageFraction(of: box, inside: $0.normalizedRect) }.max() ?? 0
        return max(0, 1 - inside)
    }

    static func boxLiesInRegion(_ box: CGRect, of pageRegions: [RedactionRegion]) -> Bool {
        pageRegions.contains { region in
            coverageFraction(of: box, inside: region.normalizedRect) >= inRegionCoverageThreshold
        }
    }

    /// Display-only companion to `classifyPageOCR` for a page it classified
    /// `.sensitiveTermOutsideRegions`: the `SensitiveTerm.text` values
    /// contained by a hit with readable strokes outside every region, under
    /// the SAME per-box geometry (`boxLiesInRegion`), confidence gate and
    /// term filter the classifier applied. Insertion-ordered by first
    /// match, deduplicated; empty when nothing matches. Never feeds a
    /// verdict — the fold threads it to `LayerResult.reviewTermTexts` so
    /// the results row can name the text (the status message itself stays
    /// content-free).
    static func outsideRegionTermTexts(
        hits: [OCRHit],
        pageRegions: [RedactionRegion],
        sensitiveTerms: [SensitiveTerm]
    ) -> [String] {
        let words = sensitiveTerms.filter { AhoCorasick.isSearchableTerm($0.text) }.map(ComparedTerm.init)
        var seen = Set<String>()
        var texts: [String] = []
        for hit in hits {
            guard hit.confidence >= sensitiveTermFailConfidenceThreshold,
                  let text = hit.text else { continue }
            let boxes = inRegionCandidateBoxes(of: hit)
            let samples = hit.boxFill
            guard boxes.enumerated().contains(where: { index, box in
                !boxLiesInRegion(box, of: pageRegions)
                    || (index < samples.count && isFillConsistent(samples[index])
                        && outsideFraction(of: box, regions: pageRegions) >= straddleOutsideFraction)
            }) else { continue }
            let line = ComparedLine(text)
            for word in words where containsTerm(line, word) && seen.insert(word.term.text).inserted {
                texts.append(word.term.text)
            }
        }
        return texts
    }

    /// Case-insensitive term containment pinned to en_US_POSIX, over both
    /// strings in the search path's normalized form (`TextNormalizer.normalize`
    /// — ligature expansion + NFKC), so a compatibility form of a term that
    /// the search can locate (a fullwidth spelling, a ligature glyph read
    /// off a raster) is never invisible to the text-space checks. Foundation's
    /// case-insensitive search folds the Latin ligatures on its own (Unicode
    /// full case folding); the explicit normalization covers the rest of the
    /// compatibility family and keeps this check aligned with the search
    /// path rather than with the folding table. Replaces
    /// `localizedCaseInsensitiveContains`, whose fold follows the device
    /// locale — under Turkish casing rules a dotless-I term can silently
    /// fail to match. Beyond that, case-only by design: diacritic-insensitivity
    /// would false-match distinct names, and NFKC keeps diacritics.
    static func containsTermCaseInsensitive(_ text: String, _ term: String) -> Bool {
        TextNormalizer.normalize(text).range(
            of: TextNormalizer.normalize(term), options: .caseInsensitive,
            locale: Locale(identifier: "en_US_POSIX")) != nil
    }

    /// Term containment with the model's boundary discipline — the
    /// String-space mirror of `SensitiveTermAutomaton.tokenFilteredMatches`'
    /// byte rule: a boundary-required match counts only when the characters
    /// adjacent to it are non-alphanumeric ASCII or absent (whitespace,
    /// punctuation, text edges, and non-ASCII characters all bound a token).
    /// Substring terms keep `containsTermCaseInsensitive` semantics.
    ///
    /// Text recognition can put a space after a hyphen inside a number
    /// ("123- 45- 6789"), so a line that does not hold the term as it stands
    /// is asked again with those spaces closed, in the line and in the term
    /// (`closingHyphenSpaces`). It only ever adds a match.
    ///
    /// The term is what the page's text stores, the line what recognition
    /// reads off the picture: a curly apostrophe reads straight, a long or
    /// unbroken hyphen reads plain, a mark inside a word is not seen and two
    /// spaces are one. So a line that holds the term in neither way is asked
    /// both questions again with line and term in the form Search compares
    /// (`searchForm`); this too only adds a match. The line's spaces are
    /// closed before it is put in that form: two spaces after a hyphen are a
    /// gap, and the form would make them one. A term with no letter or digit
    /// is left as it stands: a lone long dash would match each hyphen on the
    /// page.
    static func containsTerm(_ text: String, _ term: SensitiveTerm) -> Bool {
        containsTerm(ComparedLine(text), ComparedTerm(term))
    }

    /// The same question for a line and a word whose forms are made already.
    static func containsTerm(_ line: ComparedLine, _ word: ComparedTerm) -> Bool {
        if containsTermAsWritten(line.text, word.term) { return true }
        guard word.hasLetterOrDigit, !(line.isPlain && word.isPlain) else { return false }
        if containsTermAsRead(line.form, word.form) { return true }
        guard let number = word.closedForm, let read = line.closedForm else { return false }
        return containsTermAsRead(read, number)
    }

    /// A line of a page with its Search form, made once for all the words the
    /// line is asked for. A plain line stands for its own form: they differ in
    /// case alone, which the comparison sets aside.
    struct ComparedLine {
        let text: String
        let isPlain: Bool
        let form: String
        /// The form with the space after a number's hyphens closed; nil when
        /// the line holds no such hyphen.
        let closedForm: String?

        init(_ text: String) {
            self.text = text
            isPlain = VerificationEngine.isPlain(text)
            form = isPlain ? text : VerificationEngine.searchForm(text)
            closedForm = VerificationEngine.closingHyphenSpaces(text).map(VerificationEngine.searchForm)
        }
    }

    /// A word looked for with its Search form, made once for all the lines of
    /// a page; a plain word stands for its own form, as a plain line does.
    struct ComparedTerm {
        let term: SensitiveTerm
        let hasLetterOrDigit: Bool
        let isPlain: Bool
        let form: SensitiveTerm
        let closedForm: SensitiveTerm?

        init(_ term: SensitiveTerm) {
            self.term = term
            hasLetterOrDigit = term.text.contains { $0.isLetter || $0.isNumber }
            isPlain = VerificationEngine.isPlain(term.text)
            form = isPlain ? term : SensitiveTerm(
                text: VerificationEngine.searchForm(term.text), requiresTokenBoundary: term.requiresTokenBoundary)
            closedForm = VerificationEngine.closingHyphenSpaces(form.text).map {
                SensitiveTerm(text: $0, requiresTokenBoundary: term.requiresTokenBoundary)
            }
        }
    }

    /// `text` as typed Search compares it: the same steps of the shared
    /// normalizer, in the same order, that Search takes with its options at
    /// their defaults, so the check and Search give one answer. The test
    /// `searchFormIsWhatSearchCompares` holds the two equal. Accents are
    /// kept, as they are there.
    static func searchForm(_ text: String) -> String {
        let folded = TextNormalizer.foldWhitespaceRuns(TextNormalizer.normalizeForSearch(text, caseSensitive: false))
        return TextNormalizer.normalizeSmartPunctuation(folded)
    }

    /// Whether `searchForm` changes nothing in `text` but the case: printable
    /// ASCII with no two spaces together. Most lines and terms are, and a
    /// plain line is not asked a second time for a plain term.
    static func isPlain(_ text: String) -> Bool {
        var afterSpace = false
        for byte in text.utf8 {
            guard (0x20...0x7E).contains(byte), !(byte == 0x20 && afterSpace) else { return false }
            afterSpace = byte == 0x20
        }
        return true
    }

    private static func containsTermAsWritten(_ text: String, _ term: SensitiveTerm) -> Bool {
        if containsTermAsRead(text, term) { return true }
        guard let number = closingHyphenSpaces(term.text), let line = closingHyphenSpaces(text) else { return false }
        return containsTermAsRead(line, SensitiveTerm(text: number, requiresTokenBoundary: term.requiresTokenBoundary))
    }

    /// The normalized `text` without the one space after each hyphen or dash
    /// that stands between two digits; nil when no hyphen stands so. A space
    /// before a hyphen is kept: it parts two numbers, as in "-123 -45 -6789".
    static func closingHyphenSpaces(_ text: String) -> String? {
        let characters = Array(TextNormalizer.normalize(text))
        func isDigit(_ index: Int) -> Bool {
            characters.indices.contains(index) && ("0"..."9").contains(characters[index])
        }
        func isSpace(_ index: Int) -> Bool { characters.indices.contains(index) && characters[index] == " " }
        var spaces = Set<Int>()
        var found = false
        for index in characters.indices where numberHyphens.contains(characters[index]) {
            let after = isSpace(index + 1) ? index + 2 : index + 1
            guard isDigit(index - 1), isDigit(after) else { continue }
            found = true
            spaces.formUnion((index + 1)..<after)
        }
        return found ? String(characters.indices.filter { !spaces.contains($0) }.map { characters[$0] }) : nil
    }

    private static let numberHyphens: Set<Character> = [
        "-", "\u{2010}", "\u{2011}", "\u{2012}", "\u{2013}", "\u{2014}", "\u{2212}",
    ]

    private static func containsTermAsRead(_ text: String, _ term: SensitiveTerm) -> Bool {
        guard term.requiresTokenBoundary else {
            return containsTermCaseInsensitive(text, term.text)
        }
        // The same normalization as the substring check above, applied
        // before the walk so the adjacency test reads the normalized text.
        let text = TextNormalizer.normalize(text)
        let termText = TextNormalizer.normalize(term.text)
        func embedsToken(_ character: Character) -> Bool {
            guard character.unicodeScalars.count == 1,
                  let scalar = character.unicodeScalars.first, scalar.isASCII
            else { return false }
            return (scalar.value >= 0x30 && scalar.value <= 0x39)
                || (scalar.value >= 0x41 && scalar.value <= 0x5A)
                || (scalar.value >= 0x61 && scalar.value <= 0x7A)
        }
        var searchRange = text.startIndex..<text.endIndex
        while let match = text.range(
            of: termText, options: .caseInsensitive, range: searchRange,
            locale: Locale(identifier: "en_US_POSIX")) {
            let boundedBefore = match.lowerBound == text.startIndex
                || !embedsToken(text[text.index(before: match.lowerBound)])
            let boundedAfter = match.upperBound == text.endIndex
                || !embedsToken(text[match.upperBound])
            if boundedBefore && boundedAfter { return true }
            searchRange = match.upperBound..<text.endIndex
        }
        return false
    }

    /// Fraction of `box` that lies inside `region` (both in identity space, 0–1
    /// bottom-left). Returns 0 when the rectangles are disjoint or `box` is
    /// degenerate (zero area). Used by `classifyPageOCR` to require meaningful
    /// containment instead of an any-overlap edge touch (see
    /// `inRegionCoverageThreshold`). `static` so the coverage math has a direct
    /// unit test.
    static func coverageFraction(of box: CGRect, inside region: CGRect) -> CGFloat {
        let boxArea = box.width * box.height
        guard boxArea > 0 else { return 0 }
        let overlap = box.intersection(region)
        guard !overlap.isNull else { return 0 }
        return (overlap.width * overlap.height) / boxArea
    }

    /// Extract ALL embedded JPEG/JPEG2000 images from a PDF page's XObject
    /// streams. Returns every image, not just the first —
    /// a page can carry multiple image XObjects and each must be OCR-checked.
    ///
    /// Each image decodes via `CGImageSourceCreateThumbnailAtIndex`
    /// bounded by the existing `ocrMaxPixelDimension` cap, so a pathological
    /// embedded image cannot force an unbounded full-size transient decode
    /// (the prior `CGImageSourceCreateImageAtIndex` deferred the full-size
    /// decode to `downsampleForOCR`'s `ctx.draw`). Vision-facing quality is
    /// unaffected: the check reads text, not pixel fidelity, and normalized
    /// observation coordinates are scale-invariant (same argument as
    /// `downsampleForOCR`; the detection path applies the same 4096-px
    /// policy). `failedDecodeCount` counts JPEG/JPEG2000 streams whose decode
    /// produced no image (corrupt or undecodable data) — the caller buckets
    /// such a page `.unchecked`, because a decode failure must never read as
    /// "checked, found nothing". The `page.thumbnail` fallback path in
    /// `runLayer2OCR` is already size-bounded by the page box and is
    /// unchanged. `static` so the multi-image guard test can call it directly
    /// (mirrors the classifyPageOCR / layer2RegionSnapshot testing seam).
    static func extractPageImages(
        from cgPage: CGPDFPage
    ) -> (images: [CGImage], failedDecodeCount: Int) {
        guard let dict = cgPage.dictionary else { return ([], 0) }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources),
              let res = resources else { return ([], 0) }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(res, "XObject", &xobjects),
              let xobj = xobjects else { return ([], 0) }

        var images: [CGImage] = []
        var failedDecodeCount = 0
        CGPDFDictionaryApplyBlock(xobj, { _, value, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(value, .stream, &stream),
                  let s = stream else { return true }

            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(s, &format) else { return true }

            if format == .jpegEncoded || format == .JPEG2000 {
                // kCGImageSourceCreateThumbnailFromImageAlways: decode from
                // the full image (never a low-res embedded EXIF thumbnail);
                // max-pixel-size makes that decode capped, not full-size.
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: ocrMaxPixelDimension,
                ]
                if let source = CGImageSourceCreateWithData(data, nil),
                   let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
                    images.append(image)  // was `return false` (first only)
                } else {
                    failedDecodeCount += 1  // page must not read as checked
                }
            }
            return true  // keep iterating across all images
        }, nil)

        return (images, failedDecodeCount)
    }

    /// Downsample a decoded page image so its largest dimension is at
    /// most `ocrMaxPixelDimension` before Vision OCR. The Layer-2 check looks for
    /// readable leaked text, not pixel fidelity. Images already
    /// within the cap are returned unchanged. A context-construction or render
    /// failure falls back to the original image — a larger image still OCRs
    /// correctly, only slower, so this is a best-effort speed step, never a
    /// correctness gate. `static` so a guard test can pin the cap directly
    /// (mirrors the extractPageImages / classifyPageOCR testing seam).
    static func downsampleForOCR(_ image: CGImage) -> CGImage {
        let longest = max(image.width, image.height)
        guard longest > ocrMaxPixelDimension else { return image }
        let scale = CGFloat(ocrMaxPixelDimension) / CGFloat(longest)
        let newW = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let newH = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let ctx = createBitmapContext(width: newW, height: newH) else { return image }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage() ?? image
    }

    /// True when an image's pixel aspect ratio matches the requested page aspect
    /// within tolerance — i.e. a thumbnail render is unpadded. A
    /// padded (letterboxed) thumbnail scales/shifts Vision-normalized
    /// coordinates off page-normalized space, so its observations must be
    /// treated conservatively rather than identity-mapped.
    static func aspectMatches(_ imageSize: CGSize, _ pageSize: CGSize) -> Bool {
        guard imageSize.width > 0, imageSize.height > 0,
              pageSize.width > 0, pageSize.height > 0 else { return false }
        let imageAspect = imageSize.width / imageSize.height
        let pageAspect = pageSize.width / pageSize.height
        return abs(imageAspect - pageAspect) / pageAspect <= 0.02
    }

    /// PDF token delimiters + whitespace (ISO 32000 §7.2.2–§7.2.3). A structural
    /// match whose following byte is one of these is a complete PDF token.
    static let pdfDelimiters: Set<UInt8> = [
        0x00, 0x09, 0x0A, 0x0C, 0x0D, 0x20,   // whitespace: NUL TAB LF FF CR SP
        0x28, 0x29, 0x3C, 0x3E, 0x5B, 0x5D,   // ( ) < > [ ]
        0x7B, 0x7D, 0x2F, 0x25,               // { } / %
    ]

    /// Raw (still-encoded) bytes of every JPEG XObject stream on a page. These
    /// carry the APP1/EXIF segments that PDFKit's page.string and the structural
    /// raw-byte pass do not surface (the bytes live inside the image stream).
    static func extractRawJPEGStreams(from cgPage: CGPDFPage) -> [Data] {
        guard let dict = cgPage.dictionary else { return [] }
        var resources: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources),
              let res = resources else { return [] }
        var xobjects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(res, "XObject", &xobjects),
              let xobj = xobjects else { return [] }
        var streams: [Data] = []
        CGPDFDictionaryApplyBlock(xobj, { _, value, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(value, .stream, &stream),
                  let s = stream else { return true }
            var format = CGPDFDataFormat.raw
            guard let data = CGPDFStreamCopyData(s, &format) else { return true }
            if format == .jpegEncoded { streams.append(data as Data) }  // EXIF is JPEG-only
            return true
        }, nil)
        return streams
    }

    /// Scan a raw JPEG byte stream's APP1/EXIF segment(s) for any automaton
    /// match. Each `FF E1` segment is length-prefixed (2 big-endian bytes,
    /// INCLUDING the length field); a segment beginning with the `Exif\0\0`
    /// magic has its payload searched. Read-only and WARN-only — tolerant of
    /// multi-APP1 and truncated segments (worst case: a missed warn).
    static func jpegEXIFContainsTerm(_ jpeg: Data, automaton: AhoCorasick) -> Bool {
        let bytes = [UInt8](jpeg)
        let exifMagic: [UInt8] = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]  // "Exif\0\0"
        var i = 0
        while i + 4 <= bytes.count {
            guard bytes[i] == 0xFF, bytes[i + 1] == 0xE1 else { i += 1; continue }
            let segLen = (Int(bytes[i + 2]) << 8) | Int(bytes[i + 3])  // includes the 2 length bytes
            let payloadStart = i + 4
            let payloadEnd = min(i + 2 + segLen, bytes.count)          // clamp: truncated-safe
            guard payloadStart < payloadEnd else { i += 2; continue }
            let payload = bytes[payloadStart..<payloadEnd]
            if payload.starts(with: exifMagic),
               !automaton.search(Data(payload)).isEmpty {
                return true
            }
            i = payloadEnd
        }
        return false
    }
}
