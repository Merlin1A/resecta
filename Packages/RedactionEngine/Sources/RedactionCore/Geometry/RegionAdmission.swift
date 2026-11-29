/// Admission: whether a region drawn on a page reaches a run. Its rectangle,
/// cut to the page on all four sides (the part of it that lies on the page),
/// is admitted when that part is more than one thousandth of the page wide and
/// more than one thousandth high. This is the one admission rule: the engine's
/// `RedactionRegion.admission(normalizedRect:)` asks it, and the page builder,
/// the run's record, the Layer-2 check and the editor's "anything to redact"
/// all read that. A region it refuses is never painted, and the record lists it
/// with its reason (`RunRecord.Page.refusedRegions`).
public enum RegionAdmission {
    /// The share of the page the cut rectangle must exceed, on each side.
    package static let floor = 0.001

    /// The edit floor: the share of the page each side of a box an edit
    /// makes must reach, on its part on the page. Drawing, resizing and
    /// applying a found box hold it. It is half again the admission floor,
    /// so every box an edit makes is admitted with room to spare.
    package static let editFloor = 0.0015

    /// Whether the rectangle's part on the page is at least the edit floor
    /// on each side.
    package static func meetsEditFloor(minX: Double, minY: Double, maxX: Double, maxY: Double) -> Bool {
        let cutWidth = min(maxX, 1) - max(minX, 0), cutHeight = min(maxY, 1) - max(minY, 0)
        // NaN fails both comparisons: such a rectangle does not meet it.
        return cutWidth >= editFloor && cutHeight >= editFloor
    }

    /// One side grown to the edit floor, given as a rectangle holds it: its
    /// origin and its length. A side whose part on the page is under the
    /// floor becomes the floor long, centred on that part, then slid to lie
    /// on the page. It still holds that part whole. A side already at the
    /// floor is returned unchanged.
    ///
    /// The grown side is measured as `meetsEditFloor` measures it, its far
    /// edge being origin plus length. Where rounding leaves it a last bit
    /// short, its length grows by that bit, or, at the page's far edge, its
    /// origin moves down by it.
    package static func grownToEditFloor(origin: Double, length: Double) -> (origin: Double, length: Double) {
        let lo = origin, hi = origin + length
        let cutLo = max(lo, 0), cutHi = min(hi, 1)
        guard !(cutHi - cutLo >= editFloor) else { return (origin, length) }
        let centre = cutHi > cutLo ? (cutLo + cutHi) / 2 : min(max((lo + hi) / 2, 0), 1)
        var start = min(max(centre - editFloor / 2, 0), 1 - editFloor)
        var side = editFloor
        // A few passes suffice on the page (seven at most over a million
        // spans tried). The bound keeps a start off the page from looping.
        // NaN fails both comparisons and ends the loop at once.
        for _ in 0..<64 {
            let end = start + side
            let short = min(end, 1) - max(start, 0) < editFloor
            guard short || end > 1 else { break }
            if end < 1 && short { side = side.nextUp } else { start = start.nextDown }
        }
        return (start, side)
    }

    /// Why a region does not reach the run.
    public enum Refusal: Equatable, Sendable {
        /// The region and the page share no area, and the region itself is
        /// not too thin to paint.
        case offThePage
        /// The region's part on the page is at most one thousandth of the page
        /// wide or high. A region of no area is too thin.
        case tooThinToPaint
    }

    /// The answer for a rectangle given as shares of the page (0 to 1, any
    /// edge may lie off the page): nil when admitted, else the reason.
    package static func refusal(minX: Double, minY: Double, maxX: Double, maxY: Double) -> Refusal? {
        let width = maxX - minX, height = maxY - minY
        // NaN fails every comparison below: such a rectangle is too thin.
        guard width > floor, height > floor else { return .tooThinToPaint }
        let cutWidth = min(maxX, 1) - max(minX, 0), cutHeight = min(maxY, 1) - max(minY, 0)
        if cutWidth <= 0 || cutHeight <= 0 { return .offThePage }
        return cutWidth > floor && cutHeight > floor ? nil : .tooThinToPaint
    }
}
