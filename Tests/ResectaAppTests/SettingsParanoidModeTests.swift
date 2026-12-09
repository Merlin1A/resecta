import Testing
import Foundation
@testable import ResectaApp
@testable import RedactionEngine

// Paranoid Mode tests.
//
// Paranoid Mode is no longer in Settings: no screen shows it and no
// sentence names it, and its value is not stored. The in-memory property
// and the run's rules that read it stay for now:
//
//   1. Pipeline mode is `.secureRasterization`. Secure Rasterization is
//      the only mode, so the run's rule gives it with Paranoid Mode on or
//      off, over a stored `pipelineMode` setting and any per-document
//      override.
//   2. The run verifies when Paranoid Mode or `autoVerify` is on.
//
// A stored Paranoid Mode "on" from an earlier version is folded once, when
// settings load, into Verify Before Export: that switch is stored on, so
// the checks keep running and the switch is the person's to turn off. The
// stored Paranoid Mode value is then removed, whatever it was.
//
// `testParanoidModeOffPreservesNormalBehavior` is the explicit negative
// counterpart: with paranoid off, the stored `autoVerify` is honored.

@Suite("SettingsState.paranoidMode")
@MainActor
final class SettingsParanoidModeTests {

    /// Every test instance gets its own defaults domain, so nothing this
    /// suite writes reaches `defaults` or a suite running in
    /// parallel (`SettingsStateTests` writes the same keys); the domain is
    /// removed when the instance goes away.
    private let suiteName = "settings-paranoid-tests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Default + persistence

    @Test("Paranoid mode is off in a fresh SettingsState (locked default)")
    func testParanoidModeOffByDefault() {
        let state = SettingsState(defaults: defaults)
        #expect(state.paranoidMode == false)
    }

    @Test("Paranoid mode is not stored: turned on, it writes nothing, and the next load reads it off")
    func testParanoidModePersists() {
        let first = SettingsState(defaults: defaults)
        first.paranoidMode = true
        #expect(defaults.object(forKey: "paranoidMode") == nil)

        let second = SettingsState(defaults: defaults)
        #expect(second.paranoidMode == false)
        #expect(second.autoVerify == true)
    }

    @Test("Reset to Defaults writes nothing under the Paranoid Mode key")
    func resetWritesNoParanoidValue() {
        let state = SettingsState(defaults: defaults)
        state.paranoidMode = true
        state.resetToDefaults()
        #expect(state.paranoidMode == false)
        #expect(defaults.object(forKey: "paranoidMode") == nil)
    }

    // MARK: - The fold of a stored "on"

    @Test("A stored Paranoid Mode on loads as Verify Before Export on, stored, and the Paranoid value is removed",
          arguments: [Bool?.none, false, true])
    func storedOnIsFolded(storedVerify: Bool?) {
        defaults.set(true, forKey: "paranoidMode")
        if let storedVerify { defaults.set(storedVerify, forKey: "autoVerify") }

        let state = SettingsState(defaults: defaults)

        #expect(state.autoVerify == true)
        #expect(state.paranoidMode == false)
        #expect(defaults.object(forKey: "autoVerify") as? Bool == true, "Verify Before Export is stored on")
        #expect(defaults.object(forKey: "paranoidMode") == nil, "the Paranoid Mode value is removed")
    }

    @Test("A stored Paranoid Mode off, or none, leaves Verify Before Export as stored, and no Paranoid value stays",
          arguments: [Bool?.none, false], [Bool?.none, false, true])
    func storedOffOrNoneWritesNothing(storedParanoid: Bool?, storedVerify: Bool?) {
        if let storedParanoid { defaults.set(storedParanoid, forKey: "paranoidMode") }
        if let storedVerify { defaults.set(storedVerify, forKey: "autoVerify") }

        let state = SettingsState(defaults: defaults)

        #expect(state.autoVerify == (storedVerify ?? true))
        #expect(state.paranoidMode == false)
        #expect(defaults.object(forKey: "autoVerify") as? Bool == storedVerify)
        #expect(defaults.object(forKey: "paranoidMode") == nil)
    }

    @Test("After the fold a second load changes nothing, and Verify Before Export turned off stays off")
    func foldHappensOnce() {
        defaults.set(true, forKey: "paranoidMode")
        defaults.set(false, forKey: "autoVerify")

        let first = SettingsState(defaults: defaults)
        #expect(first.autoVerify == true)

        let second = SettingsState(defaults: defaults)
        #expect(second.autoVerify == true)
        #expect(second.paranoidMode == false)

        // The person turns the switch off; it stays off on the next launch.
        second.autoVerify = false
        let third = SettingsState(defaults: defaults)
        #expect(third.autoVerify == false)
        #expect(third.paranoidMode == false)
        #expect(defaults.object(forKey: "autoVerify") as? Bool == false)
        #expect(defaults.object(forKey: "paranoidMode") == nil)
    }

    // MARK: - Override #1 — force .secureRasterization

    @Test("Paranoid mode forces .secureRasterization regardless of stored pipelineMode or per-document override")
    func testParanoidModeForcesSecureRasterization() {
        let settings = SettingsState(defaults: defaults)
        // Worst-case setup: the user stored `.searchableRedaction` and
        // a per-document override of `.searchableRedaction` is also in
        // flight. The paranoid override must still pick rasterization.
        settings.pipelineMode = .searchableRedaction
        settings.paranoidMode = true

        let documentOverride: PipelineMode? = .searchableRedaction
        let effectiveMode = computeEffectiveMode(
            settings: settings, documentOverride: documentOverride
        )

        #expect(effectiveMode == .secureRasterization)
    }

    // MARK: - Override #2 — force autoVerify = true

    @Test("Paranoid mode forces verification-on regardless of stored autoVerify")
    func testParanoidModeForcesAutoVerify() {
        let settings = SettingsState(defaults: defaults)
        // User has the auto-verify pref off; paranoid must override it.
        settings.autoVerify = false
        settings.paranoidMode = true

        let verifyForRun = effectiveAutoVerify(settings: settings)

        #expect(verifyForRun == true)
    }

    // MARK: - Negative — both overrides off when paranoid is off

    @Test("With paranoid OFF, the stored autoVerify is honored and the mode is still Secure Rasterization")
    func testParanoidModeOffPreservesNormalBehavior() {
        let settings = SettingsState(defaults: defaults)
        settings.paranoidMode = false
        settings.pipelineMode = .searchableRedaction
        settings.autoVerify = false

        // A stored `.searchableRedaction` is left as stored and read as
        // Secure Rasterization, the only mode.
        let effectiveMode = computeEffectiveMode(
            settings: settings, documentOverride: nil
        )
        #expect(settings.pipelineMode == .searchableRedaction)
        #expect(effectiveMode == .secureRasterization)

        // Override #2: stored `autoVerify = false` is honored.
        #expect(effectiveAutoVerify(settings: settings) == false)
        // UI toggle is not disabled by paranoid.
        #expect(settings.paranoidMode == false)
    }

    // MARK: - No screen names the mode

    /// Reads the app's sources and resources (mirroring the
    /// LegalKeyExistenceTests `#filePath` loader posture): outside comment
    /// lines, no file says "Paranoid", so no screen, hint, alert or results
    /// line can show or speak the name. The code that stays until it is
    /// deleted spells it `paranoidMode` or `paranoid:`.
    @Test("No sentence the app shows or speaks names Paranoid Mode")
    func noSentenceNamesParanoidMode() throws {
        let root = repoRoot()
        let kinds: Set<String> = ["swift", "xcstrings", "strings", "stringsdict", "md", "html", "txt", "json"]
        var read = 0
        var named: [String] = []
        for folder in ["Sources", "Resources"] {
            let walker = FileManager.default.enumerator(at: root.appendingPathComponent(folder),
                                                        includingPropertiesForKeys: nil)
            while let file = walker?.nextObject() as? URL {
                guard kinds.contains(file.pathExtension) else { continue }
                let text = try String(contentsOf: file, encoding: .utf8)
                read += 1
                for (index, line) in text.components(separatedBy: "\n").enumerated() where line.contains("Paranoid") {
                    let isComment = file.pathExtension == "swift"
                        && line.trimmingCharacters(in: .whitespaces).hasPrefix("//")
                    if !isComment { named.append("\(file.lastPathComponent):\(index + 1)") }
                }
            }
        }
        #expect(read > 200, "the walk read \(read) files; it did not reach the app's sources")
        #expect(named.isEmpty, "these lines name Paranoid Mode: \(named)")
    }

    private func repoRoot(file: StaticString = #filePath) -> URL {
        URL(fileURLWithPath: "\(file)")
            .deletingLastPathComponent()   // Tests/ResectaAppTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // <repo root>
    }

    // MARK: - Helpers (mirror runtime decision points)

    /// The `effectiveMode` decision in `PipelineCoordinator.runFullPipeline`:
    /// the rule itself, so the test cannot keep a copy the app has left.
    private func computeEffectiveMode(
        settings: SettingsState,
        documentOverride: PipelineMode?
    ) -> PipelineMode {
        PipelineMode.effective(
            paranoid: settings.paranoidMode, override: documentOverride, setting: settings.pipelineMode)
    }

    /// Mirror the `verifyForRun` decision in
    /// `PipelineCoordinator.runFullPipeline`'s post-redaction branch.
    private func effectiveAutoVerify(settings: SettingsState) -> Bool {
        settings.paranoidMode || settings.autoVerify
    }
}
