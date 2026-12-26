import Foundation

extension PIIDetector.PIIMatch {
    /// The match grown to the end of the value as it is printed. A detector's
    /// pattern says what a value is and where it starts, and its checks are
    /// asked about that text; on the page the value can go on, with a letter
    /// after its digits or with further groups. What `end` matches directly
    /// after the match, inside `range`, is then taken too, so that the box
    /// covers it and the checks on the exported file look for the whole value.
    /// Where `end` matches nothing there, the match stays as it is: it is
    /// never dropped here and never gets shorter.
    func grown(over end: NSRegularExpression, in text: NSString, inside range: NSRange) -> Self {
        let from = NSMaxRange(self.range)
        let rest = NSRange(location: from, length: NSMaxRange(range) - from)
        guard let more = end.firstMatch(in: text as String, options: .anchored, range: rest)?.range, more.length > 0 else { return self }
        var longer = Self(text: self.text + text.substring(with: more),
                          range: NSRange(location: self.range.location, length: self.range.length + more.length),
                          kind: kind, confidence: confidence, rationale: rationale)
        longer.patternText = patternText ?? self.text
        return longer
    }
}
