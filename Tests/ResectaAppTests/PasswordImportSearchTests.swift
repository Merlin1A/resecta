import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// A password document from the import to a Search, as a person meets it: the
// import is given the password the sheet collected, and a typed Search then
// reads a private copy made from the file's own bytes, which keep their
// encryption. The copy opens only with the password the import left with the
// session (`DocumentPasswordHolder`); without it the run stops with the
// "could not prepare" notice and lists nothing.
@Suite("A password document imported with its password can be searched", .tags(.importFlow))
@MainActor
struct PasswordImportSearchTests {

    @Test("Imported with its password, a 128-bit or a 256-bit document's Search lists the text the page prints",
          arguments: ["r4-aes-128.pdf", "r6-aes-256.pdf"])
    func searchListsThePrintedText(name: String) async throws {
        let coord = makeCoordinator()
        let data = try SearchCopyUnlockTests.bytes(name)
        let outcome = await ImportService.importDocument(
            data: data, door: .drop, password: "user",
            documentState: coord.documentState, redactionState: coord.redactionState)
        try #require(outcome == .completed)
        #expect(coord.documentState.sourceDocument?.isLocked == false)

        let session = SearchState()
        session.searchModeType = .text
        session.queryText = "SEED 7731"
        let toasts = ToastQueueManager()
        let terms = FileManager.default.temporaryDirectory
            .appendingPathComponent("password-import-search-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: terms) }
        let (defaults, suiteName) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        coord.redactionState.activeSearch = session
        let token = session.runToken, posted = toasts.toastVersion
        SearchRun(searchState: session, redactionState: coord.redactionState, documentState: coord.documentState,
                  toastManager: toasts, settingsState: coord.settingsState,
                  userTermsStore: UserTermsStore(fileURL: terms, legacyDefaults: defaults),
                  searcher: DocumentSearcher(), messageLayerID: nil).trigger()
        // The run ends found, or stops at its start with a notice.
        let deadline = ContinuousClock.now + .seconds(90)
        while !(session.runToken != token && !session.isSearching
                && (session.hasCompletedRunSinceClear || toasts.toastVersion != posted)) {
            try #require(ContinuousClock.now < deadline, "the run did not end in 90 seconds")
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(session.hasCompletedRunSinceClear, "the run stopped before searching: the copy did not open")
        #expect(session.results.contains { $0.matchedText.contains("7731") },
                "found \(session.results.map(\.matchedText))")
    }
}
