import Foundation
import RedactionEngine

// The rationale a region's source carries, found by the region's id.

extension RedactionState {

    /// Look up the `MatchRationale` a region's
    /// `Source` carries, if any. Used by `RegionInfoPopover` (iPad) and
    /// the canvas long-press action sheet (iPhone) to surface a "View
    /// rationale" disclosure without bouncing through `appliedMatchAudit`.
    func rationale(forRegionID id: UUID) -> MatchRationale? {
        for pageRegions in regions.values {
            if let region = pageRegions.first(where: { $0.id == id }) {
                switch region.source {
                case .detectedPII(_, let rationale): return rationale
                case .searchMatch(_, let rationale): return rationale
                case .manual, .detectedFace:        return nil
                }
            }
        }
        return nil
    }
}
