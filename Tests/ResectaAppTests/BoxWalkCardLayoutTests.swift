import Testing
import Foundation
import SwiftUI
import UIKit
@testable import ResectaApp
import RedactionEngine

/// The box card and its hosting in the editor: the tools turned off when a
/// walk starts, the sheet slot and the bottom chrome with a walk live, the
/// row's floor at every type size, the line under the row, the shortcuts,
/// the row's offset, and the card's words. The screen cases are
/// `BoxWalkUITests`.
@Suite("Box walk card")
@MainActor
struct BoxWalkCardLayoutTests {

    static let card = "Sources/ResectaApp/Views/BoxWalkCard.swift"
    static let editor = "Sources/ResectaApp/Views/DocumentEditorView.swift"

    /// The code lines of `file` from the first line containing `from` up to,
    /// not including, the next line containing `to` after it.
    static func span(_ file: String, from: String, to: String) throws -> [String] {
        let lines = try MessageHostTests.codeLines(file)
        let start = try #require(lines.firstIndex { $0.contains(from) }, "\(file) has \(from)")
        let rest = lines[(start + 1)...]
        let end = try #require(rest.firstIndex { $0.contains(to) }, "\(file) has \(to) after \(from)")
        return Array(lines[start..<end])
    }

    // MARK: - D1: the tools at the start

    @Test("A walk starting turns the tools off; an end or no change does not")
    func walkStartResetsTools() throws {
        #expect(DocumentEditorView.walkStartResetsTools(wasLive: false, isLive: true))
        #expect(!DocumentEditorView.walkStartResetsTools(wasLive: true, isLive: false))
        #expect(!DocumentEditorView.walkStartResetsTools(wasLive: true, isLive: true))
        #expect(!DocumentEditorView.walkStartResetsTools(wasLive: false, isLive: false))
        let observer = try Self.span(
            Self.editor, from: ".onChange(of: redactionState.boxWalk != nil)", to: ".onChange(")
        let body = observer.joined(separator: "\n")
        #expect(body.contains("Self.walkStartResetsTools(wasLive: wasLive, isLive: isLive)"))
        #expect(body.contains("editorToolbar.resetCanvasTools()"))
    }

    // MARK: - D3: the slot presents with a walk

    @Test("The sheet slot is presenting while a walk is live, and not after it ends")
    func slotPresentsWithAWalk() throws {
        let pipeline = makeLoadedCoordinator(document: makeMultiPagePDFDocument(pages: 2))
        let redaction = pipeline.redactionState
        redaction.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.3, height: 0.05),
                            source: .manual),
            page: 0, undoManager: nil)
        #expect(!DocumentEditorView.sheetSlotIsPresenting(redaction))
        let walk = try #require(BoxWalkSession.start(redaction: redaction, document: pipeline.documentState))
        #expect(DocumentEditorView.sheetSlotIsPresenting(redaction))
        #expect(DocumentEditorToolbar.searchEntriesDisabled(
            documentState: pipeline.documentState, redactionState: redaction))
        walk.end(.settings)
        #expect(!DocumentEditorView.sheetSlotIsPresenting(redaction))
    }

    // MARK: - D4: the bottom chrome parks for the box card

    @Test("The box card parks the bottom chrome at the compact float, whatever Search's detent")
    func parkedChromeInputs() {
        let walk = DocumentEditorView.parkedChromeInputs(
            searchPresented: false, boxWalkLive: true, searchSheetDetent: .medium, walkLive: false)
        #expect(walk.sheetPresented && walk.detent == .compactFloat && walk.walkLive)
        let search = DocumentEditorView.parkedChromeInputs(
            searchPresented: true, boxWalkLive: false, searchSheetDetent: .medium, walkLive: false)
        #expect(search.sheetPresented && search.detent == .medium && !search.walkLive)
        let none = DocumentEditorView.parkedChromeInputs(
            searchPresented: false, boxWalkLive: false, searchSheetDetent: .large, walkLive: false)
        #expect(!none.sheetPresented && none.detent == .large && !none.walkLive)
    }

    @Test("The box card's content case carries neither a message layer nor a host")
    func boxCardJoinsNoMessageLayer() throws {
        // The case in the slot's content, not the sheet item's id: both
        // start `case .boxWalk(let session):`, and the id comes first.
        let sheet = try Self.span(Self.editor, from: ".sheet(item: Binding<ActiveSheet?>(", to: "case .rationale(")
        let start = try #require(sheet.firstIndex { $0.contains("case .boxWalk(let session):") },
                                 "the slot's content has the box walk's case")
        let content = Array(sheet[start...])
        #expect(content.contains { $0.contains("BoxWalkCard(") })
        #expect(MessageHostTests.count(content, [".messageLayer(", ".messageHost("]) == 0)
        let card = try MessageHostTests.codeLines(Self.card)
        #expect(MessageHostTests.count(card, [".messageLayer(", ".messageHost("]) == 0)
    }

    // MARK: - D6, D7: the row's floor; the line at the largest sizes

    static func height(_ view: some View, _ type: DynamicTypeSize) -> CGFloat {
        UIHostingController(rootView: view.environment(\.dynamicTypeSize, type))
            .sizeThatFits(in: CGSize(width: 393, height: 4_000)).height
    }

    @Test("The row is never under the Search card's row floor, at the default size and at AX3")
    func rowKeepsItsFloor() {
        let row = BoxWalkCardRow(back: {}, forward: {}, done: {}, delete: {}, deleteEnabled: true)
        for type in [DynamicTypeSize.large, .accessibility3] {
            #expect(Self.height(row, type) >= CompactFloatDetent.rowHeight, "\(type)")
        }
    }

    @Test("The line under the row hides from XXXL up, as the Search card's counter does")
    func lineHidesAtTheLargestSizes() {
        for type in [DynamicTypeSize.xSmall, .large, .xxLarge] {
            #expect(BoxWalkCard.showsCountLine(at: type), "\(type)")
        }
        for type in [DynamicTypeSize.xxxLarge, .accessibility1, .accessibility3, .accessibility5] {
            #expect(!BoxWalkCard.showsCountLine(at: type), "\(type)")
        }
    }

    @Test("The arrows are drawn at the Search card's parked sizes, read from its sources")
    func arrowsAtTheParkedSizes() throws {
        let text = try String(contentsOf: MessageHostTests.repoRoot().appendingPathComponent(Self.card), encoding: .utf8)
        #expect(text.components(separatedBy: "diameter: ResultNavSite.parked.diameter").count - 1 == 2)
        #expect(text.components(separatedBy: "glyphPointSize: ResultNavSite.parked.glyphPointSize").count - 1 == 2)
        #expect(text.contains("HStack(spacing: ResultNavSite.parked.pairSpacing)"))
    }

    // MARK: - D10, D11, D14: source pins on the card

    @Test("Each arrow carries the Search card's symbol and shortcut: up and ⇧⌘G back, down and ⌘G forward")
    func arrowsCarryTheShortcuts() throws {
        let back = try Self.span(Self.card, from: "back()", to: "forward()")
        #expect(back.contains { $0.contains("\"chevron.up\"") })
        #expect(back.contains { $0.contains(".keyboardShortcut(\"g\", modifiers: [.command, .shift])") })
        #expect(back.contains { $0.contains(".accessibilityIdentifier(\"boxWalkPrevious\")") })
        let forward = try Self.span(Self.card, from: "forward()", to: "done()")
        #expect(forward.contains { $0.contains("\"chevron.down\"") })
        #expect(forward.contains { $0.contains(".keyboardShortcut(\"g\", modifiers: .command)") })
        #expect(forward.contains { $0.contains(".accessibilityIdentifier(\"boxWalkNext\")") })
    }

    @Test("The card pads its top by the grabber inset and the card's top padding, and draws no grabber")
    func rowSitsUnderTheGrabberInset() throws {
        let lines = try MessageHostTests.codeLines(Self.card)
        #expect(MessageHostTests.count(
            lines, [".padding(.top, CompactFloatDetent.grabberInset + CompactCard.rowTopPadding)"]) == 1)
        #expect(MessageHostTests.count(lines, ["Grabber", "presentationDragIndicator"]) == 0)
    }

    @Test("The count is a line under the row, outside it, at the one named gap")
    func countIsALineUnderTheRow() throws {
        let body = try Self.span(
            Self.card, from: "VStack(spacing: 0)", to: ".padding(.top, CompactFloatDetent.grabberInset")
        let rowAt = try #require(body.firstIndex { $0.contains("BoxWalkCardRow(") })
        let lineAt = try #require(body.firstIndex { $0.contains("Text(Self.countLine(") })
        #expect(rowAt < lineAt)
        #expect(MessageHostTests.count(body, ["HStack", "ZStack"]) == 0, "the line shares a stack with the row")
        let rowStruct = try MessageHostTests.codeLines(Self.card)
            .drop { !$0.contains("struct BoxWalkCardRow") }
        #expect(!rowStruct.isEmpty)
        #expect(MessageHostTests.count(Array(rowStruct), ["countLine(", "spokenLine(", "boxWalkCounter"]) == 0)
        let lines = try MessageHostTests.codeLines(Self.card)
        #expect(MessageHostTests.count(lines, ["countLineGap: CGFloat = "]) == 0)
        #expect(MessageHostTests.count(lines, [".padding(.top, CompactCard.countLineGap)"]) == 1)
    }

    // MARK: - The words

    @Test("The line reads \"Box k of n · Page p\", and is spoken with a comma for the dot")
    func words() {
        let count = BoxWalkSession.Count(k: 3, n: 17)
        #expect(BoxWalkCard.countLine(count, page: 1) == "Box 3 of 17 \u{00B7} Page 1")
        #expect(BoxWalkCard.spokenLine(count, page: 2) == "Box 3 of 17, page 2")
    }

    // MARK: - Delete on the card; the bar steps aside

    static let caption = "Sources/ResectaApp/Views/DocumentEditorView+Caption.swift"

    @Test("The row with Delete fits the 6.3-inch phone at the default size, XXXL, AX3 and AX5; Delete is a symbol from the first accessibility size")
    func rowWithDeleteFits() throws {
        let row = BoxWalkCardRow(back: {}, forward: {}, done: {}, delete: {}, deleteEnabled: true).fixedSize()
        for type in [DynamicTypeSize.large, .xxxLarge, .accessibility3, .accessibility5] {
            let width = UIHostingController(rootView: row.environment(\.dynamicTypeSize, type))
                .sizeThatFits(in: CGSize(width: 4_000, height: 4_000)).width
            #expect(width <= 393, "\(type): \(width)")
        }
        #expect(!DocumentEditorView.selectionBarUsesSymbols(.xxxLarge))
        #expect(DocumentEditorView.selectionBarUsesSymbols(.accessibility1))
        let button = try Self.span(Self.card, from: "private var deleteButton: some View", to: "struct DeleteButtonTraits")
        #expect(MessageHostTests.count(button, ["Bar.selectionBarUsesSymbols(dynamicTypeSize)"]) == 1)
        // Read as the drawn symbol and the drawn word: each name is also
        // the start of its colour's name, which the button reads too.
        #expect(MessageHostTests.count(button, ["Image(systemName: Bar.selectionBarDeleteSymbol)"]) == 1)
        #expect(MessageHostTests.count(button, ["Text(Bar.selectionBarDeleteWord)"]) == 1)
    }

    @Test("The slot is told the layout's one value, and the caption reads no walk and no detent of its own")
    func captionReadsTheLayoutsValue() throws {
        let lines = try MessageHostTests.codeLines(Self.caption)
        #expect(MessageHostTests.count(lines, ["selectionBarStepsAside: parkedChromeLayout.stepsAsideForWalk"]) == 1)
        #expect(MessageHostTests.count(lines, ["walkLive"]) == 0)
        #expect(lines.filter { $0.lowercased().contains("detent") }.isEmpty)
    }

    @Test("The card's Delete calls the closure it is given; the editor gives the delete door with the notice for one")
    func deleteGoesThroughTheDoor() throws {
        let button = try Self.span(Self.card, from: "private var deleteButton: some View", to: "struct DeleteButtonTraits")
        #expect(MessageHostTests.count(button, ["delete()"]) == 2, "both forms")
        #expect(MessageHostTests.count(button, ["deleteSelection", "redactionState", "boxWalk"]) == 0)
        let card = try MessageHostTests.codeLines(Self.card)
        #expect(MessageHostTests.count(card, ["delete: onDelete,"]) == 1)
        let editor = try MessageHostTests.codeLines(Self.editor)
        #expect(MessageHostTests.count(editor, ["onDelete: { editorToolbar.deleteSelection(noticeForOne: true) }"]) == 1)
    }
}
