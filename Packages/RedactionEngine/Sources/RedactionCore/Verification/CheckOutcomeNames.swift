import Foundation

// The names a check reports in: how the check ended on a unit, and why a
// unit has no answer. The evidence behind a completed unit is the check's
// own value, built in the check's own file; nothing here defines one.

/// The rule by which a check could not judge a unit. Each check declares the
/// rule names it uses as static constants on this type, in its own file.
package struct CheckRule: Hashable, Sendable {
    package let name: String

    package init(_ name: String) {
        self.name = name
    }
}

/// Why a unit has no answer.
package enum FaultName: Hashable, Sendable, CaseIterable {
    /// The run has no record at all; its unit is the document.
    case noRecord
    /// The run's plan holds a unit the check's result does not mention.
    case noResult
    /// The input could not be read for this check.
    case unreadableInput
    /// The check examined fewer or more parts of the unit than it expected.
    case evidenceShort
    /// The input read is not the one the record names.
    case wrongSubject
}

/// How a check ended on one unit.
package enum OutcomeKind: Hashable, Sendable {
    case completed
    case issue
    /// The check read the unit and could not judge it, by the named rule.
    case inconclusive(CheckRule)
    case fault(FaultName)
}
