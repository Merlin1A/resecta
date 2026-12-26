import Foundation

// Applied-search types for the verification search re-check.
//
// The seam: the app stamps an `AppliedSearchRecord` on every search-origin
// match-audit entry at the one apply seam — a typed search or a Scan; at
// run entry it joins the present regions to that audit and hands the engine
// one `SearchRecheckRequest` per distinct query through the run context,
// plus one synthesized sweep request; the `searchRecheck` layer re-runs
// each typed request on the redacted output through `DocumentSearcher`
// itself and the `detectionSweep` layer re-runs the scan requests.
//
// Query texts travel on these types for display composition only. Status
// messages stay content-free; nothing here is logged or persisted.

/// The specification of a search the user ran: kind (text · regex ·
/// multi-term · a Scan over a category set), the query string(s) and the
/// full `SearchOptions`. Identity is kind + options, so two applies of the
/// same search merge into one re-check request; a scan's run configuration
/// rides the record, not the identity.
public struct AppliedSearchQuery: Sendable, Hashable {

    public enum Kind: Sendable, Hashable {
        case text(String)
        case regex(String)
        case multiTerm([String])
        case piiScan(categories: Set<PIICategory>)
    }

    public let kind: Kind
    public let options: SearchOptions

    public init(kind: Kind, options: SearchOptions) {
        self.kind = kind
        self.options = options
    }

    /// The engine search mode this query re-runs as (same kind, same
    /// options). The re-check forces `includeOCR` on a copy of `options`
    /// before it re-runs; this mode is the query exactly as the user ran it.
    public var searchMode: SearchMode {
        switch kind {
        case .text(let query): .text(query, options: options)
        case .regex(let pattern): .regex(pattern, options: options)
        case .multiTerm(let terms): .multiTerm(terms, options: options)
        case .piiScan(let categories): .piiScan(categories: categories, options: options)
        }
    }

    /// A Scan (the detectors), as opposed to a typed search.
    var isScan: Bool {
        if case .piiScan = kind { return true }
        return false
    }

    /// Multi-term labels name at most this many terms, then "+K".
    public static let multiTermLabelLimit = 3

    /// Display-only bare text form: the query, the pattern, up to three
    /// terms joined by ", " then "+K", or the word "Scan". This is the value
    /// the results row quotes itself (`reviewTermTexts`); never logged or
    /// persisted.
    public var displayText: String {
        switch kind {
        case .text(let query): return query
        case .regex(let pattern): return pattern
        case .multiTerm(let terms):
            let shown = terms.prefix(Self.multiTermLabelLimit).joined(separator: ", ")
            let overflow = terms.count - Self.multiTermLabelLimit
            return overflow > 0 ? "\(shown) +\(overflow)" : shown
        case .piiScan: return "Scan"
        }
    }

    /// Display-only query label for the per-query line: the query or the
    /// pattern in quotes, the multi-term form of `displayText`, or "Scan"
    /// with its detector count. Option badges are separate (`optionBadges`)
    /// so the line can append them after its counts. Never logged or
    /// persisted.
    public var displayLabel: String {
        switch kind {
        case .text, .regex: "\u{201C}\(displayText)\u{201D}"
        case .multiTerm: displayText
        case .piiScan(let categories):
            "Scan (\(categories.count) \(categories.count == 1 ? "detector" : "detectors"))"
        }
    }

    /// Display-only option badges in fixed order: "case-sensitive" when
    /// `options.caseSensitive`, "whole word" when `options.wholeWord`.
    /// Empty for default options.
    public var optionBadges: [String] {
        var badges: [String] = []
        if options.caseSensitive { badges.append("case-sensitive") }
        if options.wholeWord { badges.append("whole word") }
        return badges
    }
}

/// One applied search as the app recorded it at apply time: the query plus
/// the original run's result count and its account, and for a Scan the
/// configuration it ran with.
public struct AppliedSearchRecord: Sendable, Hashable {
    public let query: AppliedSearchQuery
    /// The session's result count for this query at apply time (selected or
    /// not). Display-only.
    public let foundCount: Int
    /// The original run stopped at `DocumentSearcher.maxResults`.
    public let foundHitCap: Bool
    /// What a Scan ran with (the preset thresholds and the user terms); nil
    /// for a typed search.
    public let scanConfiguration: ScanRunConfiguration?
    /// The account's token, minted when its run starts: the record looks the
    /// account up by it once the run has ended, so an Apply mid-run reads how
    /// that run ended later. A run token is not used: each sheet starts its own count.
    public let accountToken: UUID?
    /// What the run had read when the record was made. The fields above
    /// agree with it.
    public let account: SearchAccount?
    /// The pages the search listed a match on, 0-based, applied or not. A
    /// page the run never searched, or never reached after its result limit,
    /// is not among them. Read for a search whose terms must all match
    /// (`asksTermsSingly(onPage:)`).
    public var listedPages: Set<Int>

    public init(
        query: AppliedSearchQuery,
        foundCount: Int,
        foundHitCap: Bool = false,
        scanConfiguration: ScanRunConfiguration? = nil,
        accountToken: UUID? = nil,
        account: SearchAccount? = nil,
        listedPages: Set<Int> = []
    ) {
        self.query = query
        self.foundCount = foundCount
        self.foundHitCap = foundHitCap
        self.scanConfiguration = scanConfiguration
        self.accountToken = accountToken
        self.account = account
        self.listedPages = listedPages
    }

    /// Whether the re-run on this page of the output asks for each term by
    /// itself. On a page the search listed, every term was there, so any one
    /// still printed is reported though the others are covered. Any other
    /// page is asked as the search asked it, for all the terms together: it
    /// may hold one of them alone, which the search never listed.
    func asksTermsSingly(onPage page: Int) -> Bool {
        guard case .multiTerm = query.kind else { return false }
        return query.options.multiTermConjunction && listedPages.contains(page)
    }
}

/// One re-check request: an applied-search record plus what the user
/// applied from it — the regions still present at run entry, by count and
/// by page — and, for a Scan, the items the user left unselected. Built by
/// the app at run entry (the sweep request synthesized there); carried on
/// the run context; consumed by `VerificationLayer.searchRecheck` (typed
/// queries) and `VerificationLayer.detectionSweep` (scans). Every request
/// reads every page: on rasterized output the OCR pass is a different
/// sensor from the search the user ran and its value is on the pages that
/// search never flagged.
public struct SearchRecheckRequest: Sendable, Hashable {
    /// Where the request came from: an apply the user made (a typed search
    /// or a Scan), a typed search that ended with no match listed, or the
    /// sweep the run synthesizes at entry (every detector at the current
    /// settings; nothing applied, nothing found).
    public enum Origin: Sendable, Hashable {
        case applied
        /// Nothing was listed, so there is no box and no match on the
        /// original to compare: only the output is read for it.
        case listedNothing
        case sweep
    }

    public let record: AppliedSearchRecord
    /// Present regions whose audit cites this query.
    public let appliedCount: Int
    /// Pages carrying those regions, 0-based.
    public let appliedPages: Set<Int>
    public let origin: Origin
    /// A Scan's results the user left unselected at the apply commit; the
    /// re-run subtracts each one from what it reads on the output (page,
    /// category and rect overlap) so "remain" counts only what is further.
    /// In memory for the run only; never logged or persisted.
    public let deselected: [SearchResult]
    /// The ids of this request's boxes that were placed for results Scan's
    /// uncorrected reading added (`SearchResult.isUncorrectedReadingAddition`).
    /// The coverage check's re-run does not read that way, so it leaves these
    /// boxes out, and judges the page on the boxes Scan would have placed
    /// without that reading. Empty for every other request.
    public let placedForAdditions: Set<UUID>

    public init(
        record: AppliedSearchRecord,
        appliedCount: Int,
        appliedPages: Set<Int>,
        origin: Origin = .applied,
        deselected: [SearchResult] = [],
        placedForAdditions: Set<UUID> = []
    ) {
        self.record = record
        self.appliedCount = appliedCount
        self.appliedPages = appliedPages
        self.origin = origin
        self.deselected = deselected
        self.placedForAdditions = placedForAdditions
    }

    /// The request for a typed search that ended with no match listed. Nil
    /// for a Scan, which the sweep already covers, and for a search with a
    /// text too short to tell a word on a page from a stray pair of letters
    /// (`AhoCorasick.isSearchableTerm`, the floor the other text checks use).
    /// A pattern has no such floor.
    public static func forSearchThatListedNothing(_ query: AppliedSearchQuery) -> SearchRecheckRequest? {
        func longEnough(_ text: String) -> Bool {
            AhoCorasick.isSearchableTerm(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        switch query.kind {
        case .piiScan: return nil
        case .regex: break
        case .text(let text): guard longEnough(text) else { return nil }
        case .multiTerm(let terms): guard !terms.isEmpty, terms.allSatisfy(longEnough) else { return nil }
        }
        return SearchRecheckRequest(
            record: AppliedSearchRecord(query: query, foundCount: 0),
            appliedCount: 0, appliedPages: [], origin: .listedNothing)
    }
}
