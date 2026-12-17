import Testing
@testable import RedactionEngine

// CalibratedScorer math.

@Suite("CalibratedScorer")
struct CalibratedScorerTests {

    @Test("posterior(0.5) == 0.5")
    func neutralPosterior() {
        let scorer = CalibratedScorer()
        let p = scorer.posterior(raw: 0.5)
        #expect(abs(p - 0.5) < 1e-6)
    }

    @Test("Keyword-confirmed account raw max clears balanced after the posterior floor")
    func keywordConfirmedAccountClearsBalanced() {
        // The account raw sits on the posterior floor's keyword-confirmed bar;
        // the production seam composes the posterior with ContextPosteriorFloor,
        // which carries it over the balanced cutoff.
        let scorer = CalibratedScorer()

        let raw = AccountDetector.keywordConfirmedConfidence
        let bare = scorer.posterior(raw: raw)
        let floored = ContextPosteriorFloor.apply(bare, family: "account", raw: raw,
            conservativeCutoff: ContextPosteriorFloor.conservativeCutoff(forWire: "account"))
        #expect(floored >= 0.60, "the composed account raw-max must clear balanced: \(floored)")
    }

    // MARK: - Under-redaction raw-bar floor
    //
    // The learned context term collapses a structurally-valid, keyword-confirmed
    // account/phone below the gate on one length/separator feature. The
    // ContextPosteriorFloor raw-bar form re-floors a match
    // whose raw cleared 0.70 to its CONSERVATIVE-preset cutoff, capped at raw.
    // CORRECTED cutoffs (the proposals said 0.55/0.70/0.85 — WRONG): shipped
    // 28921a52 is account 0.01/0.6/0.7 and phone 0.55/0.7/0.75.

    @Test("Unfloored: a separator-less, no-keyword phone collapses to ≈ 0.0006")
    func phoneUnflooredCollapses() {
        let scorer = CalibratedScorer()
        // contextLogit computed from the shipped fecd89b6 phone weights for a
        // separator-less / no-keyword / generic / mid-line phone — the standardized
        // has_separator term (≈ −7.43) dominates. Drives a valid raw 0.60 phone to
        // the measured ≈ 0.0006 (the under-redaction bug this floor mitigates).
        let barePhoneContextLogit = -7.829
        let unfloored = scorer.posterior(raw: 0.60, contextLogit: barePhoneContextLogit)
        #expect(abs(unfloored - 0.0006) < 0.0002, "measured collapse: \(unfloored)")
    }

    @Test("Post-floor: keyword-confirmed phone AND account survive every preset (one raw-bar helper)")
    func flooredPhoneAndAccountSurvive() {
        // The single raw-bar helper satisfies BOTH families.
        // Phone: raw 0.80 → min(0.80, 0.75) = 0.75 → survives 0.55 / 0.7 / 0.75.
        let phone = ContextPosteriorFloor.apply(0.0006, family: "phone", raw: 0.80, conservativeCutoff: 0.75)
        #expect(abs(phone - 0.75) < 1e-9, "phone floors to 0.75; got \(phone)")
        for cutoff in [0.55, 0.7, 0.75] { #expect(phone >= cutoff) }
        // Account: the detector's raw → min(raw, 0.7) → survives 0.01 / 0.6 / 0.7.
        let accountRaw = AccountDetector.keywordConfirmedConfidence
        let account = ContextPosteriorFloor.apply(0.0006, family: "account", raw: accountRaw, conservativeCutoff: 0.7)
        #expect(abs(account - min(accountRaw, 0.7)) < 1e-9, "account floors to min(raw, 0.7); got \(account)")
        for cutoff in [0.01, 0.6, 0.7] { #expect(account >= cutoff) }
    }

    @Test("With-separator phone is unchanged by the floor (no corpus-norm regression)")
    func withSeparatorPhoneUnchangedByFloor() {
        // A separator-bearing phone keeps a strong posterior; the floor's max is a
        // no-op, so the corpus-normal case is byte-for-byte unchanged.
        let strong = 0.93
        #expect(ContextPosteriorFloor.apply(strong, family: "phone", raw: 0.80, conservativeCutoff: 0.75) == strong)
    }

    @Test("Bare no-keyword phone (raw 0.60) stays dropped — below the 0.70 keyword bar")
    func bareNoKeywordPhoneStaysDropped() {
        // The P2 slice the floor closes is the KEYWORD-CONFIRMED separator-less phone
        // (raw boosted to 0.80). A truly bare phone (raw 0.60, no keyword) is below
        // keywordConfirmedRaw, so the floor does NOT re-admit it — it stays dropped.
        let floored = ContextPosteriorFloor.apply(0.0006, family: "phone", raw: 0.60, conservativeCutoff: 0.75)
        #expect(floored == 0.0006)
        for cutoff in [0.55, 0.7, 0.75] { #expect(floored < cutoff) }
    }
}
