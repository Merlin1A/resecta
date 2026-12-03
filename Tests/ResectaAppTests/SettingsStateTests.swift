import Testing
import Foundation
@testable import ResectaApp
@testable import RedactionEngine

@Suite("SettingsState Persistence")
@MainActor
final class SettingsStateTests {

    /// Every test instance gets its own defaults domain, so nothing this
    /// suite writes reaches `defaults` or a suite running in
    /// parallel (`SettingsParanoidModeTests` writes the same keys); the
    /// domain is removed when the instance goes away.
    private let suiteName = "settings-state-tests-\(UUID().uuidString)"
    private let defaults: UserDefaults

    init() {
        defaults = UserDefaults(suiteName: suiteName)!
    }

    isolated deinit {
        defaults.removePersistentDomain(forName: suiteName)
    }

    // MARK: - Default Values

    @Test("Fresh init with no stored values yields correct defaults")
    func defaultValues() {
        let state = SettingsState(defaults: defaults)
        #expect(state.exportDPI == 300)
        #expect(state.fillColor == .black)
        #expect(state.autoVerify == true)
        #expect(state.pipelineMode == .secureRasterization)
    }

    // MARK: - DPI Clamping

    @Test("DPI 150 is accepted", arguments: [150, 200, 300])
    func dpiValidValues(_ dpi: Int) {
        defaults.set(dpi, forKey: "exportDPI")
        let state = SettingsState(defaults: defaults)
        #expect(state.exportDPI == dpi)
    }

    @Test("Invalid DPI falls back to 300", arguments: [0, -1, 100, 250, 400, 999])
    func dpiInvalidFallback(_ dpi: Int) {
        defaults.set(dpi, forKey: "exportDPI")
        let state = SettingsState(defaults: defaults)
        #expect(state.exportDPI == 300)
    }

    // MARK: - FillColor

    @Test("FillColor round-trips through UserDefaults")
    func fillColorRoundTrip() {
        defaults.set("white", forKey: "fillColor")
        let state = SettingsState(defaults: defaults)
        #expect(state.fillColor == .white)
    }

    @Test("Invalid fillColor falls back to black")
    func fillColorInvalidFallback() {
        defaults.set("red", forKey: "fillColor")
        let state = SettingsState(defaults: defaults)
        #expect(state.fillColor == .black)
    }

    // MARK: - AutoVerify

    @Test("autoVerify false persists and reads back")
    func autoVerifyFalse() {
        defaults.set(false, forKey: "autoVerify")
        let state = SettingsState(defaults: defaults)
        #expect(state.autoVerify == false)
    }

    @Test("Missing autoVerify key defaults to true")
    func autoVerifyMissing() {
        let state = SettingsState(defaults: defaults)
        #expect(state.autoVerify == true)
    }

    // MARK: - PipelineMode

    @Test("PipelineMode round-trips through UserDefaults")
    func pipelineModeRoundTrip() {
        defaults.set("searchableRedaction", forKey: "pipelineMode.v2")
        let state = SettingsState(defaults: defaults)
        #expect(state.pipelineMode == .searchableRedaction)
    }

    @Test("Invalid pipelineMode falls back to secureRasterization")
    func pipelineModeInvalidFallback() {
        defaults.set("invalidMode", forKey: "pipelineMode.v2")
        let state = SettingsState(defaults: defaults)
        #expect(state.pipelineMode == .secureRasterization)
    }

    // MARK: - Detection preset + active vector

    @Test("detectionPreset defaults to balanced with no stored value")
    func detectionPresetDefault() {
        let state = SettingsState(defaults: defaults)
        #expect(state.detectionPreset == .balanced)
    }

    @Test("detectionPreset round-trips through UserDefaults")
    func detectionPresetRoundTrip() {
        let state = SettingsState(defaults: defaults)
        state.detectionPreset = .conservative
        #expect(defaults.string(forKey: "detectionPreset.v1") == "conservative")
        let rehydrated = SettingsState(defaults: defaults)
        #expect(rehydrated.detectionPreset == .conservative)
    }

    @Test("Invalid stored preset falls back to balanced")
    func detectionPresetInvalidFallback() {
        defaults.set("turbo", forKey: "detectionPreset.v1")
        let state = SettingsState(defaults: defaults)
        #expect(state.detectionPreset == .balanced)
    }

    @Test("Switching balanced→conservative changes the active gating vector")
    func presetSwitchChangesActiveVector() {
        let state = SettingsState(defaults: defaults)
        let balanced = state.activeThresholdVector
        state.detectionPreset = .conservative
        let conservative = state.activeThresholdVector

        // At least one category must gate differently across the two
        // calibrated vectors — that difference IS the picker's effect on
        // scan behavior (exit criterion 3).
        let differs = PIICategory.allCases.contains { category in
            balanced.threshold(for: category) != conservative.threshold(for: category)
        }
        #expect(differs, "conservative and balanced vectors must not be identical")
    }

    @Test("Engine bundle carries all three presets (fallback unused in production)")
    func engineBundleCarriesAllPresets() {
        let bundle = PresetThresholdBundle.loadFromEngineBundle()
        for preset in SettingsPreset.allCases {
            #expect(bundle.presets[preset] != nil,
                    "calibrated bundle must carry \(preset.rawValue)")
        }
    }

    @Test("Preset display labels read Sensitive for aggressive")
    func presetDisplayLabels() {
        #expect(SettingsPreset.conservative.displayLabel == "Conservative")
        #expect(SettingsPreset.balanced.displayLabel == "Balanced")
        #expect(SettingsPreset.aggressive.displayLabel == "Sensitive")
        for preset in SettingsPreset.allCases {
            #expect(!preset.mechanismDescription.isEmpty)
        }
    }

    @Test("resetToDefaults restores the balanced preset")
    func resetRestoresBalancedPreset() {
        let state = SettingsState(defaults: defaults)
        state.detectionPreset = .aggressive
        state.resetToDefaults()
        #expect(state.detectionPreset == .balanced)
    }

    // MARK: - didSet Persistence

    @Test("Setting exportDPI triggers immediate UserDefaults write")
    func didSetDPI() {
        let state = SettingsState(defaults: defaults)
        state.exportDPI = 200
        #expect(defaults.integer(forKey: "exportDPI") == 200)
    }

    @Test("Setting fillColor triggers immediate UserDefaults write")
    func didSetFillColor() {
        let state = SettingsState(defaults: defaults)
        state.fillColor = .white
        #expect(defaults.string(forKey: "fillColor") == "white")
    }

    @Test("Setting autoVerify triggers immediate UserDefaults write")
    func didSetAutoVerify() {
        let state = SettingsState(defaults: defaults)
        state.autoVerify = false
        #expect(defaults.bool(forKey: "autoVerify") == false)
    }

    @Test("Setting pipelineMode writes through to UserDefaults at pipelineMode.v2")
    func didSetPipelineMode() {
        let state = SettingsState(defaults: defaults)
        state.pipelineMode = .searchableRedaction
        #expect(defaults.string(forKey: "pipelineMode.v2") == "searchableRedaction")
        #expect(state.pipelineMode == .searchableRedaction)
    }

    // MARK: - Retired preferences (stale-key cleanup)

    @Test("Init removes the retired autoApplyDetections key")
    func initRemovesRetiredAutoApplyKey() {
        // A value persisted by an earlier build. The setting is gone,
        // so init removes the stale key rather than hydrating it.
        defaults.set(true, forKey: "autoApplyDetections")
        _ = SettingsState(defaults: defaults)
        #expect(defaults.object(forKey: "autoApplyDetections") == nil)
    }

    @Test("Init removes the retired per-category detection counts")
    func initRemovesRetiredPriorsKey() {
        // The shape an earlier build saved: category wire name →
        // accept/reject counts. Nothing reads it any more, and the
        // preference store goes into device backups.
        defaults.set(["email": ["alpha": 3.0, "beta": 1.0]], forKey: "perCategoryPriors.v1")
        _ = SettingsState(defaults: defaults)
        #expect(defaults.object(forKey: "perCategoryPriors.v1") == nil)
    }

    @Test("Retired-key cleanup is idempotent across inits")
    func retiredAutoApplyCleanupIdempotent() {
        _ = SettingsState(defaults: defaults)
        _ = SettingsState(defaults: defaults)
        #expect(defaults.object(forKey: "autoApplyDetections") == nil)
        #expect(defaults.object(forKey: "perCategoryPriors.v1") == nil)
    }

    // MARK: - resetToDefaults

    @Test("resetToDefaults snaps every scalar back to defaults")
    func resetClearsAll() {
        let state = SettingsState(defaults: defaults)
        state.exportDPI = 200
        state.fillColor = .white
        state.autoVerify = false
        state.pipelineMode = .searchableRedaction
        state.resetToDefaults()
        #expect(state.exportDPI == 300)
        #expect(state.fillColor == .black)
        #expect(state.autoVerify == true)
        #expect(state.pipelineMode == .secureRasterization)
    }

    // MARK: - The box switch

    @Test("The box switch is off by default, and Reset to Defaults turns it off")
    func boxSwitchOffByDefault() {
        let state = SettingsState(defaults: defaults)
        #expect(state.boxesAcrossColumn == false)
        state.boxesAcrossColumn = true
        state.resetToDefaults()
        #expect(state.boxesAcrossColumn == false)
        #expect(SettingsState(defaults: defaults).boxesAcrossColumn == false)
    }

    @Test("The box switch is stored under one key")
    func boxSwitchOneKey() {
        let state = SettingsState(defaults: defaults)
        let before = Set(defaults.dictionaryRepresentation().keys)
        state.boxesAcrossColumn = true
        let added = Set(defaults.dictionaryRepresentation().keys).subtracting(before)
        #expect(added == [SettingsState.boxesAcrossColumnKey])
        #expect(defaults.bool(forKey: SettingsState.boxesAcrossColumnKey))
        #expect(SettingsState(defaults: defaults).boxesAcrossColumn == true)
    }

    @Test("Every screen that shows the box switch reads the one key, through the settings state")
    func boxSwitchReadThroughOneKey() throws {
        let sources = URL(fileURLWithPath: "\(#filePath)")
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/ResectaApp")
        var keyUses = 0
        var readers: [String] = []
        var keyReaders: [String] = []
        let files = FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            keyUses += text.components(separatedBy: "\"boxesAcrossColumn.v1\"").count - 1
            if text.contains("boxesAcrossColumn") { readers.append(file.lastPathComponent) }
            if text.contains("boxesAcrossColumnKey") { keyReaders.append(file.lastPathComponent) }
        }
        #expect(keyUses == 1, "the key's literal is written once")
        let view = try String(contentsOf: sources.appendingPathComponent("Views/SettingsView.swift"), encoding: .utf8)
        #expect(view.contains("get: { settingsState.boxesAcrossColumn }"))
        // The screen reads the settings state; the run takes the switch from
        // its snapshot of the settings state (the pipeline's snapshot, the
        // plan made from it, and the plan the run compares with the one the
        // preview drew), and the editor's kept plan from the settings state,
        // as the run makes it; the document view hands the switch to the
        // editor, so a change makes each kept plan again. The keyboard
        // nudge's plan reads the switch from the settings state too. Each
        // reads the property, and only the settings state names the key.
        // the first-run page's view takes the switch as a binding from its host and reads nothing itself
        let notice = try String(contentsOf: sources.appendingPathComponent("Views/BoxWidthNoticeView.swift"), encoding: .utf8)
        #expect(!notice.contains("UserDefaults") && !notice.contains("settingsState"))
        // the first-run page's host hands the page a binding through the settings state
        let host = try String(contentsOf: sources.appendingPathComponent("App/ResectaApp.swift"), encoding: .utf8)
        #expect(host.contains("get: { settingsState.boxesAcrossColumn }"))
        #expect(Set(readers) == ["SettingsState.swift", "SettingsView.swift",
                                 "PipelineCoordinator.swift", "PipelineCoordinator+PlanShown.swift",
                                 "RunInputs.swift", "PDFViewCoordinator.swift",
                                 "PDFDocumentView.swift", "DocumentEditorKeyboard.swift",
                                 "BoxWidthNoticeView.swift", "ResectaApp.swift"])
        #expect(keyReaders == ["SettingsState.swift"])
    }
}
