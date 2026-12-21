import Foundation
import PDFKit
import Testing
import RedactionEngine
@testable import ResectaApp

// The open document is held with the bytes it was read from
// (`DocumentState.open(_:bytes:)`), and every private copy is made from the
// two (`SearchCopySource`). An import stores both; Start Over lets both go. A run
// whose copy cannot be made stops with the "could not prepare" notice.
@Suite("The open document's bytes", .tags(.importFlow))
@MainActor
struct SearchSourceBytesTests {

    @Test("An import keeps the file's bytes with the document, and Start Over lets them go")
    func importKeepsTheBytes() async throws {
        let coord = makeCoordinator()
        let data = makeMultiPagePDFData(pages: 3)
        let outcome = await ImportService.importDocument(
            data: data, door: .drop,
            documentState: coord.documentState, redactionState: coord.redactionState)
        try #require(outcome == .completed)
        #expect(coord.documentState.sourceBytes == data)
        let source = try #require(coord.documentState.searchSource)
        #expect(source.bytes == data)
        #expect(source.document.document === coord.documentState.sourceDocument)

        coord.documentState.resetForStartOver(redactionState: coord.redactionState, coordinator: coord)
        #expect(coord.documentState.sourceDocument == nil)
        #expect(coord.documentState.sourceBytes == nil)
        #expect(coord.documentState.searchSource == nil)
    }

    @Test("A second import, over the open document, replaces the first file's bytes")
    func secondImportReplacesTheBytes() async throws {
        let coord = makeCoordinator()
        let first = makeMultiPagePDFData(pages: 2)
        let second = makeMultiPagePDFData(pages: 4)
        for data in [first, second] {
            let outcome = await ImportService.importDocument(
                data: data, door: .drop,
                documentState: coord.documentState, redactionState: coord.redactionState)
            try #require(outcome == .completed)
            #expect(coord.documentState.sourceBytes == data)
        }
        #expect(coord.documentState.sourceBytes == second)
        #expect(coord.documentState.sourceDocument?.pageCount == 4)
    }

    @Test("Pictures imported as pages keep the PDF made from them, which opens as the same pages")
    func imageImportKeepsItsPDF() async throws {
        let loaded = try await ImageImportLoaderTests.load(ImageFixtures.jpeg(width: 1200, height: 900, marker: false))
        let reopened = try #require(PDFDocument(data: loaded.bytes))
        #expect(reopened.pageCount == loaded.document.document.pageCount)
        #expect(reopened.page(at: 0)?.bounds(for: .mediaBox) == loaded.document.document.page(at: 0)?.bounds(for: .mediaBox))
    }

    @Test("A run whose copy cannot be made stops with the could-not-prepare notice and marks the Scan's failed start")
    func failedCopyStopsTheRun() async throws {
        let (defaults, suiteName) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let documentState = DocumentState()
        documentState.openForTesting(makeTextPDFDocument(text: "Statement for Delia Hartwell"))
        documentState.phase = .editing
        let searchState = SearchState(defaults: defaults)
        searchState.searchModeType = .piiScan
        let asked = MakerCalls()
        let termsURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("search-source-bytes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: termsURL) }
        let run = SearchRun(
            searchState: searchState, redactionState: RedactionState(), documentState: documentState,
            toastManager: ToastQueueManager(), settingsState: SettingsState(defaults: defaults),
            userTermsStore: UserTermsStore(fileURL: termsURL, legacyDefaults: defaults),
            searcher: DocumentSearcher(), messageLayerID: nil,
            makeCopy: { source, _ in
                asked.note(source)
                return nil
            })
        run.trigger()
        for _ in 0..<500 where !searchState.scanStartFailed {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(searchState.scanStartFailed)
        #expect(!searchState.isSearching)
        #expect(asked.count == 1, "the run asked the maker once")
        #expect(asked.lastBytes == documentState.sourceBytes, "with the open document's bytes")
    }
}

/// What the test maker was asked for.
private nonisolated final class MakerCalls: @unchecked Sendable {
    private let lock = NSLock()
    private var calls = 0
    private var bytes: Data?
    func note(_ source: SearchCopySource) {
        lock.lock(); defer { lock.unlock() }
        calls += 1
        bytes = source.bytes
    }
    var count: Int { lock.lock(); defer { lock.unlock() }; return calls }
    var lastBytes: Data? { lock.lock(); defer { lock.unlock() }; return bytes }
}
