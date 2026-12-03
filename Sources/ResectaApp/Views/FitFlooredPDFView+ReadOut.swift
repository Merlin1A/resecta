#if DEBUG
import PDFKit
import RedactionEngine
import UIKit

// The test-only read-out of a `FitFlooredPDFView`: where the shown page is
// on screen, read from PDFKit, for a screen test that compares the editor's
// boxes with the file the run writes. Present only under `--canvasReadOut`
// in a DEBUG build; the editor's canvas and the preview are both this class,
// so one override serves both.
//
// One line, computed when asked, fields joined by "; ":
//
//   page=<index>; scale=<scaleFactor>; fit=<scaleFactorForSizeToFit>;
//   origin=<x>,<y>; size=<width>,<height>; contrast=<0|1>;
//   transparency=<0|1>; picture=<width>x<height>|none[; probe=<c>:<n>,...]
//   [; painted=<box>:<column>,<row>,<columns>,<rows>,<kept|withdrawn|noBand>|...|none]
//   ; max=<maxScaleFactor>; footprint=<bytes>; peak=<bytes>
//
// - origin: the top-left corner, in window points, of the current page as
//   displayed (its bounds for the display box, through `convert(_:from:)`,
//   then to the window).
// - size: that page's displayed size in points (its sides swapped on a page
//   turned a quarter).
// - contrast, transparency: Increase Contrast and Reduce Transparency, as
//   UIKit reports them.
// - picture: the size in pixels of the one picture the page's resources
//   hold, read from the file; "none" when it holds none or several. A page
//   the run writes is one picture drawn into the page.
// - probe: under `--canvasReadOutProbe=<characters>`, for each character,
//   how many literal matches the shown document's text has.
// - painted: on the file the last run wrote, the paint the rasterizer
//   reported for each box of the current page (`screenPaint(onPage:)`): its
//   rectangle of whole pixels in the page's picture, rows counted from the
//   picture's bottom edge, and what became of its default band: kept,
//   withdrawn for its line margin, or noBand when the run's plan gave the box
//   none; "none" when the run reported no box there. Absent on any other
//   document.
// - max: the pinch ceiling as PDFKit returns it after the app set it.
// - footprint, peak: the app's physical memory footprint now and its
//   highest so far, in bytes, as the system counts it against the app's
//   limit (`task_vm_info`); -1 when the system does not say.
//
// The last three come after every other field, so a reader of the fields
// before them reads the same line as without them.
//
// Numbers are written in full, as Swift describes a Double.

extension FitFlooredPDFView {
    static let readOutIsOn = ProcessInfo.processInfo.arguments.contains("--canvasReadOut")

    static let readOutProbe: String? = ProcessInfo.processInfo.arguments
        .first { $0.hasPrefix("--canvasReadOutProbe=") }
        .map { String($0.dropFirst("--canvasReadOutProbe=".count)) }

    /// The file the last run wrote and its record: what the run confirmed (each
    /// page's plan) and what it reports painted there, kept only under
    /// `--canvasReadOut`.
    private static var lastRun: (file: URL, record: RunRecord)?

    /// Keeps a finished run's record for the read-out's `painted` field; does
    /// nothing without `--canvasReadOut`.
    static func keepRun(file: URL, record: RunRecord) {
        guard readOutIsOn else { return }
        lastRun = (file.standardizedFileURL, record)
    }

    func readOut() -> String {
        guard let page = currentPage, let document else { return "page=none" }
        let shown = convert(convert(page.bounds(for: displayBox), from: page), to: nil)
        let bounds = page.bounds(for: displayBox)
        let quarter = (page.rotation / 90) % 2 != 0
        let size = quarter ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        var fields = [
            "page=\(document.index(for: page))",
            "scale=\(Double(scaleFactor))",
            "fit=\(Double(scaleFactorForSizeToFit))",
            "origin=\(Double(shown.minX)),\(Double(shown.minY))",
            "size=\(Double(size.width)),\(Double(size.height))",
            "contrast=\(UIAccessibility.isDarkerSystemColorsEnabled ? 1 : 0)",
            "transparency=\(UIAccessibility.isReduceTransparencyEnabled ? 1 : 0)",
            "picture=" + (Self.pictureSize(of: page).map { "\($0.width)x\($0.height)" } ?? "none"),
        ]
        if let probe = Self.readOutProbe, !probe.isEmpty {
            let counts = probe.map { character in
                "\(character):\(document.findString(String(character), withOptions: .literal).count)"
            }
            fields.append("probe=" + counts.joined(separator: ","))
        }
        if let run = Self.lastRun, document.documentURL?.standardizedFileURL == run.file {
            let boxes = run.record.screenPaint(onPage: document.index(for: page)).map { b in
                "\(b.box):\(b.firstColumn),\(b.firstRowFromBottom),\(b.columns),\(b.rows),"
                    + b.band.rawValue
            }
            fields.append("painted=" + (boxes.isEmpty ? "none" : boxes.joined(separator: "|")))
        }
        let memory = Self.memoryFootprint()
        fields.append("max=\(Double(maxScaleFactor))")
        fields.append("footprint=\(memory.now)")
        fields.append("peak=\(memory.peak)")
        return fields.joined(separator: "; ")
    }

    /// The app's physical memory footprint and its peak, in bytes, from
    /// `task_vm_info`; both -1 when the call fails.
    static func memoryFootprint() -> (now: Int64, peak: Int64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return (-1, -1) }
        return (Int64(info.phys_footprint), info.ledger_phys_footprint_peak)
    }

    /// The size in pixels of the one picture `page`'s resources hold, read
    /// through the page's own `CGPDFPage`; nil when they hold none or more
    /// than one, or the page has no resources to read.
    static func pictureSize(of page: PDFPage) -> (width: Int, height: Int)? {
        guard let dictionary = page.pageRef?.dictionary else { return nil }
        var resources: CGPDFDictionaryRef?
        var objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources,
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return nil }
        var sizes: [(width: Int, height: Int)] = []
        CGPDFDictionaryApplyBlock(objects, { _, object, _ in
            var stream: CGPDFStreamRef?
            guard CGPDFObjectGetValue(object, .stream, &stream), let stream,
                  let info = CGPDFStreamGetDictionary(stream) else { return true }
            var subtype: UnsafePointer<CChar>?
            var width: CGPDFInteger = 0
            var height: CGPDFInteger = 0
            guard CGPDFDictionaryGetName(info, "Subtype", &subtype), let subtype,
                  String(cString: subtype) == "Image",
                  CGPDFDictionaryGetInteger(info, "Width", &width),
                  CGPDFDictionaryGetInteger(info, "Height", &height) else { return true }
            sizes.append((Int(width), Int(height)))
            return true
        }, nil)
        return sizes.count == 1 ? sizes[0] : nil
    }
}
#endif
