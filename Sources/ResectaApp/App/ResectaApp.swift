import SwiftUI
import RedactionEngine

// @main entry point with environment injection.
// First-launch clickwrap gates the entire app.
// MainActor by default (SE-0466, Xcode 26 app target).
@main
struct ResectaApp: App {
    // Persist EULA acceptance. @AppStorage is fine in App struct —
    // it only prohibits @AppStorage inside @Observable classes.
    // Versioned key for EULA re-acceptance on terms change; the key and its
    // history live in `FirstLaunchFlow`, shared with EULAGateView (the
    // acceptance site).
    @AppStorage(FirstLaunchFlow.agreementKey) private var disclaimerAccepted = false
    @State private var settingsState: SettingsState
    @State private var savedRegexStore: SavedRegexStore
    @State private var userTermsStore: UserTermsStore
    /// Saved-searches store — consumed by SavedSearchListSheet;
    /// app-wide like its sibling stores.
    @State private var savedSearchStore: SavedSearchStore
    @State private var appCoordinator: AppCoordinator
    // Screen-capture / mirroring privacy shield. Owned at the
    // WindowGroup level so every workspace observes the same monitor
    // instance via @Environment.
    @State private var screenCaptureMonitor: ScreenCaptureMonitor

    // App-snapshot privacy overlay flag, lifted from ContentView to
    // the WindowGroup root so the overlay can sit as a ZStack peer at the
    // top of the view tree. Root-level placement is intended to cover the
    // full window on iPad Stage Manager + split-view (where ContentView's
    // own layout would not span the whole scene). No animation change to
    // the obscure path here.
    @State private var obscureContent = false
    // The cover's own window: above presented sheets, which the ZStack
    // overlay below does not reach (`SnapshotPrivacyWindowController`).
    @State private var privacyWindow = SnapshotPrivacyWindowController()

    // Tracks scene phase at the root so we can drive `obscureContent`
    // alongside the existing pipeline-cancel behavior.
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The persisted-recents feature is excised. Sweep its
        // four retired storage keys out of existing installs at every
        // launch — unconditional and idempotent (no marker key).
        SearchState.purgeRetiredRecentsStorage()

        // The launch hooks write UserDefaults, so they run before any store
        // below reads it (`SettingsState` reads Verify Before Export once,
        // in its init).
        #if DEBUG
        Self.handleUITestLaunchArguments()
        #endif

        // App-wide stores for the power-user library: saved regexes and
        // always/never-flag custom terms. Both persist as protected,
        // backup-excluded JSON files under Application Support (the
        // `SavedSearchStore` posture; pre-file installs migrate off
        // their UserDefaults keys once at init) and are read by the
        // search trigger path at scan kickoff.
        let regexStore = SavedRegexStore()
        let termsStore = UserTermsStore()
        let searchStore = SavedSearchStore()
        let set = SettingsState()
        _savedRegexStore = State(initialValue: regexStore)
        _userTermsStore = State(initialValue: termsStore)
        _savedSearchStore = State(initialValue: searchStore)
        _settingsState = State(initialValue: set)
        _appCoordinator = State(initialValue: AppCoordinator(settingsState: set, userTermsStore: termsStore))
        // Instantiate alongside AppCoordinator. The monitor begins
        // observing UIScreen notifications immediately in its init.
        _screenCaptureMonitor = State(initialValue: ScreenCaptureMonitor())
        // Disable shake-to-undo — accidental shakes during precision
        // drawing are disruptive. Toolbar buttons are the sole undo mechanism.
        UIApplication.shared.applicationSupportsShakeToEdit = false
    }

    #if DEBUG
    /// Handle launch arguments for UI testing.
    /// --uitesting: Auto-accept EULA to bypass the first-launch gate, and
    ///   clear the
    ///   persisted last-filter shape so every test launch opens the
    ///   search sheet at the default Source=All. The cross-session
    ///   filter persistence is a shipped feature; a non-default source
    ///   filter left in the app container by a manual drive filter-hides
    ///   text-layer results and deterministically reds the XCUI
    ///   text-search suites. Per-launch and test-only: release launches
    ///   never pass the flag, and in-session persistence still works
    ///   after the launch-time clear. It also clears Verify Before
    ///   Export back to its default (on): a test that turns it off and
    ///   stops before its tearDown restores it would otherwise leave every
    ///   later run on that simulator at "Verification Skipped". And it
    ///   clears the stored fill colour and export quality, so a test never
    ///   runs at a colour or quality an earlier launch chose.
    /// --seedExportQuality=<150|200|300>: Write that export quality AFTER
    ///   the --uitesting clear (`DebugSeedOptions`).
    /// --keepVerifySetting: With --uitesting, keep the stored Verify Before
    ///   Export value: for a test that turned it off in Settings and
    ///   relaunches to run with it off.
    /// --resetEULA: Clear the acceptance flag so the gate PRESENTS — the
    ///   gate-links UI tests drive the un-accepted gate itself, the
    ///   inverse of --uitesting. DEBUG-only, and it only ever forces the
    ///   gate ON; it adds no path past it.
    /// --seedLegacyAcceptance: The state of a 1.2.0 install — the old
    ///   agreement key accepted, the current one unseen — so
    ///   the upgrade path can be driven. Forces the gate ON, like the above.
    /// --searchSourceFilter=ocr: Write a persisted Source = OCR filter
    ///   AFTER the --uitesting clear, so the next search sheet opens
    ///   filtered to OCR rows — the state a born-digital document must
    ///   be able to leave from inside the sheet.
    private static func handleUITestLaunchArguments() {
        let defaults = UserDefaults.standard
        if CommandLine.arguments.contains("--seedLegacyAcceptance") {
            for key in FirstLaunchFlow.supersededAgreementKeys {
                defaults.set(true, forKey: key)
            }
            defaults.removeObject(forKey: FirstLaunchFlow.agreementKey)
        } else if CommandLine.arguments.contains("--resetEULA") {
            defaults.set(false, forKey: FirstLaunchFlow.agreementKey)
        } else if CommandLine.arguments.contains("--uitesting") {
            defaults.set(true, forKey: FirstLaunchFlow.agreementKey)
            defaults.removeObject(forKey: "search.lastFilter.v1")
            if !CommandLine.arguments.contains("--keepVerifySetting") {
                defaults.removeObject(forKey: "autoVerify")
            }
            defaults.removeObject(forKey: "fillColor")
            defaults.removeObject(forKey: "exportDPI")
        }
        if let quality = DebugSeedOptions.parse(arguments: CommandLine.arguments).exportQuality {
            defaults.set(quality, forKey: "exportDPI")
        }
        // The first-time line: a test launch sets its flag, so no suite meets
        // the line, unless it asks for a fresh one or for the stored value.
        if CommandLine.arguments.contains("--uitesting") {
            let hint = FirstDocumentHintStore(defaults: defaults)
            if CommandLine.arguments.contains("--firstDocumentHintFresh") {
                hint.clear()
            } else if !CommandLine.arguments.contains("--firstDocumentHintStored") {
                hint.markDone()
            }
        }
        if CommandLine.arguments.contains("--searchSourceFilter=ocr"),
           let data = try? JSONEncoder().encode(SearchState.LastSearchFilterShape(
               sourceFilter: .ocrOnly, minimumOCRConfidence: 0, sortOrder: .discoveryOrder
           )) {
            UserDefaults.standard.set(data, forKey: "search.lastFilter.v1")
        }
    }

    /// Sim-verification: `--searchMode=` arg value → SearchModeType.
    /// Arg names are a stable external contract (verification scripts +
    /// UI tests), mapped to cases directly so a wire-value change can't
    /// silently break the hook.
    static let searchModeArgMap: [String: SearchModeType] = [
        "text": .text,
        "regex": .regex,
        "multiTerm": .multiTerm,
        "piiScan": .piiScan,
    ]

    /// Launch arguments that swap the `--loadTestDocument` fixture for a
    /// different bundled synthetic (UITestFixtures/, Debug only). The
    /// first matching argument wins; none present = the single-page
    /// `test_sample`. Fixture names are the bundle resource names.
    static let fixtureArgMap: [String: String] = [
        // 23-page workpaper: paginated editor + page strip.
        "--multipageDoc": "uitest_multipage",
        // One page carrying a link annotation over its central band
        // (Scripts/generate_uitest_link.py): the editor's link policy.
        "--linkDoc": "uitest_link",
        // One page with an opaque box annotation over its first line and a
        // filled text field (Scripts/generate_uitest_annotated_form.py):
        // the import notice, the covered text under a box, and its confirm.
        "--annotatedFormDoc": "uitest_annotated_form",
        // One Letter page stored upright and shown turned a quarter
        // (/Rotate 90), one word on it (Scripts/generate_uitest_turned.py):
        // where boxes are drawn on a turned page.
        "--turnedDoc": "uitest_turned",
        // One page carrying one note annotation and no popup
        // (Scripts/generate_uitest_annotated.py): the import notice.
        "--annotatedDoc": "uitest_annotated",
        // Two US Legal pages, 612 x 1008 pt, with a text line at each page's
        // foot (Scripts/generate_uitest_legal.py): a page taller than
        // Letter, whose foot the bottom controls cover at fit zoom.
        "--legalDoc": "uitest_legal",
        // One unturned Letter page, and one page with an offset crop box shown
        // turned a quarter, each with one word off the centre in a clear
        // block (Scripts/generate_uitest_clear_page.py): where a result is
        // framed on a turned page.
        "--clearPageDoc": "uitest_clear_page",
        "--clearPageTurnedDoc": "uitest_clear_page_turned",
    ]

    /// The `--loadTestDocument` fixture name for a launch-argument list.
    static func testDocumentName(for arguments: [String]) -> String {
        arguments.lazy.compactMap { fixtureArgMap[$0] }.first ?? "test_sample"
    }

    /// The bundled synthetic image `--loadTestImage` opens through the
    /// image loader (UITestFixtures/, Debug only): `--loadTestImage=<name>`
    /// names one; the bare flag, or the flag followed by a name, opens
    /// `uitest_image`. Nil when the flag is absent.
    static func testImageName(for arguments: [String]) -> String? {
        for (index, argument) in arguments.enumerated() {
            if argument.hasPrefix("--loadTestImage=") {
                let name = String(argument.dropFirst("--loadTestImage=".count))
                return name.isEmpty ? "uitest_image" : name
            }
            if argument == "--loadTestImage" {
                let next = arguments.indices.contains(index + 1) ? arguments[index + 1] : nil
                if let next, !next.hasPrefix("--") { return next }
                return "uitest_image"
            }
        }
        return nil
    }

    // MARK: Hooks that reach screens for tests
    //
    // A hook never holds a copy of words a person reads: it shows the
    // app's own constant, or calls the function the app itself calls.
    // An unknown name stops the app (`preconditionFailure`), so a typo in
    // a test's launch arguments never passes as a pass. The parsers are
    // pure functions of the argument list (`DebugLaunchHookTests`).

    /// What `--showToast` asks for: the bare flag keeps the purge warning
    /// it has always shown; `--showToast=<name>` shows the message of that
    /// name in the message table (`MessageID.Name`), as its site posts it.
    enum ToastHook: Equatable {
        case absent
        case bare
        case named(MessageID.Name)
        case stop(String)
    }

    static func toastHook(for arguments: [String]) -> ToastHook {
        let prefix = "--showToast="
        if let argument = arguments.first(where: { $0.hasPrefix(prefix) }) {
            let id = String(argument.dropFirst(prefix.count))
            guard let known = MessageID.Name(rawValue: id) else {
                return .stop("--showToast: unknown toast id \"\(id)\"")
            }
            return .named(known)
        }
        return arguments.contains("--showToast") ? .bare : .absent
    }

    /// The phases `--seedFailure=<case>:<phase>` fails from: the three
    /// return phases the failure screen's labels read.
    enum SeedFailurePhase: String, CaseIterable {
        case empty
        case editing
        case verified
    }

    /// What `--seedFailure` asks for. The verified phase fails from a
    /// results screen, so it needs `--seedVerifiedReport=<name>` beside
    /// it; a missing or unknown report stops the app rather than picking
    /// one here.
    enum SeedFailureHook {
        case absent
        case seed(error: PipelineError, phase: SeedFailurePhase, report: VerificationReport?)
        case stop(String)
    }

    /// Every `PipelineError` case, with fixed values: a page or layer
    /// index of 0, no bytes read, and the first catalog key the import's
    /// active-content walk looks for. The export failures carry no values,
    /// so they come from the type's own list rather than being named here:
    /// the app names the failed share-copy write in one place only, the
    /// function that owns it, and a source test holds that.
    static let seedFailureErrors: [PipelineError] = [
        .importError(.corrupt),
        .importError(.passwordProtected),
        .importError(.tooLarge(bytesRead: 0)),
        .importError(.unsupportedFormat),
        .importError(.invalidPageDimensions(pageIndex: 0)),
        .importError(.activeContent(location: .catalogKey("JavaScript"))),
        .detectionError(.ocrUnavailable),
        .detectionError(.timeout(pageIndex: 0)),
        .detectionError(.visionError(pageIndex: 0)),
        .detectionError(.detectionCorpusInvalid),
        .redactionError(.insufficientMemory(pageIndex: 0)),
        .redactionError(.unsupportedPageGeometry(pageIndex: 0)),
        .redactionError(.boxCannotShowLength(pageIndex: 0)),
        .redactionError(.bitmapCreationFailed(pageIndex: 0)),
        .redactionError(.fillVerificationFailed(pageIndex: 0)),
        .redactionError(.boxPlaceUnconfirmed(pageIndex: 0)),
        .redactionError(.renderTimeout(pageIndex: 0)),
        .redactionError(.pageTooLarge(pageIndex: 0)),
        .redactionError(.pageSidesNotAsRecorded(pageIndex: 0)),
        .redactionError(.reconstructionFailed),
        .verificationError(.engineCrash(layerIndex: 0)),
    ] + PipelineError.ExportFailure.allCases.map(PipelineError.exportError)

    /// A failure's name as `--seedFailure` spells it, `<family>.<case>`.
    /// The switch is exhaustive, so a new `PipelineError` case does not
    /// compile until it has a name.
    static func seedFailureName(_ error: PipelineError) -> String {
        switch error {
        case .importError(let failure):
            switch failure {
            case .corrupt: "importError.corrupt"
            case .passwordProtected: "importError.passwordProtected"
            case .tooLarge: "importError.tooLarge"
            case .unsupportedFormat: "importError.unsupportedFormat"
            case .invalidPageDimensions: "importError.invalidPageDimensions"
            case .activeContent: "importError.activeContent"
            }
        case .detectionError(let failure):
            switch failure {
            case .ocrUnavailable: "detectionError.ocrUnavailable"
            case .timeout: "detectionError.timeout"
            case .visionError: "detectionError.visionError"
            case .detectionCorpusInvalid: "detectionError.detectionCorpusInvalid"
            }
        case .redactionError(let failure):
            switch failure {
            case .insufficientMemory: "redactionError.insufficientMemory"
            case .unsupportedPageGeometry: "redactionError.unsupportedPageGeometry"
            case .boxCannotShowLength: "redactionError.boxCannotShowLength"
            case .bitmapCreationFailed: "redactionError.bitmapCreationFailed"
            case .fillVerificationFailed: "redactionError.fillVerificationFailed"
            case .boxPlaceUnconfirmed: "redactionError.boxPlaceUnconfirmed"
            case .renderTimeout: "redactionError.renderTimeout"
            case .pageTooLarge: "redactionError.pageTooLarge"
            case .pageSidesNotAsRecorded: "redactionError.pageSidesNotAsRecorded"
            case .reconstructionFailed: "redactionError.reconstructionFailed"
            }
        case .verificationError(let failure):
            switch failure {
            case .engineCrash: "verificationError.engineCrash"
            }
        case .exportError(let failure):
            switch failure {
            case .diskFull: "exportError.diskFull"
            case .writeFailed: "exportError.writeFailed"
            case .filePurged: "exportError.filePurged"
            }
        }
    }

    static func seedFailureHook(for arguments: [String]) -> SeedFailureHook {
        let prefix = "--seedFailure="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return .absent }
        let parts = argument.dropFirst(prefix.count)
            .split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        let name = String(parts[0])
        guard let error = seedFailureErrors.first(where: { seedFailureName($0) == name }) else {
            return .stop("--seedFailure: unknown failure \"\(name)\"")
        }
        var phase = SeedFailurePhase.editing
        if parts.count == 2 {
            guard let named = SeedFailurePhase(rawValue: String(parts[1])) else {
                return .stop("--seedFailure: unknown phase \"\(parts[1])\"")
            }
            phase = named
        }
        guard phase == .verified else { return .seed(error: error, phase: phase, report: nil) }
        let reportPrefix = "--seedVerifiedReport="
        guard let reportArgument = arguments.first(where: { $0.hasPrefix(reportPrefix) }) else {
            return .stop("--seedFailure: the verified phase needs --seedVerifiedReport=<name>")
        }
        let reportName = String(reportArgument.dropFirst(reportPrefix.count))
        guard let report = VerificationDebugFixtures.all[reportName] else {
            return .stop("--seedFailure: unknown report \"\(reportName)\" for the verified phase")
        }
        return .seed(error: error, phase: phase, report: report)
    }

    /// Takes the loaded workspace to the failure screen by the phase
    /// machine's own legal steps: empty → importing → failed; editing →
    /// redacting → failed; verified → exporting → failed. A step the
    /// machine refuses stops the app.
    @MainActor
    static func seedFailure(_ error: PipelineError, phase: SeedFailurePhase,
                            report: VerificationReport?, on documentState: DocumentState) {
        let steps: [DocumentState.Phase]
        switch phase {
        case .empty:
            steps = [.importing, .failed(error: error, returnPhase: .empty)]
        case .editing:
            steps = [.redacting(progress: .init(currentPage: 1, totalPages: 1, currentStep: "Seeded")),
                     .failed(error: error, returnPhase: .editing)]
        case .verified:
            guard let report else { preconditionFailure("--seedFailure: the verified phase needs a report") }
            steps = [.exporting, .failed(error: error, returnPhase: .verified(report: report))]
        }
        for step in steps {
            guard documentState.transition(to: step) else {
                preconditionFailure("--seedFailure: the phase machine has no legal step to \(step)")
            }
        }
    }

    /// `--uitestOCRSkipPage=N`: the 0-based page that goes back into the
    /// OCR skip set after every reset, so the skipped-pages banner shows
    /// after any search. Nil when the flag is absent; a value that is not
    /// a page index stops the app.
    static func uitestOCRSkipPage(for arguments: [String]) -> Int? {
        let prefix = "--uitestOCRSkipPage="
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        guard let page = Int(argument.dropFirst(prefix.count)), page >= 0 else {
            preconditionFailure("--uitestOCRSkipPage: not a page index in \"\(argument)\"")
        }
        return page
    }

    /// `--simulateCaptureAfter=<seconds>`: the whole number of seconds after
    /// launch at which the timed capture hook raises the screen-capture
    /// cover. Nil when the argument is absent, empty, not a whole number,
    /// or negative.
    static func simulatedCaptureDelay(for arguments: [String]) -> Int? {
        wholeSeconds(after: "--simulateCaptureAfter=", in: arguments)
    }

    /// `--simulateCaptureEndAfter=<seconds>`: the second after launch at
    /// which the timed capture hook lowers the cover again. Nil in the same
    /// cases as the delay, and when no delay is given or the end is not
    /// later than it.
    static func simulatedCaptureEnd(for arguments: [String]) -> Int? {
        guard let begin = simulatedCaptureDelay(for: arguments),
              let end = wholeSeconds(after: "--simulateCaptureEndAfter=", in: arguments),
              end > begin else { return nil }
        return end
    }

    /// The whole number of seconds after `prefix` in the first argument
    /// that begins with it: ASCII digits only, so a sign, a fraction or
    /// nothing at all reads as no value.
    private static func wholeSeconds(after prefix: String, in arguments: [String]) -> Int? {
        guard let argument = arguments.first(where: { $0.hasPrefix(prefix) }) else { return nil }
        let text = argument.dropFirst(prefix.count)
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }
    #endif

    var body: some Scene {
        WindowGroup {
            // Root-level ZStack peers the snapshot-privacy overlay
            // with the main scene content. Promoting to the WindowGroup
            // root (rather than nesting inside ContentView) is intended to
            // cover the full window on iPad Stage Manager and split-view.
            ZStack {
                // EULA gate — show clickwrap before any app content; the
                // host fades the gate out and the app in.
                RootGate(screen: FirstLaunchFlow.screen(
                    agreementAccepted: disclaimerAccepted)) {
                    ContentView()
                        .environment(settingsState)
                        .environment(savedRegexStore)
                        .environment(userTermsStore)
                        .environment(savedSearchStore)
                        .environment(appCoordinator)
                        .environment(screenCaptureMonitor)
                        // DEBUG launch-argument hooks (test-document load,
                        // search-sheet presentation, capture
                        // simulation). The orphan-temp sweep moved to
                        // a ZStack-level `.task` so it fires
                        // regardless of the EULA gate.
                        .task {
                            #if DEBUG
                            let launchArguments = CommandLine.arguments
                            // `--seedFailure=<case>[:<phase>]`: the failure
                            // screen, reached by the phase machine's own
                            // steps. The empty phase fails before any
                            // document; the others on the loaded one.
                            let seededFailure = Self.seedFailureHook(for: launchArguments)
                            var failsOnDocument = false
                            switch seededFailure {
                            case .absent:
                                break
                            case .stop(let reason):
                                preconditionFailure(reason)
                            case .seed(let error, let phase, let report):
                                if phase == .empty {
                                    appCoordinator.openRedact()
                                    if case .redact(let ws) = appCoordinator.activeWorkspace {
                                        Self.seedFailure(error, phase: phase, report: report,
                                                         on: ws.documentState)
                                    }
                                } else {
                                    failsOnDocument = true
                                }
                            }
                            // `--lockedDoc`: the encrypted fixture through
                            // the import entry a Files pick uses, so the
                            // password sheet comes up as it does for a
                            // person's locked PDF.
                            if launchArguments.contains("--lockedDoc") {
                                guard let url = Bundle.main.url(forResource: "uitest_locked",
                                                                withExtension: "pdf") else {
                                    preconditionFailure("--lockedDoc: uitest_locked.pdf is not in the bundle")
                                }
                                await appCoordinator.openRedactWithDocument(url: url)
                            }
                            // `--forceSnapshotOverlay`: the app-switcher
                            // placeholder, held up while the app is active.
                            if launchArguments.contains("--forceSnapshotOverlay") {
                                obscureContent = true
                            }
                            if launchArguments.contains("--loadTestDocument")
                                || Self.testImageName(for: launchArguments) != nil
                                || launchArguments.contains("--openSearchSheet")
                                || launchArguments.contains("--openSavedSearches")
                                || launchArguments.contains(where: { $0.hasPrefix("--seedVerifiedReport=") })
                                || failsOnDocument {
                                appCoordinator.openRedact()
                                if case .redact(let ws) = appCoordinator.activeWorkspace {
                                    // `--multipageDoc` swaps the single-page
                                    // sample for a bundled multi-page fixture
                                    // so a UI test runs with a real paginated
                                    // document behind the sheet;
                                    // `--linkDoc` loads the one-page link
                                    // fixture. See `fixtureArgMap`.
                                    let sampleName = Self.testDocumentName(
                                        for: launchArguments)
                                    if let imageName = Self.testImageName(for: launchArguments) {
                                        // `--loadTestImage`: one bundled synthetic
                                        // image through the image loader, the
                                        // path the out-of-process Photos picker
                                        // cannot be driven down by a UI test.
                                        await ImportService.loadTestImage(
                                            named: imageName,
                                            documentState: ws.documentState,
                                            redactionState: ws.redactionState)
                                    } else {
                                        await ImportService.loadSampleDocument(
                                            named: sampleName,
                                            documentState: ws.documentState,
                                            redactionState: ws.redactionState)
                                    }
                                    // The editor's seeds (`DebugSeedOptions`),
                                    // on any launch that loads a document:
                                    // hand boxes stored at their shares as
                                    // given, and the run's quality cap.
                                    let editorSeeds = DebugSeedOptions.parse(arguments: launchArguments)
                                    for box in editorSeeds.handBoxesAt {
                                        ws.redactionState.addRegion(
                                            RedactionRegion(id: UUID(), normalizedRect: box.rect, source: .manual),
                                            page: box.page, undoManager: nil)
                                    }
                                    if let cap = editorSeeds.runQualityCap {
                                        ws.coordinator.dpiCap = cap
                                    }
                                    if editorSeeds.pagesNotRead, let pages = ws.documentState.sourceDocument?.pageCount {
                                        DebugSeedOptions.recordRunWithRecognitionOff(pageCount: pages, in: ws.redactionState)
                                    }
                                    // `--seedVerifiedReport=<name>`: the results
                                    // screen on a forged report
                                    // (`VerificationDebugFixtures`), reached by
                                    // the phase machine's own legal steps; an
                                    // unknown name seeds nothing.
                                    if let name = launchArguments
                                        .first(where: { $0.hasPrefix("--seedVerifiedReport=") })?
                                        .split(separator: "=").last,
                                       let report = VerificationDebugFixtures.all[String(name)] {
                                        // The debug seeds (`DebugSeedOptions`),
                                        // each one fact of the results screen.
                                        // The document's own facts and the
                                        // changed box come first: the box goes
                                        // in before the seeded PDF is
                                        // registered, so it is one that PDF
                                        // does not carry and the change deletes
                                        // nothing.
                                        let seeds = DebugSeedOptions.parse(arguments: launchArguments)
                                        if let count = seeds.formValues {
                                            ws.documentState.sourceFilledFormFieldCount = count
                                        }
                                        if seeds.coveredText {
                                            DebugSeedOptions.coverFirstLine(of: ws.documentState.sourceDocument)
                                        }
                                        if seeds.boxesChanged {
                                            ws.redactionState.addRegion(
                                                DebugSeedOptions.changedBox(), page: 0, undoManager: nil)
                                        }
                                        // `--seedOutput`: a copy of the loaded
                                        // sample stands in for the redacted PDF,
                                        // so Share, its confirm and Preview are
                                        // live; the fixture's run inputs carry
                                        // the mode and the run facts.
                                        if launchArguments.contains("--seedOutput"),
                                           let source = Bundle.main.url(
                                               forResource: sampleName, withExtension: "pdf") {
                                            let copy = FileManager.default.temporaryDirectory
                                                .appendingPathComponent("seeded-output.pdf")
                                            try? FileManager.default.removeItem(at: copy)
                                            if (try? FileManager.default.copyItem(at: source, to: copy)) != nil {
                                                ws.redactionState.outputURL = copy
                                            }
                                        }
                                        if let run = VerificationDebugFixtures.runInputs(for: String(name)) {
                                            // Seeded by hand: no run, so no record.
                                            ws.redactionState.recordLastRunInputs(.init(
                                                perPageModes: run.modes, perPageFallbackReasons: run.reasons,
                                                sensitiveTerms: seeds.sensitiveTerms,
                                                appliedSearches: seeds.appliedSearches, deselection: seeds.deselection,
                                                ocrSkippedPages: run.ocrSkippedPages, degradeFailures: nil))
                                        }
                                        ws.documentState.transition(to: .redacting(progress: .init(
                                            currentPage: 1, totalPages: 1, currentStep: "Seeded")))
                                        // `--seedVerifying=<finished>`: the run
                                        // stops at its checks, the report's
                                        // first rows finished and the next one
                                        // running. A count that leaves no row
                                        // running is a wrong seed argument, and
                                        // the launch stops on it.
                                        if let finished = seeds.verifyingFinished {
                                            guard let progress = VerificationDebugFixtures.progress(
                                                for: String(name), finished: finished) else {
                                                preconditionFailure(VerificationDebugFixtures.verifyingSeedFault(
                                                    for: String(name), finished: finished))
                                            }
                                            ws.documentState.transition(to: .verifying(progress: progress))
                                        } else {
                                            ws.documentState.transition(to: .verified(report: report))
                                        }
                                    }
                                    if failsOnDocument,
                                       case .seed(let error, let phase, let report) = seededFailure {
                                        Self.seedFailure(error, phase: phase, report: report,
                                                         on: ws.documentState)
                                    }
                                    // Sim-verification hook: present the
                                    // Search & Redact sheet on the loaded test
                                    // document. Implies the document load via
                                    // the trigger condition above.
                                    if launchArguments.contains("--openSearchSheet")
                                        || launchArguments.contains("--openSavedSearches") {
                                        let seeded = SearchState()
                                        // Sim-verification hooks (read-only
                                        // MCP):
                                        // `--searchMode=<text|regex|multiTerm|piiScan>`
                                        // sets the initial mode so per-mode
                                        // surfaces (saved-regex menu, piiScan
                                        // empty state) are screenshotable
                                        // without taps.
                                        if let modeArg = launchArguments
                                            .first(where: { $0.hasPrefix("--searchMode=") })?
                                            .split(separator: "=").last,
                                           let mode = Self.searchModeArgMap[String(modeArg)] {
                                            seeded.searchModeType = mode
                                        }
                                        ws.redactionState.activeSearch = seeded
                                        // `--openSavedSearches` also
                                        // seeds one sample row so the list
                                        // screenshot shows a populated state;
                                        // the sheet itself presents from
                                        // SearchAndRedactSheet.onAppear.
                                        if launchArguments.contains("--openSavedSearches"),
                                           savedSearchStore.savedSearches.isEmpty {
                                            savedSearchStore.add(SavedSearch(
                                                name: "Sample: Scan",
                                                mode: .piiScan,
                                                enabledPIICategories: [.ssn, .ein, .routingNumber]
                                            ))
                                        }
                                    }
                                }
                            }
                            // Sim-verification hook: drive the screen-capture
                            // monitor's DEBUG seam at launch. UIScreen.isCaptured
                            // cannot be forced on the simulator from outside the
                            // process, and this machine's MCP UI is read-only
                            // (no taps) — the launch arg is the sanctioned route.
                            if launchArguments.contains("--simulateCapture") {
                                screenCaptureMonitor._setForTesting(
                                    isCaptured: true, isMirroring: false
                                )
                            }
                            // The timed capture hook: raise the cover a set
                            // number of seconds after launch and, if an end
                            // is given, lower it again, so a test can fill a
                            // screen first and see what the cover does to it.
                            // Its own task: a sleep in this `.task` would end
                            // at once if the task were cancelled.
                            if let begin = Self.simulatedCaptureDelay(for: launchArguments) {
                                let end = Self.simulatedCaptureEnd(for: launchArguments)
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(begin))
                                    screenCaptureMonitor._setForTesting(isCaptured: true, isMirroring: false)
                                    guard let end else { return }
                                    try? await Task.sleep(for: .seconds(end - begin))
                                    screenCaptureMonitor._setForTesting(isCaptured: false, isMirroring: false)
                                }
                            }
                            #endif
                        }
                }

                // Branded placeholder rendered above all content
                // when the scene is inactive or backgrounded.
                if obscureContent {
                    SnapshotPrivacyOverlay()
                }
            }
            // Clean orphaned temp files from prior
            // sessions on every launch. Attached to the ZStack (which wraps
            // BOTH the EULA gate and ContentView) so the sweep fires
            // regardless of `disclaimerAccepted` — a crash during a session
            // before EULA acceptance (or a EULA-version bump) previously left
            // orphans unswept until the user accepted. Detached `.utility`
            // task so it does not block MainActor at launch. The open
            // document's session directory is handed in and left in place.
            .task {
                let live = appCoordinator.liveTempDirectories
                Task.detached(priority: .utility) {
                    cleanOrphanedTempFiles(excluding: live)
                }
            }
            // Drive `obscureContent` (and the orphan sweep, below) from
            // scene-phase transitions at
            // the root so the overlay is in the view hierarchy before the
            // system takes its snapshot. The obscure path is synchronous
            // (`withAnimation(.none)`) — animating it would let
            // the snapshot land mid-fade. The reveal path keeps the prior
            // 0.15s ease-in for visual polish on return-to-foreground.
            .onChange(of: scenePhase) { _, newPhase in
                switch SnapshotPrivacyPolicy.action(for: newPhase) {
                case .obscureSynchronously:
                    withAnimation(.none) { obscureContent = true }
                    privacyWindow.show()
                case .revealAnimated:
                    withAnimation(.easeIn(duration: 0.15)) { obscureContent = false }
                    privacyWindow.hide()
                case .none:
                    break
                }
                #if DEBUG
                // `--forceSnapshotOverlay` keeps the placeholder up across
                // a return to the foreground.
                if newPhase == .active, CommandLine.arguments.contains("--forceSnapshotOverlay") {
                    obscureContent = true
                }
                #endif
                // Re-run the orphaned-temp-file sweep on every return
                // to the foreground. The launch `.task` above covers a
                // fresh process; a process that stays resident across many
                // foreground/background cycles would otherwise never sweep
                // again. The sweep is idempotent and TTL-bounded, so each
                // extra run costs one directory listing.
                // The open document's session directory is excluded: a
                // session left open past the one-hour TTL keeps its files.
                if LaunchHygienePolicy.shouldSweepOrphans(on: newPhase) {
                    let live = appCoordinator.liveTempDirectories
                    Task.detached(priority: .utility) {
                        cleanOrphanedTempFiles(excluding: live)
                    }
                }
            }
            // Apply the user's appearance
            // preference at the WindowGroup root. `.system` resolves to
            // `nil` so the OS-level Light/Dark setting is honored.
            .preferredColorScheme(settingsState.appearancePreference.colorScheme)
            // Ambient brand tint at the root. The AccentColor colorset
            // (same pair, lockstep-tested) is not adopted as the global tint
            // by the iOS 26.4 simulator runtime, so SwiftUI ambient color is
            // pinned here; the colorset still themes system-presented chrome
            // wherever the OS honors it.
            .tint(ResectaTokens.BrandTeal.tint)
        }
    }
}

/// The root swap between the first-launch gate and the app, with the fade
/// between them: the gate fades out, then the app fades in after it is
/// gone, so two marks never show together; under Reduce Motion one plain
/// cross-fade. Hosted as a view so it reads the environment.
private struct RootGate<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let screen: FirstLaunchFlow.Screen
    @ViewBuilder let content: () -> Content

    var body: some View {
        Group {
            switch screen {
            case .app:
                content()
                    .transition(.asymmetric(insertion: fadeInAfterRemoval, removal: .opacity))
            case .agreement:
                EULAGateView()
                    .transition(.asymmetric(
                        insertion: .opacity,
                        removal: fadeOut))
            }
        }
        .animation(ResectaTokens.Anim.resolved(.easeInOut(duration: 0.3), reduceMotion: reduceMotion), value: screen)
    }

    /// Each incoming screen's fade waits out the outgoing one's removal;
    /// under Reduce Motion both legs resolve to one 0.2-s fade and run
    /// together.
    private var fadeInAfterRemoval: AnyTransition {
        let delay: Double = reduceMotion ? 0 : 0.12
        return .opacity.animation(
            ResectaTokens.Anim.resolved(.easeOut(duration: 0.18), reduceMotion: reduceMotion)?.delay(delay))
    }

    private var fadeOut: AnyTransition {
        .opacity.animation(
            ResectaTokens.Anim.resolved(.easeIn(duration: 0.12), reduceMotion: reduceMotion))
    }
}
