import Foundation
import CoreGraphics

// Multi-line address assembly on Vision line boxes.
// Replaces the inline AddressDetector.addressPattern regex when OCR lines are
// available. Strategy:
//
//   1. Group OCR lines by y-proximity (own y-gap tolerance, defined below).
//   2. For each contiguous y-group, scan for a ZIP regex anchor
//      (\d{5}(-\d{4})?).
//   3. On ZIP hit, look up to 3 lines upward within x-alignment ±5% page
//      width for a state abbreviation (or spelled state).
//   4. Cross-check the ZIP's 3-digit SCF prefix against the state via
//      ZIPStateTable. Mismatch → reject, unless the wider state reading
//      fits (`widerReading`).
//   5. Concatenate participating lines into one address; compute union bbox.
//
// The regex-only path inside AddressDetector stays available as a fallback for
// callers without line-level data. Line-level callers run assembly ALONGSIDE
// the regex arms: DetectionOrchestrator Phase 3 and both
// DocumentSearcher PII-scan legs (`searchPII` over
// `EmbeddedTextSource` lines; `scanPagePIIViaOCR` over its normalized OCR
// line records).

struct AddressSpatialAssembler: Sendable {

    /// Optional city/county gazetteer. If absent (JSON missing or decode
    /// failed), assembler behavior is unchanged; if present, an extracted
    /// city token that the gazetteer rejects downgrades the assembly
    /// confidence.
    private let addressComponents: AddressComponentsGazetteer?

    /// Cached module-bundle load so repeated `AddressSpatialAssembler()`
    /// calls do not re-parse the 2 MB address_components.json.
    /// Outside the manifest signature by design; a load failure reports via
    /// the valid-path probe in `PIIDetector.loadWithDiagnostics`.
    private static let sharedAddressComponents: AddressComponentsGazetteer? =
        try? AddressComponentsGazetteer()

    init() {
        self.addressComponents = Self.sharedAddressComponents
    }

    static let zipPattern = try! NSRegularExpression(
        pattern: #"\b(\d{5})(?:-(\d{4}))?\b"#
    )

    /// Regex hinting a line looks like a "first line" of an address
    /// ("123 Main St", "456 Elm Avenue Apt 2"). Used to bound assembly.
    static let streetLinePattern = try! NSRegularExpression(
        pattern: #"\b\d{1,5}\s+[A-Za-z][A-Za-z0-9\s.,#-]{1,50}\b(?:St(?:reet)?|Ave(?:nue)?|Blvd|Boulevard|Dr(?:ive)?|Ln|Lane|Rd|Road|Ct|Court|Pl(?:ace)?|Way|Cir(?:cle)?|Pkwy|Parkway|Hwy|Highway|Ter(?:race)?|Sq(?:uare)?|Loop)\b"#,
        options: [.caseInsensitive]
    )

    /// A line above the ZIP's that is the address's own though
    /// `streetLinePattern` does not read it: a numbered street ("123 5th Ave"),
    /// a name with an apostrophe ("1505 O'Brien St"), Broadway, or a unit alone
    /// ("APT 4B"). It tells where the address starts, and scores nothing.
    static let ownLinePattern = try! NSRegularExpression(
        pattern: #"\b\d{1,5}\s+(?:(?:\d{1,3}(?:st|nd|rd|th)\s+|[A-Za-z][A-Za-z0-9\s.,#'\u2019-]{1,50}\b)(?:St(?:reet)?|Ave(?:nue)?|Blvd|Boulevard|Dr(?:ive)?|Ln|Lane|Rd|Road|Ct|Court|Pl(?:ace)?|Way|Cir(?:cle)?|Pkwy|Parkway|Hwy|Highway|Ter(?:race)?|Sq(?:uare)?|Loop)|(?:(?:[NSEW]|North|South|East|West)\.?\s+)?Broadway)\b"#
            + #"|^\s*(?:(?:Apt|Apartment|Unit|Suite|Ste|Floor|Fl|Room|Rm|Bldg|Building)\b\.?\s*#?\s*(?:[A-Z]?\d[A-Z0-9-]{0,4}|[A-Z]|PH)|\d{1,3}(?:st|nd|rd|th)\s+(?:Floor|Fl)\.?|#\s*[A-Z0-9-]{1,5})\s*$"#,
        options: [.caseInsensitive]
    )

    /// Terminal street-type suffix pattern. Used by `streetTypeValid` to
    /// extract the street-type token from a candidate line so it can be
    /// checked against the gazetteer. Covers the subset of
    /// `streetLinePattern`'s trailing alternation whose canonical full-word
    /// forms the pipeline `street_types` list carries. `Loop` is deliberately
    /// absent: the pipeline list has never carried it, so Loop lines defer to
    /// the regex verdict (pre-S5 behavior) rather than being rejected.
    static let streetTypeSuffixPattern = try! NSRegularExpression(
        pattern: #"\b(?:St(?:reet)?|Ave(?:nue)?|Blvd|Boulevard|Dr(?:ive)?|Ln|Lane|Rd|Road|Ct|Court|Pl(?:ace)?|Way|Cir(?:cle)?|Pkwy|Parkway|Hwy|Highway|Ter(?:race)?|Sq(?:uare)?)\s*$"#,
        options: [.caseInsensitive]
    )

    /// A two-letter, upper-case, word-bounded token: a state code candidate
    /// in a line that names no state in full.
    static let stateCodePattern = try! NSRegularExpression(pattern: #"\b([A-Z]{2})\b"#)

    /// Abbreviation → canonical full word for the gazetteer lookup. The
    /// pipeline `street_types` list ships full words only ("Street",
    /// "Avenue", …), while `streetLinePattern` also accepts the common
    /// abbreviated forms; lookups must canonicalize or every abbreviated
    /// street line ("123 Main St") would fail validation. Keys and values
    /// lowercased; the table covers exactly the abbreviations
    /// `streetLinePattern` can match.
    private static let streetTypeCanonical: [String: String] = [
        "st": "street", "ave": "avenue", "blvd": "boulevard", "dr": "drive",
        "ln": "lane", "rd": "road", "ct": "court", "pl": "place",
        "cir": "circle", "pkwy": "parkway", "hwy": "highway",
        "ter": "terrace", "sq": "square",
    ]

    /// Optional state-name dictionary for spelled-out forms.
    private static let stateNameToCode: [String: String] = [
        "alabama": "AL", "alaska": "AK", "arizona": "AZ", "arkansas": "AR",
        "california": "CA", "colorado": "CO", "connecticut": "CT",
        "delaware": "DE", "florida": "FL", "georgia": "GA", "hawaii": "HI",
        "idaho": "ID", "illinois": "IL", "indiana": "IN", "iowa": "IA",
        "kansas": "KS", "kentucky": "KY", "louisiana": "LA", "maine": "ME",
        "maryland": "MD", "massachusetts": "MA", "michigan": "MI",
        "minnesota": "MN", "mississippi": "MS", "missouri": "MO",
        "montana": "MT", "nebraska": "NE", "nevada": "NV",
        "new hampshire": "NH", "new jersey": "NJ", "new mexico": "NM",
        "new york": "NY", "north carolina": "NC", "north dakota": "ND",
        "ohio": "OH", "oklahoma": "OK", "oregon": "OR", "pennsylvania": "PA",
        "rhode island": "RI", "south carolina": "SC", "south dakota": "SD",
        "tennessee": "TN", "texas": "TX", "utah": "UT", "vermont": "VT",
        "virginia": "VA", "washington": "WA", "west virginia": "WV",
        "wisconsin": "WI", "wyoming": "WY", "district of columbia": "DC"
    ]

    struct Assembled {
        let text: String
        let unionRect: CGRect
        /// The block's score: its own, or the one 1.4.0 gave it where that
        /// is higher.
        let confidence: Double
        /// The score 1.4.0 gave the block; nil where it left the block off,
        /// on some launches at least (`widerReading`).
        var confidenceBefore: Double? = nil
        /// The score 1.4.0 gave it on some launches and not on others.
        var confidenceOnSomeLaunches: Double? = nil
        /// The union of the participating lines' text-layer boxes when any
        /// line was fitted to its ink (`OCREngine.TextLine.textLayerRect`): the
        /// hidden glyphs a Searchable export strips. Nil otherwise.
        var textLayerUnionRect: CGRect? = nil
        /// Some participating line's fit fell back to the drift envelope: the
        /// caller reports the page as not fully analysed.
        var inkFitDegraded: Bool = false
        /// The union of the participating lines' identity boxes when any line
        /// has one (`OCREngine.TextLine.identityRect`): what a hybrid page tells
        /// the address's OCR repeat by. Nil otherwise.
        var identityUnionRect: CGRect? = nil
        /// The participating lines, by their index in the lines given.
        var lineIndexes: [Int] = []
        /// Whether the block is listed beside 1.4.0's (`matchesBeside`): not
        /// where lines above its address were taken with it; those go beside
        /// as a block of their own without them.
        var listedBeside = true
        /// Whether the block is one listed beside 1.4.0's without the lines
        /// above its address: asked whether listed rows hold it by its lines
        /// too, as 1.4.0's whole block is (`matchesLeftOut`).
        var withoutLinesAbove = false
    }

    func assemble(lines: [OCREngine.TextLine]) -> [Assembled] {
        guard !lines.isEmpty else { return [] }

        // Lines group and join on the text layer's own geometry
        // (`textLayerRect`, set when a line was fitted to its ink), never on
        // the painted box: a fit, a drift envelope or a growth to the line's
        // own glyphs must not move the join.
        func place(_ line: OCREngine.TextLine) -> CGRect { line.textLayerRect ?? line.ungrownRect ?? line.normalizedRect }
        // Sort by y descending (Vision coords: y=1 top, y=0 bottom).
        let sorted = lines.enumerated().sorted {
            place($0.element).minY > place($1.element).minY
        }

        var results: [Assembled] = []

        // Walk lines top-to-bottom; look for a ZIP anchor. For each anchor,
        // walk upward up to 3 lines to pick up state + street components
        // as long as y-gap and x-alignment allow.
        for (idx, hit) in sorted.enumerated() {
            let haystack = hit.element.text as NSString
            guard let zip = Self.zipAndState(in: hit.element.text) else { continue }
            let zipStates = ZIPStateTable.states(forZIP: zip.digits)

            // The state written beside the ZIP; else one named elsewhere on
            // the line or on a line above, which cannot reject (below).
            var state = zip.state ?? Self.statesNamed(in: hit.element.text).first

            // Walk up to 3 lines upward.
            var participants: [OCREngine.TextLine] = [hit.element]
            var lineIndexes = [hit.offset]
            var streetLineFound = false
            if Self.streetLinePattern.firstMatch(
                in: hit.element.text,
                range: NSRange(location: 0, length: haystack.length)
            ) != nil,
               Self.streetTypeValid(in: hit.element.text, gazetteer: addressComponents) {
                streetLineFound = true
            }

            var back = idx - 1
            var steps = 0
            // Lines taken above the topmost one that is part of the address:
            // a street, unit, box or route line, or the line the state came from.
            var linesAboveAddress = 0
            while back >= 0 && steps < 3 {
                let candidate = sorted[back].element
                let yGap = place(candidate).minY - place(hit.element).minY
                guard yGap >= 0, yGap <= 0.08 else { break }
                // x-alignment: line lefts within 5% page width.
                let dx = abs(place(candidate).minX - place(hit.element).minX)
                guard dx <= 0.05 else { break }

                participants.insert(candidate, at: 0)
                lineIndexes.insert(sorted[back].offset, at: 0)
                linesAboveAddress += 1
                if state == nil, let found = Self.findState(in: candidate.text) {
                    state = found
                    linesAboveAddress = 0
                }
                let ns = candidate.text as NSString
                let whole = NSRange(location: 0, length: ns.length)
                let isStreetLine = Self.streetLinePattern.firstMatch(in: candidate.text, range: whole) != nil
                    && Self.streetTypeValid(in: candidate.text, gazetteer: addressComponents)
                if isStreetLine { streetLineFound = true }
                if isStreetLine || [AddressDetector.poBoxPattern, AddressDetector.ruralRoutePattern, Self.ownLinePattern].contains(where: {
                    $0.firstMatch(in: candidate.text, range: whole) != nil
                }) {
                    linesAboveAddress = 0
                }

                back -= 1
                steps += 1
            }

            // Only the state written beside the ZIP rejects the address when
            // the ZIP disagrees with it; a state from elsewhere that disagrees
            // is taken as unknown.
            // An amount of money is not a ZIP.
            var rejected = zip.isAmount(in: hit.element.text)
            if let named = state, !zipStates.isEmpty, !zipStates.contains(named.uppercased()) {
                rejected = rejected || zip.state != nil
                state = nil
            }
            // Require at least a street-looking line OR a clear state to emit.
            let accepted = !rejected && (streetLineFound || state != nil)
            // An address 1.4.0's wider state reading lists stays listed, at
            // the score 1.4.0 gave it.
            let wider = widerReading(of: hit.element.text, above: participants.dropLast().reversed().map(\.text),
                                     streetLineFound: streetLineFound)
            guard accepted || wider != nil else { continue }

            var baseConfidence: Double = state != nil && streetLineFound ? 0.80 :
                                         state != nil ? 0.65 : 0.55
            // City cross-check. Present-gazetteer + extractable
            // city + gazetteer-rejects → downweight; absent-gazetteer or
            // non-extractable city → unchanged (back-compat).
            if let gazetteer = addressComponents,
               let city = Self.cityBeforeState(zip, in: hit.element.text),
               !gazetteer.containsCity(city) {
                baseConfidence = max(0.30, baseConfidence - 0.20)
            }
            func block(from first: Int, confidenceBefore: Double?, onSomeLaunches: Double?) -> Assembled {
                let lines = participants[first...]
                return Assembled(
                    text: lines.map(\.text).joined(separator: ", "),
                    unionRect: lines.dropFirst().reduce(lines[first].normalizedRect) { $0.union($1.normalizedRect) },
                    confidence: max(accepted ? baseConfidence : 0, wider?.confidence ?? 0),
                    confidenceBefore: confidenceBefore,
                    confidenceOnSomeLaunches: onSomeLaunches,
                    textLayerUnionRect: lines.contains { $0.textLayerRect != nil }
                        ? lines.dropFirst().reduce(place(lines[first])) { $0.union(place($1)) }
                        : nil,
                    inkFitDegraded: lines.contains(where: \.inkFitDegraded),
                    identityUnionRect: lines.contains { $0.identityRect != nil }
                        ? lines.dropFirst().reduce(lines[first].identityRect ?? lines[first].normalizedRect) {
                            $0.union($1.identityRect ?? $1.normalizedRect)
                        }
                        : nil,
                    lineIndexes: Array(lineIndexes[first...])
                )
            }
            var assembled = block(from: 0, confidenceBefore: wider.flatMap { $0.variedByLaunch ? nil : $0.confidence },
                                  onSomeLaunches: wider.flatMap { $0.variedByLaunch ? $0.confidence : nil })
            if linesAboveAddress > 0, assembled.confidenceOnSomeLaunches == nil, assembled.confidence > assembled.confidenceBefore ?? -1 {
                // 1.4.0's block, with the lines above its address, stays as
                // 1.4.0 listed it; the one listed beside has the address alone.
                // One 1.4.0 listed on some launches only stays listed whole
                // beside, as it was on those.
                assembled.listedBeside = false
                if assembled.confidenceBefore != nil { results.append(assembled) }
                assembled = block(from: linesAboveAddress, confidenceBefore: nil, onSomeLaunches: nil)
                assembled.withoutLinesAbove = true
            }
            results.append(assembled)
        }
        return results
    }

    /// Return whether the street-type token matched by `streetLinePattern` in
    /// *line* is recognised by the gazetteer.
    ///
    /// Behavioral contract:
    /// - When *gazetteer* is `nil` (resource absent or decode failed), this
    ///   method returns `true` unconditionally so nil-gazetteer behavior is
    ///   byte-identical to the pre-S5 code path.
    /// - When *gazetteer* is present, the regex-matched street-type suffix is
    ///   extracted and checked via `gazetteer.containsStreetType(_:)`.
    ///
    /// Today every token this method positively validates canonicalizes into
    /// the pipeline's current 20-word `street_types` list, so the validation
    /// is behavior-neutral with the shipped artifact. Its purpose is forward
    /// compatibility: future pipeline-driven changes to the street-type list
    /// flow to the assembler (both full and abbreviated surface forms)
    /// without Swift edits.
    private static func streetTypeValid(
        in line: String,
        gazetteer: AddressComponentsGazetteer?
    ) -> Bool {
        guard let gazetteer else { return true }
        // Extract the terminal token that looks like a street type.
        // streetTypeSuffixPattern covers the canonicalizable subset of
        // streetLinePattern's trailing alternation.
        let ns = line as NSString
        guard let match = Self.streetTypeSuffixPattern.firstMatch(
            in: line,
            range: NSRange(location: 0, length: ns.length)
        ) else {
            // No canonicalizable terminal suffix (e.g. "Loop"); defer to the
            // original regex verdict rather than rejecting a line the
            // validator does not understand.
            return true
        }
        let token = ns.substring(with: match.range)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let canonical = Self.streetTypeCanonical[token] ?? token
        return gazetteer.containsStreetType(canonical)
    }

    /// The city on a "Street, City, ST 12345" line: the comma-separated part
    /// just before the one that holds the state written beside the ZIP. Nil,
    /// which skips the gazetteer cross-check, when there is no such state, no
    /// part before it, or that part looks like a street line. A state
    /// hyphen-joined on both sides ("2018-VA-22914") is part of a longer
    /// number: there the text before the line's first comma is checked.
    private static func cityBeforeState(_ zip: ZIPAndState, in line: String) -> String? {
        guard let at = zip.stateLocation else {
            let isPartOfANumber = line.range(of: "-[A-Z]{2}-" + zip.digits, options: .regularExpression) != nil
            return isPartOfANumber ? textBeforeFirstComma(line) : nil
        }
        let parts = (line as NSString).substring(to: at).components(separatedBy: ",")
        guard parts.count > 1 else { return nil }
        let city = parts[parts.count - 2].trimmingCharacters(in: .whitespacesAndNewlines)
        let looksLikeStreet = streetLinePattern.firstMatch(
            in: city, range: NSRange(location: 0, length: (city as NSString).length)) != nil
        return city.isEmpty || looksLikeStreet ? nil : city
    }

    /// The confidence 1.4.0 gave a block, nil where it left the block off. It
    /// took the line's first five-digit number as the ZIP and read the state
    /// from anywhere on the line: a state's name, inside a word too, else the
    /// first two-letter code, else the same on the nearest line above that
    /// has one. Where the line held several names, the one it read varied by
    /// launch, so here any of them may fit the ZIP, and `variedByLaunch`
    /// tells where not all of them do. Its city was the text before the
    /// line's first comma.
    private func widerReading(
        of line: String, above: [String], streetLineFound: Bool
    ) -> (confidence: Double, variedByLaunch: Bool)? {
        let ns = line as NSString
        guard let zip = Self.zipPattern.firstMatch(in: line, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let states = ([line] + above).lazy.map(Self.statesAnywhere).first { !$0.isEmpty } ?? []
        let zipStates = ZIPStateTable.states(forZIP: ns.substring(with: zip.range(at: 1)))
        guard states.isEmpty ? streetLineFound : zipStates.isEmpty || !zipStates.isDisjoint(with: states) else { return nil }
        let confidence = states.isEmpty ? 0.55 : streetLineFound ? 0.80 : 0.65
        let varied = !zipStates.isEmpty && !zipStates.isSuperset(of: states)
        guard let gazetteer = addressComponents, let city = Self.textBeforeFirstComma(line), !gazetteer.containsCity(city) else { return (confidence, varied) }
        return (max(0.30, confidence - 0.20), varied)
    }

    /// Nil where the line has no comma, or nothing before it.
    private static func textBeforeFirstComma(_ line: String) -> String? {
        guard let comma = line.firstIndex(of: ",") else { return nil }
        let text = line[..<comma].trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    /// The code of each state whose name is anywhere in the text, inside a
    /// word too; where there is none, the first two-letter code.
    private static func statesAnywhere(in text: String) -> [String] {
        let lower = text.lowercased()
        let named = stateNameToCode.filter { lower.contains($0.key) }.map(\.value)
        guard named.isEmpty else { return named }
        let ns = text as NSString
        return stateCodePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)).lazy
            .map { ns.substring(with: $0.range(at: 1)) }.first(where: validStateCodes.contains).map { [$0] } ?? []
    }

    /// The state names in a fixed order, longest first and then A to Z, so
    /// that "west virginia" is tried before "virginia" and "arkansas" before
    /// "kansas" on every launch (a Dictionary's order is seeded per launch).
    private static let stateNamesLongestFirst: [(name: String, code: String)] =
        stateNameToCode.map { (name: $0.key, code: $0.value) }.sorted {
            $0.name.count != $1.name.count ? $0.name.count > $1.name.count : $0.name < $1.name
        }

    /// A state's code as the last word before a ZIP: two capitals, or "D.C."
    /// ("D.C" as a typed page's words give it), then spaces and at most one
    /// comma or period.
    private static let codeBesideZIPPattern = try! NSRegularExpression(pattern: #"\b(D\.C\.?|[A-Z]{2})\s*[,.]?\s*$"#)

    /// Each state name, any case, as the last words before a ZIP (a word
    /// boundary before it, then as for a code); in `stateNamesLongestFirst` order.
    private static let nameBesideZIPPatterns: [(pattern: NSRegularExpression, code: String)] =
        stateNamesLongestFirst.map {
            (try! NSRegularExpression(pattern: #"\b"# + NSRegularExpression.escapedPattern(for: $0.name) + #"\s*[,.]?\s*$"#,
                                      options: [.caseInsensitive]), $0.code)
        }

    /// Each state name, any case, as a whole word; in `stateNamesLongestFirst` order.
    private static let namePatterns: [(pattern: NSRegularExpression, code: String)] =
        stateNamesLongestFirst.map {
            (try! NSRegularExpression(pattern: #"\b"# + NSRegularExpression.escapedPattern(for: $0.name) + #"\b"#,
                                      options: [.caseInsensitive]), $0.code)
        }

    /// A ZIP on a line and the state written just before it, if one is.
    struct ZIPAndState: Equatable {
        let digits: String
        let state: String?
        /// Where that state starts in the line (UTF-16), for the city check.
        let stateLocation: Int?
        /// The state's code as printed ("WA", "D.C."); nil for a name.
        let printedCode: NSRange?

        /// Whether the digits are written as an amount of money: right after
        /// a dollar sign, or right before a decimal point and a digit.
        func isAmount(in line: String) -> Bool {
            line.range(of: #"\$\s*\#(digits)\b|\b\#(digits)\.\d"#, options: .regularExpression) != nil
        }
    }

    /// The line's ZIP, with the state written beside it. Every five-digit
    /// number is a candidate. Among those with a state beside them, the
    /// rightmost the ZIP table agrees with wins, else the rightmost: a number
    /// with no state beside it ("Order 90210", "Apt 10001") cannot win. When
    /// none has one: the only candidate; else the rightmost that agrees with
    /// a state the line names, else the rightmost (with two or more, never
    /// the house number that starts a street line).
    static func zipAndState(in text: String) -> ZIPAndState? {
        let line = text as NSString
        let candidates = zipPattern.matches(in: text, range: NSRange(location: 0, length: line.length)).map {
            let start = startOfWords(before: $0.range.location, in: line)
            let left = line.substring(with: NSRange(location: start, length: $0.range.location - start))
            let range = NSRange(location: 0, length: (left as NSString).length)
            var beside: (code: String, at: Int)?
            var printedCode: NSRange?
            if let match = codeBesideZIPPattern.firstMatch(in: left, range: range) {
                let code = (left as NSString).substring(with: match.range(at: 1))
                if code.hasPrefix("D.") || validStateCodes.contains(code) {
                    beside = (code.hasPrefix("D.") ? "DC" : code, start + match.range(at: 1).location)
                    printedCode = NSRange(location: start + match.range(at: 1).location, length: match.range(at: 1).length)
                }
            }
            for (pattern, code) in nameBesideZIPPatterns where beside == nil && !left.isEmpty {
                if let match = pattern.firstMatch(in: left, range: range) { beside = (code, start + match.range.location) }
            }
            return ZIPAndState(digits: line.substring(with: $0.range(at: 1)), state: beside?.code,
                               stateLocation: beside?.at, printedCode: printedCode)
        }
        func agrees(_ zip: ZIPAndState, _ states: [String]) -> Bool {
            !ZIPStateTable.states(forZIP: zip.digits).isDisjoint(with: states)
        }
        let besideAState = candidates.filter { $0.state != nil }
        if let last = besideAState.last {
            return besideAState.last { agrees($0, [$0.state ?? ""]) } ?? last
        }
        guard candidates.count > 1 else { return candidates.first }
        let named = statesNamed(in: text)
        return candidates.last { agrees($0, named) } ?? candidates.last
    }

    /// Where the words that can name a state beside a ZIP start: back over
    /// the spaces and the one comma or period before the ZIP, then 32 more
    /// characters, past the longest name and the character before it. The
    /// ZIP's own start where a digit stands there, as no state ends in one.
    /// So a line of many numbers is read once, not once for each number.
    private static func startOfWords(before zip: Int, in line: NSString) -> Int {
        func steps(_ at: Int, _ set: CharacterSet) -> Bool {
            at > 0 && Unicode.Scalar(line.character(at: at - 1)).map(set.contains) == true
        }
        var at = zip
        while steps(at, .whitespacesAndNewlines) { at -= 1 }
        if steps(at, CharacterSet(charactersIn: ",.")) { at -= 1 }
        while steps(at, .whitespacesAndNewlines) { at -= 1 }
        return at == 0 || steps(at, CharacterSet(charactersIn: "0"..."9")) ? zip : max(0, at - 32)
    }

    /// The states a line names as whole words: names in a fixed order, then
    /// two-letter capital codes in reading order.
    static func statesNamed(in text: String) -> [String] {
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        let names = namePatterns.filter { $0.pattern.firstMatch(in: text, range: range) != nil }.map(\.code)
        let codes = stateCodePattern.matches(in: text, range: range).map { ns.substring(with: $0.range(at: 1)) }
        return names + codes.filter(validStateCodes.contains)
    }

    /// The line's state: the one written beside its ZIP; else the first state
    /// the line names as a whole word (names longest first, then codes).
    static func findState(in text: String) -> String? {
        zipAndState(in: text)?.state ?? statesNamed(in: text).first
    }

    private static let validStateCodes: Set<String> = [
        "AL", "AK", "AZ", "AR", "CA", "CO", "CT", "DE", "FL", "GA", "HI",
        "ID", "IL", "IN", "IA", "KS", "KY", "LA", "ME", "MD", "MA", "MI",
        "MN", "MS", "MO", "MT", "NE", "NV", "NH", "NJ", "NM", "NY", "NC",
        "ND", "OH", "OK", "OR", "PA", "RI", "SC", "SD", "TN", "TX", "UT",
        "VT", "VA", "WA", "WV", "WI", "WY", "DC", "PR", "VI"
    ]
}
