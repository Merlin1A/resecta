import Testing
import Foundation
import PDFKit
@testable import ResectaApp
@testable import RedactionEngine

// These tests prove that the app asks for `.complete` protection on the
// files it writes: the run's output, the copy it shares, and the saved
// lists, each after the file is in place. They do not prove that iOS gives
// a file that class: the simulator reads one class back whatever is set or
// not set, so no read-back test here can tell a dropped request from a kept
// one. Only a phone can show the class itself.
//
// Limits, named: the request is seen at the helper, so a helper that drops
// its `setAttributes` call passes here (the engine's mapping test covers the
// class it would hand on; the phone read covers the rest). The saved list's
// temporary write, `Data.write(options: .completeFileProtection)`, is not
// seen at all. Both are read on a phone: see the phone check before release.

/// Each protection request made inside one test's task, with whether the
/// file was in place when it was asked for.
nonisolated final class AppProtectionRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [(path: String, level: TempFileProtection, existed: Bool)] = []

    func record(_ url: URL, _ level: TempFileProtection) {
        let existed = FileManager.default.fileExists(atPath: url.path)
        lock.lock(); defer { lock.unlock() }
        made.append((url.standardizedFileURL.path, level, existed))
    }

    /// The levels asked for on `url`, in order.
    func levels(for url: URL) -> [TempFileProtection] {
        lock.lock(); defer { lock.unlock() }
        let path = url.standardizedFileURL.path
        return made.filter { $0.path == path }.map(\.level)
    }

    /// For each request on `url`, in order: was the file there when asked.
    func inPlace(for url: URL) -> [Bool] {
        lock.lock(); defer { lock.unlock() }
        let path = url.standardizedFileURL.path
        return made.filter { $0.path == path }.map(\.existed)
    }
}

/// The output a run names in its `.outputRegistered` event.
final class NamedOutput { var url: URL? }

@Suite("Protection requests: the app")
@MainActor
struct ProtectionRequestTests {

    @Test("A run asks for complete protection on its output after the output is placed",
          .timeLimit(.minutes(3)))
    func runAsksForCompleteOnItsOutput() async throws {
        let coord = makeLoadedCoordinator()
        coord.redactionState.addRegion(
            RedactionRegion(id: UUID(), normalizedRect: CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.05), source: .manual),
            page: 0, undoManager: nil)
        let named = NamedOutput()
        let runner = PipelineRunner(coordinator: coord, sink: { event in
            if case .outputRegistered(let url) = event { named.url = url }
            coord.apply(event)
        })
        let settings = PipelineCoordinator.RunSettings.snapshot(from: coord.settingsState)
        let requests = AppProtectionRequests()
        try await TempFileHardening.$requestObserver.withValue({ requests.record($0, $1) }) {
            _ = try await runner.run(kind: .full(effectiveMode: .secureRasterization, runSettings: settings))
        }

        let url = try #require(named.url, "the run named its output")
        #expect(FileManager.default.fileExists(atPath: url.path), "the output was placed")
        #expect(requests.levels(for: url) == [.complete],
                "the run asks for .complete on the placed output once")
        #expect(requests.inPlace(for: url) == [true], "the output was in place when the run asked")
    }

    @Test("The share copy asks for complete protection on the copy")
    func shareCopyAsksForComplete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("protection_request_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let dir = TempExportDirectory(parent: root)
        defer { dir.tearDown() }
        let output = try dir.childURL(named: "redacted_\(UUID().uuidString).pdf")
        try Data("output".utf8).write(to: output)

        let requests = AppProtectionRequests()
        let copy = try TempFileHardening.$requestObserver.withValue({ requests.record($0, $1) }) {
            try DocumentEditorView.makeShareCopy(of: output, in: dir)
        }

        #expect(requests.levels(for: copy) == [.complete], "the share copy asks for .complete once")
        #expect(requests.inPlace(for: copy) == [true], "the copy was in place when it asked")
        #expect(requests.levels(for: output).isEmpty, "the request is for the copy, not the file it came from")
    }

    @Test("Saving a list asks for complete protection on the saved file")
    func savedListAsksForComplete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("protection_request_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("list.json")
        let blob = FileJSONBlob(fileURL: url, schemaVersion: 1, fallback: ["seed"])

        let requests = AppProtectionRequests()
        for words in [["first"], ["first", "second"]] {   // a first save, then a save over it
            let saved = TempFileHardening.$requestObserver.withValue({ requests.record($0, $1) }) {
                blob.save(words)
            }
            #expect(saved, "the list was saved")
        }

        #expect(requests.levels(for: url) == [.complete, .complete],
                "each save asks for .complete on the saved file, the new one and the one saved over")
        #expect(requests.inPlace(for: url) == [true, true],
                "each save asks once the saved file is in place, the first save too")
    }
}
