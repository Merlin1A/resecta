import CoreGraphics
import Foundation

/// The per-session OCR page caches `DocumentSearcher` owns: the verbatim
/// Vision lines per page, the LRU access order that drives eviction, and the
/// parallel cache of normalized PII-scan inputs, keyed identically and
/// evicted in lockstep. A synchronous value type: every mutation runs on the
/// owning actor with no suspension point.
struct OCRPageCache {

    /// Maximum cached pages before the least-recently-used entry is evicted.
    static let maxEntries = 50

    /// A page's normalized PII-scan input: the confusable-corrected lines
    /// joined with "\n" and, per line, its offset into that concatenation in
    /// UTF-16 units (the unit of the detector's `NSRange`s).
    /// The PII path (`scanPagePIIViaOCR`) reads this cache; user text search
    /// (`searchPageViaOCR`) reads the verbatim lines. The normalizer runs
    /// once per page at cache-miss time; cached results stay authoritative.
    struct NormalizedPage {
        let concatenated: String
        let entries: [NormalizedLineEntry]
    }
    struct NormalizedLineEntry {
        let start: Int
        let normalizedText: String
        let normalizedRect: CGRect
        let confidence: Float
    }

    /// Verbatim Vision lines per page index.
    private var lines: [Int: [OCREngine.TextLine]] = [:]
    /// LRU access tracking for eviction.
    private var access: [Int: Int] = [:]
    private var counter: Int = 0
    /// The normalized PII-scan inputs, keyed identically to `lines`.
    private var normalized: [Int: NormalizedPage] = [:]
    /// The fast recognition's lines per page index (iOS 27, beside the
    /// accurate read), and their normalized PII-scan inputs; keyed and
    /// evicted with `lines`.
    private var fastLines: [Int: [OCREngine.TextLine]] = [:]
    private var fastNormalized: [Int: NormalizedPage] = [:]
    /// The dark share of the picture behind each page whose accurate read
    /// returned no line (`PageInk`); keyed and evicted with `lines`. A page
    /// with an empty read and no share here reads as ink.
    private var emptyReadShares: [Int: PageInk.DarkShare] = [:]

    /// What the literal matcher makes of a page's lines before it looks at
    /// the word: the same for every word asked with the same options.
    struct MatchingKey: Hashable {
        let pageIndex: Int
        let isFast: Bool
        let spacing: DocumentSearcher.OCRSpacing
        let options: SearchOptions
        let pageSize: CGSize
    }
    /// The pages made ready, nil where no word can match. Kept for one page
    /// at a time (a search takes its words page by page) and dropped as soon
    /// as any page's lines change.
    private(set) var matchingPages: [MatchingKey: DocumentSearcher.OCRMatchingPage?] = [:]

    /// The page made ready under `key`, from `make` when it is not kept.
    mutating func matchingPage(
        for key: MatchingKey, make: () -> DocumentSearcher.OCRMatchingPage?
    ) -> DocumentSearcher.OCRMatchingPage? {
        if let kept = matchingPages[key] { return kept }
        if let page = matchingPages.keys.first?.pageIndex, page != key.pageIndex { matchingPages.removeAll() }
        let made = make()
        matchingPages.updateValue(made, forKey: key)
        return made
    }

    /// A cache hit: records the access for eviction ordering and returns
    /// the page's lines; nil on a miss.
    mutating func touch(_ pageIndex: Int) -> [OCREngine.TextLine]? {
        guard let cached = lines[pageIndex] else { return nil }
        counter += 1
        access[pageIndex] = counter
        return cached
    }

    /// Inserts a page's lines through the eviction path (evict BEFORE
    /// insert) and records the access. When the accurate read is empty,
    /// `picture` (the image recognition was given, and its scale) is
    /// measured for ink once, and the share kept with the page, so a cached
    /// page reports what a fresh read reported.
    mutating func insert(_ newLines: [OCREngine.TextLine], fast: [OCREngine.TextLine]? = nil, for pageIndex: Int,
                         picture: (image: CGImage, pixelsPerInch: Double)? = nil,
                         inkSetting: PageInk.Setting? = PageInk.setting) {
        evictIfNeeded()
        counter += 1
        access[pageIndex] = counter
        lines[pageIndex] = newLines
        fastLines[pageIndex] = fast
        matchingPages.removeAll()
        emptyReadShares[pageIndex] = newLines.isEmpty
            ? PageInk.emptyReadShare(of: picture?.image, pixelsPerInch: picture?.pixelsPerInch ?? 0,
                                     setting: inkSetting)
            : nil
    }

    /// Of a cached page whose accurate read returned no line: blank or ink,
    /// by the share kept with it. Nil when the page is not cached or its
    /// accurate read returned a line. Does not touch the access order.
    func emptyRead(for pageIndex: Int, inkSetting: PageInk.Setting? = PageInk.setting) -> PageSearchCoverage.EmptyRead? {
        guard let cached = lines[pageIndex], cached.isEmpty else { return nil }
        return PageInk.emptyRead(emptyReadShares[pageIndex], setting: inkSetting)
    }

    /// The page's fast-recognition lines, when read; does not touch the
    /// access order (the accurate read's `touch` does).
    func fastLines(for pageIndex: Int) -> [OCREngine.TextLine]? {
        fastLines[pageIndex]
    }

    /// The page's normalized PII-scan input built from its fast read.
    func fastNormalizedPage(for pageIndex: Int) -> NormalizedPage? {
        fastNormalized[pageIndex]
    }

    mutating func setFastNormalizedPage(_ page: NormalizedPage, for pageIndex: Int) {
        fastNormalized[pageIndex] = page
    }

    /// Evicts the least-recently-used entry when the capacity ceiling is
    /// reached. `lines` and `normalized` are always evicted in lockstep so
    /// the two parallel caches never diverge. Called BEFORE inserting a new
    /// entry.
    mutating func evictIfNeeded() {
        if lines.count >= Self.maxEntries {
            if let lruPage = access.min(by: { $0.value < $1.value })?.key {
                lines.removeValue(forKey: lruPage)
                access.removeValue(forKey: lruPage)
                normalized.removeValue(forKey: lruPage)
                fastLines.removeValue(forKey: lruPage)
                fastNormalized.removeValue(forKey: lruPage)
                emptyReadShares.removeValue(forKey: lruPage)
            }
        }
    }

    /// The page's normalized PII-scan input, when built.
    func normalizedPage(for pageIndex: Int) -> NormalizedPage? {
        normalized[pageIndex]
    }

    /// Records the page's normalized PII-scan input.
    mutating func setNormalizedPage(_ page: NormalizedPage, for pageIndex: Int) {
        normalized[pageIndex] = page
    }

    #if DEBUG
    // MARK: - Test seams (observation / seeding only; DocumentSearcher forwards to them)

    var cachedKeys: Set<Int> { Set(lines.keys) }
    var normalizedKeys: Set<Int> { Set(normalized.keys) }

    /// One page's cached lines without touching the access order.
    func cachedLines(forPageIndex pageIndex: Int) -> [OCREngine.TextLine]? {
        lines[pageIndex]
    }

    /// Seeds the caches with `occupiedCount` placeholder entries, inserted
    /// in ascending page-index order so the smallest index is the
    /// least-recently-used. Page indices equal to `skippingPageIndex` are
    /// skipped so a subsequent OCR pass on that page forces a miss + LRU
    /// eviction — driving the production eviction code path under test.
    mutating func seedForCoherence(skippingPageIndex: Int, occupiedCount: Int) {
        lines.removeAll()
        access.removeAll()
        normalized.removeAll()
        fastLines.removeAll()
        fastNormalized.removeAll()
        emptyReadShares.removeAll()
        matchingPages.removeAll()
        counter = 0
        var added = 0
        var idx = 0
        while added < occupiedCount {
            if idx != skippingPageIndex {
                counter += 1
                access[idx] = counter
                lines[idx] = []
                normalized[idx] = NormalizedPage(concatenated: "", entries: [])
                added += 1
            }
            idx += 1
        }
    }

    /// Seeds known lines for a page. The normalized entry is NOT pre-seeded
    /// (the PII path rebuilds it on demand; the text/regex paths do not
    /// read it); a stale entry is dropped so a subsequent PII scan rebuilds
    /// it from the newly seeded raw lines.
    mutating func seedLines(_ newLines: [OCREngine.TextLine], forPageIndex pageIndex: Int) {
        counter += 1
        access[pageIndex] = counter
        lines[pageIndex] = newLines
        normalized.removeValue(forKey: pageIndex)
        emptyReadShares.removeValue(forKey: pageIndex)
        matchingPages.removeAll()
    }

    mutating func seedFastLines(_ newLines: [OCREngine.TextLine], forPageIndex pageIndex: Int) {
        fastLines[pageIndex] = newLines
        fastNormalized.removeValue(forKey: pageIndex)
        matchingPages.removeAll()
    }
    #endif
}
