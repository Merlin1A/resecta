import Foundation

// Which letters each of the app's two text recognition readings returns, in
// one place. Both are asked for US English. Measured on made pages (iOS
// 26.4): the fast reading, behind Text Recognition of Each Page, dropped,
// changed or lost every accent. The accurate reading, behind the Search
// Re-check and the Detection Sweep, was asked for every accented letter of
// English, French, Italian, German, Spanish and Portuguese, small and
// capital, at three sizes (`AccentedLettersReadTests`). So the fast list is A
// to Z and the digits, and the accurate one adds the accented letters that
// came back. A word with any other letter is one the reading is not shown to
// return, so a check cannot say that it looked for it.
//
// The rule goes by letter alone; it guesses no language. Not measured, and
// allowed so that a plain English file changes nothing: the micro sign, one
// Greek letter in a word ("10 kΩ", "Δt") and Å standing alone, as a unit.

enum ReadableLetters {

    /// The two readings: the check of the exported pages reads fast, Search
    /// and the checks that run it again read accurately. Search takes accents
    /// off both sides on a recognised page; a search by pattern
    /// and a person's own Scan terms are compared with theirs.
    /// `fastWithoutAccents` is the fast reading as the rule for a piece beside
    /// a box compares it: the letters that come back as their plain ones.
    enum Reading: Sendable { case fast, fastWithoutAccents, accurate, accurateWithAccents }

    /// The accented letters the accurate reading returns well enough for a
    /// search without accents, lower case. Left out: œ and î, for "LACŒUR"
    /// came back as "LACOUR" and "Benoît" as "Benoft".
    static let accented = "àáâãäçèéêëìíïñòóôõöùúûüÿßæ"
    /// Those it returned with their accent every time. "García" is not one of
    /// their words: "GARCÍA" came back as "GARCIA".
    static let accentedAsPrinted = "âãæçéêñòóôõöùúüß"
    /// Those the fast reading returned as their plain letter every time: all
    /// but three. "ç" came back as "G", "ß" as "B", "æ" as "&".
    static let accentedReadPlain = "àáâãäèéêëìíïñòóôõöùúûüÿ"

    private static let accurateLetters = Set((accented + accented.uppercased()).unicodeScalars)
    private static let lettersReadPlain = Set((accentedReadPlain + accentedReadPlain.uppercased()).unicodeScalars)
    private static let lettersAsPrinted = Set((accentedAsPrinted + accentedAsPrinted.uppercased()).unicodeScalars)

    /// Whether `text` holds a letter, or a digit other than 0 to 9, that
    /// `reading` does not return. Joined letters, small raised letters and
    /// numbers are read as the plain ones the app folds them to; marks,
    /// signs and modifier letters (the ʻ of "Hawaiʻi") are no letters here.
    static func holdsUnreadableLetter(in text: String, by reading: Reading) -> Bool {
        var others: [Unicode.Scalar] = []
        var length = 0
        /// Whether the word that ends here holds a letter not read.
        func wordIsUnreadable() -> Bool {
            defer { others = []; length = 0 }
            let greek = others.allSatisfy(isGreek) && others.count == 1
            let unit = length == 1 && others == ["\u{C5}"]
            return !(others.isEmpty || greek || unit)
        }
        for scalar in TextNormalizer.normalize(text).unicodeScalars {
            switch scalar.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .letterNumber, .decimalNumber:
                length += 1
                if !isRead(scalar, by: reading) { others.append(scalar) }
            case .modifierLetter, .nonspacingMark, .spacingMark, .enclosingMark, .format:
                continue
            default:
                if wordIsUnreadable() { return true }
            }
        }
        return wordIsUnreadable()
    }

    /// Whether the only letter of `word` is one Latin letter; the digits 0 to
    /// 9 and signs beside it change nothing, any other digit is one more
    /// letter no reading returns. Bullets, ticked boxes and units print
    /// as such letters ("Ø", "ü", "10Å"), and so do initials ("É.").
    static func isOneLatinLetter(_ word: String) -> Bool {
        let letters = TextNormalizer.normalize(word).unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .letterNumber: true
            case .decimalNumber: !$0.isASCII
            default: false
            }
        }
        guard letters.count == 1, let letter = letters.first else { return false }
        return letter.isASCII || (0xC0...0x24F).contains(letter.value) || (0x1E00...0x1EFF).contains(letter.value)
    }

    private static func isRead(_ scalar: Unicode.Scalar, by reading: Reading) -> Bool {
        switch scalar {
        case "a"..."z", "A"..."Z", "0"..."9", "\u{B5}", "\u{3BC}": true
        default:
            switch reading {
            case .fast: false
            case .fastWithoutAccents: lettersReadPlain.contains(scalar)
            case .accurate: accurateLetters.contains(scalar)
            case .accurateWithAccents: lettersAsPrinted.contains(scalar)
            }
        }
    }

    private static func isGreek(_ scalar: Unicode.Scalar) -> Bool {
        (0x370...0x3FF).contains(scalar.value) || (0x1F00...0x1FFF).contains(scalar.value)
    }
}
