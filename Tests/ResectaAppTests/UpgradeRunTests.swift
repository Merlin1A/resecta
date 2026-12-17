import Foundation
import PDFKit
import Testing
@testable import RedactionEngine
@testable import ResectaApp

// What an earlier version left in the settings, and what a run then does.
// Each case writes the stored values by their keys, as the earlier version
// wrote them, opens the settings as a launch does, and redacts: the file and
// the checks are read, not the setting. `SettingsParanoidModeTests` and
// `EffectivePipelineModeTests` hold the settings' own side.

@Suite("After an upgrade: a run under the settings an earlier version stored", .serialized, .tags(.coordination, .critical))
@MainActor
struct UpgradeRunTests {

    private typealias Controls = ExportControls

    /// One launch over `defaults`: the settings opened, the made document
    /// loaded with each page's text status read as the import reads it, a
    /// box on each page, and Redact. Each page reads as a text page, so a
    /// run in a Searchable mode reaches the page rule an imported file does.
    private static func launchAndRedact(_ defaults: UserDefaults, choosing mode: PipelineMode? = nil) async throws -> PipelineCoordinator {
        let document = try Controls.document()
        let coord = makeLoadedCoordinator(document: document, defaults: defaults)
        for i in 0..<document.pageCount {
            let page = try #require(document.page(at: i))
            let status = TextLayerDetector.detectTextLayer(page)
            #expect(status == .rich, "page \(i + 1) reads as a text page, as the import reads it")
            coord.documentState.textLayerStatus[i] = status
            if status == .rich, TextLayerDetector.unreadableForSearch(page) { coord.documentState.searchUnreadablePages.insert(i) }
        }
        Controls.placeBoxes(on: coord)
        try await Controls.redact(coord, choosing: mode)
        return coord
    }

    /// The run was checked by all eight checks, its boxes passed, and its file
    /// holds pictures only: no page of it has any text, where the source's have.
    private static func expectASecureCheckedRun(_ coord: PipelineCoordinator, sourceLocation: SourceLocation = #_sourceLocation) throws {
        let report = try Controls.report(coord)
        #expect(report.rows.map(\.check) == Controls.checks, "\(report.rows)", sourceLocation: sourceLocation)
        #expect(try report.row(.boxFill).shownWord == "Passed", sourceLocation: sourceLocation)
        let url = try #require(coord.redactionState.outputURL, "the run made a file", sourceLocation: sourceLocation)
        let file = try #require(PDFDocument(url: url), "the file opens", sourceLocation: sourceLocation)
        let source = try #require(coord.documentState.sourceDocument, sourceLocation: sourceLocation)
        for i in 0..<source.pageCount {
            #expect(source.page(at: i)?.string?.isEmpty == false, "the source's page \(i + 1) has text", sourceLocation: sourceLocation)
            let text = file.page(at: i)?.string ?? ""
            #expect(text.isEmpty, "page \(i + 1) of the file has text", sourceLocation: sourceLocation)
        }
    }

    @Test("Paranoid Mode stored on, over Verify Before Export off: the run is checked, until the person turns the switch off",
          .timeLimit(.minutes(5)))
    func storedParanoidOn() async throws {
        let (defaults, suite) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "paranoidMode")
        defaults.set(false, forKey: "autoVerify")

        let first = try await Self.launchAndRedact(defaults)
        try Self.expectASecureCheckedRun(first)
        // The next launch, with nothing changed, is checked too.
        try Self.expectASecureCheckedRun(try await Self.launchAndRedact(defaults))

        // The switch is the person's: turned off, it is still off at the
        // launch after, and the stored value does not turn it on again.
        first.settingsState.autoVerify = false
        let later = try await Self.launchAndRedact(defaults)
        #expect(try Controls.report(later).overallStatus == .skipped)
    }

    @Test("Paranoid Mode stored off, over Verify Before Export off: the run is not checked, and can be asked for later",
          .timeLimit(.minutes(5)))
    func storedParanoidOff() async throws {
        let (defaults, suite) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: "paranoidMode")
        defaults.set(false, forKey: "autoVerify")

        let coord = try await Self.launchAndRedact(defaults)
        #expect(try Controls.report(coord).overallStatus == .skipped)
        try await Controls.verifyAgain(coord)
        try Self.expectASecureCheckedRun(coord)
    }

    /// The two settings as 1.3.1 stored them, and a value no version knows. A
    /// run with none stored is `ExportControlsBoxFillTests`' good run.
    @Test("A stored mode, Searchable, Secure or unknown: the run is Secure and checked",
          .timeLimit(.minutes(5)), arguments: ["searchableRedaction", "secureRasterization", "aModeNoVersionKnows"])
    func storedMode(_ stored: String) async throws {
        let (defaults, suite) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(stored, forKey: "pipelineMode.v2")
        try Self.expectASecureCheckedRun(try await Self.launchAndRedact(defaults))
        try Self.expectASecureCheckedRun(try await Self.launchAndRedact(defaults))
    }

    /// A document's own choice is held for the session and never stored, so it
    /// cannot outlive an upgrade; a run asked for it is Secure all the same.
    @Test("A document that chose Searchable, over a stored Searchable setting: the run is Secure and checked",
          .timeLimit(.minutes(5)))
    func documentThatChoseSearchable() async throws {
        let (defaults, suite) = makeScratchDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set("searchableRedaction", forKey: "pipelineMode.v2")
        try Self.expectASecureCheckedRun(try await Self.launchAndRedact(defaults, choosing: .searchableRedaction))
    }
}
