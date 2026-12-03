import SwiftUI
import RedactionEngine

// The opened row's timing line, and the rule that says which check's row
// carries the shared output pass's seconds.

extension LayerResultRow {
    /// The expanded row's last line. "Took under 0.1 s" for every duration
    /// below a tenth of a second (most checks finish there, and "0.0s"
    /// read as "did not run"); one decimal below a minute, a space before
    /// the unit; "Took 4 min 56 s" from 60 s. The footer keeps the run's
    /// total.
    static func expandedTimingText(durationSeconds seconds: Double) -> String {
        if seconds < 0.1 { return "Took under 0.1 s" }
        if seconds < 60 { return String(format: "Took %.1f s", seconds) }
        return "Took \(VerificationResultsView.minutesText(seconds))"
    }

    /// The timing line by check. The Search Re-check and the Detection
    /// Sweep share one pass over the output, run under the first of them
    /// that reads it and timed on that check's row. When a typed search
    /// made that the re-check (`passSharedWithReCheck`), the re-check row
    /// says its time is shared and the sweep row says where its time is.
    /// Otherwise the pass ran under the sweep, timed on the sweep's own
    /// row, and both rows read plain.
    static func expandedTimingText(durationSeconds seconds: Double, layer: VerificationLayer?,
                                   passSharedWithReCheck: Bool) -> String {
        guard passSharedWithReCheck else { return expandedTimingText(durationSeconds: seconds) }
        switch layer {
        case .searchRecheck: return "\(expandedTimingText(durationSeconds: seconds)), shared with Detection Sweep"
        case .detectionSweep: return "Timed with Search Re-check"
        default: return expandedTimingText(durationSeconds: seconds)
        }
    }

    /// Whether the run's Search Re-check carried the shared output pass:
    /// true exactly when its row has a query line. Every return on the
    /// re-check's typed-search path carries query lines and no return on
    /// its other path does, and a typed search is the rule by which the
    /// re-check reads the pass. False when the run has no re-check row.
    static func reCheckCarriedTheOutputPass(_ rows: [LayerResult]) -> Bool {
        guard let reCheck = rows.first(where: { $0.layer == .searchRecheck }) else { return false }
        return !(reCheck.queryLines ?? []).isEmpty
    }
}
