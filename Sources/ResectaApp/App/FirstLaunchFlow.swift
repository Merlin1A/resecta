import Foundation

/// The first-launch sequence: the agreement gate, then the update page (for
/// a person who had an earlier version), then the first-run page, then the
/// app. Pure, so the order is testable without a scene.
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
        case update
        case notice
        case app
    }

    /// The agreement first; then the update page while it is owed; then the
    /// first-run page while the version seen is below the current one (never
    /// before the agreement); then the app.
    static func screen(agreementAccepted: Bool, noticeVersionSeen: Int?,
                       updatePage: UpdatePageState = .notOwed,
                       currentNoticeVersion: Int = currentNoticeVersion) -> Screen {
        guard agreementAccepted else { return .agreement }
        if updatePage == .owed { return .update }
        guard let seen = noticeVersionSeen, seen >= currentNoticeVersion else { return .notice }
        return .app
    }

    // MARK: - The update page

    /// The UserDefaults key holding whether the update page is owed. Named
    /// for this page, not for a version: a later page takes a key of its own.
    static let updatePageKey = "updatePage.searchableRemoved"

    /// Whether the update page is owed. Absent until the first launch of a
    /// build that has the page decides it; then `notOwed` or `owed`; then
    /// `seen` once its Continue is pressed. No other move, in any version.
    enum UpdatePageState: String, CaseIterable {
        case notOwed
        case owed
        case seen

        /// A stored value read back. Anything but the three (another
        /// string, a number) counts as owed. Absent is never read here:
        /// `updatePage(in:)` decides before it reads.
        init(stored: Any?) {
            self = (stored as? String).flatMap(Self.init(rawValue:)) ?? .owed
        }
    }

    /// The decision, taken once, at the first launch of a build that has the
    /// page, before anything in that launch can write the agreement key. A
    /// stored value is kept as it is (nil: write nothing). Otherwise the page
    /// is owed when the current agreement was accepted or any superseded
    /// agreement key is present: 1.3.1 wrote `_v2` and 1.0.0 to 1.2.0 wrote
    /// `_v1` on Agree, and a new install has neither at its first launch.
    /// After that launch the two look the same, which is why the decision is
    /// stored at once and never taken again.
    ///
    /// Named limits: an earlier version never taken past its agreement counts
    /// as new; the app deleted and installed again counts as new (its stored
    /// values go with it); a phone restored from a backup of an earlier
    /// version counts as an update; a pre-release 1.4.0 build counts as an
    /// update, once; and the app cannot tell who used Searchable Redaction,
    /// so everyone who updates sees the page.
    static func updatePageDecision(stored: Any?, agreementAccepted: Bool,
                                   supersededKeyPresent: Bool) -> UpdatePageState? {
        guard stored == nil else { return nil }
        return agreementAccepted || supersededKeyPresent ? .owed : .notOwed
    }

    /// The one reader of the update page's state, and the one place its
    /// decision is taken: when nothing is stored it decides and stores the
    /// result before reading, so no screen is ever drawn from an absent key.
    static func updatePage(in defaults: UserDefaults) -> UpdatePageState {
        let decision = updatePageDecision(
            stored: defaults.object(forKey: updatePageKey),
            agreementAccepted: defaults.bool(forKey: agreementKey),
            supersededKeyPresent: supersededAgreementKeys.contains { defaults.object(forKey: $0) != nil })
        if let decision {
            defaults.set(decision.rawValue, forKey: updatePageKey)
        }
        return UpdatePageState(stored: defaults.object(forKey: updatePageKey))
    }

    /// The update page's Continue: the one move to `seen`.
    static func recordUpdatePageSeen(in defaults: UserDefaults) -> UpdatePageState {
        defaults.set(UpdatePageState.seen.rawValue, forKey: updatePageKey)
        return .seen
    }
}
