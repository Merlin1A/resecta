import Foundation
import PDFKit

// Moved from DocumentSearcher.swift (cd4d1afc); both legs now take each
// address copy's box by its place (`takePlaced`), not by its text alone, and
// box the part of a widened address its own box does not reach (`tails`).

extension DocumentSearcher {

    // MARK: - PII Scan

    /// Scan the document for PII patterns using PIIDetector.
    /// Text-layer first with OCR fallback, same as text search.
    /// Each PIIMatch is converted to a SearchResult with category and confidence.
    func searchPII(
        doc: PDFDocument,
        categories: Set<PIICategory>,
        options: SearchOptions,
        pageCount: Int,
        progress: @Sendable (Int, Int) -> Void,
        continuation: AsyncStream<SearchResult>.Continuation
    ) async {
        var totalYielded = 0
        // The uncorrected reading's additions and the results listed beside
        // the rest, each counted apart from the limit.
        var additionsYielded = 0, addedYielded = 0, withoutAccentsYielded = 0

        for pageIndex in 0..<pageCount {
            if Task.isCancelled || totalYielded >= Self.resultCap { break }
            // Per-page yield (mirrors searchRegex) so queued actor setters drain on each page boundary.
            await Task.yield()
            progress(pageIndex + 1, pageCount)

            guard let page = Self.walkPage(doc, pageIndex) else {
                Self.walkCoverageSink?(PageSearchCoverage(pageIndex: pageIndex, route: .unopenable))
                continue
            }
            let pageText = page.string ?? ""

            if !pageText.isEmpty && pageHasRichTextLayer(pageIndex) {
                // Text-layer path: PIIDetector on the extracted text, then NSRange → bounding rect via PDFKit selection.
                Self.walkCoverageSink?(PageSearchCoverage(pageIndex: pageIndex, route: .textLayer))
                var rawMatches = await afterInkFitRead(page, await piiDetector.detect(in: pageText, categories: categories))
                // Spatial address assembly on the text leg. The line
                // records come from `EmbeddedTextSource.make` — the SAME
                // provider the orchestrator's embedded fast path feeds
                // the assembler (word enumeration → per-word selection bounds
                // → y-bucketed lines, displayed-space normalized) —
                // so Search and the detection path see identical line
                // geometry for the same page; each line grown to its own
                // drawn glyphs (`addressLines(on:)`).
                var assembly = AddressAssembly()
                if categories.contains(.address),
                   let lines = addressLinesWithRanges(on: page) {
                    assembly = assembledAddressMatches(
                        lines: lines.lines, lineRanges: lines.ranges, haystack: pageText as NSString,
                        boxOf: { [self] in textLayerBox(for: $0, page: page)?.rect })
                    rawMatches.append(contentsOf: assembly.matches)
                }
                // The user's never-flag terms drop their own matches before
                // the overlap step: a match whose text equals a term is
                // dropped, and it never wins a group and takes the other
                // matches of that group with it.
                rawMatches = notNeverFlagged(rawMatches)
                // Cross-category overlap resolution before the threshold filter.
                let resolution = DetectionOrchestrator.resolveOverlaps(rawMatches)
                if !resolution.suppressedCountByCategory.isEmpty {
                    overlapSink?(resolution.suppressedCountByCategory)
                }
                // Never-flag again on the survivors (a term's own matches
                // were dropped above), still BEFORE the threshold filter
                // so suppressed matches don't compete in the threshold vote
                // (user always wins). V1 flat-N1 passes
                // `doctype: nil`; the parameter is reserved for V1.1+.
                let merged = userTermsIndex?.merge(
                    into: resolution.surviving, doctype: nil
                ) ?? resolution.surviving
                // Site-B parity: partition, gate, compose, re-sort — the
                // text feature source is `pageText` (in scope).
                let matches = gateAndCompose(merged, pageText: pageText)
                // What these two left off the list though no listed match
                // holds it, beside the listed ones and boxed from the same
                // places: it counts apart, and the hybrid merge is not told of it.
                let every = candidates(rawMatches, assembly)
                let left = matchesLeftOut(of: matches, among: every, assembly: assembly, pageText: pageText)
                let unlisted = Self.heldByNoListedRow(every, listed: matches)
                var pageRects: [CGRect] = []
                var pageWords: [(rect: CGRect, words: String)] = []
                for (match, isAdded) in Self.inPageOrder(matches, beside: left) {
                    if Task.isCancelled || totalYielded >= Self.resultCap { break }
                    if isAdded, addedYielded >= Self.resultCap { continue }
                    let inside = matchesTakenIn(
                        by: match, isAdded: isAdded, of: rawMatches, unlisted: unlisted, assembly: assembly, pageText: pageText)

                    // An assembled spatial survivor uses the stored
                    // union rect: its range is either the sentinel (no
                    // selection exists) or the located anchor text (whose
                    // selection would cover only part of the block). Every
                    // other match keeps PDFKit selection geometry unchanged.
                    // A survivor the overlap step widened past its own
                    // place also boxes the rest of its range (`tails`).
                    let found: TextLayerBox?
                    var tails: [NSRange] = []
                    // The words in the box: each tail has its own.
                    var words = match.text
                    if let taken = assembly.takePlaced(for: match, isAdded: isAdded) {
                        found = taken.box
                        tails = Self.tails(of: match.range, outside: taken.places, in: pageText as NSString)
                    } else if let spatialBox = match.kind == .address && !isAdded ? assembly.spatialRectByText[match.text] : nil {
                        found = spatialBox
                    } else {
                        found = textLayerBox(for: match.range, page: page)
                        if match.range.length > 0 { words = (pageText as NSString).substring(with: match.range) }
                    }
                    // Sentinel-ranged assembly (zero length): the joined
                    // block is its own context, so the window is the whole
                    // text. Regex/detector matches always carry a non-empty
                    // range and take the canonical context window.
                    let window = match.range.length > 0
                        ? contextSnippet(text: pageText, matchNSRange: match.range)
                        : ContextWindow(snippet: match.text, matchRange: 0..<match.text.count)
                    guard let box = found else {
                        // Found, but no box: listed with its page, never dropped.
                        continuation.yield(.unboxed(
                            pageIndex: pageIndex, matchedText: match.text,
                            contextSnippet: window.snippet, source: .textLayer,
                            term: match.category?.rawValue ?? "PII",
                            piiCategory: match.category, piiConfidence: match.confidence,
                            rationale: match.rationale, matchRangeInSnippet: window.matchRange,
                            liesOffVisiblePage: match.range.length > 0 && liesOffVisiblePage(match.range, page: page)).addedBeside(isAdded))
                        if isAdded { addedYielded += 1 } else { totalYielded += 1 }
                        continue
                    }

                    if !isAdded { pageRects.append(box.mergeIdentity) }
                    pageWords.append((box.mergeIdentity, words))
                    continuation.yield(SearchResult(
                        pageIndex: pageIndex,
                        normalizedRect: box.rect,
                        matchedText: match.text,
                        contextSnippet: window.snippet,
                        source: .textLayer,
                        term: match.category?.rawValue ?? "PII",
                        piiCategory: match.category,
                        piiConfidence: match.confidence,
                        rationale: match.rationale,
                        matchRangeInSnippet: window.matchRange, textLayerRect: box.textLayerRect, inkFitDegraded: box.degraded
                    ).identified(by: box.identity).carrying(box.characters).addedBeside(isAdded)
                        .takingIn(Self.takenIn(inside, tails: tails)))
                    if isAdded { addedYielded += 1 } else { totalYielded += 1 }

                    for tail in tails {
                        if Task.isCancelled || totalYielded >= Self.maxResults { break }
                        let tailText = (pageText as NSString).substring(with: tail)
                        if userTermsIndex?.underlyingMatcher.shouldSuppress(tailText) != nil { continue }
                        let tailWindow = contextSnippet(text: pageText, matchNSRange: tail)
                        guard let box = textLayerBox(for: tail, page: page) else {
                            continuation.yield(.unboxed(
                                pageIndex: pageIndex, matchedText: tailText,
                                contextSnippet: tailWindow.snippet, source: .textLayer,
                                term: match.category?.rawValue ?? "PII",
                                piiCategory: match.category, piiConfidence: match.confidence,
                                rationale: match.rationale, matchRangeInSnippet: tailWindow.matchRange,
                                liesOffVisiblePage: liesOffVisiblePage(tail, page: page)).addedBeside(isAdded))
                            if isAdded { addedYielded += 1 } else { totalYielded += 1 }
                            continue
                        }
                        if !isAdded { pageRects.append(box.mergeIdentity) }
                        pageWords.append((box.mergeIdentity, (pageText as NSString).substring(with: tail)))
                        continuation.yield(SearchResult(
                            pageIndex: pageIndex,
                            normalizedRect: box.rect,
                            matchedText: tailText,
                            contextSnippet: tailWindow.snippet,
                            source: .textLayer,
                            term: match.category?.rawValue ?? "PII",
                            piiCategory: match.category,
                            piiConfidence: match.confidence,
                            rationale: match.rationale,
                            matchRangeInSnippet: tailWindow.matchRange, textLayerRect: box.textLayerRect, inkFitDegraded: box.degraded
                        ).identified(by: box.identity).carrying(box.characters).addedBeside(isAdded)
                            .takingIn(Self.takenIn(inside, tails: tails, tail: tail)))
                        if isAdded { addedYielded += 1 } else { totalYielded += 1 }
                    }
                }

                // Always-flag synthetic hits. Emitted after detector
                // survivors; downstream `applySearchResults` 80% overlap
                // dedup collapses any collision with a detector-emitted
                // hit at the same range. This path stays verbatim —
                // by-design post-threshold so synthetic matches always
                // emit regardless of the detector's score for the same text.
                if let matcher = userTermsIndex?.underlyingMatcher, !matcher.alwaysFlag.isEmpty {
                    let alwaysFlagResult = matcher.alwaysFlagHits(
                        in: pageText,
                        timeoutOverride: regexTimeoutOverride
                    )
                    for hit in alwaysFlagResult.hits {
                        if Task.isCancelled || totalYielded >= Self.resultCap { break }
                        let ns = pageText as NSString
                        let matchedText = ns.substring(with: hit.range)
                        let window = contextSnippet(
                            text: pageText, matchNSRange: hit.range
                        )
                        guard let box = textLayerBox(for: hit.range, page: page) else {
                            // Found, but no box: listed with its page, never dropped.
                            continuation.yield(.unboxed(
                                pageIndex: pageIndex, matchedText: matchedText,
                                contextSnippet: window.snippet, source: .textLayer, term: "Custom",
                                rationale: MatchRationale.Builder(
                                    ruleID: "user.alwaysFlag", preThresholdScore: 1.0,
                                    signals: [.userAlwaysFlag(pattern: hit.pattern)]
                                ).build(finalScore: 1.0),
                                matchRangeInSnippet: window.matchRange,
                                liesOffVisiblePage: liesOffVisiblePage(hit.range, page: page)))
                            totalYielded += 1
                            continue
                        }
                        pageRects.append(box.mergeIdentity)
                        pageWords.append((box.mergeIdentity, matchedText))
                        continuation.yield(SearchResult(
                            pageIndex: pageIndex,
                            normalizedRect: box.rect,
                            matchedText: matchedText,
                            contextSnippet: window.snippet,
                            source: .textLayer,
                            term: "Custom",
                            piiCategory: nil,
                            piiConfidence: nil,
                            rationale: MatchRationale.Builder(
                                ruleID: "user.alwaysFlag", preThresholdScore: 1.0,
                                signals: [.userAlwaysFlag(pattern: hit.pattern)]
                            ).build(finalScore: 1.0),
                            matchRangeInSnippet: window.matchRange, textLayerRect: box.textLayerRect, inkFitDegraded: box.degraded
                        ).identified(by: box.identity).carrying(box.characters))
                        totalYielded += 1
                    }
                    // Surface per-(page, pattern) timeouts so the
                    // app layer can enqueue the custom-terms-skip toast.
                    if let sink = userTermsTimeoutSink {
                        for pattern in alwaysFlagResult.timedOutPatterns {
                            sink(pageIndex, pattern)
                        }
                    }
                }
                var read = RecognisedScan()
                let ocrResults = await hybridOCRLeg(page: page, pageIndex: pageIndex, textLayerRects: pageRects, includeOCR: options.includeOCR) {
                    read = await self.scanPagePIIViaOCR(
                        page: page, pageIndex: pageIndex, categories: categories, besideTextLayer: true)
                    return read.results
                }
                emitCappedScan(
                    Self.addingWithoutAccents(
                        read.withoutAccents, to: Self.withWordsNotHeld(ocrResults, of: read, by: pageWords), typed: pageWords),
                    into: continuation, total: &totalYielded, additions: &additionsYielded, added: &addedYielded,
                    withoutAccents: &withoutAccentsYielded)
            } else if options.includeOCR {
                // OCR fallback: render page, OCR, then run PIIDetector on OCR text.
                let ocrResults = await scanPagePIIViaOCR(
                    page: page, pageIndex: pageIndex,
                    categories: categories
                ).listed
                emitCappedScan(ocrResults, into: continuation, total: &totalYielded, additions: &additionsYielded, added: &addedYielded,
                               withoutAccents: &withoutAccentsYielded)
            } else if !pageHasRichTextLayer(pageIndex) {
                // Scanned region (`.sparse`/`.none`) with OCR
                // disabled: PII in the scanned body was not analyzed.
                scannedRegionNotAnalyzedSink?(pageIndex)
            }
        }

        continuation.finish()
    }

    /// H1.2 document-harness seam -- force the OCR leg on a page regardless of
    /// its text-layer status. The product routes rich pages down the text path,
    /// so the harness's forced-OCR measurement (rotated / born-digital pages)
    /// needs a direct entry to the same private OCR body the product runs on
    /// `.sparse`/`.none` pages. Observation-only, no new behavior; internal for
    /// `@testable` reach, mirroring `_testComposeSiteB` (DEBUG-only like it —
    /// the harness runs Debug builds).
    #if DEBUG
    func _testScanPagePIIViaOCR(
        page: SendablePDFPage,
        pageIndex: Int,
        categories: Set<PIICategory>
    ) async -> [SearchResult] {
        await scanPagePIIViaOCR(page: page.page, pageIndex: pageIndex, categories: categories).listed
    }
    #endif

    /// `besideTextLayer`: the page's typed text is scanned as well, and a
    /// result that repeats one of its is dropped afterwards. The rest of that
    /// result's line then counts as covered by nothing (`wholeLines`).
    private func scanPagePIIViaOCR(
        page: PDFPage,
        pageIndex: Int,
        categories: Set<PIICategory>,
        besideTextLayer: Bool = false
    ) async -> RecognisedScan {
        // Render and OCR the page (reuses OCR cache)
        let textLines = await ocrLines(for: page, pageIndex: pageIndex)
        guard !textLines.isEmpty else { return RecognisedScan() }

        // PII detection reads the normalized parallel cache, not verbatim
        // Vision output. On miss, run OCRTextNormalizer per line and record
        // UTF-16 offsets (the detector's NSRange unit) into the concatenation.
        let normalizedPage: NormalizedOCRPage
        if let cached = ocrPageCache.normalizedPage(for: pageIndex) {
            normalizedPage = cached
        } else {
            normalizedPage = normalizedOCRPage(textLines)
            ocrPageCache.setNormalizedPage(normalizedPage, for: pageIndex)
        }
        let accurate = await piiOCRMatchesBothReadings(
            lines: textLines, correctedPage: normalizedPage, page: page, pageIndex: pageIndex,
            categories: categories, reportsToSinks: true, coversWholeLines: !besideTextLayer)
        let lines = besideTextLayer ? [] : Self.lineRanges(normalizedPage)
        // iOS 27: the same scan over the page's fast read, merged
        // (`mergedReadings`); its overlap counts and pattern timeouts are not
        // reported twice.
        guard Self.readsFastOCRBeside, let fast = ocrPageCache.fastLines(for: pageIndex), !fast.isEmpty else {
            return Self.recognisedScan(corrected: accurate.corrected, uncorrected: accurate.uncorrected, fast: [], lines: lines)
        }
        let fastPage: NormalizedOCRPage
        if let cached = ocrPageCache.fastNormalizedPage(for: pageIndex) {
            fastPage = cached
        } else {
            fastPage = normalizedOCRPage(fast)
            ocrPageCache.setFastNormalizedPage(fastPage, for: pageIndex)
        }
        let fastCorrected = await piiOCRMatches(
            normalizedPage: fastPage, page: page, pageIndex: pageIndex,
            categories: categories, reportsToSinks: false, coversWholeLines: !besideTextLayer)
        return Self.recognisedScan(corrected: accurate.corrected, uncorrected: accurate.uncorrected, fast: fastCorrected, lines: lines)
    }

    /// The PII Scan over the accurate recognition, read twice: through the confusable
    /// correction (the reading Scan has always used, and the only one that
    /// reports to the sinks), and as Vision read it. The correction can turn
    /// a number written only in 0, 1, 5 and 8 into letters ("515-555-0181"
    /// reads "SIS-SSS-OIBI"), so no detector sees it. Every result of the
    /// corrected reading stays as it is; a result of the uncorrected reading
    /// is added only where they do not hold it (`mergedReadings`), and
    /// carries the text Vision read. When the correction changed no line, the
    /// second reading would list the same results, and is not run.
    private func piiOCRMatchesBothReadings(
        lines: [OCREngine.TextLine],
        correctedPage: NormalizedOCRPage,
        page: PDFPage,
        pageIndex: Int,
        categories: Set<PIICategory>,
        reportsToSinks: Bool,
        coversWholeLines: Bool
    ) async -> (corrected: [OCRScanHit], uncorrected: [OCRScanHit]) {
        let corrected = await piiOCRMatches(
            normalizedPage: correctedPage, page: page, pageIndex: pageIndex,
            categories: categories, reportsToSinks: reportsToSinks, coversWholeLines: coversWholeLines)
        guard readsUncorrectedOCRLine,
              let rawPage = Self.uncorrectedOCRPage(lines, alongside: correctedPage) else {
            return (corrected, [])
        }
        let raw = await piiOCRMatches(
            normalizedPage: rawPage, page: page, pageIndex: pageIndex,
            categories: categories, reportsToSinks: false, coversWholeLines: coversWholeLines)
        return (corrected, raw)
    }

    /// One recognition's lines through OCRTextNormalizer, joined with "\n",
    /// with each line's UTF-16 offset (the detector's NSRange unit).
    private func normalizedOCRPage(_ textLines: [OCREngine.TextLine]) -> NormalizedOCRPage {
        var concat = ""
        var entries: [NormalizedLineEntry] = []
        entries.reserveCapacity(textLines.count)
        for line in textLines {
            let normalized = ocrNormalizer.normalize(line.text)
            entries.append(NormalizedLineEntry(
                start: concat.utf16.count,
                normalizedText: normalized,
                normalizedRect: line.normalizedRect,
                confidence: line.confidence
            ))
            concat += normalized + "\n"
        }
        return NormalizedOCRPage(concatenated: concat, entries: entries)
    }

    /// Each line's characters in the page's joined text.
    nonisolated static func lineRanges(_ page: NormalizedOCRPage) -> [NSRange] {
        page.entries.map { NSRange(location: $0.start, length: $0.normalizedText.utf16.count) }
    }

    /// The PII Scan over one recognition of a scanned page.
    private func piiOCRMatches(
        normalizedPage: NormalizedOCRPage,
        page: PDFPage,
        pageIndex: Int,
        categories: Set<PIICategory>,
        reportsToSinks: Bool,
        coversWholeLines: Bool
    ) async -> [OCRScanHit] {
        let concatenated = normalizedPage.concatenated
        let lineOffsets = normalizedPage.entries

        var rawMatches = await piiDetector.detect(in: concatenated, categories: categories)
        // Spatial address assembly on the OCR leg, over the SAME
        // normalized per-line records the detector text was built from (the
        // assembler header's long-documented Search-leg rewire). Injected
        // before resolveOverlaps, mirroring the text leg; the haystack is
        // the normalized concatenation so a located
        // range stays consistent with `lineOffsets`.
        var assembly = AddressAssembly()
        if categories.contains(.address) {
            let assemblerLines = lineOffsets.map { entry in
                OCREngine.TextLine(
                    text: entry.normalizedText,
                    normalizedRect: entry.normalizedRect,
                    confidence: entry.confidence
                )
            }
            let boxLines = Self.boxLookupLines(lineOffsets)
            assembly = assembledAddressMatches(
                lines: assemblerLines,
                lineRanges: Self.lineRanges(normalizedPage).map { [$0] },
                haystack: concatenated as NSString,
                boxOf: { [self] in ocrUnionRect(forUTF16Range: $0, lineOffsets: boxLines, page: page)?.rect })
            rawMatches.append(contentsOf: assembly.matches)
        }
        if coversWholeLines { assembly.wholeLines = Self.lineRanges(normalizedPage) }
        // Never-flag before the overlap step, as on the text leg: a
        // match whose text equals a term is dropped, and it never wins a
        // group and takes the other matches of that group with it.
        rawMatches = notNeverFlagged(rawMatches)
        // The overlap resolver runs on the OCR path too. Resolver is a
        // pure static function on DetectionOrchestrator.
        let resolution = DetectionOrchestrator.resolveOverlaps(rawMatches)
        if reportsToSinks, !resolution.suppressedCountByCategory.isEmpty {
            overlapSink?(resolution.suppressedCountByCategory)
        }
        // Site-B parity on the OCR path too (an un-routed site would leak
        // raw-gated FP for the scored families): the OCR feature text is
        // `concatenated` (the normalized page text the detector ran on),
        // NOT a `pageText` variable.
        let matches = gateAndCompose(resolution.surviving, pageText: concatenated, reportsToSinks: reportsToSinks)
        // What these two left off the list, as on the text leg.
        let every = candidates(rawMatches, assembly)
        let left = matchesLeftOut(of: matches, among: every, assembly: assembly, pageText: concatenated)
        let unlisted = Self.heldByNoListedRow(every, listed: matches)
        var results: [OCRScanHit] = []
        let lines = Self.lineRanges(normalizedPage)

        // Spatial mapping shared between detector matches and
        // synthetic always-flag hits. Returns nil when no OCR line covers
        // the range, mirroring the existing `continue` behavior.
        func mapToOCR(
            _ range: NSRange
        ) -> (rect: CGRect, window: ContextWindow, ocrConfidence: Float)? {
            guard let (paddedRect, overlappingLines) = ocrUnionRect(
                forUTF16Range: range, lineOffsets: Self.boxLookupLines(lineOffsets), page: page
            ) else { return nil }

            // The canonical context window over the
            // normalized concatenation the detector matched in — the same
            // centered, word-trimmed, ellipsized shape as the text leg,
            // with the match located inside it.
            let window = contextSnippet(text: concatenated, matchNSRange: range)

            let ocrConfidence = overlappingLines.map(\.confidence).min() ?? 1.0
            return (paddedRect, window, ocrConfidence)
        }

        // Geometry for assembled spatial survivors: the stored union
        // rect wins over character-range mapping (mirror of the text leg's
        // rect override). When the assembled text is not present verbatim in
        // the concatenation (sentinel range → `mapToOCR` has no overlapping
        // lines), the snippet is the assembled text and the confidence is the
        // minimum over the lines the union rect covers. Non-address matches
        // flow through `mapToOCR` unchanged.
        // The parts of the current match's range its own box does not reach
        // (`tails`), set by `resolvedMapping`.
        var tails: [NSRange] = []
        func resolvedMapping(
            for match: PIIDetector.PIIMatch, isAdded: Bool
        ) -> (rect: CGRect, window: ContextWindow, ocrConfidence: Float)? {
            tails = []
            let taken = assembly.takePlaced(for: match, isAdded: isAdded)
            if let taken { tails = Self.tails(of: match.range, outside: taken.places, in: concatenated as NSString) }
            guard let spatialRect =
                (match.kind == .address
                    ? (taken?.box ?? (isAdded ? nil : assembly.spatialRectByText[match.text]))?.rect : nil) else {
                return mapToOCR(match.range)
            }
            if let mapped = mapToOCR(match.range) {
                return (spatialRect, mapped.window, mapped.ocrConfidence)
            }
            let coveredConfidence = lineOffsets
                .filter { $0.normalizedRect.intersects(spatialRect) }
                .map(\.confidence)
                .min()
            return (
                spatialRect,
                ContextWindow(snippet: match.text, matchRange: 0..<match.text.count),
                coveredConfidence ?? 1.0
            )
        }

        for (match, isAdded) in Self.inPageOrder(matches, beside: left) {
            let first = results.count
            let inside = matchesTakenIn(
                by: match, isAdded: isAdded, of: rawMatches, unlisted: unlisted, assembly: assembly, pageText: concatenated)
            defer {
                for index in first..<results.count {
                    let own = results[index].range
                    results[index].result.isAddedBeside = isAdded
                    results[index].result.takenIn = Self.takenIn(inside, tails: tails, tail: index == first ? nil : own)
                    let characters = own == match.range ? assembly.characters(of: match, isAdded: isAdded) : IndexSet(own)
                    // In a box that is not its own range's, its text is.
                    results[index].words = own.length > 0 && characters == IndexSet(own)
                        ? (concatenated as NSString).substring(with: own) : match.text
                    results[index].characters = Self.lettersAndDigits(characters, in: concatenated as NSString)
                    results[index].copies = Self.copies(
                        of: results[index].words, in: Self.wholeLines(lines, touchedBy: characters), of: concatenated as NSString)
                }
            }
            // Never-flag again on the survivors: the terms' own matches
            // were dropped before the overlap step, as on the text leg.
            if userTermsIndex?.underlyingMatcher.shouldSuppress(match.text) != nil { continue }

            guard let mapped = resolvedMapping(for: match, isAdded: isAdded) else {
                // Found, but no recognised line to place it on: listed with
                // its page, never dropped.
                let window = match.range.length > 0
                    ? contextSnippet(text: concatenated, matchNSRange: match.range)
                    : ContextWindow(snippet: match.text, matchRange: 0..<match.text.count)
                results.append(OCRScanHit(result: .unboxed(
                    pageIndex: pageIndex, matchedText: match.text,
                    contextSnippet: window.snippet, source: .ocr(confidence: 1.0),
                    term: match.category?.rawValue ?? "PII",
                    piiCategory: match.category, piiConfidence: match.confidence,
                    rationale: match.rationale, matchRangeInSnippet: window.matchRange), range: match.range))
                continue
            }

            // Fold OCR confidence into the rationale so power users can
            // see the OCR contribution alongside detector evidence.
            let rationale = match.rationale?.appending(
                .ocrConfidence(value: Double(mapped.ocrConfidence)))

            results.append(OCRScanHit(result: SearchResult(
                pageIndex: pageIndex,
                normalizedRect: mapped.rect,
                matchedText: match.text,
                contextSnippet: mapped.window.snippet,
                source: .ocr(confidence: mapped.ocrConfidence),
                term: match.category?.rawValue ?? "PII",
                piiCategory: match.category,
                piiConfidence: match.confidence,
                rationale: rationale,
                matchRangeInSnippet: mapped.window.matchRange
            ), range: match.range))

            for tail in tails {
                let tailText = (concatenated as NSString).substring(with: tail)
                if userTermsIndex?.underlyingMatcher.shouldSuppress(tailText) != nil { continue }
                guard let tailMapped = mapToOCR(tail) else {
                    let window = contextSnippet(text: concatenated, matchNSRange: tail)
                    results.append(OCRScanHit(result: .unboxed(
                        pageIndex: pageIndex, matchedText: tailText,
                        contextSnippet: window.snippet, source: .ocr(confidence: 1.0),
                        term: match.category?.rawValue ?? "PII",
                        piiCategory: match.category, piiConfidence: match.confidence,
                        rationale: match.rationale, matchRangeInSnippet: window.matchRange), range: tail))
                    continue
                }
                results.append(OCRScanHit(result: SearchResult(
                    pageIndex: pageIndex,
                    normalizedRect: tailMapped.rect,
                    matchedText: tailText,
                    contextSnippet: tailMapped.window.snippet,
                    source: .ocr(confidence: tailMapped.ocrConfidence),
                    term: match.category?.rawValue ?? "PII",
                    piiCategory: match.category,
                    piiConfidence: match.confidence,
                    rationale: match.rationale?.appending(.ocrConfidence(value: Double(tailMapped.ocrConfidence))),
                    matchRangeInSnippet: tailMapped.window.matchRange
                ), range: tail))
            }
        }

        // Always-flag synthetic OCR hits. Matched against the
        // normalized concatenation (same text the detector saw) so range
        // math stays consistent with lineOffsets. The page is recognised, so
        // a term is looked for without its accents too; one found only so is
        // marked, and goes beside the rest (`recognisedScan`).
        if let matcher = userTermsIndex?.underlyingMatcher, !matcher.alwaysFlag.isEmpty {
            let alwaysFlagResult = matcher.alwaysFlagHits(
                in: concatenated, recognised: true,
                timeoutOverride: regexTimeoutOverride
            )
            for hit in alwaysFlagResult.hits {
                defer {
                    if hit.isWithoutAccents, let last = results.indices.last {
                        results[last].result = results[last].result.foundWithoutAccents()
                    }
                }
                let ns = concatenated as NSString
                let matchedText = ns.substring(with: hit.range)
                guard let mapped = mapToOCR(hit.range) else {
                    // Found, but no recognised line to place it on: listed.
                    let window = contextSnippet(text: concatenated, matchNSRange: hit.range)
                    results.append(OCRScanHit(result: .unboxed(
                        pageIndex: pageIndex, matchedText: matchedText,
                        contextSnippet: window.snippet, source: .ocr(confidence: 1.0), term: "Custom",
                        rationale: MatchRationale.Builder(
                            ruleID: "user.alwaysFlag", preThresholdScore: 1.0,
                            signals: [.userAlwaysFlag(pattern: hit.pattern)]
                        ).build(finalScore: 1.0),
                        matchRangeInSnippet: window.matchRange), range: hit.range))
                    continue
                }
                results.append(OCRScanHit(result: SearchResult(
                    pageIndex: pageIndex,
                    normalizedRect: mapped.rect,
                    matchedText: matchedText,
                    contextSnippet: mapped.window.snippet,
                    source: .ocr(confidence: mapped.ocrConfidence),
                    term: "Custom",
                    piiCategory: nil,
                    piiConfidence: nil,
                    rationale: MatchRationale.Builder(
                        ruleID: "user.alwaysFlag", preThresholdScore: 1.0,
                        signals: [
                            .userAlwaysFlag(pattern: hit.pattern),
                            .ocrConfidence(value: Double(mapped.ocrConfidence)),
                        ]
                    ).build(finalScore: 1.0),
                    matchRangeInSnippet: mapped.window.matchRange
                ), range: hit.range))
            }
            // Surface per-(page, pattern) timeouts so the app
            // layer can enqueue the custom-terms-skip toast. Same
            // sink as the text-layer branch above so the toast fires
            // regardless of which path produced the page's text.
            if reportsToSinks, let sink = userTermsTimeoutSink {
                for pattern in alwaysFlagResult.timedOutPatterns {
                    sink(pageIndex, pattern)
                }
            }
        }

        return results
    }
}
