import SwiftUI
import SafariServices
import RedactionEngine

// Settings screen. SwiftUI Form gets Liquid Glass styling on iOS 26.
// Mechanism-description language only — no outcome-promise phrasing.

struct SettingsView: View {
    // VoiceOver hint strings are exposed as `static`
    // constants so the contract can be pinned by unit tests without
    // rendering the form.
    /// What every export is: the line under the Processing header.
    static let secureModeDescription = "Produces image-only output with all text removed, so the PDF has no text to search or copy. A court or regulator that requires searchable PDFs may refuse an image-only PDF."
    /// The banner shown while a run is in progress: its title and body.
    static let runInProgressTitle = "Redaction in progress"
    static let runInProgressBody = "A redaction is running. Changes apply to the next one."
    static let paranoidModeFooter = "Paranoid Mode always runs the checks."
    static let fillColorAccessibilityHint = "Color used to fill redacted regions in the output."
    static let verifyToggleDefaultHint = "When enabled, the app runs verification checks before you can export"
    static let verifyToggleParanoidLockedHint = "Locked on because Paranoid Mode is enabled."

    /// Routes the Verify Before Export toggle hint between the default
    /// mechanism description and the paranoid-locked variant. Exposed
    /// as `static` so the conditional can be unit-tested without
    /// rendering the toggle.

    static func verifyToggleHint(paranoidMode: Bool) -> String {
        paranoidMode ? verifyToggleParanoidLockedHint : verifyToggleDefaultHint
    }

    @Environment(SettingsState.self) private var settingsState
    // DocumentState may be absent (e.g., from HomeView before any
    // document is loaded). When nil the banner never renders, matching the
    // "no pipeline can be in flight without a document" contract.
    @Environment(DocumentState.self) private var documentState: DocumentState?
    @Environment(\.dismiss) private var dismiss
    @Environment(ToastQueueManager.self) private var toastManager
    /// Read once here and passed to the two list pages, which carry the
    /// capture cover; this page itself is not covered.
    @Environment(ScreenCaptureMonitor.self) private var captureMonitor

    @State private var safariURL: URL?
    /// The in-app Acknowledgements sheet (the bundled NOTICE).
    @State private var presentedLegalDocument: LegalDocument?
    // Destructive-action confirmation symmetry. The
    // Reset-to-Defaults button is wired through a `.confirmationDialog`
    // so a stray tap doesn't wipe user preferences. Custom Terms and
    // Saved Regexes are persisted by separate stores and are not
    // affected by `resetToDefaults()`; the dialog copy names that so
    // the user knows what is and isn't in scope.
    @State private var showResetConfirmation = false

    /// True while a pipeline run is mid-flight. The companion
    /// settings snapshot in `PipelineCoordinator` already locks the run's
    /// behavior to the entry-time settings; this flag drives the banner
    /// that describes that mechanism to the user.
    private var isPipelineActive: Bool {
        guard let documentState else { return false }
        return Self.isPipelineActive(phaseKind: documentState.phaseKind)
    }

    /// Phase-kind predicate exposed as a static so unit tests
    /// can pin the banner's visibility contract without hosting the view.
    /// The banner renders in `.detecting / .redacting / .verifying`; the
    /// run-entry settings snapshot already covers behavior locking, so
    /// the banner is purely informational (not a gate).
    static func isPipelineActive(phaseKind: DocumentState.PhaseKind) -> Bool {
        switch phaseKind {
        case .detecting, .redacting, .verifying:
            return true
        default:
            return false
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            Form {
                if isPipelineActive {
                    pipelineActiveBanner
                }
                processingSection     // renamed from "Redaction Mode"
                redactionBoxesSection
                exportQualitySection  // renamed from "Output"
                workflowSection
                    .id("workflowSection")
                appearanceSection
                paranoidModeSection
                privacySection        // split from "About"
                supportSection        // split from "About"

                Section {
                    Button("Reset to Defaults", role: .destructive) {
                        showResetConfirmation = true
                    }
                    .accessibilityIdentifier("settingsResetButton")
                }
            }
            #if DEBUG
            // Sim-verification hook (read-only MCP — no scroll gestures):
            // jump to the Workflow section so the detection-preset picker
            // and search-history rows are screenshotable.
            .onAppear {
                if CommandLine.arguments.contains("--settingsScrollToWorkflow") {
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        proxy.scrollTo("workflowSection", anchor: .top)
                    }
                }
            }
            #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .accessibilityIdentifier("settingsView")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(item: $safariURL) { url in
                SafariView(url: url)
                    .ignoresSafeArea()
                    .messageLayer(toastManager, role: .holdsOnly)
            }
            // The in-app pages (Acknowledgements, What Boxes Can Show), on
            // the form so a row in any section can present one.
            .sheet(item: $presentedLegalDocument) { document in
                LegalDocumentView(document: document)
                    .messageLayer(toastManager, role: .holdsOnly)
            }
            // Mirrors the established
            // confirmation-dialog pattern used at Redact /
            // Delete N Regions / Pre-Export / Override-FAIL.
            // Copy is mechanism-description language only.
            .holdsMessages(toastManager, while: showResetConfirmation)
            .confirmationDialog(
                "Reset all settings?",
                isPresented: $showResetConfirmation,
                titleVisibility: .visible
            ) {
                Button("Reset", role: .destructive) {
                    settingsState.resetToDefaults()
                }
                .accessibilityIdentifier("settingsResetConfirm")
                Button("Cancel", role: .cancel) { }
            } message: {
                Text("All settings return to their default values. Custom Terms, Saved Regexes, and saved searches are not affected.")
            }
        }
    }

    // MARK: - Pipeline-active banner

    /// Non-blocking banner shown while the pipeline is `.detecting`,
    /// `.redacting`, or `.verifying`. The pipeline-affecting
    /// controls below (`autoVerify`, `paranoidMode`, plus
    /// `fillColor` / `exportDPI`) remain functional;
    /// the banner describes the mechanism (the settings snapshot
    /// captured at run entry) without promising an outcome.
    /// Mechanism-description language only.
    private var pipelineActiveBanner: some View {
        Section {
            // The notice's surface as the section's first row: no close, no
            // action; it leaves with its condition.
            NoticeView(
                content: NoticeContent(id: .runInProgressSettings, detail: Self.runInProgressBody,
                                       closes: false, identifier: "settingsPipelineActiveBanner"),
                placement: .formRow)
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("settingsPipelineActiveBanner")
                .accessibilityLabel(Self.runInProgressTitle)
                .accessibilityHint(Self.runInProgressBody)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
        }
    }

    // MARK: - Processing

    private var processingSection: some View {
        Section {
            // Secure Rasterization is the only mode, so there is no picker:
            // the section says what every export is. The stored setting is
            // left as stored and read as Secure (`PipelineMode.effective`).
            Text(Self.secureModeDescription)
                .font(.footnote)
                .foregroundStyle(.secondary)
        } header: {
            Label("Processing", systemImage: "cpu")
        }
    }

    // MARK: - Redaction Boxes

    private var redactionBoxesSection: some View {
        Section {
            Toggle(RedactionBoxesCopy.switchName, isOn: Binding(
                get: { settingsState.boxesAcrossColumn },
                set: { settingsState.boxesAcrossColumn = $0 }
            ))
            .accessibilityHint(RedactionBoxesCopy.switchHint)
            .accessibilityIdentifier("settingsBoxesAcrossColumnToggle")

            // The full page about what a box can still show.
            Button(LegalDocument.whatBoxesCanShow.title) {
                presentedLegalDocument = .whatBoxesCanShow
            }
            .accessibilityIdentifier("settingsWhatBoxesCanShow")
        } header: {
            Text(RedactionBoxesCopy.sectionHeader)
        } footer: {
            Text(RedactionBoxesCopy.footer())
        }
    }

    // MARK: - Export Quality

    private var exportQualitySection: some View {
        Section {
            // DPI picker
            // Description text hides separator
            Picker(selection: Binding(
                get: { settingsState.exportDPI },
                set: { settingsState.exportDPI = $0 }
            )) {
                Text("150 DPI").tag(150)
                Text("200 DPI").tag(200)
                Text("300 DPI").tag(300)
            } label: {
                Text("Output Quality")
            }
            .accessibilityLabel("Output quality in dots per inch")
            .accessibilityHint("Higher values produce sharper output but larger files")

            Text("Maximum output quality \u{2014} may be reduced on memory-constrained devices. Higher quality produces larger files.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .listRowSeparator(.hidden)

            // Fill color picker. Leading swatch renders the
            // currently selected fill color directly (.black / .white) so the
            // user sees what they're choosing; the picker's value chevron and
            // VoiceOver announcement already carry the label → value semantics.
            Picker(selection: Binding(
                get: { settingsState.fillColor },
                set: { settingsState.fillColor = $0 }
            )) {
                Text("Black").tag(FillColor.black)
                Text("White").tag(FillColor.white)
            } label: {
                HStack(spacing: ResectaTokens.Spacing.sm) {
                    Text("Fill Color")
                    Circle()
                        .fill(settingsState.fillColor == .black ? Color.black : Color.white)
                        .overlay(Circle().stroke(Color.secondary, lineWidth: 0.5))
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
            }
            // Pin the purpose so VoiceOver users
            // hear what the picker controls before drilling into options.
            .accessibilityHint(Self.fillColorAccessibilityHint)
        } header: {
            Label("Export Quality", systemImage: "square.and.arrow.up")
        }
    }

    // MARK: - Workflow

    private var workflowSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: {
                    // Override #2: paranoid mode forces verification on.
                    // The toggle reads as on (and is .disabled below) while
                    // paranoid is enabled, regardless of the stored setting.
                    settingsState.paranoidMode || settingsState.autoVerify
                },
                set: { settingsState.autoVerify = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verify Before Export")
                    Text("Run verification checks automatically before exporting")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    // Consequence line for the off position — names what
                    // exporting looks like without the checks (mechanism
                    // description; the copy states what the app
                    // does, not an outcome).
                    Text("Off: documents export without the post-redaction checks. The results screen will show Checks Not Run.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .disabled(settingsState.paranoidMode) // override #2
            // When paranoid mode forces the toggle
            // on, swap the hint copy so VoiceOver explains *why* the
            // control reads as disabled instead of the default mechanism
            // description.
            .accessibilityHint(Self.verifyToggleHint(paranoidMode: settingsState.paranoidMode))

            // The "Review Detections Before Applying" toggle is retired;
            // there is no setting to show.

            // Detection preset picker. SELECTS one of
            // the calibrated threshold vectors (conservative / balanced /
            // aggressive→"Sensitive"); never edits threshold values.
            Picker(selection: Binding(
                get: { settingsState.detectionPreset },
                set: { settingsState.detectionPreset = $0 }
            )) {
                ForEach(SettingsPreset.allCases, id: \.self) { preset in
                    Text(preset.displayLabel).tag(preset)
                }
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Detection Sensitivity")
                    Text(settingsState.detectionPreset.mechanismDescription)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .pickerStyle(.menu)
            .accessibilityHint("Choose how much evidence is required before a PII item is flagged for review")

            // Always-flag / never-flag custom keyword lists.
            NavigationLink("Custom Terms") {
                CustomTermsView(toastManager: toastManager, captureMonitor: captureMonitor)
            }
            .accessibilityHint("Add always-flag or never-flag terms applied during scans.")

            // App-wide saved-regex library, surfaced in the regex search
            // toolbar's saved-pattern menu.
            NavigationLink("Saved Regexes") {
                SavedRegexLibraryView(toastManager: toastManager, captureMonitor: captureMonitor)
            }
            .accessibilityHint("Manage the saved regex patterns surfaced in the regex search menu.")
        } header: {
            Label("Workflow", systemImage: "arrow.triangle.2.circlepath")
        }
    }

    // MARK: - Appearance

    /// Three-option appearance picker. `.menu` style matches iOS Settings →
    /// Display & Brightness. Section sits between Workflow and Paranoid
    /// Mode. Footer copy is mechanism
    /// description only — no outcome promise.
    private var appearanceSection: some View {
        Section {
            Picker(selection: Binding(
                get: { settingsState.appearancePreference },
                set: { settingsState.appearancePreference = $0 }
            )) {
                ForEach(AppearancePreference.allCases) { pref in
                    Text(pref.displayLabel).tag(pref)
                }
            } label: {
                Text("Appearance")
            }
            .pickerStyle(.menu)
            .accessibilityLabel("App appearance")
            .accessibilityHint("Choose System to follow your iOS setting, or pin the app to Light or Dark.")
        } header: {
            Label("Appearance", systemImage: "circle.lefthalf.filled")
        } footer: {
            Text("Choose System to follow your iOS setting, or pin Light or Dark.")
        }
    }

    // MARK: - Paranoid Mode

    /// Paranoid-mode toggle. Off by default. Copy uses
    /// mechanism-description language only: each item
    /// describes what the app does, not an outcome promise. The listed
    /// behavior has no sub-toggle by locked design.
    ///
    /// The never-shipped
    /// report-copy behavior was removed from the paranoid copy — that mechanism
    /// was parked on the overflow menu and never shipped
    /// (VerificationResultsView.swift), so claiming the paranoid mode suppresses
    /// it was a false claim (four overrides → three). The Live Photo
    /// auxiliary-metadata strip left the copy when import became PDF-only:
    /// no image reaches the import branch that runs it (three → two).
    private var paranoidModeSection: some View {
        Section {
            Toggle(isOn: Binding(
                get: { settingsState.paranoidMode },
                set: { settingsState.paranoidMode = $0 }
            )) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Paranoid Mode")
                    Text("When on, the app runs verification automatically.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            // Explicit list of the enforced behavior. Phrased in
            // mechanism-description language. Each row hides its
            // separator for visual continuity with the toggle row.
            VStack(alignment: .leading, spacing: 4) {
                Text("While on:")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("\u{2022} Verification runs before every export; the toggle above is disabled.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .listRowSeparator(.hidden)
        } header: {
            Label("Paranoid Mode", systemImage: "lock.fill")
        } footer: {
            Text(Self.paranoidModeFooter)
        }
    }

    // MARK: - Privacy

    private var privacySection: some View {
        Section {
            LabeledContent("Version") {
                Text(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0")
            }

            LabeledContent("Developer") {
                Text("Jesse Brookins")
            }

            // SFSafariViewController runs in Safari's process,
            // no URLSession in our binary.
            Button("Privacy Policy") {
                safariURL = Links.privacyPolicy
            }

            Button("End-User License Agreement") {
                safariURL = Links.eula
            }

            // The third-party notices, read in-app (no network).
            Button(String(localized: "eula_view_acknowledgements", table: "Legal")) {
                presentedLegalDocument = .acknowledgements
            }
            .accessibilityIdentifier("settingsAcknowledgements")
        } header: {
            Label("Privacy", systemImage: "lock.shield")
        } footer: {
            // The unsaved-work reality named once, in an honest
            // place. Nothing persists across a quit by design — the same
            // property the privacy posture rests on. Mechanism
            // description only; no outcome promise.
            Text("Resecta doesn't store your documents or edits. In-progress work is cleared when the app closes — export to keep the redacted copy.")
        }
    }

    // MARK: - Support

    private var supportSection: some View {
        Section {
            Button {
                safariURL = Links.sourceCode
            } label: {
                Label("Source Code", systemImage: "arrow.up.forward.square")
            }

            Button {
                safariURL = Links.reportIssue
            } label: {
                Label("Report an Issue", systemImage: "arrow.up.forward.square")
            }

            Link(destination: Links.sendFeedback) {
                Label("Send Feedback", systemImage: "envelope")
            }

            Link(destination: Links.rateOnTheAppStore) {
                Label("Rate Resecta on the App Store", systemImage: "star")
            }
            .accessibilityIdentifier("settingsRateLink")
        } header: {
            Label("Support", systemImage: "questionmark.circle")
        } footer: {
            // Safari warning footer
            Text("These links open in Safari or the App Store. Resecta itself makes no network connections.")
        }
    }

    // MARK: - Link Constants

    /// Single source of truth for every outbound Settings / Support link.
    /// `internal` (not `private`) so `LegalLinkExistenceTests` can assert the
    /// host / org via `@testable import`.
    ///
    /// Privacy Policy and EULA point at the hosted
    /// resecta.app pages, moved off the prior
    /// `github.com/Merlin1A/resecta/blob/master/…` form — that embedded a
    /// brittle default-branch segment and showed a reviewer raw Markdown. The
    /// pages must be live before submission (a legal & transparency launch gate).
    /// `sourceCode` / `reportIssue` use the canonical public org
    /// `Merlin1A/resecta` (the repo is made public at submission, so these 404
    /// until then); `reportIssue` deep-links the issue tracker.
    enum Links {
        static let privacyPolicy = URL(string: "https://resecta.app/privacy")!
        static let eula = URL(string: "https://resecta.app/eula")!
        static let sourceCode = URL(string: "https://github.com/Merlin1A/resecta")!
        static let reportIssue = URL(string: "https://github.com/Merlin1A/resecta/issues")!
        /// The App Store's review page for Resecta (`action=write-review`
        /// opens it on the rating).
        static let rateOnTheAppStore = URL(string: "https://apps.apple.com/app/id6786922787?action=write-review")!
        static let sendFeedback = URL(string: "mailto:support@resecta.app?subject=Resecta%20Feedback")!
    }
}

// MARK: - SFSafariViewController Wrapper

/// Wraps SFSafariViewController for use in SwiftUI `.sheet`.
/// SafariServices networking runs in Safari's process, not our app binary.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url: url)
    }

    func updateUIViewController(_ uiViewController: SFSafariViewController, context: Context) {}
}

// MARK: - URL + Identifiable (for .sheet(item:))

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
