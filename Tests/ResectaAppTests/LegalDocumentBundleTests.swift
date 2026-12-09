import Testing
import Foundation
@testable import ResectaApp

// Gate-viewable legal documents ship in the app bundle and
// stay byte-identical to the repo-root sources.
//
// EULA.md and PRIVACY.md are repo-root files (published to resecta.app and
// pinned by MarkdownContentGuardTests); this suite additionally bundles them
// so the first-launch gate can present them read-only in-app
// (LegalDocumentView) with no egress. That creates a dual-copy hazard of the
// SampleDocument.pdf kind — except here BOTH copies are reachable from one
// test (app bundle + #filePath repo root), so the identity check is a direct
// byte compare, not a shared-SHA convention. A drift between what a user
// reads at the gate and what resecta.app publishes is a legal-surface bug;
// this suite is the tripwire. What Boxes Can Show is bundled the same way
// from Resources/ (in-app words, not a published document), and is compared
// with that file.
@Suite("Gate legal-document bundling")
struct LegalDocumentBundleTests {

    private var appBundle: Bundle { Bundle(for: AppCoordinator.self) }

    // nonisolated: consumed by `@Test(arguments:)` (hoisted nonisolated peer
    // under the SE-0466 MainActor default — same posture as
    // MarkdownContentGuardTests.legalDocs).
    nonisolated static let documents: [LegalDocument] = LegalDocument.allCases

    @Test("Legal document ships in the app bundle", arguments: documents)
    func documentIsBundled(document: LegalDocument) {
        #expect(
            appBundle.url(forResource: document.resourceName, withExtension: document.fileExtension) != nil,
            "\(document.fileName) missing from the app bundle — its project.yml sources: entry (buildPhase: resources) is gone; the gate's view-only link would open an empty sheet"
        )
    }

    @Test("Bundled bytes match the repository's file", arguments: documents)
    func bundledCopyMatchesRepoRoot(document: LegalDocument) throws {
        let bundledURL = try #require(
            appBundle.url(forResource: document.resourceName, withExtension: document.fileExtension),
            "\(document.fileName) missing from the app bundle"
        )
        let repoRoot = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
        let repoURL = repoRoot.appendingPathComponent(document.sourcePath)

        let bundled = try Data(contentsOf: bundledURL)
        let source = try Data(contentsOf: repoURL)
        #expect(
            bundled == source,
            "app-bundle \(document.fileName) differs from \(document.sourcePath) — the app would show a user text that is not the file in the repository (stale build? rebuild after editing the page)"
        )
    }

    /// Paranoid Mode is gone from the app. The privacy policy names it once,
    /// on purpose, among the values earlier versions stored that the updated
    /// app deletes; no other document the app shows names it. Read from the
    /// bundled copies, as a person reads them, with line breaks as spaces.
    @Test("Only the privacy policy names Paranoid Mode, once, among the values the update deletes")
    func paranoidModeNamedOnlyAmongTheDeletedValues() throws {
        var words: [LegalDocument: String] = [:]
        for document in Self.documents {
            let url = try #require(
                appBundle.url(forResource: document.resourceName, withExtension: document.fileExtension),
                "\(document.fileName) missing from the app bundle"
            )
            words[document] = try String(contentsOf: url, encoding: .utf8)
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
        }
        let privacy = try #require(words[.privacyPolicy])
        let named = privacy.lowercased().components(separatedBy: "paranoid").count - 1
        #expect(named == 1, "PRIVACY.md names Paranoid Mode \(named) times; it is named once, among the deleted values")
        #expect(
            privacy.contains("A snap-to-text value, an export counter and a Paranoid Mode setting that earlier versions stored are deleted the first time the updated app opens."),
            "PRIVACY.md's one Paranoid Mode is not the value earlier versions stored that the update deletes"
        )
        for (document, text) in words where document != .privacyPolicy {
            #expect(!text.lowercased().contains("paranoid"), "\(document.fileName) names Paranoid Mode")
        }
    }
}
