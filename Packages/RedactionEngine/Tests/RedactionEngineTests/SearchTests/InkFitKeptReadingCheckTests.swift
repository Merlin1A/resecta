import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine

// The check that tells a test when a page is judged by what was read of
// another page (`InkFitKeptReadingCheck`, Debug builds only). Each pair is
// given one key by hand, so the cases need no picture of a chosen length.

@Suite("Ink fit: a kept reading answers for its own page alone", .serialized, .tags(.search))
struct InkFitKeptReadingCheckTests {
    typealias Made = InkFitPageIdentityTests

    final class Told: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String] = []
        var messages: [String] { lock.withLock { kept } }
        func add(_ message: String) { lock.withLock { kept.append(message) } }
    }

    /// Two pages, and what the message must say they differ in.
    struct Pair: CustomTestStringConvertible, Sendable {
        let testDescription: String
        let first: @Sendable () throws -> PDFDocument?, second: @Sendable () throws -> PDFDocument?
        let differ: String
    }

    static func cropped(at corner: CGFloat) throws -> PDFDocument? {
        let document = PDFDocument(data: TestFixtures.layerOverScanPDF(mode: 3))
        document?.page(at: 0)?.setBounds(CGRect(x: corner, y: corner, width: 500, height: 700), for: .cropBox)
        return document
    }

    static let pairs: [Pair] = [
        Pair(testDescription: "one text, another picture inside its form", first: { PDFDocument(data: try Made.scanPDF(shifts: [0])) },
             second: { PDFDocument(data: try Made.scanPDF(shifts: [40])) }, differ: InkFitPagePrint.picturesDiffer),
        Pair(testDescription: "one picture, placed elsewhere by its form",
             first: { PDFDocument(data: try Made.scanPDF(shifts: [0], sharedPicture: true)) },
             second: { PDFDocument(data: try Made.scanPDF(shifts: [40], sharedPicture: true)) }, differ: InkFitPagePrint.contentDiffers),
        Pair(testDescription: "one picture, its hidden text two points off", first: { PDFDocument(data: TestFixtures.layerOverScanPDF(mode: 3)) },
             second: { PDFDocument(data: TestFixtures.layerOverScanPDF(mode: 3, drift: 2)) }, differ: InkFitPagePrint.contentDiffers),
        Pair(testDescription: "one page, its visible box elsewhere on the sheet", first: { try InkFitKeptReadingCheckTests.cropped(at: 20) },
             second: { try InkFitKeptReadingCheckTests.cropped(at: 40) }, differ: InkFitPagePrint.boxDiffers),
    ]

    /// A check of the test's own that keeps what it tells, and its look at a page.
    private static func check(_ told: Told) -> InkFitKeptReadingCheck {
        InkFitKeptReadingCheck(whereNow: { "the test that asks" }, tell: { told.add($0) })
    }
    private static func look(_ check: InkFitKeptReadingCheck, at document: PDFDocument?, key: Int) throws {
        let page = try #require(document?.page(at: 0))
        check.look(page, cgPage: try #require(page.pageRef), key: key)
    }

    @Test("Two pages with one key are told once, by name, with what differs and what to do", arguments: pairs)
    func anotherPageIsTold(_ pair: Pair) throws {
        let told = Told(), check = Self.check(told)
        let first = try pair.first(), second = try pair.second()
        try Self.look(check, at: first, key: 7)
        #expect(told.messages.isEmpty, "the first page of a key has nothing to be compared with")
        try Self.look(check, at: second, key: 7)
        try Self.look(check, at: second, key: 7)
        let message = try #require(told.messages.first)
        #expect(told.messages.count == 1, "one page is told once")
        #expect(message.contains("They differ in \(pair.differ).\n"), "\(message)")
        #expect(message.components(separatedBy: "page 1 of 1, \"").count == 3, "both pages are named: \(message)")
        #expect(message.components(separatedBy: "the test that asks").count == 3, "and where each was used: \(message)")
        #expect(message.hasPrefix(InkFitKeptReadingCheck.headline) && message.contains("DocumentSearcher.startNewInkFitSession()"), "\(message)")
    }

    @Test("The same page is never told: opened twice from one file, or from a saved copy of the document; nor are two pages with two keys")
    func samePageIsNotTold() throws {
        let statement = try TestFixtures.pictureUnderHiddenLayer(try TestFixtures.sampleStatementPDF())
        for data in [try Made.scanPDF(shifts: [0]), TestFixtures.layerOverScanPDF(mode: 3), statement] {
            let told = Told(), check = Self.check(told)
            let one = try #require(PDFDocument(data: data))
            let bytes = try #require(one.dataRepresentation())
            let saved = try #require(PDFDocument(data: bytes))
            for document in [one, PDFDocument(data: data), saved] { try Self.look(check, at: document, key: 7) }
            #expect(told.messages.isEmpty, "\(told.messages)")
        }
        let told = Told(), check = Self.check(told)
        let first = PDFDocument(data: try Made.scanPDF(shifts: [0])), second = PDFDocument(data: try Made.scanPDF(shifts: [40]))
        try Self.look(check, at: first, key: 7)
        try Self.look(check, at: second, key: 8)
        #expect(told.messages.isEmpty, "\(told.messages)")
    }

    /// Both ways to a kept reading: the read before a search, and a fit.
    @Test("A page is looked at before it is read, and before it is fitted", arguments: ["read", "fit"])
    func bothWaysLook(_ way: String) async throws {
        DocumentSearcher.startNewInkFitSession()
        let document = try #require(PDFDocument(data: try Made.scanPDF(shifts: [0])))
        let page = try #require(document.page(at: 0))
        let key = InkTokenCache.key(page: page, cgPage: try #require(page.pageRef), visual: page.bounds(for: .cropBox).size)
        try #require(!InkFitKeptReadingCheck.shared.knows(key), "the page is this test's own")
        if way == "read" {
            #expect(DocumentSearcher.pendingInkReads(page).count == 1, "the page waits for its read")
        } else {
            _ = DocumentSearcher.inkFit(CGRect(x: 0.2, y: 0.88, width: 0.2, height: 0.02), page: page, text: Made.word)
        }
        #expect(InkFitKeptReadingCheck.shared.knows(key))
        withExtendedLifetime(document) {}
    }

    @Test("The engine reaches this bundle's listener, and what it tells fails a test")
    func bundleIsTold() {
        #expect(InkFitKeptReadingCheck.listener is InkFitKeptReadingTold.Type)
        withKnownIssue("what the listener is told is a failure") { InkFitKeptReadingCheck.listener?.tell("told by the engine") }
    }
}
