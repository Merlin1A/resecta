import SwiftUI
import RedactionEngine

// Display properties for verification status.
// App target only — engine package has zero UI dependencies.

extension VerificationStatus {

    // MARK: - Titles

    /// The status-level title: the masthead's on
    /// every verdict but a WARN with a check that could not verify, which
    /// the results view titles `Some Checks Incomplete` from its rows. An
    /// INFO never aggregates; it reads as a pass. The no-break space keeps
    /// "with Warnings" together.
    var title: String {
        switch self {
        case .pass, .info: "Checks Passed"
        case .warn:        "Completed with\u{00A0}Warnings"
        case .attention:   "Needs Review"
        case .fail:        "Checks Failed"
        case .skipped:     "Checks Not Run"
        case .notApplicable: "Nothing to Check"
        }
    }

    // MARK: - Accessibility
}

extension LayerResult {
    /// Spoken when this check finishes mid-run: the words its row's label
    /// opens with on the results screen, "‹title›, ‹outcome word›." Nothing
    /// for a check that passed or had nothing to check, so a run of
    /// thirteen checks is not thirteen sentences. No document text.
    var runningAnnouncement: String? {
        let model = VerificationRowModel(layer: self, perPageModes: [])
        switch model.outcome {
        case .passed, .nothingToCheck: return nil
        default: return VerificationRowModel.sentence("\(model.title), \(model.outcome.word)")
        }
    }

    /// At most one announcement in this many seconds while the checks run.
    static let runningAnnouncementGap: TimeInterval = 3
}
