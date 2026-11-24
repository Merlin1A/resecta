import Foundation

/// The first-launch sequence: the agreement gate, then the first-run page,
/// then the app. Pure, so the order is testable without a scene.
///
/// The agreement key is versioned: bumping it re-prompts everyone who
/// accepted an earlier version.
enum FirstLaunchFlow {

    /// The UserDefaults key recording acceptance of the CURRENT terms.
    /// `ResectaApp` and `EULAGateView` both read it through this constant.
    static let agreementKey = "disclaimerAccepted_v2"

    /// Earlier agreement keys, oldest first. Accepting the current terms
    /// removes these so a bump does not orphan stale flags in UserDefaults.
    /// `_v1` shipped in 1.0.0 through 1.2.0.
    static let supersededAgreementKeys = ["disclaimerAccepted_v1"]

    /// The UserDefaults key recording the first-run page's version the
    /// person last continued past. Absent until Continue.
    static let noticeVersionKey = "firstRunNoticeVersionSeen"

    /// The first-run page's version in this release. It is raised only by a
    /// change to what a box can show or what the switch does; a new app
    /// version alone never shows the page again.
    static let currentNoticeVersion = 1

    enum Screen: Equatable {
        case agreement
        case notice
        case app
    }

    /// The agreement first; then the first-run page while the version seen
    /// is below the current one (never before the agreement); then the app.
    static func screen(agreementAccepted: Bool, noticeVersionSeen: Int?,
                       currentNoticeVersion: Int = currentNoticeVersion) -> Screen {
        guard agreementAccepted else { return .agreement }
        guard let seen = noticeVersionSeen, seen >= currentNoticeVersion else { return .notice }
        return .app
    }
}
