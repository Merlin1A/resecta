import CoreGraphics
import Foundation

/// The record of one run, kept beside its export: what the user confirmed
/// when they tapped Redact, and what the producer says it did.
///
/// What is checked after an export is taken from the first part. The second
/// part is only ever compared against; it never decides what is checked, and
/// the producer never reads it back. The record is a value in memory only:
/// it is not encodable, and it is kept in the run inputs that sit beside the
/// output and are cleared with it. An export with no record cannot have its
/// boxes checked.
public struct RunRecord: Equatable, Sendable {
    /// What the user confirmed at the Redact tap. Written once; never changed.
    public let confirmed: Confirmed
    /// What the producer says it did, written as the run goes.
    public let produced: Produced

    /// The record of a run: the confirmed part, built at run entry, joined
    /// once to the part the run produced.
    public init(confirmed: Confirmed, produced: Produced) {
        self.confirmed = confirmed
        self.produced = produced
    }

    // MARK: - Part 1: what the user confirmed

    /// The settings and the regions the run was started with.
    public struct Confirmed: Equatable, Sendable {
        /// The fill colour a box is painted with.
        public let fillColor: FillColor
        /// The quality chosen: the dots per inch a page image is made at.
        public let exportDPI: Int
        /// One entry per page of the document, in page order, a page with
        /// no region too.
        public let pages: [Page]

        /// The pages, in page order, where a region drawn is not in the run's
        /// plan: admission refuses one, or the regions the plan's boxes hold,
        /// by id, are not the regions drawn (a region the plan holds no box
        /// for, or a box for a region not drawn). One box may hold several
        /// regions, so ids are counted, not boxes. A page with no plan is read
        /// by admission alone. The run reads this once at its entry and stops
        /// on the first page, before any file is written. It checks the plan
        /// against the regions drawn; it does not read the paint.
        public var pagesWithBoxesNotPainted: [Int] {
            pages.compactMap { page in
                if !page.refusedRegions.isEmpty { return page.pageIndex }
                guard let plan = page.plan else { return nil }
                let planned = Set(plan.boxes.flatMap(\.regionIDs))
                return planned == Set(page.regions.map(\.id)) ? nil : page.pageIndex
            }
        }

        public init(fillColor: FillColor, exportDPI: Int, pages: [Page]) {
            self.fillColor = fillColor
            self.exportDPI = exportDPI
            self.pages = pages
        }

        /// The first page, from 0, whose plan holds a box that cannot be
        /// applied as planned: one whose exposure is not "can show the
        /// value's length", the one exposure every rule of this release
        /// gives. Nil when every planned box can be applied. The run does
        /// not start while it is not nil.
        public var firstPageWithBoxThatCannotShowLength: Int? {
            pages.first { page in
                page.plan?.boxes.contains { $0.exposure != .canShowLength } ?? false
            }?.pageIndex
        }
    }

    /// One page as the user confirmed it.
    public struct Page: Equatable, Sendable {
        /// The page's place in the document, from 0.
        public let pageIndex: Int
        /// Every region on the page as it was drawn, before the clamp to the
        /// page and before the size floor: a region the run drops is still
        /// here.
        public let regions: [DrawnRegion]
        /// The page's two sides in whole sixty-fourths of a point and the
        /// boxes of its plan, made once at run entry. Nil until the run
        /// entry makes them.
        package let plan: PaintPlan?
        /// The page's crop box and rotation as the run reads them at entry:
        /// the frame its boxes are painted in. Nil when the run could not
        /// read them.
        public let geometry: RunRecord.PageGeometry?
        /// The page's crop box and rotation as they were when its boxes were
        /// stored. Nil when none was noted.
        public let geometryAtStore: RunRecord.PageGeometry?
        /// The quality the page was last drawn at in the editor, in dots per
        /// inch, kept apart from the editor's plans: it moves only when the
        /// page is drawn, whatever its version. Nil when the editor never drew the page in
        /// this document. A run painted at another quality joins each box's
        /// fill with the fill it showed at this one, so the run never paints
        /// less than was shown.
        public let shownDPI: Int?
        /// What the ink check reads for each box it may judge, by the box's
        /// place in the plan, made with the plan from the page's read: empty
        /// with no read, and under "as placed".
        package let inkCheckInputs: [Int: InkCheckInputs]
        /// For each box painted with its default band, by its place in the
        /// plan: the same box with its line margin, painted instead when the
        /// page's picture shows ink in the band's slot. Made with the plan.
        package let defaultFallbacks: [Int: PaintedBox]

        /// The page's regions that admission refuses, each with its reason,
        /// in the order they were drawn. Given by the regions as drawn, so it
        /// is never stored: every region is here or reaches the run, and none
        /// vanishes. Read it from the run's record, never from the editor's
        /// regions as they stand later.
        public var refusedRegions: [(id: UUID, reason: RegionAdmission.Refusal)] {
            regions.compactMap { region in
                RedactionRegion.admission(normalizedRect: region.normalizedRect).map { (region.id, $0) }
            }
        }

        public init(pageIndex: Int, regions: [DrawnRegion]) {
            self.init(pageIndex: pageIndex, regions: regions, plan: nil)
        }

        /// One page as confirmed, with its plan made at run entry from the
        /// page's geometry as the run reads it (as the initialiser below), and
        /// the geometry noted when its boxes were stored, for the box-place
        /// check. The page's read, when there is one, goes to its plan as in
        /// the initialiser below.
        public init(pageIndex: Int, regions: [DrawnRegion], geometry: RunRecord.PageGeometry,
                    geometryAtStore: RunRecord.PageGeometry?, switchOn: Bool, read: PageRead? = nil,
                    shownDPI: Int? = nil) {
            let planned = Page(pageIndex: pageIndex, regions: regions,
                               cropBox: geometry.cropBox.size, rotation: geometry.rotation, switchOn: switchOn,
                               read: read)
            self.init(pageIndex: pageIndex, regions: regions, plan: planned.plan,
                      geometry: geometry, geometryAtStore: geometryAtStore, shownDPI: shownDPI,
                      inkCheckInputs: planned.inkCheckInputs, defaultFallbacks: planned.defaultFallbacks)
        }

        /// One page as confirmed, with its plan made at run entry from the
        /// page's crop box and rotation. The page's two sides S are read in
        /// the frame as the page is rasterised, so a page turned a quarter
        /// has its sides swapped. The plan is made by `PaintPlan.make` under
        /// `RunRecord.planChoice(source: RunRecord.planSource, switchOn:)`
        /// over the regions admission lets through: under "as placed" it
        /// holds one box for each of them, as placed, and the switch is not
        /// read. The plan is nil when a side cannot be read. The page's read,
        /// when there is one, gives the plan the page's words, text and facts;
        /// with none the plan is made with no words.
        public init(pageIndex: Int, regions: [DrawnRegion], cropBox: CGSize, rotation: Int, switchOn: Bool,
                    read: PageRead? = nil, shownDPI: Int? = nil) {
            self.init(pageIndex: pageIndex, regions: regions, cropBox: cropBox, rotation: rotation, switchOn: switchOn,
                      read: read, source: RunRecord.planSource, shownDPI: shownDPI)
        }

        /// The same page under a plan source given here: the run passes its
        /// own; a test can name the switch's policy before the run reads it.
        package init(pageIndex: Int, regions: [DrawnRegion], cropBox: CGSize, rotation: Int, switchOn: Bool,
                     read: PageRead?, source: PlanSource, shownDPI: Int? = nil) {
            let made = Self.makePlanAndInputs(regions: regions, cropBox: cropBox, rotation: rotation,
                                              switchOn: switchOn, read: read, source: source)
            self.init(pageIndex: pageIndex, regions: regions, plan: made?.plan, shownDPI: shownDPI,
                      inkCheckInputs: made?.inputs ?? [:], defaultFallbacks: made?.fallbacks ?? [:])
        }

        /// The one maker of a page's plan from its regions as drawn: the run's
        /// entry and the editor's drawing (`DrawnPlan`) both call it, so the
        /// two make the same plan from the same inputs. The page's two sides
        /// S are read here, through `PixelPlan.sixtyFourths(ofSide:)`, in the
        /// frame as the page is rasterised. Nil when a side cannot be read.
        /// The page's read, when there is one, gives the plan the page's
        /// words, text and facts, and a region still anchored to its text
        /// selects its match's characters in that text; with none the plan
        /// is made with no words and nothing is selected.
        package static func makePlan(regions: [DrawnRegion], cropBox: CGSize, rotation: Int, switchOn: Bool,
                                     read: PageRead? = nil,
                                     source: PlanSource = RunRecord.planSource) -> PaintPlan? {
            makePlanAndInputs(regions: regions, cropBox: cropBox, rotation: rotation, switchOn: switchOn,
                              read: read, source: source)?.plan
        }

        /// The plan as `makePlan` makes it, with what the ink check reads for
        /// each box it may judge: the box's line height and the boxes of the
        /// page's words no box selects or covers. Inputs only with a read and
        /// under the switch's policy. With them, each region's first-edit
        /// start, as the plan's maker works it out.
        package static func makePlanAndInputs(regions: [DrawnRegion], cropBox: CGSize, rotation: Int, switchOn: Bool,
                                              read: PageRead?, source: PlanSource)
            -> (plan: PaintPlan, inputs: [Int: InkCheckInputs], fallbacks: [Int: PaintedBox],
                starts: [UUID: PlannedStart])? {
            let turned = ((rotation % 360) + 360) % 180 != 0
            guard let width = PixelPlan.sixtyFourths(ofSide: Double(turned ? cropBox.height : cropBox.width)),
                  let height = PixelPlan.sixtyFourths(ofSide: Double(turned ? cropBox.width : cropBox.height))
            else { return nil }
            let admitted = regions.filter { RedactionRegion.isAdmitted(normalizedRect: $0.normalizedRect) }
            let choice = RunRecord.planChoice(source: source, switchOn: switchOn)
            // Each region goes with its kind; under "as placed" the plan
            // reads none.
            let planRegions = RunRecord.planRegions(admitted, text: read?.text ?? "")
            if let read {
                let made = PaintPlan.make(
                    regions: planRegions, words: read.words, text: read.text, facts: read.facts,
                    drawing: read.drawing,
                    widthSixtyFourths: width, heightSixtyFourths: height,
                    policy: .release, source: choice.source, switchOn: choice.switchOn)
                guard choice.source == .switchPolicy else { return (made.plan, [:], [:], made.facts.firstEditStarts) }
                let inputs = made.facts.inkLineHeights.mapValues {
                    InkCheckInputs(lineHeight: $0, others: made.facts.otherWords)
                }
                return (made.plan, inputs, made.facts.defaultFallbacks, made.facts.firstEditStarts)
            }
            let made = PaintPlan.make(
                regions: planRegions, words: PageWords(words: []), text: "",
                facts: .noPageRead,
                widthSixtyFourths: width, heightSixtyFourths: height,
                policy: .release, source: choice.source, switchOn: choice.switchOn)
            return (made.plan, [:], [:], made.facts.firstEditStarts)
        }

        package init(pageIndex: Int, regions: [DrawnRegion], plan: PaintPlan?,
                     geometry: RunRecord.PageGeometry? = nil, geometryAtStore: RunRecord.PageGeometry? = nil,
                     shownDPI: Int? = nil, inkCheckInputs: [Int: InkCheckInputs] = [:],
                     defaultFallbacks: [Int: PaintedBox] = [:]) {
            self.pageIndex = pageIndex
            self.regions = regions
            self.plan = plan
            self.geometry = geometry
            self.geometryAtStore = geometryAtStore
            self.shownDPI = shownDPI
            self.inkCheckInputs = inkCheckInputs
            self.defaultFallbacks = defaultFallbacks
        }
    }

    /// A region as drawn: its id, its rectangle as a share of the page
    /// (0 to 1, origin bottom-left), unclamped (an edge may lie off the
    /// page), and its kind, which the plan reads.
    public struct DrawnRegion: Equatable, Sendable {
        public let id: UUID
        public let normalizedRect: CGRect
        /// Read from the region's source and its two marks (`RegionKind(of:)`).
        package let kind: RegionKind
        /// The characters its match selected on the page's string
        /// (`RedactionRegion.pageCharacters`).
        package let pageCharacters: Range<Int>?
        /// Where PDFKit put the box on the page when a finger last drew,
        /// moved or resized it: page space, unrotated, the crop box's origin
        /// included (`RedactionRegion.drawnPageRect`). Nil for a box no
        /// gesture placed.
        public let drawnPageRect: CGRect?

        public init(region: RedactionRegion) {
            self.init(id: region.id, normalizedRect: region.normalizedRect, kind: RegionKind(of: region),
                      pageCharacters: region.pageCharacters, drawnPageRect: region.drawnPageRect)
        }

        package init(id: UUID, normalizedRect: CGRect, kind: RegionKind, pageCharacters: Range<Int>? = nil,
                     drawnPageRect: CGRect? = nil) {
            self.id = id
            self.normalizedRect = normalizedRect
            self.kind = kind
            self.pageCharacters = pageCharacters
            self.drawnPageRect = drawnPageRect
        }
    }

    // MARK: - Part 2: what the producer says it did

    /// The producer's own account of the run. Each field is written by the
    /// step it describes and read only by a check or a test, never by the
    /// producer.
    public struct Produced: Equatable, Sendable {
        /// The SHA-256 of each page's image as it was handed to the writer,
        /// by page index.
        package var pageImageDigests: [Int: Data]
        /// The rectangle the rasterizer reports having painted for each box.
        package var paintedRectangles: [BoxPosition: PaintedPixels]
        /// The regions the rasterizer painted that no box of the page's plan
        /// holds, by page index: painted on their own, and read by the box
        /// check (`ExactFillCheck`), each as its own unit it cannot judge.
        package var regionsPaintedOutsideThePlan: [Int: Set<UUID>] = [:]
        /// The ink check's verdict for each box it was asked about, by box. A
        /// box it could not judge is recorded as indeterminate: it had no
        /// inputs, the page gave no grey grid, the check found it
        /// indeterminate, or the box as checked did not project onto the
        /// page's raster. A box it was not asked about has none.
        package var inkVerdicts: [BoxPosition: InkCheck.Verdict] = [:]
        /// The boxes painted with their line margin in place of their default
        /// band, because the page's picture showed ink in the band's slot.
        package var defaultBandsWithdrawn: Set<BoxPosition> = []
        /// Which way found the information dictionary for its rewrite; nil
        /// until the rewrite has run.
        package var infoDictionary: InfoDictionaryWay?
        /// What the read-back of the finished file saw; nil until `finalize`
        /// has run it. Never a value from the file.
        package var metaReadBack: MetaReadBack.Outcome?

        /// Nothing produced yet.
        public init() {
            self.init(pageImageDigests: [:], paintedRectangles: [:], infoDictionary: nil)
        }

        package init(
            pageImageDigests: [Int: Data],
            paintedRectangles: [BoxPosition: PaintedPixels],
            infoDictionary: InfoDictionaryWay?
        ) {
            self.pageImageDigests = pageImageDigests
            self.paintedRectangles = paintedRectangles
            self.infoDictionary = infoDictionary
            self.metaReadBack = nil
        }
    }
}

extension RunRecord.Produced {
    /// Records what the rasterizer reports for one page: the rectangle it
    /// painted for each box of the page's plan, the ink check's verdict for
    /// each box it ran on, the boxes whose default band it withdrew, and the
    /// regions it painted outside the plan. The one writer of the four fields.
    public mutating func record(_ result: RasterizeResult, pageIndex: Int) {
        for (box, pixels) in result.paintedBoxes {
            paintedRectangles[RunRecord.BoxPosition(pageIndex: pageIndex, box: box)] = pixels
        }
        for (box, verdict) in result.inkVerdicts {
            inkVerdicts[RunRecord.BoxPosition(pageIndex: pageIndex, box: box)] = verdict
        }
        for box in result.defaultBandsWithdrawn {
            defaultBandsWithdrawn.insert(RunRecord.BoxPosition(pageIndex: pageIndex, box: box))
        }
        if !result.regionsPaintedOutsideThePlan.isEmpty {
            regionsPaintedOutsideThePlan[pageIndex] = result.regionsPaintedOutsideThePlan
        }
    }

    /// The boxes the ink check widened to cover ink that crossed their edge,
    /// in page order then box order: read from `inkVerdicts`.
    package var boxesWidenedForInk: [RunRecord.BoxPosition] { boxes(withInkVerdict: .escaped) }

    /// The boxes whose ink ran past the check's cap, so ink of the boxed
    /// text can still show beyond the box, in page order then box order:
    /// read from `inkVerdicts`.
    package var boxesWithInkPastTheCap: [RunRecord.BoxPosition] { boxes(withInkVerdict: .pastCap) }

    private func boxes(withInkVerdict verdict: InkCheck.Verdict) -> [RunRecord.BoxPosition] {
        inkVerdicts.filter { $0.value == verdict }.keys
            .sorted { ($0.pageIndex, $0.box) < ($1.pageIndex, $1.box) }
    }

    /// Records what the writer reports for the file: the SHA-256 of each
    /// page's picture as it was handed to the draw, which way found the
    /// information dictionary for its rewrite, and what the read-back of the
    /// finished file saw. The one writer of those fields in a run; what the
    /// rasterizer recorded is kept.
    public mutating func record(writer account: RunRecord.Produced) {
        pageImageDigests = account.pageImageDigests
        infoDictionary = account.infoDictionary
        metaReadBack = account.metaReadBack
    }
}

extension RunRecord {
    /// A box of a page's plan: the page, and the box's place in that page's
    /// plan, from 0.
    package struct BoxPosition: Hashable, Sendable {
        package let pageIndex: Int
        package let box: Int

        package init(pageIndex: Int, box: Int) {
            self.pageIndex = pageIndex
            self.box = box
        }
    }

    /// A rectangle of whole pixels in a page's image, with its rows counted
    /// from the image's bottom edge, as the engine's fill rectangles are. The
    /// image is coded from its top row: a reader of the image converts.
    package struct PaintedPixels: Hashable, Sendable {
        /// The first column, from the image's left edge.
        package let firstColumn: Int
        /// The first row, counted from the image's bottom edge.
        package let firstRowFromBottom: Int
        /// How many columns the rectangle spans.
        package let columns: Int
        /// How many rows the rectangle spans.
        package let rows: Int

        package init(firstColumn: Int, firstRowFromBottom: Int, columns: Int, rows: Int) {
            self.firstColumn = firstColumn
            self.firstRowFromBottom = firstRowFromBottom
            self.columns = columns
            self.rows = rows
        }
    }

    /// Which way found the information dictionary: by the file's index, or
    /// by the search of the file's tail where the index refused, or neither.
    /// The tail search runs after the index way on every exit; where the
    /// index named the dictionary, the record says what the index way did.
    package enum InfoDictionaryWay: Hashable, Sendable {
        /// The index named the dictionary and at least one literal in it
        /// was rewritten.
        case byIndex
        /// The index named the dictionary and every literal in it declined
        /// (the guards of `overwriteInfoLiterals`); nothing in it was
        /// rewritten.
        case byIndexNothingRewritten
        /// The index named the dictionary and at least one literal in it was
        /// rewritten, or a write to one had begun, before an I/O error stopped
        /// that way. A write that began is written again whole.
        case byIndexCutShort
        /// The index way rewrote nothing, for the reason given, and the tail
        /// search rewrote at least one literal.
        case byTail(indexRefused: IndexRefusal)
        /// Neither way rewrote a literal.
        case neither(indexRefused: IndexRefusal)
    }

    /// Why the first way would not name the dictionary. The first way reads
    /// only a classic cross-reference table and an uncompressed object.
    package enum IndexRefusal: Hashable, Sendable, CaseIterable {
        /// The file's index is a cross-reference stream.
        case crossReferenceStream
        /// The trailer has a `/Prev` entry.
        case previousSection
        /// The trailer has no `/Info` entry.
        case noInfoEntry
        /// The table's entry for the dictionary is not in use.
        case entryNotInUse
        /// The object at the entry's offset is not the one the trailer named.
        case wrongObjectHeader
        /// The dictionary does not close within 4,096 bytes.
        case dictionaryNotClosed
        /// A key occurs twice in the dictionary.
        case repeatedKey
        /// The index could not be read: no `startxref` near the end, an
        /// offset that is not a number or lies past the end, a table whose
        /// entries do not parse, or a trailer that does not close.
        case indexUnreadable
        /// The file could not be read or written through the index (an I/O
        /// error on the mapped read, the handle, the seek or the write)
        /// before any literal was rewritten.
        case readOrWriteFailed
    }
}
