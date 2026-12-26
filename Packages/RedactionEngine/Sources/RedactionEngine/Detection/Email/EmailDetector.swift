import Foundation

/// Email addresses: the local-part / domain regex with the RFC 5321 length cap.
struct EmailDetector: FamilyDetector {
    typealias PIIMatch = PIIDetector.PIIMatch
    let category: PIICategory = .email
    let telemetryLabel = "email"

    func detect(in context: DetectionContext) -> [PIIMatch] {
        detect(in: context.nsText, range: context.range)
    }

    // MARK: - Email Detection

    // Hardcoded constant pattern — try! safe (validated in PIIDetectionTests)
    // The local part is anchored on a non-dot character; subsequent
    // dots are allowed only before an alphanumeric (forbids leading
    // and consecutive dots: `.a@b.co`, `a..b@c.co`). The domain anchors
    // on alphanumeric at both ends so leading-dot (`a@.b.co`) and
    // trailing-dot (`a@b..co`) domains no longer match.
    // The local part takes any Latin letter, with its accents, and inside it
    // an apostrophe, straight or curly, and an ampersand; it starts with none
    // of the three signs, so a quote mark before an address stays out.
    static let emailPattern = try! NSRegularExpression(
        pattern: #"[\p{Latin}0-9_%+-](?:[\p{Latin}\p{M}0-9_%+&'\u2019-]|\.(?=[\p{Latin}0-9_%+-]))*@(?:[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?)\.[a-zA-Z]{2,}"#
    )

    /// The same with a local part of plain letters only: asked where the
    /// pattern above takes more than an address may hold.
    static let plainEmailPattern = try! NSRegularExpression(
        pattern: #"[a-zA-Z0-9_%+-](?:[a-zA-Z0-9_%+-]|\.(?=[a-zA-Z0-9_%+-]))*@(?:[a-zA-Z0-9](?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?)\.[a-zA-Z]{2,}"#
    )

    func detect(in text: NSString, range: NSRange) -> [PIIMatch] {
        Self.emailPattern.matches(in: text as String, range: range).compactMap { match in
            // RFC 5321: maximum email address length is 254 characters
            for found in [match, Self.plainEmailPattern.firstMatch(in: text as String, range: match.range)] {
                guard let found else { return nil }
                let matchedText = text.substring(with: found.range)
                guard matchedText.count <= 254 else { continue }
                var hit = PIIMatch(text: matchedText, range: found.range,
                                   kind: .email, confidence: 0.90)
                let plain = Self.plainEmailPattern.firstMatch(in: text as String, range: found.range)?.range
                if let plain, !NSEqualRanges(plain, found.range) { hit.patternText = text.substring(with: plain) }
                return hit
            }
            return nil
        }
    }
}
