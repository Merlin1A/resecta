import Foundation
import Testing
@testable import RedactionEngine

/// Fails the running test when a page is judged by what was read of another
/// (`InkFitKeptReadingCheck`, Debug builds only). The engine looks this class
/// up by its name; no test calls it or sets it up.
@objc(InkFitKeptReadingTold) final class InkFitKeptReadingTold: NSObject, InkFitKeptReadingListener {
    static func whereNow() -> String { Test.current.map { "the test \($0.name)" } ?? "no test (work left on a thread)" }
    static func tell(_ message: String) { Issue.record(Comment(rawValue: message)) }
}
