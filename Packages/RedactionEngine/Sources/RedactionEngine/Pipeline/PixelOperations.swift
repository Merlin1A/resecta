import CoreGraphics
import PDFKit
#if canImport(UIKit)
import UIKit
#endif
import os

// Bitmap context, coordinate
// conversion, fill application, and pixel verification.

// MARK: - Signpost (Zeroize Instrumentation)

/// Shared signposter for zeroize-overhead measurement. The signpost
/// interval covers a single `memset_s` call so test fixtures can
/// derive p95 cost.
private let zeroizeSignposter = OSSignposter(
    subsystem: "app.resecta.engine",
    category: "Zeroize"
)

// MARK: - Bitmap Context

/// Create a bitmap context with sRGB color space and BGRA pixel layout.
/// Returns nil if non-premultiplied alpha is requested (iOS restriction).
func createBitmapContext(width: Int, height: Int) -> CGContext? {
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
    let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue
                   | CGImageAlphaInfo.premultipliedFirst.rawValue
    let bytesPerRow = ((width * 4) + 0x0F) & ~0x0F  // 16-byte SIMD alignment
    return CGContext(
        data: nil, width: width, height: height,
        bitsPerComponent: 8, bytesPerRow: bytesPerRow,
        space: colorSpace, bitmapInfo: bitmapInfo
    )
}

// MARK: - Pixel Buffer Zeroize

/// Namespace for pixel-buffer routines that are not naturally part of
/// fill / verify / render. Caseless enum (Swift idiomatic namespace).
public enum PixelOperations {

    /// Canonical helper for clearing a bitmap context's backing pixel
    /// buffer. Uses `memset_s` so the compiler cannot elide the wipe
    /// even when the context is about to be freed (C11 §K.3.7.4.1
    /// mandates the call is performed). Called from `PageRasterizer`
    /// after `makeImage()` returns and from `BitmapContextPool.checkIn`;
    /// the latter is the canonical guard intended to prevent pixel
    /// data from surviving a pool reuse cycle.
    ///
    /// Mechanism: zeroes `bytesPerRow * height` bytes — the full
    /// backing allocation including any SIMD-alignment padding.
    ///
    /// SECURITY: this routine is designed to reduce the risk of source
    /// pixel data persisting in heap memory after fill/verify
    /// completes; it does not address copies CoreGraphics may have
    /// made into image caches during `makeImage()`.
    static func zeroizeBitmapBuffer(_ context: CGContext) {
        guard let data = context.data else { return }
        let byteCount = context.bytesPerRow * context.height
        guard byteCount > 0 else { return }

        let signpostID = zeroizeSignposter.makeSignpostID()
        let interval = zeroizeSignposter.beginInterval(
            "Zeroize", id: signpostID, "bytes=\(byteCount)"
        )
        // memset_s — C11 K.3.7.4.1 mandates the call is performed (cannot
        // be optimized away even when the buffer is about to be released).
        memset_s(data, byteCount, 0, byteCount)
        zeroizeSignposter.endInterval("Zeroize", interval)
    }
}

// MARK: - Coordinate Conversion

/// Compute post-rotation visual dimensions.
/// bounds(for:) returns raw/un-rotated dimensions (R-1 confirmed, Experiment D).
///
/// `PDFPage.rotation` is always one of {0, 90, 180, 270}: PDFKit rounds a
/// `/Rotate` that is not a right angle to the nearest quarter turn, while
/// CoreGraphics (`CGPDFPage.rotationAngle`) keeps the raw value. The
/// pre-flight (`validatePageGeometry`) refuses a page on which the two
/// disagree, so every rendered page is in the frame this switch covers.
public func effectiveBounds(_ rawBounds: CGRect, rotation: Int) -> CGRect {
    switch rotation {
    case 90, 270:
        return CGRect(x: rawBounds.origin.x, y: rawBounds.origin.y,
                      width: rawBounds.height, height: rawBounds.width)
    default:
        return rawBounds
    }
}

/// Convert normalized coordinates (0–1, bottom-left origin) to pixel
/// coordinates in the fill bitmap context (bottom-left origin), on the
/// page's CONTENT basis: `content` is how many pixels the page's content
/// spans on each side (`PageRasterizer.rasterContentSize`, S·d / 4608 for a
/// side of S sixty-fourths at d dots per inch), not the bitmap's count.
///
/// SECURITY NOTE: the bitmap is ⌈S·d / 4608⌉ on each side, up to 1.06 px
/// larger than the content (which spans side × dpi / 72) on a side the
/// raster rule gains a pixel on. A rect scaled by the BITMAP's count could
/// then sit more than one pixel above or right of the content near the far
/// edge, and leave the row holding a glyph's edge unfilled. On the content
/// basis the rect sits under d / 4608 px from the content (S·d / 4608 is at
/// most that far past side × dpi / 72), inside the halo below.
func normalizedToFillPixels(_ normalized: CGRect, content: CGSize) -> CGRect {
    let clamped = normalized.clampedToNormalized()
    let aligned = CGRect(
        x: clamped.minX * content.width,
        y: clamped.minY * content.height,
        width: clamped.width * content.width,
        height: clamped.height * content.height
    ).pixelAligned()
    // Expand 1 px outward beyond pixel alignment: it covers the boundary
    // row/column of the small offset between the two bases and of the
    // renderer's anti-aliasing. Strictly over-redacting (the safe
    // direction). Page edges need no special case — fills clip at the
    // bitmap and verifyFill clamps. Empty aligned rects stay empty so
    // degenerate regions remain no-ops. Do NOT shrink the bitmap instead:
    // floor() would crop a column of real page content out of the output.
    return aligned.isEmpty ? aligned : aligned.insetBy(dx: -1, dy: -1)
}

/// `normalizedToFillPixels(_:content:)` for a bitmap whose content spans it
/// exactly (a bitmap drawn in pixels, as a test draws one). A page raster
/// maps on its content basis instead.
func normalizedToFillPixels(
    _ normalized: CGRect,
    bitmapWidth: Int,
    bitmapHeight: Int
) -> CGRect {
    normalizedToFillPixels(normalized, content: CGSize(width: bitmapWidth, height: bitmapHeight))
}

// MARK: - Pixel Alignment

extension CGRect {
    /// Expand to integer pixel boundaries. Prevents partial-pixel fills
    /// that could leak original content through anti-aliased edges.
    func pixelAligned() -> CGRect {
        CGRect(x: floor(minX), y: floor(minY),
               width: ceil(maxX) - floor(minX),
               height: ceil(maxY) - floor(minY))
    }
}

// MARK: - Fill Application (cancellation bands)

/// Width of a scanline band for cooperative cancellation checks.
/// Locked at 256 rows: large enough that the per-band overhead is
/// negligible relative to fill/verify work, small enough that the worst-case
/// cancellation latency on a 5000×5000 region stays inside the 50 ms p95
/// budget on iPhone 17 simulator. Do not change without re-running
/// `CancellationLatencyTests` and the engine performance baseline.
internal let cancellationBandRows: Int = 256

/// Apply opaque fills over redaction regions, mapped on the page's content
/// basis (`content`); the region path, for a page the plan does not paint.
///
/// Each region's pixel rect is split into 256-row scanline bands so
/// `Task.checkCancellation()` can run between bands. The bands tile exactly
/// across pixel-aligned integer rows, so there is no overlap, no gap, and no
/// anti-aliasing seam between adjacent bands (blend mode is `.copy` and
/// anti-aliasing is disabled).
///
/// `content`: the page's content basis (`normalizedToFillPixels(_:content:)`);
/// nil for a bitmap whose content spans it exactly.
func applyRedactionFills(
    context: CGContext,
    regions: [RedactionRegion],
    fillColor: FillColor,
    content: CGSize? = nil
) throws {
    let basis = content ?? CGSize(width: context.width, height: context.height)
    context.setBlendMode(.copy)           // R = S, regardless of destination
    context.setShouldAntialias(false)     // No edge blending
    context.setFillColor(fillColor.cgColor)

    for region in regions {
        let pixelRect = normalizedToFillPixels(region.normalizedRect, content: basis)
        // Fill in 256-row bands with a cancellation check between
        // bands. Region rects are already pixel-aligned (see
        // normalizedToFillPixels → pixelAligned), so integer banding is safe.
        try fillBands(context: context, rect: pixelRect)
    }
}

/// One rectangle of whole pixels filled opaque in 256-row bands, with a
/// cancellation check between bands (as `applyRedactionFills` fills).
func fillInBands(context: CGContext, rect: CGRect, fillColor: FillColor) throws {
    context.setBlendMode(.copy)
    context.setShouldAntialias(false)
    context.setFillColor(fillColor.cgColor)
    try fillBands(context: context, rect: rect)
}

/// The band loop, in the context's current fill state.
private func fillBands(context: CGContext, rect pixelRect: CGRect) throws {
    let minY = Int(pixelRect.minY)
    let maxY = Int(pixelRect.maxY)
    guard maxY > minY else { return }

    var bandStart = minY
    while bandStart < maxY {
        try Task.checkCancellation()
        let bandEnd = min(bandStart + cancellationBandRows, maxY)
        let band = CGRect(
            x: pixelRect.minX,
            y: CGFloat(bandStart),
            width: pixelRect.width,
            height: CGFloat(bandEnd - bandStart)
        )
        context.fill(band)
        bandStart = bandEnd
    }
}

// MARK: - Post-Fill Pixel Verification

/// Read back raw pixels to confirm fill is complete. Uses memcmp with
/// NEON SIMD for ARM64 (283x faster than pixel-by-pixel per Experiment J1.1).
/// Accounts for Y-flip between context coordinates and memory layout.
///
/// A cooperative `Task.checkCancellation()` runs every
/// `cancellationBandRows` (256) rows so a long verify on a large region
/// surrenders within the 50 ms p95 cancellation budget. Throws
/// `CancellationError` on cancel; returns `Bool` for the verification result
/// itself.
func verifyFill(
    context: CGContext,
    rect: CGRect,
    expectedColor: ExpectedPixelBGRA
) throws -> Bool {
    guard let data = context.data else { return false }
    let buffer = data.assumingMemoryBound(to: UInt8.self)
    let bpr = context.bytesPerRow
    let bitmapHeight = context.height
    let bitmapWidth = context.width
    let aligned = rect.pixelAligned()

    // Clamp to bitmap bounds. pixelAligned() can produce rects exceeding
    // bitmap dimensions when normalizedRect extends slightly past 1.0.
    let minX = max(0, Int(aligned.minX))
    let minY = max(0, Int(aligned.minY))
    let maxX = min(bitmapWidth, Int(aligned.maxX))
    let maxY = min(bitmapHeight, Int(aligned.maxY))
    guard minX < maxX, minY < maxY else { return false }

    let fillWidth = maxX - minX
    let compareBytes = fillWidth * 4

    // Build reference row buffer using memset_pattern4.
    // Pattern byte order matches BGRA layout: [B, G, R, A].
    var pattern: (UInt8, UInt8, UInt8, UInt8) = (
        expectedColor.b, expectedColor.g, expectedColor.r, expectedColor.a
    )
    let expectedRow = UnsafeMutablePointer<UInt8>.allocate(capacity: compareBytes)
    defer { expectedRow.deallocate() }
    withUnsafePointer(to: &pattern) { patternPtr in
        memset_pattern4(expectedRow, patternPtr, compareBytes)
    }

    var rowsSinceCheck = 0
    for contextY in minY..<maxY {
        // Cooperative cancellation every 256 rows. We check at the top
        // of each band so a freshly cancelled task surrenders before doing
        // another 256-row scan.
        if rowsSinceCheck == 0 {
            try Task.checkCancellation()
        }
        // Experiment B: CGBitmapContext memory row 0 = top of image,
        // but context coordinate y=0 = bottom of image.
        let memoryRow = bitmapHeight - 1 - contextY
        let rowPtr = buffer + memoryRow * bpr + minX * 4

        if memcmp(rowPtr, expectedRow, compareBytes) != 0 {
            return false
        }
        rowsSinceCheck += 1
        if rowsSinceCheck >= cancellationBandRows {
            rowsSinceCheck = 0
        }
    }
    return true
}

// MARK: - Ink growth

/// How far a fill may grow past its region to cover the ink that crosses its
/// edge: a quarter of the region's shorter side (the font's height for a
/// line of text), at least 2 px and at most 64 px.
func inkGrowthLimit(for fillRect: CGRect) -> Int {
    min(64, max(2, Int((0.25 * min(fillRect.width, fillRect.height)).rounded())))
}

/// Levels of 255 a pixel must differ from the paper around a fill, on some
/// channel, to count as ink the fill grows over. Well above scanner noise and
/// compression ringing; ordinary text, accents and rules clear it.
let inkGrowthContrast: Int = 64

/// The most colours tied for the paper that the growth is read against one by
/// one. Each tied colour costs one full pass of the growth, so a frame tied
/// hundreds of ways would cost hundreds of passes. A frame tied more ways than
/// this is covered to its whole search window instead: more than the passes
/// would cover, and the same in every process. The scans measured tied at
/// most 40 ways.
let inkGrowthMostTiedPapers = 40

/// The fill rect grown to cover the rendered ink that crosses its edge — an
/// accent above a selection rectangle, an italic overhang past it, a stroke
/// the box cuts through — read on the page as rendered, BEFORE any fill.
/// Ink is a pixel more than `inkGrowthContrast` from the paper colour (the
/// most common colour on the frame of the search window). When colours tie
/// for most common, the growth is read against each of them in turn and the
/// rects are joined (`inkGrowthPapers`); when more than
/// `inkGrowthMostTiedPapers` tie, the fill grows to the whole search window
/// instead, with no pass per colour. The growth follows only ink
/// 8-connected to ink inside the fill's edge, and stops at `inkGrowthLimit`
/// past the fill on every side, so a rule or a neighbouring word that touches
/// the box costs at most that margin. Nil when no ink crosses the edge (the
/// fill is unchanged) and the frame is not tied past the cap.
/// `fillRect` is in bitmap pixels with a bottom-left origin, as
/// `normalizedToFillPixels` returns it.
/// `limitRect`, in the same pixels, can widen the limit: the growth starts
/// at `fillRect`'s edge and reaches up to the larger of
/// `inkGrowthLimit(for: fillRect)` and `inkGrowthLimit(for: limitRect)` past
/// it, so never less far than `fillRect` alone. A region slid onto the page
/// past its left or bottom edge keeps its own limit where its margin's edge
/// is cut by the page to a sliver. Both are clipped to the bitmap first;
/// nil, or a `limitRect` wholly off the bitmap, keeps `fillRect`'s.
func inkGrowthRect(context: CGContext, fillRect: CGRect, limitRect: CGRect? = nil) throws -> CGRect? {
    guard let data = context.data, !fillRect.isEmpty else { return nil }
    let buffer = data.assumingMemoryBound(to: UInt8.self)
    let width = context.width, height = context.height, bytesPerRow = context.bytesPerRow
    let bounds = CGRect(x: 0, y: 0, width: width, height: height)
    let fill = fillRect.intersection(bounds)
    guard !fill.isNull, !fill.isEmpty else { return nil }
    let limitFill = limitRect?.intersection(bounds) ?? .null
    let g = max(inkGrowthLimit(for: fill), inkGrowthLimit(for: limitFill.isNull || limitFill.isEmpty ? fill : limitFill))
    let fx0 = Int(fill.minX), fy0 = Int(fill.minY), fx1 = Int(fill.maxX), fy1 = Int(fill.maxY)
    let wx0 = max(0, fx0 - g), wy0 = max(0, fy0 - g)
    let wx1 = min(width, fx1 + g), wy1 = min(height, fy1 + g)
    guard wx0 < fx0 || wy0 < fy0 || wx1 > fx1 || wy1 > fy1 else { return nil }
    try Task.checkCancellation()

    func pixel(_ x: Int, _ y: Int) -> UnsafeMutablePointer<UInt8> {
        buffer + (height - 1 - y) * bytesPerRow + x * 4
    }
    // The paper: the colours most common on the window's outer frame.
    var counts: [UInt32: Int] = [:]
    func tally(_ x: Int, _ y: Int) {
        let p = pixel(x, y)
        counts[UInt32(p[0]) | UInt32(p[1]) << 8 | UInt32(p[2]) << 16 | UInt32(p[3]) << 24, default: 0] += 1
    }
    for x in wx0..<wx1 { tally(x, wy0); tally(x, wy1 - 1) }
    for y in wy0..<wy1 { tally(wx0, y); tally(wx1 - 1, y) }
    func isInsideFill(_ x: Int, _ y: Int) -> Bool { x >= fx0 && x < fx1 && y >= fy0 && y < fy1 }

    // The growth read against one paper colour.
    func grown(against paperKey: UInt32) -> CGRect? {
        let paper = [Int(paperKey & 0xFF), Int(paperKey >> 8 & 0xFF), Int(paperKey >> 16 & 0xFF), Int(paperKey >> 24 & 0xFF)]
        func isInk(_ x: Int, _ y: Int) -> Bool {
            let p = pixel(x, y)
            return abs(Int(p[0]) - paper[0]) > inkGrowthContrast || abs(Int(p[1]) - paper[1]) > inkGrowthContrast
                || abs(Int(p[2]) - paper[2]) > inkGrowthContrast || abs(Int(p[3]) - paper[3]) > inkGrowthContrast
        }

        // Seeds: ink just outside the fill whose neighbour across the edge is ink.
        let windowWidth = wx1 - wx0
        var visited = [Bool](repeating: false, count: windowWidth * (wy1 - wy0))
        var stack: [(Int, Int)] = []
        func push(_ x: Int, _ y: Int) {
            guard x >= wx0, x < wx1, y >= wy0, y < wy1, !isInsideFill(x, y) else { return }
            let i = (y - wy0) * windowWidth + (x - wx0)
            guard !visited[i], isInk(x, y) else { return }
            visited[i] = true
            stack.append((x, y))
        }
        for x in fx0..<fx1 {
            if isInk(x, fy0) { for dx in -1...1 { push(x + dx, fy0 - 1) } }
            if isInk(x, fy1 - 1) { for dx in -1...1 { push(x + dx, fy1) } }
        }
        for y in fy0..<fy1 {
            if isInk(fx0, y) { for dy in -1...1 { push(fx0 - 1, y + dy) } }
            if isInk(fx1 - 1, y) { for dy in -1...1 { push(fx1, y + dy) } }
        }
        guard !stack.isEmpty else { return nil }
        var gx0 = fx0, gy0 = fy0, gx1 = fx1, gy1 = fy1
        while let (x, y) = stack.popLast() {
            gx0 = min(gx0, x); gx1 = max(gx1, x + 1); gy0 = min(gy0, y); gy1 = max(gy1, y + 1)
            for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { push(x + dx, y + dy) } }
        }
        return CGRect(x: gx0, y: gy0, width: gx1 - gx0, height: gy1 - gy0)
    }

    let papers = inkGrowthPapers(counts)
    // Tied more ways than the cap: the whole window, with no pass per colour.
    if papers.count > inkGrowthMostTiedPapers {
        return CGRect(x: wx0, y: wy0, width: wx1 - wx0, height: wy1 - wy0)
    }
    var joined: CGRect?
    for paperKey in papers {
        try Task.checkCancellation()
        if let rect = grown(against: paperKey) { joined = joined.map { $0.union(rect) } ?? rect }
    }
    return joined
}

/// The paper around a fill: every colour counted most often on the search
/// window's frame, in ascending packed value; one colour on most frames.
/// When two or more tie, `inkGrowthRect` reads the growth against each and
/// joins the rects, so the box covers at least what any one of them would,
/// and the result follows the counts alone. Taking one tied colour in the
/// order the dictionary lists its keys would follow a hash seed that differs
/// from one process to the next, so the same page could grow a different box,
/// and export different bytes, in two runs; and no fixed rule for which tied
/// colour is the paper covers the ink on every page (light text on a dark band
/// framed by a mid-grey strip and black needs the darker, its mirror the
/// lighter). More than `inkGrowthMostTiedPapers` tied and `inkGrowthRect`
/// covers the whole window instead. Keys are packed as `inkGrowthRect` tallies
/// a pixel: bytes 0, 1, 2, 3 from the low byte up. Empty when there are no
/// counts.
func inkGrowthPapers(_ counts: [UInt32: Int]) -> [UInt32] {
    guard let most = counts.values.max() else { return [] }
    return counts.filter { $0.value == most }.map(\.key).sorted()
}

/// The ink-growth rects for a page's text-derived regions (search matches and
/// detected PII; a box the user drew, or a face, is filled as drawn), read
/// from the rendered page before any fill. `content`: the page's content
/// basis, as the fills map on it; nil for a bitmap whose content spans it.
func inkGrowthRects(context: CGContext, regions: [RedactionRegion], content: CGSize? = nil) throws -> [CGRect] {
    let basis = content ?? CGSize(width: context.width, height: context.height)
    return try regions.compactMap { region in
        guard inkGrowthApplies(to: region) else { return nil }
        return try inkGrowthRect(context: context, fillRect: normalizedToFillPixels(
            region.normalizedRect, content: basis))
    }
}

/// Whether a region grows over the ink crossing its edge: one placed from
/// text (a search match, detected PII). A box the user drew, or a face, is
/// filled as drawn.
func inkGrowthApplies(to region: RedactionRegion) -> Bool {
    switch region.source {
    case .searchMatch, .detectedPII: true
    case .manual, .detectedFace: false
    }
}
