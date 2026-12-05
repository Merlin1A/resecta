import Testing
import Foundation
@testable import ResectaApp

// Source pins for the walk through every box. The canvas is asked to scroll
// by exactly two files: the Search walk's seam and the box walk's session
// (the definition in `DocumentState.swift` aside). The session takes its
// order from `BoxWalk` and builds no box of its own, so the order rests on
// the stored rectangles exactly as `BoxWalk.boxes` reads them.

@Suite("Box walk seam")
struct BoxWalkSeamTests {

    @Test("The canvas is asked to scroll only by the Search walk's seam and the box walk's session")
    func theTwoRequesters() throws {
        let root = repoRoot()
        let sources = root.appendingPathComponent("Sources/ResectaApp")
        let files = try #require(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
        var callers: [String] = []
        for case let url as URL in files where url.pathExtension == "swift" {
            let text = try String(contentsOf: url, encoding: .utf8)
            guard text.contains("requestCanvasScroll(") else { continue }
            let relative = String(url.path.dropFirst(root.path.count + 1))
            if relative == "Sources/ResectaApp/State/DocumentState.swift" {
                #expect(text.components(separatedBy: "requestCanvasScroll(").count - 1 == 1,
                        "DocumentState.swift holds the definition and no call")
                continue
            }
            callers.append(relative)
        }
        #expect(callers.sorted() == [
            "Sources/ResectaApp/State/BoxWalkSession.swift",
            "Sources/ResectaApp/Views/Search/SearchAndRedactSheet+Walk.swift",
        ])
    }

    @Test("The session's order comes from BoxWalk, over the stored regions, and it builds no box")
    func theOrdersSource() throws {
        let session = try String(
            contentsOf: repoRoot().appendingPathComponent("Sources/ResectaApp/State/BoxWalkSession.swift"),
            encoding: .utf8)
        #expect(session.contains("BoxWalk.boxes(redaction.regions)"))
        #expect(session.contains("BoxWalk.order("))
        #expect(!session.contains("BoxWalk.Box("), "the session builds no box itself")
        #expect(!session.contains("Box(id:"), "the session builds no box itself")
    }

    private func repoRoot(from file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
    }
}
