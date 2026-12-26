import Foundation

/// A single search hit — page, bounds, matched text, context.
public struct SearchResult: Sendable, Identifiable, Equatable {
    public let id: UUID
    public let pageIndex: Int
    /// Bounding box in normalized coordinates (0–1, bottom-left origin),
    /// matching RedactionRegion.normalizedRect.
    public let normalizedRect: CGRect
    public let matchedText: String
    /// Surrounding text for context display: the engine's centered
    /// window (`DocumentSearcher.contextRadius` characters each side of
    /// the match, trimmed back to word boundaries on a truncated side,
    /// `…` only where text was cut, newlines outside the match flattened,
    /// the match itself verbatim). Every builder
    /// path — text layer, regex, PII scan, and both OCR legs — yields
    /// this one shape; `matchRangeInSnippet` locates the match inside it.
    public let contextSnippet: String
    public let source: SearchSource
    /// The search term that produced this match.
    public let term: String
    /// Whether this result is selected for redaction in the UI.
    public var isSelected: Bool = false
    /// PII category (nil for text/regex/multi-term results).
    public let piiCategory: PIICategory?
    /// PII detection confidence (nil for text/regex/multi-term results).
    public let piiConfidence: Double?
    /// Why the detector emitted this hit. nil for text/regex/multi-term
    /// rows (no inferred rule to explain). Used by MatchRationaleSheet and
    /// by the audit export.
    public let rationale: MatchRationale?
    /// Where `matchedText` sits inside `contextSnippet`, as
    /// Character offsets into the snippet (the leading `…`, when
    /// present, counts as one). Populated by every engine builder path
    /// so the row can highlight the match without re-searching; nil only
    /// for hand-built values (fixtures, older callers), where the app
    /// falls back to the first verbatim occurrence of `matchedText`.
    public let matchRangeInSnippet: Range<Int>?
    /// The match this result is one line of. A match that wraps onto a
    /// second line is emitted once per line it touches, each result with its
    /// own rect and the same `occurrenceID`; nil for every other result.
    public let occurrenceID: UUID?
    /// The hidden glyphs' own box on a page whose text is an invisible layer
    /// over a page image, where `normalizedRect` is the printed ink the match
    /// names: a Searchable export strips the text layer under both, and the
    /// fill paints `normalizedRect` alone. nil on every other page.
    public let textLayerRect: CGRect?
    /// The ink fit could not read the page in time, so `normalizedRect` is
    /// the drift envelope around the hidden glyphs (a larger box, never a
    /// smaller one). false on every other result.
    public let inkFitDegraded: Bool
    /// false for a match that was found but could not be given a box: it is
    /// listed with its page and no tick box, `normalizedRect` is `.zero`, it is
    /// never selected and Apply makes no region from it. true for every other
    /// result.
    public let hasBox: Bool
    /// The match lies on a line wholly outside the visible page (a crop box
    /// reaching past the media box), the one reason a result has no box that
    /// the app words differently. false on every other result.
    public let liesOffVisiblePage: Bool
    /// The box a hybrid page tells this match by, when its paint grew past
    /// it: on an OCR result, the box the read itself gave it, when merging two
    /// readings of a scanned page grew `normalizedRect`; on a text-layer
    /// result, the box its word's tallest band alone paints, when the ink fit
    /// took more bands. nil when `normalizedRect` is that box (every other
    /// result). A box grown for cover never widens what a match is told by.
    var identityRect: CGRect? = nil
    /// The match's characters on its page as a range of the page's string
    /// (UTF-16), for a match read from the text layer: the line's own part
    /// for a match that wraps. nil for a recognised match and for a box that
    /// stands for no single range.
    package var pageCharacters: Range<Int>? = nil
    /// A line of this match that holds a printed character got no box, so
    /// the match's boxes leave it out (`DocumentSearcher.dropsALine`).
    package var dropsALine = false

    /// This result with `characters` as its page characters.
    package func carrying(_ characters: Range<Int>?) -> SearchResult {
        var result = self
        result.pageCharacters = characters
        return result
    }

    /// This result marked as one of a match a line of which got no box.
    package func dropping(_ drops: Bool) -> SearchResult {
        var result = self
        result.dropsALine = drops
        return result
    }

    /// Scan added this result from a recognised line read as Vision read it,
    /// where no result of the corrected reading lies. Such a result counts
    /// apart from the result limit, under a limit of its own, so it never
    /// takes a place a corrected-reading result would have had. Held in
    /// memory for the run; never shown, never stored. false on every other
    /// result.
    public internal(set) var isUncorrectedReadingAddition: Bool = false

    /// This result is listed beside the rest. Scan lists so what its overlap
    /// step and its merges left off the list although a character of it is on
    /// no listed row (`DocumentSearcher.matchesLeftOut`, `mergedReadings`);
    /// typed search, a match it has only with the spaces recognition read
    /// beside a hyphen closed (`DocumentSearcher.addingHyphenClosed`). It
    /// takes no part in the merges, so it removes, replaces and moves no
    /// other result, and it counts toward a limit of its own (`scanLimit`).
    /// In every other way it is a result like the rest. Held in memory for
    /// the run. false on every other result.
    public internal(set) var isAddedBeside: Bool = false

    /// A person's own Scan term, found on a recognised page only with the
    /// accents off both sides: recognition reads "García" as "Garcia". Such a
    /// result is always one listed beside the rest (`isAddedBeside`), and it
    /// counts toward a limit of its own, so a name on every page takes no
    /// place of another result listed so. Held in memory for the run. false on
    /// every other result.
    public internal(set) var isFoundWithoutAccents: Bool = false

    /// The matches this result took in when Scan listed it: of several that
    /// share characters it lists one, in a box around them all. Each cleared
    /// its own cutoff and is on no row of its own, or goes with a listed row
    /// that holds it, so its words go with this result's box and are looked
    /// for after the export
    /// (`DocumentSearcher.matchesTakenIn`). Never shown. Empty on every other
    /// result.
    public internal(set) var takenIn: [TakenInMatch] = []

    /// This result with the matches it took in.
    func takingIn(_ matches: [TakenInMatch]) -> SearchResult {
        var result = self
        result.takenIn = matches
        return result
    }

    /// The limits a run counts its results toward, each apart.
    public enum ScanLimit: CaseIterable, Sendable {
        case listed, uncorrectedReading, addedBeside, withoutAccents
    }

    /// The limit this result counts toward.
    public var scanLimit: ScanLimit {
        isFoundWithoutAccents ? .withoutAccents : isAddedBeside ? .addedBeside
            : isUncorrectedReadingAddition ? .uncorrectedReading : .listed
    }

    /// This result marked as one listed beside the rest, or not.
    func addedBeside(_ added: Bool) -> SearchResult {
        var result = self
        result.isAddedBeside = added
        return result
    }

    /// This result marked as one found only without accents, beside the rest.
    func foundWithoutAccents() -> SearchResult {
        var result = addedBeside(true)
        result.isFoundWithoutAccents = true
        return result
    }

    /// The box the hybrid merge compares (`mergeHybridResults`).
    var mergeIdentity: CGRect { identityRect ?? normalizedRect }

    /// This result with `identityRect` set.
    func identified(by rect: CGRect?) -> SearchResult {
        var result = self
        result.identityRect = rect
        return result
    }

    public init(
        id: UUID = UUID(),
        pageIndex: Int,
        normalizedRect: CGRect,
        matchedText: String,
        contextSnippet: String,
        source: SearchSource,
        term: String,
        isSelected: Bool = false,
        piiCategory: PIICategory? = nil,
        piiConfidence: Double? = nil,
        rationale: MatchRationale? = nil,
        matchRangeInSnippet: Range<Int>? = nil,
        occurrenceID: UUID? = nil,
        textLayerRect: CGRect? = nil,
        inkFitDegraded: Bool = false,
        hasBox: Bool = true,
        liesOffVisiblePage: Bool = false
    ) {
        self.id = id
        self.pageIndex = pageIndex
        self.normalizedRect = normalizedRect
        self.matchedText = matchedText
        self.contextSnippet = contextSnippet
        self.source = source
        self.term = term
        self.isSelected = isSelected
        self.piiCategory = piiCategory
        self.piiConfidence = piiConfidence
        self.rationale = rationale
        self.matchRangeInSnippet = matchRangeInSnippet
        self.occurrenceID = occurrenceID
        self.textLayerRect = textLayerRect
        self.inkFitDegraded = inkFitDegraded
        self.hasBox = hasBox
        self.liesOffVisiblePage = liesOffVisiblePage
    }

    /// A found match that could not be given a box: listed, never dropped.
    static func unboxed(
        pageIndex: Int,
        matchedText: String,
        contextSnippet: String,
        source: SearchSource,
        term: String,
        piiCategory: PIICategory? = nil,
        piiConfidence: Double? = nil,
        rationale: MatchRationale? = nil,
        matchRangeInSnippet: Range<Int>? = nil,
        occurrenceID: UUID? = nil,
        liesOffVisiblePage: Bool = false
    ) -> SearchResult {
        SearchResult(
            pageIndex: pageIndex, normalizedRect: .zero, matchedText: matchedText,
            contextSnippet: contextSnippet, source: source, term: term,
            piiCategory: piiCategory, piiConfidence: piiConfidence, rationale: rationale,
            matchRangeInSnippet: matchRangeInSnippet, occurrenceID: occurrenceID,
            hasBox: false, liesOffVisiblePage: liesOffVisiblePage)
    }
}

extension SearchResult: Hashable {}

/// The words and the kind of a match that a listed result took in
/// (`SearchResult.takenIn`).
public struct TakenInMatch: Sendable, Hashable {
    public let text: String
    public let category: PIICategory?
}
