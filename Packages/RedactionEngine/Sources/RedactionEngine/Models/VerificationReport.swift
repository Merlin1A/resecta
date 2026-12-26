/// Complete verification report produced by the verification engine.
public struct VerificationReport: Sendable {
    /// Why verification did not run, when `overallStatus` is `.skipped`.
    /// Meaningful only on skipped reports; other reports carry the
    /// default `.autoVerifyOff` and never read it.
    public enum SkipReason: Sendable, Equatable {
        /// Automatic verification is off in Settings and the run did not verify.
        case autoVerifyOff
        /// The user stopped verification, or the app was backgrounded mid-verify.
        case cancelled
        /// Verification failed to complete (engine error or unloadable output).
        case error
    }

    public let layers: [LayerResult]
    public let overallStatus: VerificationStatus
    public let durationSeconds: Double
    /// Per-page pipeline modes used during redaction. Indexed by page number.
    /// Allows the verification results UI to show which pages used which mode.
    public let perPageModes: [PipelineMode]
    /// Sibling of `perPageModes` — why each page rasterized in a
    /// Searchable-mode run (pre-flight trigger or runtime fallback). Nil
    /// entries are pages that kept searchable mode; all-nil for
    /// secure-raster-mode runs (rasterized by choice) and for reports built
    /// without per-page rasterize artifacts (verify-only resume of an old
    /// session). Empty when per-page data is absent entirely.
    public let perPageFallbackReasons: [TextLayerDetector.FallbackReason?]
    /// The pages of the run this report is about. 0 when no run is behind it
    /// (a skipped report).
    public let pageCount: Int
    public let skipReason: SkipReason

    /// Set to true when the user explicitly overrides a FAIL result
    /// and chooses "Export Anyway — I Accept the Risk."
    public var userOverrodeFailure: Bool = false

    /// Set to true when the user confirms sharing a skipped-verification
    /// output ("Share" on the one-time skipped-share confirm). Report-scoped
    /// like `userOverrodeFailure`: a new report starts false, so the confirm
    /// re-arms whenever verification produces a fresh report.
    public var userAcknowledgedSkippedShare: Bool = false

    public init(layers: [LayerResult], overallStatus: VerificationStatus,
                durationSeconds: Double, perPageModes: [PipelineMode] = [],
                perPageFallbackReasons: [TextLayerDetector.FallbackReason?] = [],
                pageCount: Int = 0,
                userOverrodeFailure: Bool = false,
                userAcknowledgedSkippedShare: Bool = false,
                skipReason: SkipReason = .autoVerifyOff) {
        self.layers = layers
        self.overallStatus = overallStatus
        self.durationSeconds = durationSeconds
        self.perPageModes = perPageModes
        self.perPageFallbackReasons = perPageFallbackReasons
        self.pageCount = pageCount
        self.userOverrodeFailure = userOverrodeFailure
        self.userAcknowledgedSkippedShare = userAcknowledgedSkippedShare
        self.skipReason = skipReason
    }

    /// Sentinel value for when verification is skipped (autoVerify disabled).
    public static let skipped = VerificationReport(
        layers: [], overallStatus: .skipped, durationSeconds: 0
    )

    /// Skipped-report factory carrying the reason verification did not run.
    public static func skipped(reason: SkipReason) -> VerificationReport {
        VerificationReport(
            layers: [], overallStatus: .skipped, durationSeconds: 0,
            skipReason: reason
        )
    }
}

/// When adding cases, update all switch sites across the project.
public enum VerificationStatus: Sendable, Equatable {
    case pass
    case warn(String)
    case info(String)
    /// Sensitive text remains readable OUTSIDE every redacted region — the
    /// redaction operation itself completed, but an un-redacted occurrence
    /// of an applied term survives. User-recoverable (text search → redact),
    /// so it aggregates above `warn` and below `fail`; `fail` is reserved
    /// for defects in the redacted output itself.
    case attention(String)
    case fail(String)
    case skipped        // Verification was not run (autoVerify disabled)
    /// The check had nothing to check on this run — no search or scan was
    /// applied, no sensitive term was captured to search for, or no page
    /// kept a text layer. Neither a pass nor a note: the aggregate
    /// skips it (it neither passes the document nor lowers its verdict).
    case notApplicable(String)

    /// Equatable compares case identity only — the associated String is ignored.
    /// This allows `status == .fail` in test assertions without binding the message.
    /// To compare messages, use `if case .fail(let msg) = status { … }`.
    public static func == (lhs: VerificationStatus, rhs: VerificationStatus) -> Bool {
        switch (lhs, rhs) {
        case (.pass, .pass): true
        case (.warn, .warn): true
        case (.info, .info): true
        case (.attention, .attention): true
        case (.fail, .fail): true
        case (.skipped, .skipped): true
        case (.notApplicable, .notApplicable): true
        default: false
        }
    }

    /// Case-identity helpers — clearer than `status != .fail("")`.
    public var isFail: Bool { if case .fail = self { true } else { false } }
    public var isWarn: Bool { if case .warn = self { true } else { false } }
    public var isInfo: Bool { if case .info = self { true } else { false } }
    public var isAttention: Bool { if case .attention = self { true } else { false } }
    public var isSkipped: Bool { if case .skipped = self { true } else { false } }
    public var isNotApplicable: Bool { if case .notApplicable = self { true } else { false } }
}

/// Copy a layer supplies for its own PASS / ATTENTION / WARN row, replacing
/// the engine's generic composition (the Layer-7 precedent): the short
/// line and the detail line. Internal — the app reads the composed
/// `LayerResult`.
struct LayerCopy: Sendable, Equatable {
    let short: String
    let detail: String
}

/// Where a check stopped at its first issue before it had read everything it
/// looks for. Display-only: the results row shows one line for it, after the row's
/// lead. Never set where nothing was left unread.
public enum CheckStop: Sendable, Equatable {
    /// Terms in Text & Bytes returned at an issue before its image EXIF pass.
    case imageEXIFNotSearched
    /// Terms in Text & Bytes' EXIF pass stopped at a match on this 0-based
    /// page; pictures on later pages were not searched.
    case exifSearchStopped(page: Int)
    /// Text & Annotations returned at text or an annotation, before
    /// bookmarks and form fields.
    case bookmarksAndFormFieldsNotRead
    /// Text & Annotations returned at a bookmark, before form fields.
    case formFieldsNotRead
    /// Active Content & Structure or Document Metadata returned at an issue
    /// with more of the check left unread.
    case stoppedAtThisFind
}

/// Result of a single verification layer.
/// Produced by Verification/ components, consumed by VerificationReport
/// and the verification results UI.
public struct LayerResult: Sendable {
    /// Human-readable layer name (e.g., "Text Extraction", "OCR Check")
    public let name: String
    /// SF Symbol name for the layer
    public let symbolName: String
    /// Result status for this layer
    public let status: VerificationStatus
    /// Brief description of what this check found (1 line, shown in collapsed row)
    public let shortDescription: String
    /// Expanded-row detail. Empty when the check has nothing to add to
    /// `shortDescription` — the row then shows only its page references,
    /// query lines and timing. `hasDetail` is the consumer's seam; the app
    /// never string-matches this copy.
    public let detailDescription: String
    /// Page indices where issues were found (nil if check is document-wide)
    public let pageReferences: [Int]?
    /// Wall-clock duration of this layer's check
    public let durationSeconds: Double
    /// Display-only: the applied term texts behind an `.attention` result,
    /// so the results UI can tell the user exactly which text to search for.
    /// Status messages stay content-free; this field exists
    /// solely for in-app display composition and is never logged or
    /// persisted. Nil for every other status.
    public let reviewTermTexts: [String]?
    /// Identity of the check that produced this result, when known. Nil for
    /// results built without one (synthetic rows, legacy persisted reports);
    /// consumers key on identity first and fall back to `name`.
    public let layer: VerificationLayer?
    /// Display-only: the Search Re-check's per-query lines (label · found ·
    /// applied · remaining · route). Like `reviewTermTexts`, this field
    /// exists solely for in-app display composition and is never logged or
    /// persisted. Nil for every other layer.
    public let queryLines: [SearchRecheckQueryLine]?
    /// True when the layer's WARN says the check did not fully run — pages
    /// it could not read or open, OCR it could not run or map, terms it
    /// could not search, positions it could not measure, per-page data it
    /// lacked. Never true for a check that ran and reported what it saw (a
    /// positional graze, a count excess, a structural or metadata note, an
    /// attestation mismatch) and
    /// never true on a non-WARN status. Set by the engine at the site that
    /// composes the WARN, so consumers key on it instead of the message.
    public let couldNotVerify: Bool
    /// Display-only: true when the `.attention` behind `reviewTermTexts` is
    /// the OCR Check's edge-fragment arm — the start or the end of a
    /// redacted term read beside a redaction box — rather than a whole
    /// occurrence readable elsewhere. The results row picks its sentence
    /// and remedy by it (the box is short of its text; the remedy is the
    /// box, not a search). False on every other result.
    public let reviewIsFragment: Bool
    /// Display-only: on a row with an issue whose check also could not read
    /// part of its input, the could-not-verify part — its conditions'
    /// sentences, then its warnings, joined by "; ". Like `reviewTermTexts`,
    /// it exists solely for in-app display composition and is never logged
    /// or persisted. Nil on every other row; the issue's own status, message
    /// and pages are not changed by it.
    public let couldNotVerifyPart: String?
    /// Display-only: the 0-based pages of `couldNotVerifyPart`'s conditions
    /// (empty when none names a page), never a page the check read. Nil
    /// exactly when `couldNotVerifyPart` is nil.
    public let couldNotVerifyPartPages: [Int]?
    /// Display-only: where the check stopped at an issue before it had read
    /// everything (`CheckStop`). Like `reviewTermTexts`, it exists solely for
    /// in-app display composition and is never logged or persisted. Nil on
    /// every row that read everything.
    public let stopped: CheckStop?
    /// Display-only: the 0-based pages of the Detection Sweep's possible
    /// items on a row that also says it could not look for a custom term.
    /// Apart from `pageReferences`, which on such a row would read as pages
    /// not checked. Nil on every other row; a note's items are on its
    /// `pageReferences`.
    public let possibleItemPages: [Int]?
    /// Display-only: the parts of redacted terms the OCR Check read beside
    /// boxes, on a row that needs review. Like `reviewTermTexts`, they exist
    /// solely for in-app display composition and are never logged or
    /// persisted. Empty on every other row. On a row that is itself about
    /// such a part (`reviewIsFragment`) they are the ones its own words and
    /// pages name; `fragmentsBesideWholeTerms` is what a row shows of them.
    public let fragments: [TermFragment]

    /// The parts of redacted terms read beside boxes that this row's words
    /// and pages do not name, since those are about a whole term.
    public var fragmentsBesideWholeTerms: [TermFragment] {
        status.isAttention && !reviewIsFragment ? fragments : []
    }

    /// Whether the expanded row has a detail line to show — false when
    /// the check's short line already says everything it has to say.
    public var hasDetail: Bool { !detailDescription.isEmpty }

    public init(name: String, symbolName: String, status: VerificationStatus,
                shortDescription: String, detailDescription: String,
                pageReferences: [Int]?, durationSeconds: Double,
                reviewTermTexts: [String]? = nil,
                layer: VerificationLayer? = nil,
                queryLines: [SearchRecheckQueryLine]? = nil,
                couldNotVerify: Bool = false,
                reviewIsFragment: Bool = false,
                couldNotVerifyPart: String? = nil,
                couldNotVerifyPartPages: [Int]? = nil,
                stopped: CheckStop? = nil,
                possibleItemPages: [Int]? = nil,
                fragments: [TermFragment] = []) {
        self.name = name
        self.symbolName = symbolName
        self.status = status
        self.shortDescription = shortDescription
        self.detailDescription = detailDescription
        self.pageReferences = pageReferences
        self.durationSeconds = durationSeconds
        self.reviewTermTexts = reviewTermTexts
        self.layer = layer
        self.queryLines = queryLines
        self.couldNotVerify = couldNotVerify
        self.reviewIsFragment = reviewIsFragment
        self.couldNotVerifyPart = couldNotVerifyPart
        self.couldNotVerifyPartPages = couldNotVerifyPart == nil ? nil : (couldNotVerifyPartPages ?? [])
        self.stopped = stopped
        self.possibleItemPages = possibleItemPages
        self.fragments = fragments
    }
}

/// Part of a redacted term, read right beside a redaction box: the term, the
/// page, and the letters that were read there.
public struct TermFragment: Sendable, Equatable {
    /// The redacted term it is a part of, as captured.
    public let termText: String
    /// 0-based.
    public let page: Int
    /// The letters read, as the comparison sees them: small letters, no
    /// accents, no spaces, no hyphens. Never shown.
    let letters: String

    public init(termText: String, page: Int, letters: String) {
        self.termText = termText
        self.page = page
        self.letters = letters
    }
}

/// One per-query line of the Search Re-check's expanded detail: the query
/// label, the original run's found count, the applied count, the remaining
/// count on the output, and which evidence the pages were read from.
/// Display-only — composed by the results row, never logged or persisted.
public struct SearchRecheckQueryLine: Sendable, Equatable {
    /// Which evidence backed the pages this query was re-run on.
    public enum Route: Sendable, Equatable {
        case textLayer
        case ocr
        /// Both, by page count. `(0, 0)` when no page could be read.
        case mixed(textPages: Int, ocrPages: Int)
    }

    /// Per-term breakdown of a multi-term query. `found` and `applied` are
    /// nil until the record carries per-term counts; `remaining` is
    /// measured on the output.
    public struct PerTerm: Sendable, Equatable {
        public let term: String
        public let found: Int?
        public let applied: Int?
        public let remaining: Int

        public init(term: String, found: Int?, applied: Int?, remaining: Int) {
            self.term = term
            self.found = found
            self.applied = applied
            self.remaining = remaining
        }
    }

    public let label: String
    public let foundCount: Int
    /// The original run stopped at the result cap ("found 1,000+").
    public let foundHitCap: Bool
    public let appliedCount: Int
    public let remainingCount: Int
    public let route: Route
    /// "case-sensitive" / "whole word", in that order, when set.
    public let optionBadges: [String]
    public let perTerm: [PerTerm]?
    /// The search engine refused to re-run this query (the regex safety
    /// gate), so `remainingCount` is not a measurement; the display says
    /// so instead of printing a count.
    public let unchecked: Bool
    /// The 0-based pages this query still matches on, ascending. The row's
    /// own pages are those of all its queries together.
    public let remainingPages: [Int]

    public init(
        label: String,
        foundCount: Int,
        foundHitCap: Bool,
        appliedCount: Int,
        remainingCount: Int,
        route: Route,
        optionBadges: [String] = [],
        perTerm: [PerTerm]? = nil,
        unchecked: Bool = false,
        remainingPages: [Int] = []
    ) {
        self.label = label
        self.foundCount = foundCount
        self.foundHitCap = foundHitCap
        self.appliedCount = appliedCount
        self.remainingCount = remainingCount
        self.route = route
        self.optionBadges = optionBadges
        self.perTerm = perTerm
        self.unchecked = unchecked
        self.remainingPages = remainingPages
    }
}
