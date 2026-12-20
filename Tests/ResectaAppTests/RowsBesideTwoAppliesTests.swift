import CoreGraphics
import Foundation
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// Scan lists some matches beside the rest (`SearchResult.isAddedBeside`). The
// box placed for one of them covers no other result Scan lists, in the same
// Apply or a later one: the other result gets the box, record and words it
// gets without the results listed beside the rest, however many Applies it
// takes and in whatever order. The one exception is a result of the same
// print, words and rectangle, whose words the box's record already names.

@Suite("Apply more than once: a box placed for a row listed beside the rest covers no other row", .tags(.search))
@MainActor
struct RowsBesideTwoAppliesTests {

    static func row(_ text: String, _ kind: PIICategory, x: CGFloat, y: CGFloat = 0.5, width: CGFloat,
                    height: CGFloat = 0.03, beside: Bool = false, ticked: Bool = true) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: y, width: width, height: height), matchedText: text,
                     contextSnippet: text, source: .textLayer, term: kind.rawValue, isSelected: ticked, piiCategory: kind,
                     piiConfidence: 0.9).addedBeside(beside)
    }
    static let addressText = "500 Oak Street Suite 12 Kansas City, MO 64108 Phone 555-201-0147"
    static func address(beside: Bool = true, x: CGFloat = 0.05, ticked: Bool = true) -> SearchResult {
        row(addressText, .address, x: x, width: 0.8, height: 0.1, beside: beside, ticked: ticked)
    }
    static func phone(ticked: Bool = true) -> SearchResult { row("555-201-0147", .phone, x: 0.5, width: 0.2, ticked: ticked) }

    /// A Scan's list in a sheet opened anew, as each Scan is.
    static func session(_ rows: [SearchResult], _ defaults: UserDefaults) -> SearchState {
        let search = SearchState(defaults: defaults)
        search.searchModeType = .piiScan
        search.results = rows
        search.markScanCompleted()
        return search
    }

    /// One Apply after another, each of the ticked rows of a Scan of its own.
    @discardableResult
    static func apply(_ lists: [[SearchResult]], to state: RedactionState, _ defaults: UserDefaults,
                      undo: UndoManager? = nil) async -> [RedactionState.ApplyOutcome?] {
        var out: [RedactionState.ApplyOutcome?] = []
        for rows in lists {
            state.activeSearch = session(rows, defaults)
            undo?.beginUndoGrouping()
            out.append(await state.applyFindings(.selectedSearchResults, undoManager: undo))
            undo?.endUndoGrouping()
        }
        return out
    }

    static func box(of result: SearchResult, in state: RedactionState) -> RedactionRegion? {
        state.regions[0]?.first { state.appliedMatchAudit[$0.id]?.resultID == result.id }
    }

    static func lookedFor(_ state: RedactionState) -> [String] {
        PipelineCoordinator.sensitiveTerms(fromAppliedRegions: state.regions, metadata: state.regionMetadata,
                                           audit: state.appliedMatchAudit).map(\.text)
    }

    /// What a row ends with: its box, the words its box's metadata names, and its record less ids and time.
    struct Ending: Equatable {
        let rect: CGRect, words: String?, recordWords: String?, kind: PIICategory?, term: String?, listedRect: CGRect?, marked: Bool
    }
    static func ending(of result: SearchResult, in state: RedactionState) -> Ending? {
        guard let box = box(of: result, in: state), let record = state.appliedMatchAudit[box.id] else { return nil }
        return Ending(rect: box.normalizedRect, words: state.regionMetadata[box.id]?.matchedText, recordWords: record.matchedText,
                     kind: record.piiCategory, term: record.term, listedRect: record.listedRect, marked: record.addedBeside)
    }

    @Test("The address applied first and the phone number second: the number gets its own box, record and words")
    func addressFirst() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), address = Self.address(), phone = Self.phone()
        let out = await Self.apply([[address], [phone]], to: state, defaults)
        #expect(out.last??.appliedResultIDs == [phone.id], "not skipped under the address's box")
        #expect(Self.ending(of: phone, in: state)?.marked == false)
        #expect(Self.ending(of: address, in: state)?.marked == true)
        #expect(Self.lookedFor(state).contains("555-201-0147"), "\(Self.lookedFor(state))")
    }

    @Test("In either order, in one Apply or with no address at all, the phone number ends with the same box, record and words")
    func everyOrderTheSame() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        var prints: [Ending?] = [], words: [Bool] = []
        for order in 0..<4 {
            let state = RedactionState(), address = Self.address(), phone = Self.phone()
            let lists = [[[address], [phone]], [[phone], [address]], [[address, phone]], [[phone]]][order]
            await Self.apply(lists, to: state, defaults)
            prints.append(Self.ending(of: phone, in: state))
            words.append(Self.lookedFor(state).contains("555-201-0147"))
        }
        try #require(prints[3] != nil, "with no address the number has its box")
        #expect(prints.allSatisfy { $0 == prints[3] }, "\(prints)")
        #expect(words == [true, true, true, true])
    }

    @Test("After the address is applied, the sheet offers Apply for the number, and the card's own Apply boxes it")
    func applyIsOffered() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), phone = Self.phone()
        await Self.apply([[Self.address()]], to: state, defaults)
        let search = Self.session([phone], defaults)
        state.activeSearch = search
        state.refreshSearchMarkers(on: search)
        #expect(!search.selectionFullyApplied && search.coveredResultIDs.isEmpty, "the Apply is not grey")
        let out = await state.applyFindings(.searchResult(id: phone.id), undoManager: nil)
        #expect(out?.appliedResultIDs == [phone.id])
        #expect(Self.lookedFor(state).contains("555-201-0147"))
    }

    /// A row a typed search lists: no kind, its own words for a term.
    static func typed(_ text: String, x: CGFloat, y: CGFloat = 0.5, width: CGFloat) -> SearchResult {
        SearchResult(pageIndex: 0, normalizedRect: CGRect(x: x, y: y, width: width, height: 0.03), matchedText: text,
                     contextSnippet: text, source: .textLayer, term: text, isSelected: true)
    }

    @Test("A typed search applied second, of one text or of several terms: the number is boxed, looked for and searched again as with no address")
    func typedSearchSecond() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        for terms in [["555-201-0147"], ["555-201-0147", "Jane Doe"]] {
            var rechecks: [[String]] = []
            for withAddress in [true, false] {
                let state = RedactionState()
                if withAddress { await Self.apply([[Self.address()]], to: state, defaults) }
                let search = SearchState(defaults: defaults)
                if terms.count == 1 {
                    search.searchModeType = .text
                    search.queryText = terms[0]
                } else {
                    search.searchModeType = .multiTerm
                    search.searchTerms = terms
                }
                search.results = [Self.typed(terms[0], x: 0.5, width: 0.2)] + terms.dropFirst().map { Self.typed($0, x: 0.1, y: 0.2, width: 0.2) }
                let query = try #require(search.runQuery())
                state.activeSearch = search
                state.refreshSearchMarkers(on: search)
                #expect(search.coveredResultIDs.isEmpty, "\(terms), address \(withAddress): the Apply is not grey")
                let out = await state.applyFindings(.selectedSearchResults, undoManager: nil)
                #expect(out?.appliedResultIDs == Set(search.results.map(\.id)), "\(terms), address \(withAddress)")
                #expect(Self.lookedFor(state).contains("555-201-0147"), "\(Self.lookedFor(state))")
                rechecks.append(PipelineCoordinator.appliedSearches(
                    fromRegions: state.regions, audit: state.appliedMatchAudit,
                    covered: state.coveredSearchRecords, accounts: state.searchAccounts)
                    .filter { $0.record.query == query }.map { "\($0.appliedCount) on \($0.appliedPages.sorted())" })
            }
            #expect(rechecks[0] == rechecks[1] && rechecks[1].count == 1, "\(terms): \(rechecks)")
        }
    }

    @Test("The address's box deleted afterwards: the number keeps its own box")
    func addressBoxDeleted() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), address = Self.address(), phone = Self.phone()
        await Self.apply([[address], [phone]], to: state, defaults)
        let box = try #require(Self.box(of: address, in: state))
        state.removeRegion(box.id, page: 0, undoManager: nil)
        #expect(state.derivedSearchMarkers(for: [phone]).applied == [phone.id])
        #expect(Self.lookedFor(state).contains("555-201-0147"))
    }

    @Test("Undo and redo: the mark goes with the address's box, and the number's Apply comes and goes with its own")
    func undoAndRedo() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), undo = makeUndoManager(), address = Self.address(), phone = Self.phone()
        await Self.apply([[address]], to: state, defaults, undo: undo)
        undo.undo()
        try #require(state.regions[0, default: []].isEmpty)
        undo.redo()
        #expect(Self.ending(of: address, in: state)?.marked == true, "the redone box keeps its record")
        let out = await Self.apply([[phone]], to: state, defaults, undo: undo)
        #expect(out.last??.appliedResultIDs == [phone.id])
        undo.undo()
        #expect(Self.box(of: phone, in: state) == nil)
        let markers = state.derivedSearchMarkers(for: [phone])
        #expect(markers.applied.isEmpty && markers.covered.isEmpty, "the number's Apply is offered again")
        undo.redo()
        #expect(Self.ending(of: phone, in: state)?.marked == false)
        #expect(Self.lookedFor(state).contains("555-201-0147"))
    }

    static func leftOpen(_ state: RedactionState) -> [String] {
        (state.runEntryDeselectionSnapshot()?.items ?? []).map(\.matchedText)
    }

    @Test("The number left unticked is named as left unticked, in the Scan that lists the address and in a later one")
    func numberLeftUnticked() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let one = RedactionState()
        await Self.apply([[Self.address(), Self.phone(ticked: false)]], to: one, defaults)
        #expect(Self.leftOpen(one) == ["555-201-0147"], "one Scan, the address ticked")
        let two = RedactionState()
        await Self.apply([[Self.address()], [Self.address(), Self.phone(ticked: false)]], to: two, defaults)
        #expect(Self.leftOpen(two) == ["555-201-0147"], "a later Scan, under the address's box")
    }

    @Test("The walk and the sheet agree: the address's box is not the number's cover, but is its own print's")
    func walkAgrees() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), address = Self.address(), phone = Self.phone(), again = Self.address()
        await Self.apply([[address]], to: state, defaults)
        let addressBox = try #require(Self.box(of: address, in: state))
        #expect(state.coveringRegionID(of: phone, onPage: 0) == nil)
        #expect(state.derivedSearchMarkers(for: [phone]).covered.isEmpty)
        #expect(state.coveringRegionID(of: again, onPage: 0) == addressBox.id)
        #expect(state.derivedSearchMarkers(for: [again]).covered == [again.id])
        await Self.apply([[phone]], to: state, defaults)
        #expect(state.coveringRegionID(of: phone, onPage: 0) == Self.box(of: phone, in: state)?.id)
    }

    @Test("A copy of the address's box is drawn by hand: it covers the number, as any box drawn by hand does")
    func duplicateIsDrawnByHand() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), address = Self.address(), phone = Self.phone()
        await Self.apply([[address]], to: state, defaults)
        let box = try #require(Self.box(of: address, in: state))
        state.duplicateRegion(box.id, page: 0, undoManager: nil)
        let copy = try #require(state.selectedRegionIDs.first)
        try #require(copy != box.id && state.appliedMatchAudit[copy] == nil, "the copy has no record")
        try #require(state.moveRegion(copy, page: 0, newRect: box.normalizedRect, undoManager: nil))
        let out = await Self.apply([[phone]], to: state, defaults)
        #expect(out.last??.coveredResultIDs == [phone.id])
    }

    @Test("The address listed by a later Scan with the same words and rectangle is not boxed twice; other words or another rectangle are")
    func samePrintBoxedOnce() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let same = Self.address(beside: false), moved = Self.address(beside: false, x: 0.06)
        let other = Self.row("500 Oak Street Suite 12", .address, x: 0.05, width: 0.8, height: 0.1)
        for (listed, covered) in [(same, true), (moved, false), (other, false)] {
            let state = RedactionState()
            await Self.apply([[Self.address()]], to: state, defaults)
            let out = await Self.apply([[listed]], to: state, defaults)
            #expect(out.last??.coveredResultIDs == (covered ? [listed.id] : []), "\(listed.matchedText) at \(listed.normalizedRect.minX)")
            #expect(state.regions[0, default: []].count == (covered ? 1 : 2))
            #expect(state.derivedSearchMarkers(for: [listed]).covered == (covered ? [listed.id] : []))
        }
    }

    @Test("The nudge offers the number under the address's box, and its accept marks only a row listed beside the rest")
    func nudge() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let state = RedactionState(), phone = Self.phone()
        await Self.apply([[Self.address()]], to: state, defaults)
        state.activeSearch = Self.session([phone], defaults)
        state.addRegion(RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.5, y: 0.45, width: 0.2, height: 0.03), source: .manual),
                        page: 0, undoManager: nil)
        #expect(state.pendingManualDrawNudge?.id == phone.id)
        let placed = try #require(state.acceptManualDrawNudge(phone, undoManager: nil))
        #expect(state.appliedMatchAudit[placed.id]?.addedBeside == false)
        let other = RedactionState(), address = Self.address(), later = Self.phone()
        let accepted = try #require(other.acceptManualDrawNudge(address, undoManager: nil))
        #expect(other.appliedMatchAudit[accepted.id]?.addedBeside == true)
        let out = await Self.apply([[later]], to: other, defaults)
        #expect(out.last??.appliedResultIDs == [later.id])
    }

    @Test("Controls: a box drawn by hand and a listed row's box cover as before; an address listed beside the rest is not boxed twice")
    func controls() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        let drawn = RedactionState(), phone = Self.phone()
        drawn.addRegion(RedactionRegion(id: UUID(), normalizedRect: Self.address().normalizedRect, source: .manual), page: 0, undoManager: nil)
        #expect(await Self.apply([[phone]], to: drawn, defaults).last??.coveredResultIDs == [phone.id])
        let wide = Self.row("Jane Ann Doe", .name, x: 0.1, width: 0.5), within = Self.row("Jane", .name, x: 0.1, width: 0.1)
        #expect(await Self.apply([[wide], [within]], to: RedactionState(), defaults).last??.coveredResultIDs == [within.id])
        let again = Self.address()
        #expect(await Self.apply([[Self.address()], [again]], to: RedactionState(), defaults).last??.coveredResultIDs == [again.id])
        let narrow = Self.row("Ann", .name, x: 0.2, width: 0.1, beside: true)
        #expect(await Self.apply([[wide], [narrow]], to: RedactionState(), defaults).last??.coveredResultIDs == [narrow.id])
    }

    /// A seeded generator (SplitMix64), so a failure is the same on every run.
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @Test("Random lists in one to four Applies: each listed row ends the same with and without the rows listed beside the rest")
    func randomLists() async throws {
        let (defaults, suite) = makeScratchDefaults(); defer { defaults.removePersistentDomain(forName: suite) }
        var rng = Seeded(state: 0x0141_5CA7), compared = 0, underAnEarlierBox = 0
        for _ in 0..<1000 {
            let listed = (0..<Int.random(in: 1...4, using: &rng)).map { i in
                Self.row("L\(i) 555-010\(i)", .phone, x: .random(in: 0.05...0.6, using: &rng),
                         y: [CGFloat(0.2), 0.3, 0.4].randomElement(using: &rng)!, width: .random(in: 0.05...0.2, using: &rng))
            }
            let beside = (0..<Int.random(in: 0...3, using: &rng)).map { i in
                Self.row("A\(i) Oak Street", .address, x: .random(in: 0...0.3, using: &rng), y: .random(in: 0.1...0.25, using: &rng),
                         width: .random(in: 0.4...0.7, using: &rng), height: .random(in: 0.1...0.35, using: &rng), beside: true)
            }
            let applies = Int.random(in: 1...4, using: &rng)
            var at: [UUID: Int] = [:]
            for row in listed + beside { at[row.id] = Int.random(in: 0..<applies, using: &rng) }
            let lists = (0..<applies).map { k in (listed + beside).filter { at[$0.id] == k }.shuffled(using: &rng) }
            let mixed = RedactionState(), alone = RedactionState()
            await Self.apply(lists, to: mixed, defaults)
            await Self.apply(lists.map { $0.filter { !$0.isAddedBeside } }, to: alone, defaults)
            for row in listed {
                compared += 1
                #expect(Self.ending(of: row, in: mixed) == Self.ending(of: row, in: alone), "\(row.matchedText) \(lists.map { $0.map(\.matchedText) })")
                let earlier = beside.filter { at[$0.id, default: 0] < at[row.id, default: 0] }.compactMap { Self.box(of: $0, in: mixed) }
                if resultIsCovered(row, paints: earlier.map(\.normalizedRect), strips: []) { underAnEarlierBox += 1 }
            }
            #expect(Set(Self.lookedFor(mixed).filter { $0.hasPrefix("L") }) == Set(Self.lookedFor(alone)))
        }
        print("Random lists: \(compared) listed rows compared, \(underAnEarlierBox) of them under an earlier box")
        #expect(compared >= 1000)
        #expect(underAnEarlierBox >= 150, "\(underAnEarlierBox) rows under an earlier box")
    }
}
