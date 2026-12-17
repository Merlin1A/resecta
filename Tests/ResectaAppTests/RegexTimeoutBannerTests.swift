import Testing
import Foundation
@testable import ResectaApp

// Banner copy + the "pattern not echoed" invariant. The banner's pages come
// from the run's search account, which `DocumentSearcher`'s timeout sink fills.

@Suite("Regex timeout banner", .tags(.search))
@MainActor
struct RegexTimeoutBannerTests {

    @Test("Banner headline pluralizes 'page' vs 'pages' correctly")
    func headlinePluralization() {
        let single = SearchResultsSection.regexTimeoutBannerHeadline(pages: [4])
        let multiple = SearchResultsSection.regexTimeoutBannerHeadline(pages: [2, 4])
        #expect(single.contains("page 5"))
        #expect(!single.contains("pages 5"))
        #expect(multiple.contains("pages 3 and 5"))
    }

    @Test("Banner page list uses 1-based numbering (input is 0-based)")
    func bannerUsesOneBasedNumbers() {
        let headline = SearchResultsSection.regexTimeoutBannerHeadline(pages: [0])
        #expect(headline.contains("page 1"))
        #expect(!headline.contains("page 0"))
    }

    @Test("Banner page list joins with Oxford-style 'and' for 3+")
    func bannerPageListJoin() {
        #expect(SearchResultsSection.formatPageList([1]) == "1")
        #expect(SearchResultsSection.formatPageList([1, 2]) == "1 and 2")
        #expect(SearchResultsSection.formatPageList([1, 2, 3]) == "1, 2, and 3")
    }

    @Test("Banner copy NEVER echoes pattern text — privacy floor")
    func bannerCopyNeverEchoesPattern() {
        // The headline takes only page indices — the banner copy is built
        // from the timed-out pages alone. If a future refactor adds a
        // pattern-carrying signature, this test will fail to compile
        // (intentional — pattern must NOT reach the banner copy).
        let distinctiveSentinel = "ZZ-UNLIKELY-IN-COPY-9b87a1d2-ZZ"
        let banner = SearchResultsSection.regexTimeoutBannerHeadline(pages: [7])

        // Even if the SearchResultsSection static were to add pattern
        // echoing in the future, the sentinel was never plumbed through
        // — so it must NOT appear in the banner copy.
        #expect(!banner.contains(distinctiveSentinel))
        // Sanity — page indices DO appear, 1-based.
        #expect(banner.contains("page 8"))
    }

    @Test("The custom-term time-limit sink interpolates neither the term nor the page (source pin)")
    func customTermTimeoutSinkIsContentFree() throws {
        let source = try loadRepoFile(
            "Sources/ResectaApp/State/SearchRun.swift")
        guard let start = source.range(of: "setUserTermsTimeoutSink("),
              let end = source.range(of: "setScannedRegionNotAnalyzedSink(",
                                     range: start.upperBound..<source.endIndex)
        else {
            Issue.record("Could not locate the custom-term timeout sink")
            return
        }
        let sink = source[start.upperBound..<end.lowerBound]
        #expect(!sink.contains("\\("), "the sink interpolates nothing — no term, no page number")
        // The sink posts the table's row by name, with the layer of the run
        // that raised it; that row's text is the fixed message.
        #expect(sink.contains("toastManager?.post(.customTermTimeout, runLayer: runLayer)"))
        let table = try loadRepoFile("Sources/ResectaApp/State/MessageCatalog.swift")
        guard let row = table.range(of: "case .customTermTimeout:\n") else {
            Issue.record("Could not locate the custom-term timeout row")
            return
        }
        #expect(table[row.upperBound...].hasPrefix(
            "            return MessageRow(\n                text: SearchAndRedactSheet.customTermTimeoutMessage,"))
    }

    /// Mirrors `HonestySurfacesTests.loadRepoFile`.
    private func loadRepoFile(
        _ relativePath: String, from file: StaticString = #filePath
    ) throws -> String {
        let repoRoot = URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
        return try String(
            contentsOf: repoRoot.appendingPathComponent(relativePath),
            encoding: .utf8)
    }
}
