import CoreGraphics
import CryptoKit
import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// An arrow-key press moves a box placed from the page's text from its
// first-edit start, as a finger's first move does, and a box drawn by hand
// from its own rectangle; a box the press cannot move is held at the page's
// edge and written not at all; and every box a run of presses writes has
// an undo step. Driven through `DocumentEditorKeyboard.performNudge` on a
// real state and undo manager. The rows are Cases/first-edit-keys.json, in
// sixty-fourths of a point of a Letter page, each with the start its
// anchored boxes are given through `startOf:`; every place is compared in
// sixty-fourths (`FirstEdit.sixtyFourths`). One case runs on the bundled
// sample's first page with the default reader, the plan made at the press.

private final class KeyboardCasesBundle: NSObject {}

@Suite("Keyboard nudge first edit")
@MainActor
struct KeyboardNudgeFirstEditTests {
    typealias G = FirstEditGestureTests
    typealias S = FirstEditSamplePageTests
    typealias Rect64 = FirstEditGestureTests.Rect64
    typealias Keyboard = DocumentEditorKeyboard

    // MARK: - The table

    struct Box: Decodable { let paint: Rect64? }
    struct Region: Decodable { let id: String; let rect: Rect64; let anchored: Bool; let box: Box? }
    struct Stored: Decodable { let id: String; let rect: Rect64; let anchored: Bool }
    struct Press: Decodable { let key: String; let inRun: Bool? }
    struct Keys: Decodable {
        let regions: [Region]
        let selected: [String]
        let presses: [Press]
        /// How many Undos follow the presses: the table writes one as true.
        let undos: Int

        enum CodingKeys: String, CodingKey { case regions, selected, presses, thenUndo }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            regions = try c.decode([Region].self, forKey: .regions)
            selected = try c.decode([String].self, forKey: .selected)
            presses = try c.decode([Press].self, forKey: .presses)
            if let count = try? c.decode(Int.self, forKey: .thenUndo) {
                undos = count
            } else {
                undos = try c.decode(Bool.self, forKey: .thenUndo) ? 1 : 0
            }
        }
    }
    struct Page: Decodable { let W: Int; let H: Int }
    struct Inputs: Decodable { let keys: Keys; let page: Page }
    struct Expected: Decodable {
        let regions: [Stored]
        let undoSteps: Int
        let results: [String]
        let runOpen: Bool
        let start: [String: Rect64]
        let afterPresses: [Stored]?
        let undoStepsAfterPresses: Int?
        let afterEachUndo: [[Stored]]?
    }
    struct Row: Decodable { let id: String; let inputs: Inputs; let expected: Expected }
    struct Table: Decodable { let rule: String; let cases: [Row] }

    static let tableSHA256 = "d27c998ae75a34718623b1b0fbfb1db5e4c780baa137fbb334eb8e9eb1c817f7"
    static let rowCount = 15

    static func tableData() throws -> Data {
        let url = try #require(Bundle(for: KeyboardCasesBundle.self).url(
            forResource: "first-edit-keys", withExtension: "json"))
        return try Data(contentsOf: url)
    }

    static func table() throws -> Table {
        try JSONDecoder().decode(Table.self, from: tableData())
    }

    static func row(_ id: String) throws -> Row {
        try #require(try table().cases.first { $0.id == id }, "row \(id)")
    }

    @Test func theTableIsTheOneOfRecord() throws {
        let data = try Self.tableData()
        let digest = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        #expect(digest == Self.tableSHA256)
        let table = try Self.table()
        #expect(table.rule == "first-edit")
        #expect(table.cases.count == Self.rowCount)
        #expect(Set(table.cases.map(\.id)).count == Self.rowCount, "every id once")
        #expect(table.cases.allSatisfy { $0.inputs.page.W == 39168 && $0.inputs.page.H == 50688 }, "a Letter page")
        for row in table.cases {
            let given = Set(row.inputs.keys.regions.filter { $0.anchored && $0.box != nil }.map(\.id))
            #expect(Set(row.expected.start.keys) == given, "\(row.id): every anchored box with a plan box has a start")
        }
    }

    // MARK: - A row's presses

    /// Which ids the reader was asked for.
    final class Asked { var ids: Set<UUID> = [] }

    struct Run {
        let state: RedactionState
        let undo: UndoManager
        let ids: [String: UUID]
        let results: [Keyboard.NudgeResult]
        let run: Keyboard.NudgeRun?
        let asked: Asked
        /// For each press, whether it recorded an undo step: its event's
        /// group was open when it returned.
        let recorded: [Bool]
    }

    /// The sample's document, whose first page is the Letter page the rows
    /// are of, and the app's default settings.
    static func context() throws -> (document: DocumentState, settings: SettingsState, pdf: PDFDocument) {
        let pdf = try S.samplePDF()
        let document = DocumentState()
        document.sourceDocument = pdf
        let suite = "KeyboardNudgeFirstEditTests"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return (document, SettingsState(defaults: defaults), pdf)
    }

    /// The step of `key`, as the editor's key handler passes it.
    static func step(_ key: String, on pdf: PDFDocument) throws -> (dx: CGFloat, dy: CGFloat) {
        let s = DocumentEditorView.nudgeStep(page: pdf.page(at: 0))
        switch key {
        case "right": return (s.dx, 0)
        case "left": return (-s.dx, 0)
        case "up": return (0, -s.dy)
        case "down": return (0, s.dy)
        default:
            Issue.record("unknown key \(key)")
            return (0, 0)
        }
    }

    /// The row's regions stored on page 0 and selected as it gives them,
    /// then its presses, a press inside the run's window 0.3 seconds after
    /// the last and one outside it past the window. The undo manager is set
    /// up as the editor's: the window's, which the keyboard reads from the
    /// environment, groups by event (`groupsByEvent`'s default; the app sets
    /// it nowhere), so a press that registers a step opens its event's group
    /// and one that registers nothing opens none. Each press is its own
    /// event: the run loop turns after it, which closes the group. A press
    /// that records no step leaves `canUndo` as it was. The reader gives
    /// each anchored box the row's start and each box drawn by hand its
    /// plan box's paint, a start the guard must never ask for.
    static func press(_ row: Row, startOf: ((Asked) -> FirstEdit.StartReader)? = nil) throws -> Run {
        let (document, settings, pdf) = try context()
        let state = RedactionState()
        var ids: [String: UUID] = [:]
        var given: [UUID: CGRect] = [:]
        for r in row.inputs.keys.regions {
            let region = r.anchored ? G.found(G.share(r.rect)) : G.hand(G.share(r.rect))
            ids[r.id] = region.id
            if let start = row.expected.start[r.id] ?? r.box?.paint { given[region.id] = G.share(start) }
            state.addRegion(region, page: 0, undoManager: nil)
        }
        state.selectedRegionIDs = Set(try row.inputs.keys.selected.map { try #require(ids[$0]) })
        let asked = Asked()
        let reader = startOf?(asked) ?? { id in
            asked.ids.insert(id)
            return given[id].map { DrawnPlan.FirstEditStart(share: $0, clause: 1) }
        }
        let undo = UndoManager()
        try #require(undo.groupsByEvent, "grouped by event, as the editor's")
        var run: Keyboard.NudgeRun?
        var recorded: [Bool] = []
        var now = Date(timeIntervalSince1970: 1000)
        var results: [Keyboard.NudgeResult] = []
        for (index, p) in row.inputs.keys.presses.enumerated() {
            if index > 0 { now += p.inRun == false ? Keyboard.nudgeRunWindow + 0.1 : 0.3 }
            let (dx, dy) = try step(p.key, on: pdf)
            let couldUndo = undo.canUndo
            let result = Keyboard.performNudge(on: state, document: document, settings: settings, page: 0,
                                               dx: dx, dy: dy, run: &run, undoManager: undo, now: now,
                                               startOf: reader)
            let opened = undo.groupingLevel == 1
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            let closed = undo.groupingLevel == 0
            try #require(closed, "\(row.id) press \(index + 1): its event ended and closed its group")
            if !opened {
                let canUndo = undo.canUndo
                #expect(canUndo == couldUndo, "\(row.id) press \(index + 1): no step, and Undo as it was")
            }
            results.append(result)
            recorded.append(opened)
        }
        return Run(state: state, undo: undo, ids: ids, results: results, run: run, asked: asked, recorded: recorded)
    }

    /// The stored regions against the row's, in sixty-fourths, with their
    /// anchoring.
    static func check(_ want: [Stored], in r: Run, _ label: String) throws {
        for w in want {
            let id = try #require(r.ids[w.id])
            let stored = try #require(r.state.regions[0]?.first { $0.id == id }, "\(label): \(w.id) stored")
            let at = G.sixtyFourths(stored.normalizedRect)
            #expect(at == w.rect.edges, "\(label): \(w.id) at \(at), not \(w.rect)")
            #expect(stored.textAnchored == w.anchored, "\(label): \(w.id) anchored \(stored.textAnchored)")
        }
    }

    /// The presses that record no undo step: those held at the page's edge,
    /// the one ignored, and the second press inside the run. Every other
    /// press records one.
    static let recordsNoStep: [String: Set<Int>] = [
        "key-3-second-press-in-the-run": [1],
        "key-4-held-at-the-edge": [0, 1, 2],
        "key-5b-hand-box-at-the-edge": [0],
        "key-10-nothing-selected": [0],
    ]

    /// One Undo, which must change the stored regions: an Undo offered that
    /// changes nothing is an empty step.
    static func undoOne(_ r: Run, _ label: String) {
        let before = r.state.regions
        r.undo.undo()
        let changed = r.state.regions != before
        #expect(changed, "\(label): an empty undo step")
    }

    /// Undoes every step left, counting them.
    static func stepsLeft(_ r: Run, _ label: String) -> Int {
        var count = 0
        while r.undo.canUndo, count < 10 {
            count += 1
            undoOne(r, "\(label) Undo \(count) of those left")
        }
        return count
    }

    /// A row run through its presses and Undos, against everything the row
    /// expects.
    static func runRow(_ row: Row) throws {
        let r = try press(row)
        #expect(r.results.map { "\($0)" } == row.expected.results, "\(row.id): results \(r.results)")
        #expect((r.run != nil) == row.expected.runOpen, "\(row.id): run open \(r.run != nil)")
        let anchored = Set(row.inputs.keys.regions.filter(\.anchored).compactMap { r.ids[$0.id] })
        #expect(r.asked.ids.isSubset(of: anchored), "\(row.id): the reader is asked only for anchored boxes")
        let none = Self.recordsNoStep[row.id] ?? []
        for (index, recorded) in r.recorded.enumerated() {
            let want = !none.contains(index)
            #expect(recorded == want, "\(row.id) press \(index + 1): recorded a step \(recorded)")
        }
        if let after = row.expected.afterPresses { try check(after, in: r, "\(row.id) after the presses") }
        var steps = 0
        for undo in 0..<row.inputs.keys.undos {
            let canUndo = r.undo.canUndo
            #expect(canUndo, "\(row.id): an Undo to make")
            undoOne(r, "\(row.id) Undo \(undo + 1)")
            steps += 1
            if let each = row.expected.afterEachUndo?[undo] { try check(each, in: r, "\(row.id) after Undo \(undo + 1)") }
        }
        try check(row.expected.regions, in: r, row.id)
        let left = stepsLeft(r, row.id)
        #expect(left == row.expected.undoSteps, "\(row.id): \(left) undo steps left")
        if let total = row.expected.undoStepsAfterPresses {
            #expect(steps + left == total, "\(row.id): \(steps + left) undo steps after the presses")
        }
        let recordedSteps = r.recorded.filter { $0 }.count
        #expect(recordedSteps == steps + left, "\(row.id): \(recordedSteps) steps recorded, \(steps + left) undone")
    }

    // MARK: - The cases

    @Test("A found box selected alone moves from its start on its first press, and loses its anchoring")
    func firstPress() throws { try Self.runRow(try Self.row("key-1-first-press")) }

    @Test("Undo after the first press puts back the stored rectangle and the anchoring")
    func undoTheFirstPress() throws { try Self.runRow(try Self.row("key-2-undo")) }

    @Test("A second press inside the run moves on from the written rectangle, in the run's one undo step")
    func secondPressInTheRun() throws { try Self.runRow(try Self.row("key-3-second-press-in-the-run")) }

    @Test("A second press after the run's window moves on from the written rectangle, with a step of its own")
    func secondPressAfterTheRun() throws { try Self.runRow(try Self.row("key-3b-second-press-after-the-run")) }

    @Test("A found box whose start touches the page's edge is held: nothing written, its anchoring kept, no step, no run")
    func heldAtTheEdge() throws { try Self.runRow(try Self.row("key-4-held-at-the-edge")) }

    @Test("A box drawn by hand moves from its own rectangle, and its start is never read")
    func handBox() throws { try Self.runRow(try Self.row("key-5-hand-box")) }

    @Test("A box drawn by hand at the page's edge is held, as today")
    func handBoxAtTheEdge() throws { try Self.runRow(try Self.row("key-5b-hand-box-at-the-edge")) }

    @Test("A found box and a hand box move from their start and their rectangle, in one undo step")
    func anchoredAndHand() throws { try Self.runRow(try Self.row("key-6-anchored-and-hand")) }

    @Test("One Undo puts both back, with the found box's anchoring")
    func undoBoth() throws { try Self.runRow(try Self.row("key-6b-undo-both")) }

    @Test("Two found boxes sharing one fill each move from their own share, which overlap across the gap")
    func aJoinedPair() throws {
        let row = try Self.row("key-7-a-joined-pair")
        try Self.runRow(row)
        let personal = try #require(row.expected.regions.first { $0.id == "personal" }).rect
        let checking = try #require(row.expected.regions.first { $0.id == "checking" }).rect
        #expect(personal.maxX > checking.minX, "nothing between the two is uncovered")
    }

    @Test("Of two boxes, the one held at the page's edge is not written and stays anchored; the other moves")
    func oneHeldAtTheEdge() throws { try Self.runRow(try Self.row("key-8-one-held-at-the-edge")) }

    @Test("The held box, written later in the run, is written in a new run with its own undo step")
    func heldThenBackInTheRun() throws { try Self.runRow(try Self.row("key-8b-held-then-back-in-the-run")) }

    @Test("A found box held inside another moves from its own rectangle, its start; the other is untouched")
    func heldInsideAnother() throws { try Self.runRow(try Self.row("key-9-held-inside-another")) }

    @Test("Nothing selected on the page: the press is ignored")
    func nothingSelected() throws { try Self.runRow(try Self.row("key-10-nothing-selected")) }

    @Test("A found box the reader has no start for moves from its stored rectangle")
    func noPlanYet() throws { try Self.runRow(try Self.row("key-11-no-plan-yet")) }

    // MARK: - The plan made at the press, on the sample's first page

    @Test("With its holder deleted after the last drawing pass, a held box's press starts from its whole paint in the plan made at the press, not from the kept plan's start")
    func aPressReadsThePlanMadeAtThePress() async throws {
        let pdf = try S.samplePDF()
        let document = try await S.documentState(pdf)
        let coordinator = try S.coordinator(document)
        let settings = try #require(coordinator.settingsState)
        let regions = await S.placed(pdf, S.modes(.statement))
        // "hartwell" (Search) held inside "d.hartwell@example.net" (Scan).
        let held = try #require(S.at(S.joined[0].rect, in: regions).first,
                                "on its line \(S.onTheLine(S.joined[0].rect, regions))")
        let holder = try #require(S.at(S.joined[1].rect, in: regions).first,
                                  "on its line \(S.onTheLine(S.joined[1].rect, regions))")
        let state = S.stored(regions, on: coordinator)
        // The page's last drawing pass: the held box starts from its own rectangle.
        coordinator.noteDrawn(pageIndex: 0, regions: state.regions[0] ?? [])
        let kept = try #require(state.drawnPlans[0])
        let keptStart = try #require(kept.firstEditStart(for: held.id))
        #expect(keptStart.clause == 2)
        // The holder deleted, and no drawing pass since.
        state.removeRegion(holder.id, page: 0, undoManager: nil)
        #expect(state.drawnPlans[0] == kept, "the kept plan is the earlier page's")
        let made = try #require(Keyboard.planAtPress(page: 0, regions: state.regions[0] ?? [],
                                                     document: document, settings: settings))
        let alone = try #require(made.firstEditStart(for: held.id))
        #expect(alone.clause == 1, "the held box, now alone, starts by clause \(alone.clause)")
        let paint = try #require(made.boxes.first { $0.regionIDs == [held.id] }).paint
        #expect(G.sixtyFourths(alone.share) == G.sixtyFourths(paint), "the start is the box's whole paint")
        // The case can fail: the start alone is not the kept plan's.
        let aloneAt = G.sixtyFourths(alone.share), keptAt = G.sixtyFourths(keptStart.share)
        try #require(aloneAt != keptAt, "the start alone \(aloneAt) is the kept plan's \(keptAt)")
        state.selectedRegionIDs = [held.id]
        var run: Keyboard.NudgeRun?
        let (dx, dy) = try Self.step("right", on: pdf)
        let result = Keyboard.performNudge(on: state, document: document, settings: settings, page: 0,
                                           dx: dx, dy: dy, run: &run, undoManager: nil, now: Date())
        #expect(result == .moved)
        let moved = G.sixtyFourths(try #require(state.regions[0]?.first { $0.id == held.id }).normalizedRect)
        #expect(moved == zip(aloneAt, [64, 0, 64, 0]).map(+), "moved from the whole paint: \(moved)")
        withExtendedLifetime(coordinator) {}
    }

    // MARK: - A picture box with no start

    @Test("A picture box whose press takes no start moves from its own rectangle and stays a picture box, painted with its margin, alone or with another; a press that takes its start makes it a box by hand")
    func aPictureBoxPressedWithNoStart() async throws {
        let (document, settings, pdf) = try Self.context()
        let state = RedactionState()
        let a = G.picture(G.share(G.pictureBox))
        let other = Rect64(minX: 25600, minY: 12800, maxX: 25600 + 3840, maxY: 12800 + 768)
        let b = G.picture(G.share(other))
        state.addRegion(a, page: 0, undoManager: nil)
        state.addRegion(b, page: 0, undoManager: nil)
        var starts: [UUID: DrawnPlan.FirstEditStart] = [:]
        let (dx, dy) = try Self.step("right", on: pdf)
        func press(_ selected: Set<UUID>) -> Keyboard.NudgeResult {
            state.selectedRegionIDs = selected
            var run: Keyboard.NudgeRun?
            return Keyboard.performNudge(on: state, document: document, settings: settings, page: 0,
                                         dx: dx, dy: dy, run: &run, undoManager: nil, now: Date(),
                                         startOf: { starts[$0] })
        }
        func stored(_ id: UUID) throws -> RedactionRegion { try #require(state.regions[0]?.first { $0.id == id }) }
        func paint(_ id: UUID) -> [Int]? { G.paint(of: id, in: G.plan(state.regions[0] ?? [])) }
        #expect(press([a.id]) == .moved)
        let e = G.pictureBox.edges
        let alone = G.sixtyFourths(try stored(a.id).normalizedRect)
        #expect(alone == [e[0] + 64, e[1], e[2] + 64, e[3]], "one point from its own rectangle")
        #expect(try !stored(a.id).editedByHand, "written not edited")
        #expect(try paint(a.id) == G.withMargin(at: stored(a.id).normalizedRect),
                "painted as moved, plus 1.5 points on every side")
        #expect(press([a.id, b.id]) == .moved)
        for id in [a.id, b.id] {
            #expect(try !stored(id).editedByHand, "written not edited, with another")
            #expect(try paint(id) == G.withMargin(at: stored(id).normalizedRect),
                    "painted as moved, plus 1.5 points on every side")
        }
        starts[a.id] = try await G.start(of: try stored(a.id))
        #expect(press([a.id]) == .moved)
        #expect(try stored(a.id).editedByHand, "a box by hand from the press that takes its start")
    }
}
