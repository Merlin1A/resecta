import Foundation
import RedactionEngine

// Each line of the run's account in the place, in its row's words: the
// approved sentence where one exists, the provisional one where none is
// approved yet. Pages are 0-based here and named 1-based. Each line also
// carries the pages it counts toward the folded row.

extension SearchNoticePlace {

    static let unopenedIdentifier = "unopenedNotice"
    static let recognitionFailedIdentifier = "recognitionFailedNotice"
    static let noTextFoundIdentifier = "noTextFoundNotice"
    static let recognitionOffIdentifier = "recognitionOffNotice"
    static let picturesNotReadIdentifier = "picturesNotReadNotice"
    static let stoppedIdentifier = "searchStoppedNotice"
    static let noReportIdentifier = "noReportNotice"
    static let foldedIdentifier = "notSearchedSummary"
    static let quietIdentifier = "smallPicturesLine"

    /// One line of the account, or nil when it names no page. The stop page
    /// is the line's own, else the page the run ended on: the place reads one
    /// run's account, whose stop page is never settled by another run.
    static func accountLine(
        _ line: SearchStatement.Line, ending: SearchAccount.Ending?, pageCount: Int, interface: SearchInterface
    ) -> SearchNoticeLine? {
        let pages = line.pages.sorted()
        let fold = SearchStatement.foldPages(line)
        func made(_ sentence: String?, _ identifier: String, chips: [Int]? = nil) -> SearchNoticeLine? {
            guard let sentence else { return nil }
            return SearchNoticeLine(
                kind: .notSearched, sentence: sentence, pages: chips ?? pages, identifier: identifier,
                notReadPages: fold.notRead, partlyReadPages: fold.partlyRead)
        }
        switch line.reason {
        case .couldNotBeOpened:
            return made(Words.unopened(pages), unopenedIdentifier)
        case .recognitionFailed:
            return made(Words.recognitionFailed(pages), recognitionFailedIdentifier)
        case .recognitionFoundNoText:
            return made(Words.noTextFound(pages), noTextFoundIdentifier)
        case .tooLarge:
            return pages.isEmpty ? nil : made(SearchResultsSection.ocrSkipBannerHeadline(pages: pages), tooLargeIdentifier)
        case .recognitionOff:
            return made(Words.recognitionOff(pages), recognitionOffIdentifier)
        case .picturesNotRead(let cause):
            return made(Words.picturesNotRead(cause, pages), picturesNotReadIdentifier)
        case .patternTimedOut:
            return pages.isEmpty ? nil : made(SearchResultsSection.regexTimeoutBannerHeadline(pages: pages), timedOutIdentifier)
        case .notReached:
            var stop = line.stopPage
            var atLimit = line.atResultLimit
            switch ending {
            case .stoppedAtResultLimit(let page)?:
                stop = stop ?? page
                atLimit = true
            case .stopped(let page)?:
                stop = stop ?? page
            case .completed?, nil:
                break
            }
            guard let stop else { return nil }
            let after = max(0, pages.count)
            if atLimit {
                return made(resultLimitSentence(stopPage: stop + 1, unscannedPageCount: after, pageCount: pageCount,
                                                interface: interface),
                            resultLimitIdentifier, chips: [stop])
            }
            return made(Words.stopped(stopPage: stop + 1, of: max(pageCount, stop + 1 + after), after: after,
                                      interface: interface),
                        stoppedIdentifier, chips: [stop])
        case .noReport:
            return made(SearchStatement.ProvisionalWords.noReport(pages: pages), noReportIdentifier)
        }
    }

    /// The quiet line: pages whose only gap is small pictures.
    static func quietLine(count: Int) -> SearchNoticeLine? {
        guard count > 0 else { return nil }
        let sentence = count == 1
            ? "Small pictures on 1 page, such as logos and stamps, were not searched."
            : "Small pictures on \(count.formatted(.number.locale(Locale(identifier: "en_US")))) pages, such as "
                + "logos and stamps, were not searched. A name inside a logo or stamp is not found."
        return SearchNoticeLine(kind: .quiet, sentence: sentence, pages: [], identifier: quietIdentifier)
    }

    /// The rows' words for the account's lines, one page and more.
    enum Words {

        static func unopened(_ pages: [Int]) -> String? {
            named(pages).map { list, one in
                one ? "Page \(list) could not be opened, so it was not searched."
                    : "Pages \(list) could not be opened, so they were not searched."
            }
        }

        static func recognitionFailed(_ pages: [Int]) -> String? {
            named(pages).map { list, one in
                one ? "Text recognition could not read page \(list), so it was not searched."
                    : "Text recognition could not read pages \(list), so they were not searched."
            }
        }

        static func noTextFound(_ pages: [Int]) -> String? {
            named(pages).map { list, one in
                one ? "Text recognition found no text on page \(list), but the page may not be blank. Check it by eye."
                    : "Text recognition found no text on pages \(list), but the pages may not be blank. Check them by eye."
            }
        }

        static func recognitionOff(_ pages: [Int]) -> String? {
            named(pages).map { list, one in
                one ? "Page \(list) has little or no typed text and was not searched, because Include OCR Pages was off."
                    : "Pages \(list) have little or no typed text and were not searched, because Include OCR Pages was off."
            }
        }

        /// Pictures on a page searched for its own text, not read, by cause.
        static func picturesNotRead(_ cause: SearchAccount.PictureCause, _ pages: [Int]) -> String? {
            switch cause {
            case .recognitionOff:
                return named(pages).map { list, one in
                    "The pictures on \(one ? "page" : "pages") \(list) were not searched, because Include OCR Pages was off."
                }
            case .notReported:
                return SearchStatement.ProvisionalWords.picturesNotReported(pages: pages)
            case .recognitionFailed, .recognitionFoundNoText, .tooLarge:
                return ProvisionalPictures.sentence(cause, pages)
            }
        }

        /// A run stopped before its end, not at the result limit.
        static func stopped(stopPage: Int, of total: Int, after: Int, interface: SearchInterface) -> String {
            let scan = interface == .scan
            var text = scan
                ? "Scan stopped at page \(stopPage) of \(total), which it scanned in part."
                : "Search stopped at page \(stopPage) of \(total), which it searched in part."
            let verb = scan ? "scanned" : "searched"
            switch after {
            case ...0: break
            case 1: text += " The page after it was not \(verb)."
            default: text += " The \(after) pages after it were not \(verb)."
            }
            return text
        }

        /// The pages as named in a sentence (1-based), and whether there is one.
        static func named(_ pages: [Int]) -> (String, Bool)? {
            let oneBased = Array(Set(pages)).sorted().map { $0 + 1 }
            guard !oneBased.isEmpty else { return nil }
            return (SearchResultsSection.formatPageList(oneBased), oneBased.count == 1)
        }
    }

    /// Pictures on a page searched for its own text that were not read, for
    /// a cause with no approved sentence yet: provisional words, until they
    /// are read.
    enum ProvisionalPictures {
        static func sentence(_ cause: SearchAccount.PictureCause, _ pages: [Int]) -> String? {
            Words.named(pages).flatMap { list, one in
                switch cause {
                case .recognitionFailed:
                    return "Text recognition could not read the pictures on \(one ? "page" : "pages") \(list), "
                        + "so they were not searched."
                case .recognitionFoundNoText:
                    return "Text recognition found no text in the pictures on \(one ? "page" : "pages") \(list), "
                        + "but they may not be blank. Check them by eye."
                case .tooLarge:
                    return one
                        ? "The pictures on page \(list) were not searched, because the page was too large to scan for text."
                        : "The pictures on pages \(list) were not searched, because the pages were too large to scan for text."
                case .recognitionOff, .notReported:
                    return nil
                }
            }
        }
    }
}
