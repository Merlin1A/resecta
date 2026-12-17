import CoreGraphics
import PDFKit
#if canImport(UIKit)
import UIKit
#endif
import os

// Page memory policy: the resolution tier a page renders at, and the
// pre-render checks (geometry, memory) every page passes before the
// rasterizer draws it.

// MARK: - DPI Selection

/// The resolution tier for a page: the highest of 150, 200 and 300 DPI at or
/// below the user's chosen maximum, and 150 when the maximum is below every
/// tier. Memory is not read here (KI-5: `os_proc_available_memory()` does not
/// reflect CGImage memory); a page whose raster does not fit is refused by
/// `validatePageMemory` instead.
public func selectDPI(userMaxDPI: Int) -> Int {
    [150, 200, 300].filter { $0 <= userMaxDPI }.max() ?? 150
}

/// The quality a run rasterizes a page at: the highest tier at or below the
/// chosen quality under the cap (`dpiCap`, 150 after a memory warning). The
/// page's sides do not change it, so a page's quality is the same whenever it
/// is read. The run's pre-flight and the editor's kept plan (`DrawnPlan`)
/// both read this one function. Never nil: the optional result and the
/// page's sides are kept for the callers.
public func runQuality(chosenDPI: Int, dpiCap: Int, cropBox: CGSize, rotation: Int) -> Int? {
    selectDPI(userMaxDPI: min(chosenDPI, dpiCap))
}

// MARK: - Input Validation

// A page is validated before rendering in two halves, the geometry half
// (`validatePageGeometry`) and the memory half (`validatePageMemory`);
// `PageRasterizer.rasterize` calls them separately so each refusal carries
// its own error case.

/// The geometry half of the pre-flight: every side of the cropBox between
/// 10 and 5,000 pt, no non-default `/UserUnit` on the page dictionary, and a
/// `/Rotate` that is a right angle read the same way by PDFKit and by
/// CoreGraphics. Independent of DPI and of available memory. A page that
/// fails here is reported as `.unsupportedPageGeometry`, never as a memory
/// failure.
public func validatePageGeometry(_ page: PDFPage) -> Bool {
    let box = page.bounds(for: .cropBox)
    guard box.width >= 10, box.height >= 10,
          box.width <= 5000, box.height <= 5000 else { return false }

    if let pageRef = page.pageRef {
        // Check for /UserUnit (Experiment N)
        if let dict = pageRef.dictionary {
            var userUnit: CGPDFReal = 0
            if CGPDFDictionaryGetNumber(dict, "UserUnit", &userUnit),
               userUnit != 1.0 {
                return false
            }
        }
        // A /Rotate that is not a right angle (invalid per ISO 32000
        // section 7.7.3.3, still opened) is rounded by PDFKit — the frame of the
        // editor, text extraction, search and every region — while
        // CoreGraphics keeps the raw value, so a render would place every
        // fill on the wrong pixels. Refuse unless both read the same
        // right angle (an inherited /Rotate resolves in both).
        let raw = ((Int(pageRef.rotationAngle) % 360) + 360) % 360
        let displayed = ((page.rotation % 360) + 360) % 360
        guard raw % 90 == 0, raw == displayed else { return false }
    }
    return true
}

/// The memory half of the pre-flight: the page's raster at `effectiveDPI`
/// must fit the three-bitmap estimate against available memory. The
/// rasterizer runs the geometry half first, so an out-of-range page never
/// reaches this estimate; called alone, an oversized page's estimate is
/// simply large.
func validatePageMemory(_ page: PDFPage, effectiveDPI: Int = 300) -> Bool {
    let box = page.bounds(for: .cropBox)

    // Use effective DPI for memory budget check.
    let scale: CGFloat = CGFloat(effectiveDPI) / 72.0
    let bytes = Int(ceil(box.width * scale)) * Int(ceil(box.height * scale)) * 4

    // Measured 2026-06-13: `os_proc_available_memory()` is unusable
    // on the simulator — it reports well under 67 MB regardless of real
    // headroom, so a standard page's 300-DPI raster (~33.7 MB) fails the
    // fraction-of-available test and the pre-flight would then refuse every page.
    // When the reading is at or below a 150 MB headroom, treat it as
    // unusable and defer the memory decision to the runtime DPI cap (KI-5),
    // the effective memory defense. The geometry half
    // (`validatePageGeometry`) runs first in every case, so the pre-flight
    // keeps rejecting out-of-range pages.
    #if canImport(UIKit)
    let available = os_proc_available_memory()
    guard available > 150_000_000 else { return true }
    return pageMemoryEstimateFits(oneBitmapBytes: bytes, available: Int(available))
    #else
    // macOS tooling destination: os_proc_available_memory() is iOS-only.
    // Treat the reading as unusable — the same outcome as the simulator
    // case above — and defer to the runtime DPI cap.
    _ = bytes
    return true
    #endif
}

/// The per-page memory admission predicate: a page is admitted
/// when THREE bitmaps' worth of its raster fit in available memory — the same
/// per-page estimate the app layer budgets (render context + pooled fill
/// context + encode buffer, `PipelineCoordinator`'s
/// `pixelW * pixelH * 4 * 3`). Extracted so the constant is host-testable;
/// `validatePageMemory`'s deferral branches above are unchanged.
@inlinable
internal func pageMemoryEstimateFits(oneBitmapBytes: Int, available: Int) -> Bool {
    oneBitmapBytes < available / 3
}
