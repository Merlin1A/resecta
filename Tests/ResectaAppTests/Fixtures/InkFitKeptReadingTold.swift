import Foundation
import Testing
@testable import RedactionEngine

/// Fails the running test when a page is judged by what was read of another
/// (`InkFitKeptReadingCheck`, Debug builds only). The engine looks this class
/// up by its name; no test calls it or sets it up.
@objc(InkFitKeptReadingTold) nonisolated final class InkFitKeptReadingTold: NSObject, InkFitKeptReadingListener {
    static func whereNow() -> String { Test.current.map { "the test \($0.name)" } ?? "no test (work left on a thread)" }
    static func tell(_ message: String) { Issue.record(Comment(rawValue: message)) }
}

@Suite("The app's tests are told of a page judged by another's reading")
struct InkFitKeptReadingToldTests {
    @Test("The engine reaches this bundle's listener, and what it tells fails a test")
    func bundleIsTold() {
        #expect(InkFitKeptReadingCheck.listener is InkFitKeptReadingTold.Type)
        withKnownIssue("what the listener is told is a failure") { InkFitKeptReadingCheck.listener?.tell("told by the engine") }
    }
}
