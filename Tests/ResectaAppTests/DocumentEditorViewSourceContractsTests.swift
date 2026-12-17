import Testing
import Foundation
import SwiftUI
@testable import ResectaApp

// Source-scanning contract pins for `DocumentEditorView.swift` surfaces
// that render through a `private` type or a `@ViewBuilder` computed
// property with no pure-function seam to unit-test directly — mirrors
// `HonestySurfacesTests.loadRepoFile`'s technique.
//
//  - 1.1.0 Home swap: the iPhone overflow group leads with Home and the
//    former file-import entry is gone from the editor.

@Suite("DocumentEditorView source contracts")
struct DocumentEditorViewSourceContractsTests {

    @Test("1.1.0 Home swap — the file-import entry is gone; the selection rows lead the … menu and Home ends it")
    func homeEndsSecondaryActionGroup() throws {
        let source = try loadRepoFile("Sources/ResectaApp/Views/DocumentEditorView.swift")
            + loadRepoFile("Sources/ResectaApp/Views/DocumentEditorToolbar.swift")
        #expect(!source.contains("Open Document"),
                "the editor's former file-import entry must not return (opening a file is HomeView's job)")
        #expect(!source.contains("openDocumentButton"),
                "the retired property must stay deleted with its mount")
        // The order is the layout's (`EditorToolbarLayout`), read here
        // rather than by string offsets in the toolbar's source.
        for size in DynamicTypeSize.allCases {
            let sections = EditorToolbarLayout(dynamicTypeSize: size, canUndo: false, canRedo: false)
                .overflowSections
            #expect(sections.first?.first == .reviewBoxes, "Review Boxes leads the … menu, at \(size)")
            #expect(sections.first?.dropFirst().first == .selectRegions, "the selection rows follow it, at \(size)")
            #expect(sections.last == [.home], "Home ends the … menu, alone in its section, at \(size)")
        }
        #expect(source.contains("case .home: homeButton"), "the … menu mounts the editor's Home")
        #expect(source.contains("case .selectRegions: selectionMenu"), "the … menu mounts the selection menu")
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
