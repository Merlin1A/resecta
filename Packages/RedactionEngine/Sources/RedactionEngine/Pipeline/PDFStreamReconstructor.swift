import CoreGraphics
import CryptoKit
import Foundation
import ImageIO
import OSLog

// Streaming page-at-a-time PDF reconstruction.

/// Dedicated actor for PDF reconstruction. Serializes JPEG encoding and PDF
/// writes so the rest of the pipeline can stay on its own actor.
///
/// **Streaming model.** Each `appendPage` JPEG-
/// encodes its page and draws it straight into a single `CGPDFContext`, then
/// releases the bytes — so live memory is O(1) in page count rather than
/// O(pages × JPEG). The context is opened lazily on the first appended page
/// (its media box pinned to `firstPageSize`); `finalize` only closes it and
/// applies file protection. This supersedes the earlier buffer-then-
/// write model. The per-page verification retry re-rasterizes and re-appends
/// *before* a page is drawn, so no page is ever replaced after the fact. The
/// output bytes do not depend on when a page is drawn: `CGPDFContext`
/// writes each drawn page image's JPEG bytes into the file unchanged
/// (measured on 193 of 193 pages), and pages are drawn in 0..<count append
/// order, so the PDF, its metadata, and the atomic-rename
/// pattern are the same whether pages are buffered or drawn as they arrive.
///
/// Atomicity: the temp file at `tempURL` is created on the first `appendPage`
/// and completed by `finalize`. The caller performs an atomic rename via
/// `FileManager.replaceItemAt` after `finalize()` returns; on any earlier
/// error its `defer` removes the partial temp file.
public actor PDFStreamReconstructor {
    private let tempURL: URL
    private var firstPageSize: CGSize?
    /// The single output PDF context, opened lazily by `openContextIfNeeded()`
    /// on the first appended page and closed by `finalize()`. `nil` before the
    /// first page and after finalize. Held as actor state (non-Sendable, but
    /// the actor provides the isolation) so each `appendPage` can draw and
    /// release its page immediately instead of retaining a buffer.
    private var context: CGContext?
    private var finalized: Bool = false

    /// Count of pages handed to `appendPage` / the test seam, drawn or not.
    /// `pageCount` exposes it; the coordinator tracks the appended count
    /// separately and compares it against `writtenPageCount`.
    private var _appendedPageCount = 0

    /// Count of pages actually drawn into the
    /// PDF context. Each `appendPage` draws exactly one page unless the per-page
    /// decode guard drops it; a not-begun guard or a context-creation failure
    /// also leaves this below the appended count. The coordinator compares it
    /// against the appended count as a postcondition before the atomic rename,
    /// so a truncated temp file never replaces a good output.
    private var _writtenPageCount = 0
    public var writtenPageCount: Int { _writtenPageCount }

    /// False when a write of the information dictionary's literals threw
    /// part-way and writing that patch again whole failed too, so the file
    /// may hold the rest of an old value. Set by `finalize`; the coordinator
    /// reads it with `writtenPageCount` before the atomic rename, so such a
    /// file never replaces the output.
    private var _infoPatchesWhole = true
    public var infoPatchesWhole: Bool { _infoPatchesWhole }

    /// What the read-back of the finished file saw (`MetaReadBack`): set by
    /// `finalize` after the writer's values are replaced. Until then, and for
    /// a file it cannot read, it is not `.held`; the coordinator reads
    /// `metaReadBackHeld` with `writtenPageCount` before the atomic rename.
    private var _metaReadBack: MetaReadBack.Outcome = .unreadable
    public var metaReadBackHeld: Bool { _metaReadBack == .held }

    /// One page's data, produced by `encodeBufferedPage` (or the test seam) and
    /// consumed immediately by `drawBufferedPage`. JPEG bytes are encoded so the
    /// source CGImage can be released back to the caller's autoreleasepool; the
    /// value is transient and never retained past the draw.
    private struct BufferedPage {
        let jpegData: Data
        let size: CGSize
        let textLayerEntries: [CharacterInfo]?
        let redactionRectsInPoints: [CGRect]
        let rotation: Int
        var hiddenTextLines: HiddenTextLines? = nil
    }

    public init(tempURL: URL) {
        self.tempURL = tempURL
    }

    // Note: finalize() MUST be called before deallocation to produce a valid
    // PDF. The temp file is created on the first appendPage (when the context
    // opens) and completed by finalize; on error paths the caller's defer block
    // deletes whatever partial temp file exists, so an incomplete PDF on disk
    // is acceptable.

    /// Begin a new PDF document. The first page size pins the initial media box
    /// passed to `CGContext` when it opens on the first appendPage; subsequent
    /// pages specify their own size per-page.
    /// Empty auxiliary dictionary omits /Author, /Title, /Subject,
    /// /Keywords, /Creator. /Producer, /CreationDate, /ModDate are
    /// auto-injected by CGPDFContext; `finalize()` then rewrites the
    /// producer value to `fixedProducerValue` and both dates to
    /// `fixedDateValue`.
    public func begin(firstPageSize: CGSize) throws {
        guard !finalized else {
            throw PipelineError.redactionError(.reconstructionFailed)
        }
        self.firstPageSize = firstPageSize
    }

    /// Append a single page: JPEG-encode the image at quality 0.92
    /// then draw it straight into the (lazily opened) PDF
    /// context together with any invisible text-layer entries (Searchable
    /// Redaction). The encoded bytes are released as the draw returns, so
    /// nothing is retained between pages. Throws if `begin` has not run, the
    /// stream is already finalized, or the JPEG encode fails; a context-
    /// creation or decode failure is non-throwing and instead leaves
    /// `writtenPageCount` behind for the coordinator's postcondition to detect.
    public func appendPage(_ output: PageOutput) throws {
        guard firstPageSize != nil, !finalized else {
            throw PipelineError.redactionError(.reconstructionFailed)
        }
        let buffered = try Self.encodeBufferedPage(from: output)
        recordDigest(of: buffered)
        #if DEBUG
        // Test seam: the named page takes the decode guard's false path, as
        // bytes that do not decode: appended, never written.
        if Self.appendDropsPage == _appendedPageCount {
            drawBufferedPage(BufferedPage(
                jpegData: Data([0x00, 0x01, 0x02, 0x03, 0xFF]), size: buffered.size,
                textLayerEntries: nil, redactionRectsInPoints: [], rotation: 0))
            _appendedPageCount += 1
            return
        }
        #endif
        drawBufferedPage(buffered)
        _appendedPageCount += 1
    }

    /// Number of pages handed to `appendPage` (test/debug aid; production
    /// callers track this separately). Counts appended pages drawn or not, so
    /// it stays comparable to `writtenPageCount`.
    public var pageCount: Int { _appendedPageCount }

    /// Test seam: hand a page to the draw path directly from raw
    /// bytes, bypassing JPEG encoding, so the per-page decode-guard drop path
    /// is reachable from a test without a genuinely-undecodable `CGImage`.
    /// `internal` — visible only to `@testable` test builds, never to the
    /// production app module. `textLayerEntries` makes it a Searchable page.
    func appendUnencodedPageForTesting(jpegData: Data, size: CGSize, textLayerEntries: [CharacterInfo]? = nil) {
        let page = BufferedPage(
            jpegData: jpegData, size: size,
            textLayerEntries: textLayerEntries, redactionRectsInPoints: [], rotation: 0)
        recordDigest(of: page)
        drawBufferedPage(page)
        _appendedPageCount += 1
    }

    /// The SHA-256 of each page's picture as it is handed to the draw, by
    /// page index: the bytes the file stores unchanged as the page's image
    /// stream. The box check locates each page's picture by it.
    private var pageImageDigests: [Int: Data] = [:]

    private func recordDigest(of page: BufferedPage) {
        pageImageDigests[_appendedPageCount] = Data(SHA256.hash(data: page.jpegData))
    }

    /// Open the output PDF context lazily, pinned to `firstPageSize`'s media
    /// box. Returns the already-open context on later calls, or `nil` if
    /// `begin` has not run, the stream is finalized, or `CGContext` creation
    /// fails. The first successful call creates the temp file at `tempURL`.
    private func openContextIfNeeded() -> CGContext? {
        if let context { return context }
        guard !finalized, let firstSize = firstPageSize else { return nil }
        var box = CGRect(origin: .zero, size: firstSize)
        guard let ctx = CGContext(
            tempURL as CFURL,
            mediaBox: &box,
            [:] as CFDictionary  // Empty aux dict strips most metadata
        ) else { return nil }
        context = ctx
        return ctx
    }

    /// Draw one page into the PDF context inside its own autoreleasepool, then
    /// let the JPEG bytes go. Increments `writtenPageCount` only when a full
    /// draw cycle completes. The autoreleasepool closure keeps `ctx`
    /// as a local and does not reference `self`: capturing self would "send"
    /// the non-Sendable `ctx` into an actor-isolated closure under Swift 6
    /// strict concurrency, so the count is bumped outside the closure.
    private func drawBufferedPage(_ page: BufferedPage) {
        guard let ctx = openContextIfNeeded() else { return }
        // A page whose size differs from page 1's gets its own media box,
        // as CFData holding the CGRect: the form CGPDFContext reads (an
        // NSValue is ignored, and the page falls back to the context's box,
        // page 1's, which cuts off any page larger than the first). A page
        // the size of page 1 passes none and inherits the context's box, so
        // a document of one page size is written byte for byte as before.
        var pageBox = CGRect(origin: .zero, size: page.size)
        let ownMediaBox: Data? = page.size == firstPageSize
            ? nil : Data(bytes: &pageBox, count: MemoryLayout<CGRect>.size)
        let didWrite: Bool = autoreleasepool {
            // Wrap the buffered JPEG as an image. CGPDFContext writes the
            // JPEG's bytes into the output stream unchanged (measured on 193
            // of 193 pages), so the output bytes do not depend on when a page
            // is drawn. The cost (a few milliseconds) is paid once per page.
            guard let provider = CGDataProvider(data: page.jpegData as CFData),
                  let jpegImage = CGImage(
                      jpegDataProviderSource: provider,
                      decode: nil, shouldInterpolate: true,
                      intent: .defaultIntent
                  ) else { return false }

            let pageInfo: [CFString: Any] = ownMediaBox.map { [kCGPDFContextMediaBox: $0] } ?? [:]
            ctx.beginPDFPage(pageInfo as CFDictionary)

            ctx.draw(jpegImage, in: pageBox)

            // Invisible text layer for Searchable Redaction.
            // Drawing order: image first, then invisible text on top.
            // Matches standard sandwich PDF structure (ISO 32000, clause 5C.3).
            // Debug builds alone, as the builder in
            // `PageRasterizer.prepareTextLayer`.
            #if DEBUG
            if let entries = page.textLayerEntries, !entries.isEmpty {
                TextLayerReconstructor.drawInvisibleTextLayer(
                    context: ctx,
                    entries: entries,
                    pageSize: page.size,
                    redactionRects: page.redactionRectsInPoints,
                    rotation: page.rotation,
                    laidOut: page.hiddenTextLines
                )
            }
            #endif

            ctx.endPDFPage()
            return true
        }
        // The decode guard above returns false when a page's JPEG fails to
        // decode, so a dropped page is never counted (writtenPageCount postcondition).
        if didWrite { _writtenPageCount += 1 }
    }

    /// Close the PDF context and apply file protection. Pages were already
    /// drawn by `appendPage`, so this only finishes the stream. If `begin` ran
    /// but no page was appended, the context is opened here and closed empty,
    /// matching the prior model's zero-page output. After `finalize` returns
    /// the file at `tempURL` is complete and the caller performs the atomic
    /// rename to the final output URL.
    public func finalize() {
        guard !finalized, let ctx = openContextIfNeeded() else { return }
        finalized = true

        ctx.closePDF()
        context = nil

        // The writer's own values, read before they are replaced, for the
        // read-back below. In memory only: they name the system build and
        // the moment the file was written.
        let originals = MetaReadBack.originals(of: tempURL)

        // The system writer auto-injects a `/Producer` literal naming
        // the OS version and build that wrote the file, and `/CreationDate`
        // and `/ModDate` literals carrying the moment it was written.
        // CGPDFContext exposes none of these keys in its auxiliary
        // dictionary, so the values are rewritten here, after the context
        // closes: byte-length-preserving in-place patches that replace each
        // string's contents with a fixed value (the producer's freed bytes
        // become whitespace between dictionary entries; each date is
        // overwritten at its exact length), so every xref offset stays
        // valid. Any anomaly leaves that literal untouched — the export
        // never fails on this step, unless a literal was left part-written
        // (`infoPatchesWhole`, which the coordinator reads before promotion).
        #if DEBUG
        let skipsFixedValues = Self.finalizeSkipsFixedValues
        #else
        let skipsFixedValues = false
        #endif
        if !skipsFixedValues {
            let rewrite = Self.overwriteInfoLiteralsReporting(at: tempURL)
            infoDictionaryWay = rewrite.way
            _infoPatchesWhole = rewrite.whole
        }

        // The writer also stamps a random per-export `/ID` pair in the
        // trailer. Both halves are rewritten, at their exact offsets, to the
        // identifier derived from the file's own bytes (`PDFFileIdentifier`)
        // — after the literal rewrite above, so the digest covers the fixed
        // values. Same contract: length-preserving, any anomaly leaves the
        // pair untouched and only logs.
        #if DEBUG
        let skipsIdentifier = Self.finalizeSkipsIdentifier
        #else
        let skipsIdentifier = false
        #endif
        if !skipsIdentifier { Self.overwriteFileIdentifier(at: tempURL) }

        // The file read back as a whole: the fixed values, the derived
        // identifier, and none of the writer's own values left in its bytes.
        // The coordinator keeps the file only when this holds.
        _metaReadBack = MetaReadBack.check(url: tempURL, originals: originals)
        #if DEBUG
        if Self.readBackAccepts { _metaReadBack = .held }
        #endif

        // Apply `.complete` file protection to the finalized temp
        // file. PipelineCoordinator.downgradeTempProtectionOnSessionClose()
        // downgrades the whole session subtree to
        // `.completeUntilFirstUserAuthentication` on document close via
        // `TempFileHardening.downgradeTree(at:to:)`. Best-effort:
        // errors here are non-fatal — caller's defer block removes the temp
        // file on failure, and an unprotected file is no worse than the
        // prior contract. We deliberately do NOT throw.
        try? TempFileHardening.applyProtection(tempURL, level: .complete)
    }

    // MARK: - What the producer says it did

    /// Which way found the information dictionary for the rewrite; nil until
    /// `finalize` has run it.
    private var infoDictionaryWay: RunRecord.InfoDictionaryWay?

    /// The producer's own account of this file, for the run's record: the
    /// SHA-256 of each page's picture, and which way found the information
    /// dictionary. Read after `finalize`; nothing in the producer reads it
    /// back.
    public var produced: RunRecord.Produced {
        var produced = RunRecord.Produced()
        produced.pageImageDigests = pageImageDigests
        produced.infoDictionary = infoDictionaryWay
        produced.metaReadBack = finalized ? _metaReadBack : nil
        return produced
    }

    // MARK: - Info literal rewrite

    /// The fixed `/Producer` value written into finalized files. A constant —
    /// identical across devices, OS versions, and app versions — so the field
    /// carries no information about the producing system.
    static let fixedProducerValue = "Resecta"

    /// The fixed `/CreationDate` and `/ModDate` value written into finalized
    /// files. The system writer stamps both with the export moment spelled
    /// `D:YYYYMMDDHHmmSSZ00'00'` (23 bytes); this constant has the same
    /// length, so the rewrite is a straight overwrite and the fields carry
    /// no information about when the file was written.
    static let fixedDateValue = "D:20000101000000Z00'00'"

    /// One `/Info` literal the finalize step rewrites: the key as the writer
    /// spells it, the fixed replacement, and whether a longer existing value
    /// is absorbed by space padding after the closing paren (the producer,
    /// whose length varies by OS build) or must match the replacement's
    /// length exactly (the dates).
    private struct InfoLiteralRewrite {
        let key: String
        let replacement: String
        let padsToLength: Bool
        var keyToken: Data { Data("/\(key)".utf8) }
    }

    private static let infoLiteralRewrites: [InfoLiteralRewrite] = [
        InfoLiteralRewrite(key: "Producer", replacement: fixedProducerValue, padsToLength: true),
        InfoLiteralRewrite(key: "CreationDate", replacement: fixedDateValue, padsToLength: false),
        InfoLiteralRewrite(key: "ModDate", replacement: fixedDateValue, padsToLength: false),
    ]

    private static let infoRewriteLogger = Logger(
        subsystem: "app.resecta.engine", category: "pdf-reconstructor")

    /// Replace the contents of the single `/Producer (…)`, `/CreationDate (…)`
    /// and `/ModDate (…)` literals of the file's information dictionary with
    /// the fixed values, preserving the total byte length, and say which way
    /// found the dictionary.
    ///
    /// The dictionary is looked for in two ways, in this order. First through
    /// the file's own index (`PDFTrailerLocator`): the literals are looked
    /// for inside the dictionary the trailer names, and nowhere else, so a
    /// dictionary that lies before the tail window is reached and a
    /// look-alike elsewhere is never chosen by it. Then, on every exit of
    /// that way (a rewrite, every literal declining, a refusal, an I/O
    /// error), the search of the file's tail below runs exactly as it did
    /// before the index was read, so no file fares worse than before: what
    /// that search rewrites, a look-alike in the tail included, is rewritten
    /// here too.
    /// The producer
    /// replacement writes `value + ")"` and pads the remainder with spaces
    /// *after* the closing paren, inside the `/Info` dictionary, where
    /// whitespace between entries is insignificant; each date is overwritten
    /// at its exact length. The file is patched in place through a
    /// `FileHandle` — nothing else moves, so every xref offset stays valid
    /// and image streams are never re-encoded. Running the rewrite again on
    /// its own output changes nothing.
    ///
    /// A literal is the key followed by any PDF whitespace, or none, and an
    /// opening paren: the iOS 26 writer puts a space there, the iOS 27
    /// writer a newline after `/CreationDate`.
    ///
    /// Guards (each leaves that one literal untouched, the other literals
    /// are still processed, and the export never fails): no literal in the
    /// tail window, more than one, an unterminated literal, an
    /// existing producer value shorter than the fixed one, or a date value
    /// whose length differs from the fixed one's.
    #if DEBUG
    /// Test seam: the step of the first way that fails as an I/O error
    /// would, before the file is read, before its second write, or part-way
    /// through its first write.
    enum IndexWayFault: Sendable { case read, secondWrite, shortFirstWrite }
    @TaskLocal static var indexWayFault: IndexWayFault?
    /// Test seam: the second way's first write fails part-way.
    @TaskLocal static var tailShortFirstWrite = false
    /// Test seam: writing a part-written patch again whole fails too.
    @TaskLocal static var rewriteWholeFails = false
    /// Test seams for the read-back: `finalize` leaves the writer's three
    /// values, or its identifier pair, as the writer wrote them.
    @TaskLocal static var finalizeSkipsFixedValues = false
    @TaskLocal static var finalizeSkipsIdentifier = false
    /// Test seam: the read-back reads as held whatever the file holds, so a
    /// test can show what the gate's other conditions stop on their own.
    @TaskLocal static var readBackAccepts = false
    /// Test seam: `appendPage` hands the page at this index to the draw as
    /// bytes that do not decode, so it is counted as appended and not
    /// written, as a page the decode guard drops.
    @TaskLocal static var appendDropsPage: Int?
    #endif

    @discardableResult
    static func overwriteInfoLiterals(at url: URL) -> RunRecord.InfoDictionaryWay {
        overwriteInfoLiteralsReporting(at: url).way
    }

    /// The rewrite, and whether every patch whose write began was written
    /// whole. False only when a write threw part-way and writing that patch
    /// again whole failed too: the file may then hold the rest of an old
    /// value, and `finalize` records it so the file is never promoted.
    static func overwriteInfoLiteralsReporting(at url: URL) -> (way: RunRecord.InfoDictionaryWay, whole: Bool) {
        let (first, firstWhole) = overwriteInfoLiteralsThroughIndex(at: url)
        // The second way runs after the first on every exit, as it ran
        // before the index was read: every literal it rewrites on a file is
        // rewritten here too, so no file fares worse. A literal the first way
        // already rewrote reads as the fixed value and is written again
        // unchanged.
        let (tailRewrote, tailWhole) = tailWay(at: url)
        let whole = firstWhole && tailWhole
        switch first {
        case .rewrote: return (.byIndex, whole)
        case .nothingRewritten: return (.byIndexNothingRewritten, whole)
        case .cutShort: return (.byIndexCutShort, whole)
        case .refused(let reason):
            return (tailRewrote ? .byTail(indexRefused: reason) : .neither(indexRefused: reason), whole)
        }
    }

    /// What the first way did to the file.
    private enum IndexWayResult {
        /// At least one literal of the dictionary the index names was rewritten.
        case rewrote
        /// Every literal of that dictionary declined.
        case nothingRewritten
        /// At least one literal was rewritten, or a write had begun, then an
        /// I/O error stopped the way.
        case cutShort
        /// The way rewrote nothing: the index refused, or an I/O error came first.
        case refused(RunRecord.IndexRefusal)
    }

    /// A patch whose write has begun: its place in the file and its bytes.
    private typealias Patch = (offset: UInt64, bytes: Data)

    /// Writes `patch` at its place through `handle`, setting `inFlight` from
    /// the moment the write may change a byte until it has written them all.
    private static func write(_ patch: Patch, with handle: FileHandle, inFlight: inout Patch?,
                              cutPartWay: Bool) throws {
        try handle.seek(toOffset: patch.offset)
        inFlight = patch
        if cutPartWay {
            try handle.write(contentsOf: patch.bytes.prefix(patch.bytes.count / 2))
            throw CocoaError(.fileWriteUnknown)
        }
        try handle.write(contentsOf: patch.bytes)
        inFlight = nil
    }

    /// After an I/O error: a patch whose write began may have left the start
    /// of the fixed value and, after it, the rest of the old one, which the
    /// next search would read past. It is written again whole through a new
    /// handle. True when nothing was in flight or that write succeeded.
    private static func writeAgainWhole(_ inFlight: Patch?, at url: URL) -> Bool {
        guard let patch = inFlight else { return true }
        #if DEBUG
        if rewriteWholeFails { return false }
        #endif
        guard let again = try? FileHandle(forUpdating: url) else { return false }
        defer { try? again.close() }
        guard (try? again.seek(toOffset: patch.offset)) != nil,
              (try? again.write(contentsOf: patch.bytes)) != nil else { return false }
        return true
    }

    /// The first way: the literals of the dictionary the trailer names, and
    /// nowhere else.
    private static func overwriteInfoLiteralsThroughIndex(at url: URL) -> (IndexWayResult, whole: Bool) {
        var rewrote = false
        var inFlight: Patch?
        do {
            // The file is read mapped and the dictionary's bytes copied out
            // (at most 4,096), so the mapping is released before the handle
            // writes.
            #if DEBUG
            if indexWayFault == .read { throw CocoaError(.fileReadUnknown) }
            #endif
            let fileData = try Data(contentsOf: url, options: .alwaysMapped)
            let byIndex: (start: Int, dictionary: Data)
            switch PDFTrailerLocator.locate(in: fileData) {
            case .found(let found):
                byIndex = (found.dictionary.lowerBound, fileData.subdata(in: found.dictionary))
            case .refused(let reason):
                return (.refused(reason), true)
            }

            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            for rewrite in infoLiteralRewrites {
                guard let patch = rewriteBytes(for: rewrite, in: byIndex.dictionary) else { continue }
                var cutPartWay = false
                #if DEBUG
                if indexWayFault == .secondWrite, rewrote { throw CocoaError(.fileWriteUnknown) }
                cutPartWay = indexWayFault == .shortFirstWrite && !rewrote
                #endif
                try write((UInt64(byIndex.start + patch.offset), patch.bytes), with: handle, inFlight: &inFlight,
                          cutPartWay: cutPartWay)
                rewrote = true
            }
            return (rewrote ? .rewrote : .nothingRewritten, true)
        } catch { // LegalPhrases:safe (Swift keyword)
            // Mechanism-only logging; the second way runs next in any case.
            infoRewriteLogger.warning(
                "info literal rewrite through the index failed (metadata: \(error.localizedDescription, privacy: .public))")
            let whole = writeAgainWhole(inFlight, at: url)
            return (rewrote || inFlight != nil ? .cutShort : .refused(.readOrWriteFailed), whole)
        }
    }

    /// The second way: the search of the file's last 262,144 bytes for the
    /// three literals, as it ran before the index was read, byte for byte.
    /// True when it rewrote at least one literal.
    static func overwriteInfoLiteralsInTail(at url: URL) -> Bool {
        tailWay(at: url).rewrote
    }

    /// The second way, and whether every patch whose write began was written
    /// whole (see `writeAgainWhole`).
    private static func tailWay(at url: URL) -> (rewrote: Bool, whole: Bool) {
        var rewritten = false
        var inFlight: Patch?
        do {
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }

            // The writer emits the `/Info` dictionary in the file's tail, but
            // font objects (Searchable mode's subset font program) can land
            // between it and the xref — measured 12.6 KB from EOF on the
            // macOS tooling destination, 4.3 KB on iOS. 256 KB covers both
            // layouts with wide margin while keeping page image streams out
            // of the search space. One read serves all three literals.
            let fileSize = try handle.seekToEnd()
            let windowLength = min(fileSize, 262_144)
            let windowStart = fileSize - windowLength
            try handle.seek(toOffset: windowStart)
            guard let window = try handle.read(upToCount: Int(windowLength)),
                  !window.isEmpty else { return (false, true) }

            for rewrite in infoLiteralRewrites {
                guard let patch = rewriteBytes(for: rewrite, in: window) else { continue }
                var cutPartWay = false
                #if DEBUG
                cutPartWay = tailShortFirstWrite && !rewritten
                #endif
                try write((windowStart + UInt64(patch.offset), patch.bytes), with: handle, inFlight: &inFlight,
                          cutPartWay: cutPartWay)
                rewritten = true
            }
            return (rewritten, true)
        } catch { // LegalPhrases:safe (Swift keyword)
            // Mechanism-only logging; the export proceeds with
            // the writer's own values rather than failing, unless a patch
            // was left part-written.
            infoRewriteLogger.warning(
                "info literal rewrite skipped (metadata: \(error.localizedDescription, privacy: .public))")
            // A patch written again whole is a literal rewritten.
            let whole = writeAgainWhole(inFlight, at: url)
            return (rewritten || (inFlight != nil && whole), whole)
        }
    }

    /// Locate `rewrite`'s literal in `window` and build the bytes that replace
    /// its value-through-paren range, or `nil` (after logging) when a guard
    /// says to leave it alone. `offset` is relative to the window's start.
    private static func rewriteBytes(
        for rewrite: InfoLiteralRewrite, in window: Data
    ) -> (offset: Int, bytes: Data)? {
        let replacement = Data(rewrite.replacement.utf8)
        let key = rewrite.key

        let valueStarts = literalValueStarts(of: rewrite.keyToken, in: window)
        guard let valueStart = valueStarts.first else {
            infoRewriteLogger.info(
                "\(key, privacy: .public) literal not present in tail; left unchanged")
            return nil
        }
        guard valueStarts.count == 1 else {
            infoRewriteLogger.warning(
                "multiple \(key, privacy: .public) literals in tail; left unchanged")
            return nil
        }

        // Escape-aware scan for the literal's closing paren: a backslash
        // escapes the next byte, and unescaped balanced paren pairs are
        // legal inside a PDF literal string.
        var index = valueStart
        var depth = 1
        var closeIndex: Data.Index?
        while index < window.endIndex {
            let byte = window[index]
            if byte == 0x5C {  // backslash
                index = window.index(index, offsetBy: 2, limitedBy: window.endIndex)
                    ?? window.endIndex
                continue
            }
            if byte == 0x28 { depth += 1 }  // "("
            if byte == 0x29 {               // ")"
                depth -= 1
                if depth == 0 { closeIndex = index; break }
            }
            index = window.index(after: index)
        }
        guard let close = closeIndex else {
            infoRewriteLogger.warning(
                "unterminated \(key, privacy: .public) literal in tail; left unchanged")
            return nil
        }

        let valueLength = window.distance(from: valueStart, to: close)
        if rewrite.padsToLength {
            guard valueLength >= replacement.count else {
                infoRewriteLogger.warning(
                    "\(key, privacy: .public) literal shorter than the fixed value; left unchanged")
                return nil
            }
        } else {
            guard valueLength == replacement.count else {
                infoRewriteLogger.warning(
                    "\(key, privacy: .public) literal length unexpected; left unchanged")
                return nil
            }
        }

        // value bytes + ")" + space padding == the replaced range exactly
        // (the padding is empty for an exact-length date).
        var bytes = replacement
        bytes.append(0x29)  // ")"
        bytes.append(Data(repeating: 0x20, count: valueLength - replacement.count))
        let offset = window.distance(from: window.startIndex, to: valueStart)
        return (offset, bytes)
    }

    /// The index just past the opening paren of every `keyToken` literal in
    /// `window`: the key, then PDF whitespace or none, then `(`. A longer
    /// name that starts with the key (`/CreationDateX`) continues with a
    /// regular character and is not one.
    private static func literalValueStarts(of keyToken: Data, in window: Data) -> [Data.Index] {
        var starts: [Data.Index] = []
        var searchFrom = window.startIndex
        while searchFrom < window.endIndex,
              let hit = window.range(of: keyToken, in: searchFrom..<window.endIndex) {
            searchFrom = hit.upperBound
            var index = hit.upperBound
            while index < window.endIndex, isPDFWhitespace(window[index]) { index += 1 }
            if index < window.endIndex, window[index] == 0x28 { starts.append(index + 1) }  // "("
        }
        return starts
    }

    /// PDF whitespace (ISO 32000-1 §7.2.2): NUL, tab, line feed, form feed,
    /// carriage return, space.
    private static func isPDFWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 0x09 || byte == 0x0C || byte == 0x00
    }

    // MARK: - File identifier rewrite

    /// Replace both payloads of the trailer's `/ID [ <…> <…> ]` pair with
    /// the 32 hex characters of the identifier derived from the file's
    /// contents: the first 16 bytes of SHA-256 over the whole file with both
    /// payloads zeroed (`PDFFileIdentifier`). Each payload is overwritten
    /// at its exact length through a `FileHandle`, so nothing else moves and
    /// every xref offset stays valid. Zeroing before hashing makes the
    /// digest independent of the pair's current value, so running the
    /// rewrite again on its own output changes nothing, and two exports of
    /// identical content end with the same pair.
    ///
    /// Guards (each leaves the pair untouched and the export never fails):
    /// no `/ID [` marker where it is looked for (inside the trailer the
    /// file's index names, or, where the index cannot be followed, in the
    /// tail window), more than one, or a pair that
    /// is not two 32-character hex strings closed by `]`. The file is read
    /// memory-mapped for the digest and the mapping is released before the
    /// handle writes.
    static func overwriteFileIdentifier(at url: URL) {
        do {
            let patch: (location: PDFFileIdentifier.Location, payload: Data)? = try {
                let fileData = try Data(contentsOf: url, options: .alwaysMapped)
                guard let location = PDFFileIdentifier.location(in: fileData) else {
                    return nil
                }
                let digest = PDFFileIdentifier.digest(of: fileData, zeroing: location)
                return (location, PDFFileIdentifier.hexPayload(for: PDFFileIdentifier.identifier(from: digest)))
            }()
            guard let patch else {
                infoRewriteLogger.info("file identifier pair not in the writer's shape; left unchanged")
                return
            }
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            for range in [patch.location.first, patch.location.second] {
                try handle.seek(toOffset: UInt64(range.lowerBound))
                try handle.write(contentsOf: patch.payload)
            }
        } catch { // LegalPhrases:safe (Swift keyword)
            infoRewriteLogger.warning(
                "file identifier rewrite skipped (metadata: \(error.localizedDescription, privacy: .public))")
        }
    }

    // MARK: - JPEG Encoding

    /// Encode the page's `CGImage` to JPEG (q=0.92) and return a fully
    /// populated `BufferedPage`. Failure throws `reconstructionFailed`.
    /// Nonisolated `static` so the actor can call it without re-entering
    /// itself; the work is pure data transformation.
    private static func encodeBufferedPage(from output: PageOutput) throws -> BufferedPage {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data, "public.jpeg" as CFString, 1, nil
        ) else {
            throw PipelineError.redactionError(.reconstructionFailed)
        }
        CGImageDestinationAddImage(dest, output.image, [
            kCGImageDestinationLossyCompressionQuality: 0.92
        ] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {
            throw PipelineError.redactionError(.reconstructionFailed)
        }
        return BufferedPage(
            jpegData: data as Data,
            size: output.size,
            textLayerEntries: output.textLayerEntries,
            redactionRectsInPoints: output.redactionRectsInPoints,
            rotation: output.rotation,
            hiddenTextLines: output.hiddenTextLines
        )
    }
}
