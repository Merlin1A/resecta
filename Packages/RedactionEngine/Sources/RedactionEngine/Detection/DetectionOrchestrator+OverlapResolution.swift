import Foundation

// Cross-category overlap resolution.
//
// When two detectors fire on the same (or overlapping) text range — e.g.
// DEA `AB1234567` vs. Bates `AB1234567` — the resolver keeps one winner
// and counts the losers per-category. Pure static
// function; safe to call from a `@concurrent` context.

extension DetectionOrchestrator {

    /// The result of a single resolver pass: the surviving matches and a
    /// per-category tally of suppressed losers (the search's overlap sink
    /// reads the tally).
    struct OverlapResolution: Sendable, Equatable {
        public let surviving: [PIIDetector.PIIMatch]
        let suppressedCountByCategory: [PIICategory: Int]

        public init(
            surviving: [PIIDetector.PIIMatch],
            suppressedCountByCategory: [PIICategory: Int]
        ) {
            self.surviving = surviving
            self.suppressedCountByCategory = suppressedCountByCategory
        }

        static func == (lhs: OverlapResolution, rhs: OverlapResolution) -> Bool {
            guard lhs.suppressedCountByCategory == rhs.suppressedCountByCategory,
                  lhs.surviving.count == rhs.surviving.count
            else { return false }
            for (l, r) in zip(lhs.surviving, rhs.surviving) {
                guard l.text == r.text,
                      NSEqualRanges(l.range, r.range),
                      l.kind == r.kind,
                      l.confidence == r.confidence
                else { return false }
            }
            return true
        }
    }

    /// Resolve overlapping PII matches. Within each maximally-connected
    /// group of overlapping ranges, the highest raw-confidence match wins;
    /// a near-tie (within 0.02) breaks by the kind's `priorityRank`. Losers
    /// in a `PIICategory` bucket increment
    /// `suppressedCountByCategory[category]`.
    ///
    /// `.other` matches have no `PIICategory` (see
    /// `PIICategory.init?(piiKind:)`); losing `.other` members are not counted.
    ///
    /// The surviving match's range is widened to the COALESCED span of
    /// its overlap group, so a partially-overlapping loser's non-overlapping
    /// tail still maps to a redaction region (no-op when the group shares one
    /// range).
    static func resolveOverlaps(
        _ matches: [PIIDetector.PIIMatch]
    ) -> OverlapResolution {
        guard matches.count > 1 else {
            return OverlapResolution(
                surviving: matches,
                suppressedCountByCategory: [:]
            )
        }
        let sorted = matches.sorted { lhs, rhs in
            if lhs.range.location != rhs.range.location {
                return lhs.range.location < rhs.range.location
            }
            return priorityRank(for: lhs.kind) > priorityRank(for: rhs.kind)
        }
        var surviving: [PIIDetector.PIIMatch] = []
        var suppressed: [PIICategory: Int] = [:]
        var i = 0
        while i < sorted.count {
            var group = [sorted[i]]
            var unionEnd = NSMaxRange(sorted[i].range)
            var j = i + 1
            while j < sorted.count && sorted[j].range.location < unionEnd {
                group.append(sorted[j])
                unionEnd = max(unionEnd, NSMaxRange(sorted[j].range))
                j += 1
            }
            if group.count == 1 {
                surviving.append(group[0])
            } else {
                // Pick the winner, then widen its range to the coalesced group
                // span. `max(by:)` retains the first element on a tie, and the
                // sort above orders the high-`priorityRank` member first.
                // Dead-band so structural `priorityRank` governs a
                // near-tie (within epsilon), not only an exact tie.
                // resolveOverlaps arbitrates on RAW confidence BEFORE the
                // posterior/preset layers, so a loosely-validated
                // generic kind (account, rank 1) must not edge out a
                // structurally-stronger overlapping kind on a hairline delta.
                let confidenceEpsilon = 0.02
                let winner = group.max { lhs, rhs in
                    if abs(lhs.confidence - rhs.confidence) > confidenceEpsilon {
                        return lhs.confidence < rhs.confidence
                    }
                    return priorityRank(for: lhs.kind) < priorityRank(for: rhs.kind)
                }!
                // Size the survivor to the COALESCED group span so a
                // partially-overlapping loser's non-overlapping tail still maps
                // to a redaction region downstream (boundingRect unions every
                // word box intersecting the range). Geometry only — kind,
                // confidence, rationale, and text are unchanged, so the preset-threshold gate,
                // the `.address` text-keyed spatial lookup, and the audit tally
                // are all unaffected. `unionEnd` is the group's coalesced
                // NSMaxRange computed above. Identical/contained ranges are the
                // no-op case (coalescedRange == winner.range → survivor is the
                // winner).
                // `group` opened with `sorted[i]`, so the minimum exists; the
                // fallback keeps the expression total without a force unwrap.
                let groupStart = group.map { $0.range.location }.min() ?? winner.range.location
                let coalescedRange = NSRange(location: groupStart, length: unionEnd - groupStart)
                let survivor = NSEqualRanges(coalescedRange, winner.range)
                    ? winner
                    : winner.withRange(coalescedRange)
                surviving.append(survivor)
                for loser in group {
                    if NSEqualRanges(loser.range, winner.range),
                       loser.kind == winner.kind {
                        continue
                    }
                    if let category = PIICategory(piiKind: loser.kind) {
                        suppressed[category, default: 0] += 1
                    }
                }
            }
            i = j
        }
        return OverlapResolution(
            surviving: surviving,
            suppressedCountByCategory: suppressed
        )
    }

    /// Priority rank used as a tie-breaker when two overlapping matches
    /// have identical confidence. Structural / checksum-backed detectors
    /// rank highest; loosely-labeled detectors rank lowest. `.other`
    /// stays at 0 so labelled kinds always win over it.
    static func priorityRank(for kind: RedactionRegion.PIIKind) -> Int {
        switch kind {
        case .ssn:            return 16
        case .itin:           return 15
        case .ein:            return 14
        case .creditCard:     return 13
        case .dea:            return 12
        // Checksum+prefix-backed, like DEA.
        // The dea tie is intentional and unreachable: the surface forms
        // ([A-Z]{2}\d{7} vs 9 digits) can never occupy the same text range.
        // creditCard (13) outranks routingNumber because it carries BOTH a
        // Luhn checksum AND an issuer-prefix guard.
        case .routingNumber:  return 12
        case .npi:            return 11
        case .medicalRecord:  return 10
        case .licensePlate:   return 8
        case .email:          return 7
        case .phone:          return 6
        case .name:           return 5
        case .dateOfBirth:    return 4
        case .address:        return 3
        case .passport:       return 2
        case .driversLicense: return 1
        case .account:        return 1
        case .other:          return 0
        }
    }
}
