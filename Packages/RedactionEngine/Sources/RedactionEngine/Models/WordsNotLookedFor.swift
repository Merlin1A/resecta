import Foundation

/// The words of one run that a check would look for on the exported pages
/// and cannot, because they hold letters its reading does not return
/// (`ReadableLetters`). Made once, where the run gathers its words, and kept
/// with the run's inputs, so checking again has it. A check adds the reason
/// it is handed to the ones it has: it can turn "Passed" or a note into
/// "Could not verify", and takes nothing away. Empty for a run whose words,
/// searches and Scan terms hold readable letters alone.
///
/// Document text: in memory for the run, never logged, never in a message.
public struct WordsNotLookedFor: Sendable, Equatable {

    /// Covered words Text Recognition of Each Page cannot look for.
    public private(set) var covered: [String]
    /// One text for each typed search the Search Re-check cannot answer.
    let searches: [String]
    /// The person's own Scan terms the Detection Sweep cannot look for, and
    /// their own patterns, which it compares with their accents.
    let scanTerms: [String]
    let scanPatterns: [String]
    /// The pages of the source, 0-based, whose own text says what stands on
    /// them (`withTextPages(of:)`). On any other page a Scan term could stand
    /// unseen, so with none asked for, every page is named.
    var textPages: Set<Int> = []

    /// - Parameters:
    ///   - underBoxes: the words under hand-drawn boxes, one by one. A word
    ///     whose only letter is one Latin letter does not count: the words
    ///     beside it are looked for by themselves. Rows and searches are
    ///     looked for as one text, so there it does.
    ///   - covered: the words of rows no typed search placed.
    ///   - placedBySearch: the words of rows a typed search placed. The
    ///     Search Re-check looks for them with the accurate reading, so one
    ///     that reading returns is left to it.
    ///   - placedByPattern: the same for a search by pattern, which meets the
    ///     recognised text with its accents.
    ///   - searches: for each typed search, the texts it looks for.
    ///   - patterns: for each search by pattern, the pattern and the words of
    ///     its rows. Both count: "Garc[ií]a" holds the letter itself, and
    ///     "[^ -~]" holds none and matches no word that lost its accent.
    ///   - scanTerms: the person's own terms of the run's Scans. The sweep
    ///     reads the exported pages by recognition, where a Scan takes the
    ///     accents off both sides, so they count as a typed search does.
    ///   - scanPatterns: those of them that are patterns. A pattern keeps its
    ///     accents, so one with an accent that may be lost counts.
    public init(underBoxes: [String] = [], covered: [String] = [], placedBySearch: [String] = [], placedByPattern: [String] = [],
                searches: [[String]] = [], patterns: [[String]] = [], scanTerms: [String] = [], scanPatterns: [String] = []) {
        func unread(_ texts: [String], by reading: ReadableLetters.Reading) -> [String] {
            texts.filter { ReadableLetters.holdsUnreadableLetter(in: $0, by: reading) }
        }
        let words = underBoxes.filter { !ReadableLetters.isOneLatinLetter($0) }
        self.covered = Set(unread(words + covered, by: .fast) + unread(placedBySearch, by: .accurate)
            + unread(placedByPattern, by: .accurateWithAccents)).sorted()
        self.searches = searches.compactMap { unread($0, by: .accurate).first }
            + patterns.compactMap { unread($0, by: .accurateWithAccents).first }
        self.scanTerms = Set(unread(scanTerms, by: .accurate)).sorted()
        self.scanPatterns = Set(unread(scanPatterns, by: .accurateWithAccents)).sorted()
    }

    /// Whether it holds a term or a pattern the Detection Sweep cannot look
    /// for. On which pages one of them could stand, `UnreadTermPages` says.
    var holdsScanTerms: Bool { !scanTerms.isEmpty || !scanPatterns.isEmpty }

    /// Without the covered words that `isAsked` says the accurate reading is
    /// asked for. A word that reading does not return stays, whatever it says,
    /// and so does one whose letters the fast reading does not return as plain
    /// ones: it is asked for whole, but a piece of it left beside a box
    /// ("eiß" of "Weiß") would not be known again.
    func withoutCovered(where isAsked: (String) -> Bool) -> WordsNotLookedFor {
        var words = self
        words.covered.removeAll { word in
            !ReadableLetters.holdsUnreadableLetter(in: word, by: .accurate)
                && !ReadableLetters.holdsUnreadableLetter(in: word, by: .fastWithoutAccents) && isAsked(word)
        }
        return words
    }
}

/// The reason each check adds, in the words a person reads.
enum WordsNotLookedForCopy {
    static let covered = "Could not look for some covered words: this check cannot read some of their letters. Look for them on the exported pages yourself."
    static let scanTerms = "could not look for some of your custom terms: this check cannot read some of their letters"

    /// `count` of the `total` searches the row names just before it.
    static func searches(_ count: Int, of total: Int) -> String {
        let which = count < total ? "\(count) of them" : total == 1 ? "it" : "them"
        return "could not check \(which): this check cannot read some of \(count == 1 ? "its" : "their") letters"
    }

    /// `part` as it stands after another reason and a semicolon: the covered
    /// words' sentence goes on with a small letter. Every other part as it is.
    static func goingOn(_ part: String) -> String {
        part == covered ? covered.prefix(1).lowercased() + covered.dropFirst() : part
    }

    /// Whether `text` says the covered words' reason, first or after another,
    /// with its final stop or, in front of another part, without.
    static func saysCovered(_ text: String) -> Bool {
        text.contains(covered.dropFirst().dropLast())
    }
}
