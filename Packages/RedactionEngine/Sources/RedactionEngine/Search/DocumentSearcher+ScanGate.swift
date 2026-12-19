import Foundation
import PDFKit

// Moved from DocumentSearcher.swift (cd4d1afc); the address placing and
// boxing have changed since (each copy placed and boxed by its own lines).

extension DocumentSearcher {

    // MARK: - Spatial address assembly (both PII-scan legs)

    /// Run spatial address assembly over per-line records and convert
    /// each `Assembled` into a `PIIDetector.PIIMatch`; callers append
    /// the matches
    /// BEFORE `resolveOverlaps` so assembled candidates participate in overlap
    /// dedup and threshold gating exactly like the regex-arm matches (address
    /// is a non-scored family, so an assembled candidate rides the same raw
    /// `applying(thresholdVector:)` gate as the flat arms). Overlap resolution
    /// uses character ranges; an assembled candidate carries no range of its
    /// own, so the haystack is searched for the assembled text — a sentinel
    /// range past the end stands in when the text is not present verbatim
    /// (multi-line assemblies join with ", ", so the sentinel is the common
    /// case). Each address is placed at the occurrence of its text whose own
    /// box (`boxOf`, the leg's range-to-box reader) meets the address's union
    /// box, and at the sentinel when none meets: never at another copy's
    /// occurrence, where the overlap step would fold it into that copy. Each
    /// address's union box is kept by its place (`boxesByPlace`, text and
    /// range, a list where copies share the sentinel), so two copies of one
    /// address are each boxed on their own lines; `spatialRectByText` keeps
    /// the first copy's box by text alone, for a match no place names.
    /// `lineRanges` has each line's characters in the haystack: an address
    /// with no range of its own is compared by those of its lines.
    func assembledAddressMatches(
        lines: [OCREngine.TextLine],
        lineRanges: [[NSRange]],
        haystack: NSString,
        boxOf: (NSRange) -> CGRect?
    ) -> AddressAssembly {
        var assembly = AddressAssembly()
        for address in addressAssembler.assemble(lines: lines) {
            let box = TextLayerBox(rect: address.unionRect, textLayerRect: address.textLayerUnionRect, degraded: address.inkFitDegraded,
                                   identity: address.identityUnionRect)
            let matchRange = Self.place(address.text, meeting: address.unionRect, in: haystack, boxOf: boxOf)
            let place = AddressPlace(text: address.text, range: matchRange)
            func match(_ confidence: Double) -> PIIDetector.PIIMatch {
                var match = PIIDetector.PIIMatch(text: address.text, range: matchRange, kind: .address, confidence: confidence)
                match.block = assembly.blocks.count
                return match
            }
            if let before = address.confidenceBefore {
                assembly.matches.append(match(before))
                assembly.boxesByPlace[place, default: []].append(box)
                if assembly.spatialRectByText[address.text] == nil { assembly.spatialRectByText[address.text] = box }
            }
            if address.listedBeside, address.confidence > address.confidenceBefore ?? -1 { assembly.matchesBeside.append(match(address.confidence)) }
            if let some = address.confidenceOnSomeLaunches { assembly.matchesOfSomeLaunches.append(match(some)) }
            assembly.boxesBeside[place, default: []].append(box)
            let ranges = matchRange.length > 0 ? [matchRange]
                : address.lineIndexes.flatMap { $0 < lineRanges.count ? lineRanges[$0] : [] }
            if address.withoutLinesAbove { assembly.withoutLinesAbove.insert(assembly.blocks.count) }
            assembly.blocks.append((box, ranges.reduce(into: IndexSet()) { $0.formUnion(IndexSet($1)) }))
        }
        return assembly
    }

    /// A page's assembled addresses (`assembledAddressMatches`).
    struct AddressAssembly {
        /// The addresses 1.4.0 lists, each at the score 1.4.0 gave it.
        var matches: [PIIDetector.PIIMatch] = []
        /// Those it leaves off the page, and those now scored higher: only
        /// ever listed beside the others (`matchesLeftOut`).
        var matchesBeside: [PIIDetector.PIIMatch] = []
        /// Those 1.4.0 listed on some launches and not on others, at the
        /// score they had there (`candidates`).
        var matchesOfSomeLaunches: [PIIDetector.PIIMatch] = []
        var spatialRectByText: [String: TextLayerBox] = [:]
        var boxesByPlace: [AddressPlace: [TextLayerBox]] = [:]
        /// Every address's box by its place, for the matches listed beside
        /// the others: taking a box for one list leaves the other's.
        var boxesBeside: [AddressPlace: [TextLayerBox]] = [:]
        /// The lines, by their characters in the text, of a page read only by
        /// recognition: a row there covers every line it touches whole. Empty
        /// where typed text is listed, also for the picture beside it.
        var wholeLines: [NSRange] = []
        /// Each address's box, and its characters in the text it is placed in.
        var blocks: [(box: TextLayerBox, characters: IndexSet)] = []
        /// The blocks listed beside 1.4.0's without the lines above their
        /// address (`AddressSpatialAssembler.Assembled.withoutLinesAbove`), by
        /// their index in `blocks`.
        var withoutLinesAbove = IndexSet()

        /// `takePlaced` for a listed address, from its own list's boxes; one
        /// with no range beside the others has its own box.
        mutating func takePlaced(for match: PIIDetector.PIIMatch, isAdded: Bool) -> (box: TextLayerBox, places: [NSRange])? {
            guard match.kind == .address else { return nil }
            guard isAdded else { return DocumentSearcher.takePlaced(for: match, from: &boxesByPlace) }
            if match.range.length == 0, let block = match.block { return (blocks[block].box, [match.range]) }
            return DocumentSearcher.takePlaced(for: match, from: &boxesBeside)
        }

        /// The characters a match's box covers: those of its range, or of its
        /// lines where it is an address with no range. A listed address with
        /// no box kept at its place has the box of the first address of its
        /// text (`spatialRectByText`), so it holds that one's characters and
        /// none of its own.
        func characters(of match: PIIDetector.PIIMatch, isAdded: Bool = false) -> IndexSet {
            var match = match
            if match.kind == .address, match.range.length > 0, !isAdded, !hasBoxAtPlace(match),
               let first = matches.first(where: { $0.text == match.text }) { match = first }
            return match.range.length > 0 ? IndexSet(match.range) : match.block.map { blocks[$0].characters } ?? []
        }

        /// Whether a box is kept at the match's place or inside it (`takePlaced`).
        private func hasBoxAtPlace(_ match: PIIDetector.PIIMatch) -> Bool {
            boxesByPlace.keys.contains {
                $0.text == match.text && $0.length > 0 && $0.location >= match.range.location
                    && $0.location + $0.length <= NSMaxRange(match.range)
            }
        }
    }

    /// Where an assembled address's box is kept: its text and the range it
    /// was placed at.
    struct AddressPlace: Hashable, Sendable {
        let text: String
        let location: Int
        let length: Int
        init(text: String, range: NSRange) {
            self.text = text
            location = range.location
            length = range.length
        }
    }

    /// The occurrence of `text` in `haystack` whose own box meets `union`,
    /// else the sentinel past the end.
    nonisolated static func place(_ text: String, meeting union: CGRect, in haystack: NSString,
                                  boxOf: (NSRange) -> CGRect?) -> NSRange {
        let end = haystack.length
        var from = 0
        while from < end {
            let found = haystack.range(of: text, options: [], range: NSRange(location: from, length: end - from))
            guard found.location != NSNotFound else { break }
            if let box = boxOf(found), box.intersects(union) { return found }
            from = found.location + 1
        }
        return NSRange(location: end, length: 0)
    }

    /// The boxes kept at a surviving address match's place. At a real place
    /// every box kept there is taken, united: copies placed at one
    /// occurrence (`place`: each meets its box) have one survivor, which
    /// stands for them all. At the stand-in past the text's end the next
    /// box is taken, so that copies placed there each get their own. A survivor the
    /// overlap step widened (`resolveOverlaps`, `withRange`: the text kept,
    /// the range grown to its group's span) is no longer at its own place
    /// but still contains it, so where no box is kept at its exact range it
    /// takes every box kept for its text at a place inside that range, never
    /// a sentinel's, united. Nil where none is kept.
    nonisolated static func takeBox(for match: PIIDetector.PIIMatch,
                                    from boxes: inout [AddressPlace: [TextLayerBox]]) -> TextLayerBox? {
        takePlaced(for: match, from: &boxes)?.box
    }

    /// `takeBox`, with the places the box was kept at: the match's own
    /// range, or the places inside the range the overlap step widened it to.
    nonisolated static func takePlaced(for match: PIIDetector.PIIMatch,
                                       from boxes: inout [AddressPlace: [TextLayerBox]]) -> (box: TextLayerBox, places: [NSRange])? {
        let key = AddressPlace(text: match.text, range: match.range)
        if var kept = boxes[key], !kept.isEmpty {
            if key.length > 0 {
                boxes[key] = []
                return united(kept).map { ($0, [match.range]) }
            }
            let box = kept.removeFirst()
            boxes[key] = kept
            return (box, [match.range])
        }
        let start = match.range.location, end = NSMaxRange(match.range)
        let inside = boxes.keys
            .filter { $0.text == match.text && $0.length > 0 && $0.location >= start && $0.location + $0.length <= end }
            .sorted { $0.location < $1.location }
        var taken: [TextLayerBox] = []
        for place in inside {
            taken += boxes[place] ?? []
            boxes[place] = []
        }
        return united(taken).map { ($0, inside.map { NSRange(location: $0.location, length: $0.length) }) }
    }

    /// The parts of a survivor's range outside the places its box was kept
    /// at, each trimmed of white space and left out when nothing else is in
    /// it: the text the overlap step widened the survivor over
    /// (`resolveOverlaps`: a loser's part outside the winner), which the
    /// address's own box does not reach. Each is boxed by its own range.
    nonisolated static func tails(of range: NSRange, outside places: [NSRange], in text: NSString) -> [NSRange] {
        var parts: [NSRange] = []
        var from = range.location
        for place in places.sorted(by: { $0.location < $1.location }) {
            if place.location > from { parts.append(NSRange(location: from, length: place.location - from)) }
            from = max(from, NSMaxRange(place))
        }
        if NSMaxRange(range) > from { parts.append(NSRange(location: from, length: NSMaxRange(range) - from)) }
        let kept = CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters).inverted
        return parts.compactMap { part in
            let first = text.rangeOfCharacter(from: kept, options: [], range: part)
            let last = text.rangeOfCharacter(from: kept, options: .backwards, range: part)
            guard first.location != NSNotFound, last.location != NSNotFound else { return nil }
            return NSRange(location: first.location, length: NSMaxRange(last) - first.location)
        }
    }

    /// The boxes as one: the paint, the hidden glyphs' boxes (where any
    /// has one) and the identities (where any has one) each united, degraded
    /// when any is. Nil for none.
    nonisolated static func united(_ boxes: [TextLayerBox]) -> TextLayerBox? {
        guard let first = boxes.first else { return nil }
        guard boxes.count > 1 else { return first }
        let strips = boxes.compactMap(\.textLayerRect)
        return TextLayerBox(
            rect: boxes.dropFirst().reduce(first.rect) { $0.union($1.rect) },
            textLayerRect: strips.first.map { strips.dropFirst().reduce($0) { $0.union($1) } },
            degraded: boxes.contains(where: \.degraded),
            identity: boxes.contains { $0.identity != nil }
                ? boxes.dropFirst().reduce(first.mergeIdentity) { $0.union($1.mergeIdentity) } : nil)
    }

    /// The text layer's lines for the address assembly
    /// (`EmbeddedTextSource.make(from:fitLines:)`, each line boxed on its ink
    /// over a page image), each grown to its own words' drawn glyphs by the
    /// rule a text match's box grows by (`grown`): a line whose last letter
    /// PDFKit boxes short, or whose first word a TJ draws back, is covered to
    /// its glyphs. A line any of whose words the page's drawing does not
    /// place (`ownGlyphs` nil) keeps its box. A grown line keeps its box
    /// before the growth as `ungrownRect` (the join) and as its identity
    /// (what a hybrid page tells its repeat by). Nil where `make` is nil.
    nonisolated func addressLines(on page: PDFPage) -> [OCREngine.TextLine]? {
        addressLinesWithRanges(on: page)?.lines
    }

    /// `addressLines(on:)`, with each line's words by their ranges in the
    /// page's text (empty where the source gives none).
    nonisolated func addressLinesWithRanges(on page: PDFPage) -> (lines: [OCREngine.TextLine], ranges: [[NSRange]])? {
        guard let embedded = EmbeddedTextSource.make(from: page, fitLines: true) else { return nil }
        guard embedded.lineSpans.count == embedded.lines.count else { return (embedded.lines, []) }
        let lines = zip(embedded.lines, embedded.lineSpans).map { line, span in
            var glyphs: [OwnGlyph]? = []
            for range in span.ranges {
                guard let own = Self.ownGlyphs(for: range, page: page) else { glyphs = nil; break }
                glyphs?.append(contentsOf: own)
            }
            let rect = grown(line.normalizedRect, line: span.pageRect, by: glyphs, page: page)
            guard rect != line.normalizedRect else { return line }
            return line.grown(to: rect)
        }
        return (lines, embedded.lineSpans.map(\.ranges))
    }

    // MARK: - Site-B gate (both PII-scan legs)

    /// The Site-B gate over one page's resolved matches: partition, then
    /// gate (Option A) — the five scored families route through the
    /// composed posterior (`composedSurvivors`); every other family keeps
    /// the raw `applying(thresholdVector:)` path byte-for-byte, and its
    /// below-threshold drops fire `belowThresholdSink` (the scored
    /// families' posterior drops are a separate concern and are not
    /// counted; counting at only one leg would under-report). The
    /// recombined survivors are re-sorted by position so the result list
    /// and J/K navigation keep the positional order `resolveOverlaps`
    /// produced — the partition alone groups non-scored ahead of scored.
    /// The sort is stable, so its input order (the raw-gated survivors,
    /// then the composed scored survivors) is part of the contract.
    /// `pageText` is the text the detector ran on: the page string on the
    /// text leg, the normalized concatenation on the OCR leg.
    /// `reportsToSinks` is false for the OCR leg's second pass over the fast
    /// read on iOS 27, whose drops the accurate pass already counted, and for
    /// what Scan lists beside the rest (`matchesLeftOut`), for the same reason.
    func gateAndCompose(
        _ matches: [PIIDetector.PIIMatch],
        pageText: String,
        reportsToSinks: Bool = true
    ) -> [PIIDetector.PIIMatch] {
        let (scored, rest) = matches.partitionedByScoredFamily()
        let gated = rest.applyingCountingDrops(thresholdVector: thresholdVector)
        if reportsToSinks, gated.droppedBelowThreshold > 0 {
            belowThresholdSink?(gated.droppedBelowThreshold)
        }
        return (gated.survivors + composedSurvivors(scored, pageText: pageText))
            .sorted { $0.range.location < $1.range.location }
    }

    /// The matches whose text is none of the user's never-flag terms.
    func notNeverFlagged(_ matches: [PIIDetector.PIIMatch]) -> [PIIDetector.PIIMatch] {
        userTermsIndex?.merge(into: matches, doctype: nil) ?? matches
    }

    /// What `matchesLeftOut` is asked about: the page's `matches`, the
    /// addresses that are only ever listed beside them, and, where 1.4.0
    /// listed an address on some launches only, the matches its overlap step
    /// gave there: one widened over that address covered more than its own
    /// text, and the same document gives the same list on every launch.
    func candidates(_ matches: [PIIDetector.PIIMatch], _ assembly: AddressAssembly) -> [PIIDetector.PIIMatch] {
        let all = matches + notNeverFlagged(assembly.matchesBeside)
        let some = notNeverFlagged(assembly.matchesOfSomeLaunches)
        guard !some.isEmpty else { return all }
        let widened = DetectionOrchestrator.resolveOverlaps(matches + some).surviving.filter { match in
            !(matches + some).contains { $0.range == match.range && $0.text == match.text && $0.kind == match.kind }
        }
        return all + widened
    }

    /// The matches to list beside `listed`, what the overlap step and the
    /// cutoffs list of `matches`: each one that clears its own cutoff on its
    /// own range and holds a letter or digit that no listed match holds (for
    /// an address with no range, on a page with no typed text: on a line that
    /// no listed row touches; for one listed beside without the lines above
    /// its address, in both ways).
    /// The overlap step keeps one match of a group and the cutoff is asked
    /// after it, so a match that the setting leaves out took its whole group
    /// with it: a date of birth inside a weak address was on no row. These
    /// are grouped among themselves by the same step, each group giving one
    /// match as wide as the group, so every match that clears its cutoff is
    /// inside a listed one. `listed` itself never changes. One address is
    /// listed beside a match that holds it whole: that of a listed Name which
    /// is only the state's code beside its ZIP (`isCodeOfState`).
    func matchesLeftOut(
        of listed: [PIIDetector.PIIMatch], among matches: [PIIDetector.PIIMatch],
        assembly: AddressAssembly, pageText: String
    ) -> [PIIDetector.PIIMatch] {
        let held = listed.reduce(into: IndexSet()) { $0.formUnion(assembly.characters(of: $1)) }
        let covered = Self.wholeLines(assembly.wholeLines, touchedBy: held)
        let left = matches.filter { match in
            let characters = assembly.characters(of: match, isAdded: true), words = Self.lettersAndDigits(characters, in: pageText as NSString)
            // One of signs alone is asked about by those.
            let own = words.isEmpty ? characters : words
            if listed.contains(where: { Self.isCodeOfState($0, in: match) }) { return true }
            if own.isEmpty { return !listed.contains { $0.kind == match.kind && $0.text == match.text } }
            // One listed beside without the lines above its address is asked by
            // its lines too, as 1.4.0's whole block it was cut from is.
            if match.block.map({ assembly.withoutLinesAbove.contains($0) }) == true, covered.isSuperset(of: own) { return false }
            return !(match.range.length > 0 ? held : covered).isSuperset(of: own)
        }
        guard !left.isEmpty else { return [] }
        return DetectionOrchestrator.resolveOverlaps(
            gateAndCompose(left, pageText: pageText, reportsToSinks: false)).surviving
    }

    /// `characters` without the spaces and signs among them.
    nonisolated static func lettersAndDigits(_ characters: IndexSet, in text: NSString) -> IndexSet {
        var kept = IndexSet()
        for part in characters.rangeView {
            var from = part.lowerBound
            while from < part.upperBound {
                let found = text.rangeOfCharacter(from: .alphanumerics, range: NSRange(location: from, length: part.upperBound - from))
                guard found.location != NSNotFound else { break }
                kept.formUnion(IndexSet(found))
                from = NSMaxRange(found)
            }
        }
        return kept
    }

    /// `characters`, with every character of each line that holds one of them.
    nonisolated static func wholeLines(_ lines: [NSRange], touchedBy characters: IndexSet) -> IndexSet {
        lines.reduce(into: characters) {
            let line = IndexSet($1)
            if !characters.isDisjoint(with: line) { $0.formUnion(line) }
        }
    }

    /// Whether a listed Name is only the code of the state beside an
    /// address's ZIP ("WA" in "Seattle, WA, 98101"): its row reads "WA" though
    /// it stands for the whole address.
    nonisolated static func isCodeOfState(_ name: PIIDetector.PIIMatch, in address: PIIDetector.PIIMatch) -> Bool {
        guard name.kind == .name, address.kind == .address, address.range.length > 0, name.text.utf16.count <= 4,
              name.range.location <= address.range.location, NSMaxRange(name.range) >= NSMaxRange(address.range),
              let code = AddressSpatialAssembler.zipAndState(in: address.text)?.printedCode else { return false }
        return (address.text as NSString).substring(with: code) == name.text
    }

    /// The listed matches and those beside them in page order, a listed one
    /// first where two start together.
    nonisolated static func inPageOrder(
        _ listed: [PIIDetector.PIIMatch], beside added: [PIIDetector.PIIMatch]
    ) -> [(match: PIIDetector.PIIMatch, isAdded: Bool)] {
        (listed.map { (match: $0, isAdded: false) } + added.map { (match: $0, isAdded: true) })
            .sorted { $0.match.range.location < $1.match.range.location }
    }

    /// Install the threshold vector to apply on future PII scans.
    /// Pass nil to disable gating entirely.
    public func setThresholdVector(_ vector: PresetThresholdVector?) {
        self.thresholdVector = vector
    }

    /// Install the user term index to apply on future PII
    /// scans. Pass nil (or an empty index) to disable user-term behavior.
    public func setUserTerms(_ index: UserTermsIndex?) {
        self.userTermsIndex = index
    }

    /// Install a per-page overlap-suppressed-count sink. Pass nil
    /// to disable reporting. Called once per page where the resolver
    /// actually dropped at least one loser.
    public func setOverlapSink(_ sink: (@Sendable ([PIICategory: Int]) -> Void)?) {
        self.overlapSink = sink
    }

    /// Install a per-page below-threshold-drop-count sink. Pass
    /// nil to disable reporting. Called once per page where the raw threshold
    /// gate dropped at least one match, mirroring `setOverlapSink`.
    public func setBelowThresholdSink(_ sink: (@Sendable (Int) -> Void)?) {
        self.belowThresholdSink = sink
    }

    /// Install a per-page regex-timeout sink. Pass nil to
    /// disable reporting. Fires once per page where the enumerator
    /// bails on the `perPageRegexTimeout` ceiling, in both `previewRegex`
    /// and `searchRegex` branches.
    public func setRegexTimeoutSink(_ sink: (@Sendable (Int) -> Void)?) {
        self.regexTimeoutSink = sink
    }

    /// Install a regex-rejection sink. Pass nil to disable reporting.
    /// Fires once per `search` on a `.regex` mode whose pattern the safety
    /// gate refuses — with the typed reason's copy, or the engine's compile
    /// error text — before the stream finishes empty. Mirrors the timeout
    /// sink's contract; the live preview carries the same reason in its
    /// result instead.
    public func setRegexRejectionSink(_ sink: (@Sendable (String) -> Void)?) {
        self.regexRejectionSink = sink
    }

    /// Install a per-page oversized-OCR-skip sink. Pass nil to
    /// disable reporting. Fires once per OCR attempt on a page whose
    /// render exceeds the OCR pixel caps, in all three OCR entry paths
    /// (manual OCR search, PII scan, regex OCR fallback). The consumer
    /// dedupes page indices (Set semantics), mirroring the regex-timeout
    /// sink's contract.
    public func setOCRSkipSink(_ sink: (@Sendable (Int) -> Void)?) {
        self.ocrSkipSink = sink
    }

    /// Install a per-page custom-terms always-flag timeout
    /// sink. Pass nil to disable reporting. Fires once per (pageIndex,
    /// user-authored pattern) when `UserTermMatcher.alwaysFlagHits`
    /// reports a regex term whose enumeration bailed on the
    /// `perPageRegexTimeout` ceiling during a `.piiScan` page loop.
    public func setUserTermsTimeoutSink(_ sink: (@Sendable (Int, String) -> Void)?) {
        self.userTermsTimeoutSink = sink
    }

    /// Install the per-page text-layer classification consulted
    /// by all four search paths when choosing the text-layer vs. OCR route. The
    /// search UI installs this per kickoff from `documentState.textLayerStatus`
    /// because it holds a long-lived `@State` searcher (same lifecycle as the
    /// threshold vector and the sinks). Pass `[:]` to restore the default
    /// behavior (every page treated as `.rich`).
    public func setTextLayerStatus(_ status: [Int: TextLayerStatus]) {
        self.textLayerStatusByPage = status
    }

    /// Install the "scanned region not analyzed" sink. Fires
    /// once per page that carries a `.sparse`/`.none` region left un-analyzed
    /// because OCR was disabled for the scan. Pass nil to disable.
    public func setScannedRegionNotAnalyzedSink(_ sink: (@Sendable (Int) -> Void)?) {
        self.scannedRegionNotAnalyzedSink = sink
    }

    /// Install the per-page coverage sink — the search-side seam for the
    /// verification search re-check. Reporting-only; pass nil
    /// to disable. See `PageSearchCoverage`.
    public func setPageCoverageSink(_ sink: (@Sendable (PageSearchCoverage) -> Void)?) {
        self.pageCoverageSink = sink
    }

    /// Actor-isolated reader so the `nonisolated previewMatches`
    /// bridge can snapshot the sink before invoking `previewRegex`.
    func currentRegexTimeoutSink() -> (@Sendable (Int) -> Void)? {
        regexTimeoutSink
    }

    /// One read of the per-page text-layer classification for the preview's
    /// page walk (the preview is `nonisolated`; this is its one actor hop
    /// for the routing, the shape `currentRegexTimeoutSink()` already has).
    func textLayerStatusSnapshot() -> [Int: TextLayerStatus] {
        textLayerStatusByPage
    }
}

extension IndexSet {
    /// The characters of a range.
    init(_ range: NSRange) { self = range.length > 0 ? IndexSet(integersIn: range.location..<NSMaxRange(range)) : [] }
}
