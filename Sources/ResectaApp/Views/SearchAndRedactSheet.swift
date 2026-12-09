import SwiftUI
import UIKit
import PDFKit
import RedactionEngine

// Modal sheet for search-and-redact workflow.
// Follows Safari "Find on Page" pattern adapted for redaction.
//
// Hub view. The toolbar, results list, and footer live in dedicated files
// under `Sources/ResectaApp/Views/Search/`:
// `SearchToolbarSection.swift`, `SearchResultsSection.swift`,
// `SearchFooterSection.swift`, and the Mode picker in `SearchModeContainer.swift`.
// Additional features should land in a new section file under that
// directory, not inline — the audit-lint hook enforces a 1500 LOC cap on
// this hub and a 700 LOC cap on each new file.

struct SearchAndRedactSheet: View {
    @Bindable var searchState: SearchState
    /// Binding to parent's detent for auto-minimize on result navigation.
    @Binding var selectedDetent: PresentationDetent
    // Visibility note: the @Environment / @State properties below that
    // dropped the `private` modifier are read or written by the
    // `SearchAndRedactSheet+Trigger.swift` and
    // `+AuditExport.swift` extensions. Cross-file
    // extensions cannot see `private`/`fileprivate` members; `internal`
    // (the default) is the smallest visibility that compiles.
    @Environment(RedactionState.self) var redactionState
    @Environment(DocumentState.self) var documentState
    @Environment(ToastQueueManager.self) var toastManager
    /// This sheet's message layer, set by its presenter's `.messageLayer`:
    /// the warnings a run raises belong to it, whatever sheet is in front.
    @Environment(\.messageLayerID) var messageLayerID
    @Environment(SettingsState.self) var settingsState
    @Environment(UserTermsStore.self) var userTermsStore
    @Environment(SavedRegexStore.self) var savedRegexStore
    /// Saved-searches recall.
    @Environment(SavedSearchStore.self) var savedSearchStore
    /// Audit-leak fix: `+AuditExport.swift` threads
    /// `pipelineCoordinator.tempExportDirectory` (the hardened
    /// session directory) into `MatchExportService.share`.
    @Environment(PipelineCoordinator.self) var pipelineCoordinator
    /// Read ONCE at sheet level (a stable container view) and
    /// passed down as a value — the let-injection pattern from the toast
    /// dismiss-crash fix (37b56c9); never an @Environment read inside a
    /// view that re-lays-out during sheet dismissal.
    @Environment(ScreenCaptureMonitor.self) var captureMonitor
    @Environment(\.undoManager) var undoManager
    /// Suppression gate for the grabber pulse —
    /// Reduce Motion replaces the pulse with no animation rather than
    /// the `Anim.resolved` fade since the pulse is a one-shot affordance
    /// hint, not a state-change cue. See `CompactFloatDetent.shouldPulseGrabber`.
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    /// Measured on-sim: the compact handle hides the result counter
    /// from the XXXL Dynamic Type size up and lays the row out as a
    /// plain HStack at accessibility sizes so the title never
    /// collides with the trailing cluster. Read by the `+CompactApply`
    /// extension too (the hug for the toast clearance).
    @Environment(\.dynamicTypeSize) var dynamicTypeSize
    /// The bottom-chrome model reads the size class beside the editor's
    /// own read (`ParkedChromeLayout`); the toast clearance is derived
    /// from it here on detent changes.
    @Environment(\.horizontalSizeClass) var horizontalSizeClass
    @State var searchDebounceTask: Task<Void, Never>?
    // The prior `applyResultMessage`
    // state field drove an `.alert("Redaction Applied", ...)` that blocked
    // the sheet on every successful apply. Both apply paths now route
    // through `toastManager.enqueue` for a non-modal success toast; the
    // alert and its backing state are removed.
    /// In-flight gate for the async search-origin apply call. Set true
    /// at the start of every apply (toolbar Apply or Return-key)
    /// and cleared in a `defer` — disables the Return shortcut Button
    /// so a held key doesn't queue an apply per repeat tick.
    /// Internal (not private): the apply handlers live in the
    /// `+Trigger` extension file.
    @State var isApplying = false
    // Conditional dismiss: while the session holds selected matches no
    // live region covers (`DocumentState.hasUnappliedSelections`, read
    // from the rows, not from who ticked them), Dismiss routes through a
    // confirmation dialog; otherwise it closes in one tap. See
    // `SearchAndRedactSheet+DiscardUndo.swift` for the selection helpers
    // and the dismissal message (untouched path only — the dialog
    // already names the drop on the other).
    // Visibility: read/written by the sheetHeaderChrome builder in
    // `SearchSheetHeaderSection.swift` (cross-file extension — the
    // established +Trigger pattern; internal is the smallest
    // visibility that compiles).
    @State var showDismissConfirmation = false
    @State private var footerHeight: CGFloat = 0  // the toast host sits above the footer
    /// The height of the list and footer together: at the accessibility
    /// text sizes the top area is held to a third of it.
    @State private var resultsAreaHeight: CGFloat = 0
    /// The height of the result chevrons' own row, below the scrolling
    /// part of the top area at the accessibility text sizes.
    @State private var resultNavRowHeight: CGFloat = 0
    /// The term added last, whose chip the scrolling top area keeps in
    /// view while the sheet settles: its search runs, the keyboard goes,
    /// and the area changes height. Cleared when a term is removed, and
    /// after the scroll that follows its search's end.
    @State private var chipKeptInView: String?
    /// The top area's own height, drawn whole: at the accessibility text
    /// sizes its scroll view is this tall, up to the cap, and scrolls only
    /// past it.
    @State private var topAreaContentHeight: CGFloat = 0
    /// The pinned Dismiss row's height, above the scrolling part of the
    /// top area at the accessibility text sizes.
    @State private var pinnedDismissRowHeight: CGFloat = 0
    @State var duplicateTermMessage: String?
    @FocusState var isSearchFieldFocused: Bool

    /// Whether a debug launch hook opens the sheet with the field's focus
    /// off: the saved-searches list, and a seeded query run at once. Read
    /// in the one place the open sets the focus. Never in a release build.
    private var launchHookDropsFocus: Bool {
        #if DEBUG
        let arguments = CommandLine.arguments
        return arguments.contains("--openSavedSearches")
            || (arguments.contains { $0.hasPrefix("--searchQuery=") } && searchState.searchModeType != .piiScan)
        #else
        return false
        #endif
    }

    // `appliedResultIDs` lives on `SearchState`. View-side reads/writes go
    // through `searchState.appliedResultIDs`; cleared symmetrically by
    // `SearchState.clear()` and `clearResults()`.
    @State var searcher = DocumentSearcher()

    /// Single sheet-presentation slot. The cases of
    /// `SearchModal` cover what was previously four overlapping modifiers
    /// plus the per-row rationale sheet on `SearchResultRow`. Setting
    /// `activeModal = .X` then `.Y` lets SwiftUI run one dismiss-and-
    /// present cycle instead of stacking presentations on the hosting
    /// `UIViewController`. Cross-file extensions write to this — keep
    /// non-`private`.
    @State var activeModal: SearchModal?

    /// Per-sheet-session pulse gate.
    /// Resets to `false` on `.onDisappear` so the next sheet session
    /// re-enables the pulse. The flag flips to `true` immediately when
    /// the first compact-drop fires, so subsequent compact-drops in the
    /// same session don't re-pulse. Predicate lives on
    /// `CompactFloatDetent.shouldPulseGrabber(...)` for testability.
    @State var hasPulsedGrabberThisSession: Bool = false

    /// "Save current..." (saved-regex menu) naming prompt state.
    /// The alert lives at this sheet's root — the attachment that stays
    /// presentable after the triggering Menu dismisses; the menu-side
    /// half of the fix (item ordering) is documented on
    /// `SearchToolbarSection.onRequestSaveCurrentRegex`.
    @State var showSavedRegexSavePrompt = false
    @State var savedRegexSaveLabel: String = ""
    @State var savedRegexSaveError: String?

    /// Scale binding the custom grabber capsule animates against.
    /// `withAnimation(ResectaTokens.Anim.attentionPulse) { ... = 1.4 }`
    /// produces a single up-and-back oscillation; the deferred reset
    /// settles the value back to 1.0 after the pulse cycle so the
    /// scaleEffect doesn't drift if the animation visual+state diverge.
    @State var grabberPulseScale: CGFloat = 1.0

    /// Full-chrome composition (medium / large detents). The
    /// presentation-level modifier chain (single modal slot, onChange
    /// handlers, sheet-local toast host, shield) lives on `body`'s
    /// shared container so BOTH compositions keep it.
    private var fullSheetContent: some View {
        // The NavigationStack wrapper is retired: the sheet's fixed
        // chrome rides the active List's top safe-area insets instead
        // of stacking above it as VStack siblings. On-device
        // measurement corrected the original assumption:
        // UISheetPresentationController's `.automatic` cooperation
        // binds only to a scroll view whose top edge sits at/near the
        // sheet's content top (~40 pt tolerance on this device
        // class) — the chrome's SPECIES never mattered, its HEIGHT
        // did. Chrome stacked as siblings pushed the List past that
        // threshold, so every sibling composition was dead. With the
        // chrome in `.safeAreaInset(edge: .top)` layers the List's
        // UIKit frame binds at the sheet top and one-swipe
        // scroll↔detent cooperation is native (measured: listY 415→62
        // cooperative expand with the full chrome load in the inset).
        Group {
            VStack(spacing: 0) {
                SearchResultsSection(
                    searchState: searchState,
                    selectedDetent: $selectedDetent,
                    onRequestWhy: presentReverseRationale,
                    onApplyShortcut: applyFromKeyboardShortcut,
                    applyShortcutEnabled: applyShortcutEnabled,
                    onRequestShowRationale: { rowID in
                        activeModal = .rowRationale(rowID: rowID)
                    },
                    onTriggerSearch: triggerSearch,
                    onFocusWalk: focusWalk(on:parking:),
                    degradedLine: noticeDegradedLine,
                    onShowNoticeDetails: { activeModal = .noticeDetails },
                    onAnnounce: { toastManager.announce($0) }
                )
                .safeAreaInset(edge: .top, spacing: 0) {
                    // The Search interface's whole fixed chrome
                    // joins the header in ONE inset stack — the
                    // search bar, toolbar, and separator must not
                    // re-offset the results list's frame (the same
                    // safe-area threshold noted above).
                    topArea
                }

                if searchState.filteredCount > 0 {
                    SearchFooterSection(
                        searchState: searchState,
                    )
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { footerHeight = $0 }
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultsAreaHeight = $0 }
        }
        // Conditional dismiss confirmation. Copy is a mechanism description —
        // names what the action does without an outcome promise.
        // Attached to the content Group (not the outer modifier chain)
        // to stay inside the type-checker budget beside the
        // audit-export dialog.
        .onKeyPress(.escape) {
            requestDismiss()
            return .handled
        }
        .holdsMessages(toastManager, while: showDismissConfirmation)
        .alert(Self.dismissTitle, isPresented: $showDismissConfirmation) {
            Button("Discard", role: .destructive) {
                performDismiss(afterConfirmation: true)
            }
            .accessibilityIdentifier("searchDismissConfirmButton")
            Button("Cancel", role: .cancel) { }
        } message: {
            Text(Self.dismissMessage)
        }
    }

    /// The fixed top area: header, search bar, toolbar. At the
    /// accessibility text sizes it is held to a third of the results
    /// area and scrolls inside itself when it is taller, so the list
    /// keeps rows in view at every detent; below those sizes it is
    /// drawn whole, as always. When it scrolls, a term just added brings
    /// its chip into view, and keeps it there as its search ends and the
    /// area changes height, until another term is added or one removed.
    ///
    /// One copy of the area at every height: its scroll view is as tall as
    /// the area drawn whole, up to the cap, and does not scroll while the
    /// area fits. Its bounce goes by size, so while the area fits its pan
    /// declines a vertical drag and the sheet takes it, as on the chip
    /// row; `scrollDisabled` would pass down and turn the chip row's own
    /// scroll view off with it. Before the area is first measured the
    /// frame is the cap. Two copies (one plain, one scrolling, the one that fits
    /// shown) would swap as the area crosses the cap, and the swap drops
    /// what the copy on screen held: Options left open, the focused field,
    /// and the chip just added kept in view.
    ///
    /// Dismiss stands above the scrolling part, never in it. A button in a
    /// scroll view in the sheet still fires at the end of a pull of the
    /// sheet that began on it or at its edge, and the grabber sits just
    /// above Dismiss: a pull by the grabber would close the sheet. The
    /// title, Apply and the pages line scroll with the rest: the header
    /// drawn whole is as tall as the cap at these sizes, or taller, and
    /// pinned whole it left the scrolling part no room. The scrolling part
    /// gives up the Dismiss row's height, so the area is still held to the
    /// cap.
    ///
    /// In the scrolling part the search field comes first, then the
    /// title, Apply and the pages line, then the toolbar. With the title
    /// and Apply above it, the field sat below more than the part's whole
    /// height at the largest size, and one swipe did not bring it into
    /// view. Below these sizes the top area keeps the header above the
    /// field.
    ///
    /// While the area is held to the cap the result chevrons are not in
    /// the search bar: they stand in a row of their own below the
    /// scrolling part, so Previous and Next are tapped without a scroll.
    /// The scrolling part gives up that row's height, so the area with the
    /// row is still held to the cap and the list keeps its rows.
    var resultNavBelowTopArea: Bool {
        dynamicTypeSize.isAccessibilitySize && resultsAreaHeight > 0
    }

    @ViewBuilder private var topArea: some View {
        if resultNavBelowTopArea {
            let navRow = showsResultNavCluster ? resultNavRowHeight : 0
            // The heights read back here are kept in whole points, rounded
            // up. Kept as measured, the pinned row's height changed in its
            // last bits on every pass once the cap rose above 0, each change
            // drew the area again, and the main thread never went idle.
            // Rounding up only lowers the cap, by under a point.
            let cap = max(resultsAreaHeight / 3 - navRow - pinnedDismissRowHeight, 0)
            VStack(spacing: 0) {
                sheetHeaderChrome(.dismiss)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { pinnedDismissRowHeight = $0.rounded(.up) }
                ScrollViewReader { proxy in
                    ScrollView(.vertical) {
                        VStack(spacing: 0) {
                            searchBar
                            sheetHeaderChrome(.titleAndApply)
                            topAreaToolbar
                        }
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { topAreaContentHeight = $0.rounded(.up) }
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .accessibilityIdentifier("searchTopArea")
                    .onChange(of: searchState.searchTerms) { old, new in
                        chipKeptInView = new.last(where: { !old.contains($0) })
                        showChipKeptInView(proxy)
                    }
                    .onChange(of: searchState.isSearching) { wasSearching, isSearching in
                        showChipKeptInView(proxy)
                        // Kept once: after the scroll that follows its search's
                        // end, the area is the user's to scroll. Kept on, every
                        // later search or height change pulled the area back to
                        // the chip and undid the user's drag toward the field.
                        if wasSearching && !isSearching { chipKeptInView = nil }
                    }
                    .onChange(of: resultsAreaHeight) { showChipKeptInView(proxy) }
                    .onChange(of: topAreaContentHeight) { showChipKeptInView(proxy) }
                }
                .frame(height: topAreaContentHeight > 0 ? min(topAreaContentHeight, cap) : cap)
                if showsResultNavCluster {
                    HStack(spacing: 0) {
                        Spacer(minLength: 0)
                        resultNavigationControls
                    }
                    .padding(.horizontal, ResectaTokens.Spacing.md)
                    .padding(.vertical, ResectaTokens.Spacing.sm)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { resultNavRowHeight = $0.rounded(.up) }
                }
            }
            .background(.background)
        } else {
            topAreaStack
        }
    }

    private func showChipKeptInView(_ proxy: ScrollViewProxy) {
        guard let term = chipKeptInView, searchState.searchTerms.contains(term) else { return }
        proxy.scrollTo(SearchToolbarSection.chipScrollID(term), anchor: .bottom)
    }

    private var topAreaStack: some View {
        VStack(spacing: 0) {
            sheetHeaderChrome
            topAreaBelowHeader
        }
        .background(.background)
    }

    /// The top area under its header row: the search bar and the toolbar.
    private var topAreaBelowHeader: some View {
        VStack(spacing: 0) {
            searchBar
            topAreaToolbar
        }
    }

    /// The toolbar under the search bar, and the line that closes the
    /// top area.
    private var topAreaToolbar: some View {
        VStack(spacing: 0) {
            SearchToolbarSection(
                searchState: searchState,
                duplicateTermMessage: $duplicateTermMessage,
                onTriggerSearch: triggerSearch,
                onRequestSaveCurrentRegex: {
                    savedRegexSaveLabel = ""
                    savedRegexSaveError = nil
                    showSavedRegexSavePrompt = true
                }
            )
            Divider()
        }
    }

    var body: some View {
        // Compact composition branch: at the compact detent the sheet
        // renders ONLY the glanceable handle (`compactFloatStrip`) —
        // the interface title, the result-nav cluster (‹ › + k/N) so
        // the result walk continues while the sheet is parked, and the
        // per-item Apply that marks just the current match. Every OTHER
        // control lives at medium/large, and the canvas owns
        // interaction below the sheet. The full chrome returns at
        // medium+.
        Group {
            if selectedDetent == .compactFloat {
                compactFloatStrip
            } else {
                fullSheetContent
            }
        }
        // Custom grabber capsule lives in the top safe-area
        // inset so it sits above the navigation bar — the natural
        // grabber position. The system `.presentationDragIndicator` is
        // hidden on the call site (`DocumentEditorView`) so the user
        // sees only this one. Drag still works via the system gesture
        // on the sheet's top area; this capsule is purely visual.
        .safeAreaInset(edge: .top, spacing: 0) {
            grabberCapsule
        }
        // Both apply paths (toolbar Apply and keyboard-shortcut
        // Apply) enqueue a success toast via `toastManager` so the
        // search sheet stays interactive after every apply — no
        // blocking alert, no confirmation dialog.
        // One `.sheet(item:)` replaces the prior pair of
        // `.sheet`s and the per-row rationale sheet on
        // `SearchResultRow` — a single presentation slot on the
        // hosting view controller.
        .sheet(item: $activeModal) { modal in
            switch modal {
            case .rationale(let request):
                ReverseRationalePopover(request: request, captureMonitor: captureMonitor)
                    .environment(settingsState)
                    .environment(userTermsStore)
                    .messageHost(toastManager, place: .otherSheet)
                    .messageLayer(toastManager, role: .draws)
            case .rowRationale(let rowID):
                rowRationaleSheet(rowID: rowID)
                    .messageHost(toastManager, place: .otherSheet)
                    .messageLayer(toastManager, role: .draws)
            case .noticeDetails:
                noticeDetailsSheet.messageHost(toastManager, place: .otherSheet).messageLayer(toastManager, role: .draws)
            case .savedSearches:
                // Store re-injected (sheet content does not
                // inherit the presenting hierarchy's environment) and the
                // capture monitor passed as a let per 37b56c9.
                SavedSearchListSheet(
                    searchState: searchState,
                    captureMonitor: captureMonitor,
                    toastManager: toastManager,
                    onRecall: { saved in
                        recallSavedSearch(saved)
                    }
                )
                .environment(savedSearchStore)
                .messageLayer(toastManager, role: .draws)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        // "Save current..." (saved-regex menu) naming prompt.
        // Root-attached — see `showSavedRegexSavePrompt`. Sentinel-validates via
        // `RegexSentinelCheck.validate(_:)`, then commits through
        // `savedRegexStore.add(label:pattern:)`; on success a toast
        // names where the saved pattern is managed.
        .holdsMessages(toastManager, while: showSavedRegexSavePrompt)
        .alert(Self.saveCurrentRegexAlertTitle, isPresented: $showSavedRegexSavePrompt) {
            TextField("Label", text: $savedRegexSaveLabel)
                .textInputAutocapitalization(.words)
                .autocorrectionDisabled(true)
                .writingToolsBehavior(.disabled)
            Button("Save") {
                Task { await saveCurrentRegex() }
            }
            .disabled(savedRegexSaveLabel.trimmingCharacters(in: .whitespaces).isEmpty)
            Button("Cancel", role: .cancel) {
                savedRegexSaveLabel = ""
                savedRegexSaveError = nil
            }
        } message: {
            if let savedRegexSaveError {
                Text(savedRegexSaveError)
            } else {
                Text("The current pattern will be saved under this label.")
            }
        }
        .onAppear {
            // No auto-focus at the compact detent (sticky-detent
            // reopen): the raised keyboard would cover the very
            // document the float exists to expose. Set once, here: on
            // iOS 27 a second write in this same pass, turning the focus
            // off, left the field focused and the keyboard up.
            isSearchFieldFocused = selectedDetent != .compactFloat && !launchHookDropsFocus
            // Both toast hosts clear the sheet from its first frame, not
            // only after a detent change (a sticky compact reopen).
            toastManager.bottomClearance = toastBottomClearance(sheetPresented: true)
            // One-tap contract: the Scan button or the stop's Search These
            // Pages armed a one-shot before presenting. Consume it exactly once
            // here — this is the sole trigger for the auto-run.
            // Overlapping `triggerSearch()` callers additionally
            // coalesce through the single-flight gate
            // (`beginTriggerSetup`), so a second same-turn trigger site
            // re-runs once instead of racing; the single consume stays
            // the first line of defense.
            if searchState.consumeAutoRun() {
                triggerSearch()
            }
            #if DEBUG
            // Sim-verification hook (read-only MCP — no taps): present
            // the saved-searches list on launch. The arg implies
            // --openSearchSheet at the app root, which mounts this sheet.
            // Focus is off (`launchHookDropsFocus`) so the
            // keyboard does not cover the presented list in screenshots.
            if CommandLine.arguments.contains("--openSavedSearches") {
                activeModal = .savedSearches
            }
            // Sim-verification hook: seed a query and run it, so
            // the results-arrival layout states are reachable on the
            // sim drive even when the AX automation server is
            // unavailable.
            if let queryArg = CommandLine.arguments
                .first(where: { $0.hasPrefix("--searchQuery=") })?
                .split(separator: "=").last,
               searchState.searchModeType != .piiScan {
                // Focus is off (`launchHookDropsFocus`).
                searchState.queryText = String(queryArg)
                triggerSearch()
            }
            // Sim-verification hook: FBSimulator HID cannot
            // synthesize drag gestures, so detent-dependent layout
            // states are unreachable on the MCP sim drive without a
            // programmatic detent. `--searchDetent=<compact|medium|large>`
            // seeds the parent's detent selection binding on appear.
            if let detentArg = CommandLine.arguments
                .first(where: { $0.hasPrefix("--searchDetent=") })?
                .split(separator: "=").last {
                switch detentArg {
                case "compact": selectedDetent = .compactFloat
                case "medium": selectedDetent = .medium
                case "large": selectedDetent = .large
                default: break
                }
            }
            #endif
        }
        .onDisappear {
            // The host clears the page bar alone, unless the cover took the content.
            toastManager.bottomClearance = toastBottomClearance(sheetPresented: captureMonitor.isShielded)
            // Cancel the in-flight debounce task on sheet dismissal: a
            // debounce sleep started just before `.onDisappear` would
            // otherwise resolve into a wasted scan.
            searchDebounceTask?.cancel()
            searchDebounceTask = nil
            // A session parked for the Home close dialog, or covered by the
            // capture cover, keeps its work; everything else tears down.
            guard Self.contentLeavingTearsDown(parked: searchState.parkedForHomeClose, covered: captureMonitor.isShielded) else { return }
            searchState.cancelSearchWithoutAwait()
            searchState.clearLivePreview()
            searchState.clear()
            // Reset the per-sheet-session pulse flag
            // so the next sheet session re-enables the first-compact
            // pulse. @State resets automatically on view destruction;
            // the explicit reset is defensive against future refactors
            // that might switch to @SceneStorage by accident.
            hasPulsedGrabberThisSession = false
            grabberPulseScale = 1.0
        }
        // Resolve live-preview NSRanges → normalized rects whenever a
        // new preview snapshot arrives. Only the visible page's ranges are
        // populated by the engine, so we resolve against the visible page.
        .onChange(of: searchState.livePreview) { _, _ in resolveAndPublishLivePreviewRects() }
        // …and again when a search's ink fit lands (a hidden layer over a page image), so the highlight sits on Apply's box.
        .onReceive(NotificationCenter.default.publisher(for: DocumentSearcher.inkFitDidUpdate)) { _ in resolveAndPublishLivePreviewRects() }
        // Page change refreshes preview rects (visible page changed).
        .onChange(of: documentState.currentPageIndex) { _, _ in
            // Page change invalidates current rects; if the new page has no
            // engine-reported matches we publish empty rects via resolve.
            resolveAndPublishLivePreviewRects()
            // Re-run live preview because `currentPageMatches` is keyed to
            // the old visible page — the new page needs fresh ranges.
            scheduleLivePreviewIfApplicable()
        }
        // Scope change re-runs the preview pass with new totals.
        .onChange(of: searchState.navigationScope) { _, _ in
            scheduleLivePreviewIfApplicable()
        }
        // Notify when results are truncated.
        .onChange(of: searchState.resultsAtCap) { _, atCap in
            if atCap {
                toastManager.post(.searchResultsTruncated, runLayer: messageLayerID)
            }
        }
        // Mode switch cleanup: clear stale results and mode-specific state.
        // The steps come from the one table (`modeSwitchPlan`, pinned by
        // `ModeSwitchPlanTests`) and are applied here, in order, inside
        // this same single handler. User-initiated transitions clear;
        // programmatic transitions (e.g. saved-search recall) set
        // `searchState.isProgrammaticModeChange = true` briefly to
        // preserve applied markers + filter chips. Today every transition
        // is user-initiated, so the clearing steps are always planned.
        .onChange(of: searchState.searchModeType) { oldMode, newMode in
            let isProgrammatic = searchState.isProgrammaticModeChange
            let plan = Self.modeSwitchPlan(
                from: oldMode, to: newMode, programmatic: isProgrammatic)
            // Snapshot BEFORE the plan's clear so the undo toast can
            // restore the session (reset-after-check ordering). The
            // unapplied count is likewise read against the LIVE results.
            let snapshot = Self.modeSwitchSnapshot(
                of: searchState, previousMode: plan.previousMode)
            Self.applyModeSwitchSteps(
                plan,
                to: searchState,
                toastManager: toastManager,
                redactionState: redactionState, documentState: documentState,
                snapshot: snapshot,
                isProgrammatic: isProgrammatic,
                unappliedCount: Self.unappliedMatchCount(in: searchState),
                scheduleLivePreview: scheduleLivePreviewIfApplicable
            )
        }
        // The applied and covered markers are derived from the live
        // regions (`refreshSearchMarkers(on:)`) whenever the regions or the
        // results change, so they are never wiped by an unrelated edit.
        .onChange(of: redactionState.regionVersion, initial: true) { _, _ in
            redactionState.refreshSearchMarkers(on: searchState)
        }
        .onChange(of: searchState.results.count) { _, _ in
            redactionState.refreshSearchMarkers(on: searchState)
        }
        // At the medium detent the fixed chrome above the results list
        // consumes nearly the full sheet height, so arriving results
        // rendered below the fold with the first row clipped at the
        // footer. Raise the detent to large when results arrive while
        // the sheet sits at medium — a small behavior nudge. Never
        // fires from compactFloat (the canvas stays interactive behind
        // the sheet by design) and never re-fires while results merely
        // change, only on the empty → non-empty transition. Predicate
        // is static for unit-testability.
        .onChange(of: searchState.results.isEmpty) { wasEmpty, isEmpty in
            if Self.shouldRaiseDetentForArrivedResults(
                wasEmpty: wasEmpty,
                isEmpty: isEmpty,
                currentDetent: selectedDetent
            ) {
                selectedDetent = .large
            }
        }
        // Fire the one-shot grabber pulse on the FIRST detent
        // transition to compact within this sheet session per
        // `CompactFloatDetent.shouldPulseGrabber(...)`. Reduce Motion
        // and the per-session flag both gate the pulse at the
        // predicate seam so the call site stays declarative.
        .onChange(of: selectedDetent, initial: false) { (_: PresentationDetent, newDetent: PresentationDetent) in
            handleDetentChangeForPulse(newDetent: newDetent)
            // Dropping to compact releases field focus so the
            // keyboard never sits over the exposed document.
            if newDetent == .compactFloat {
                isSearchFieldFocused = false
            }
            // Both toast hosts clear the parked float + the page bar.
            toastManager.bottomClearance = toastBottomClearance(sheetPresented: true)
        }
        // Search's brief messages are drawn in the sheet, 12 above its
        // footer, inside its capture cover. At the compact float this layer
        // yields and the editor's host draws them above the strip.
        .messageHost(toastManager, place: .sheetFooter(lift: Self.sheetToastLift(
            clearance: toastManager.bottomClearance, footerHeight: footerHeight,
            footerShown: searchState.filteredCount > 0)), yields: selectedDetent == .compactFloat)
        // This sheet presents modally ABOVE the
        // editor's shield swap, so it needs its own. Outermost modifier so
        // the entire sheet (toolbar, results, footer) swaps for the shield.
        .shieldedSheetContent(monitor: captureMonitor)
    }

    // The compact detent's composition (`compactFloatStrip`, the title)
    // lives in `Search/SearchAndRedactSheet+CompactStrip.swift`
    // (the M-6 hub cap).

    // MARK: - Search Trigger

}
