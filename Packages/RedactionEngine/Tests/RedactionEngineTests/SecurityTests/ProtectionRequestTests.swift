import Testing
import Foundation
import CoreGraphics
@testable import RedactionEngine

// These tests prove that the engine asks for `.complete` protection on the
// file it writes. They do not prove that iOS gives the file that class: the
// simulator reads one class back whatever is set (see `FileProtectionTests`),
// and the macOS host reads nil. Only a phone can show the class itself.
// A helper that drops its `setAttributes` call passes here: that is a named
// limit the phone read covers. The mapping test below covers the class the
// helper would hand on.

/// Each protection request made inside one test's task, in order.
final class ProtectionRequests: @unchecked Sendable {
    private let lock = NSLock()
    private var made: [(path: String, level: TempFileProtection)] = []

    func record(_ url: URL, _ level: TempFileProtection) {
        lock.lock(); defer { lock.unlock() }
        made.append((url.standardizedFileURL.path, level))
    }

    /// The levels asked for on `url`, in order.
    func levels(for url: URL) -> [TempFileProtection] {
        lock.lock(); defer { lock.unlock() }
        let path = url.standardizedFileURL.path
        return made.filter { $0.path == path }.map(\.level)
    }
}

@Suite("Protection requests: the engine")
struct ProtectionRequestTests {

    @Test("The reconstructor asks for complete protection on the temporary PDF it finished")
    func reconstructorAsksForCompleteOnItsTemporaryPDF() async throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("protection_request_\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 40, height: 50)
        let ctx = try #require(CGContext(
            data: nil, width: 40, height: 50, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        ctx.setFillColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1)
        ctx.fill(CGRect(origin: .zero, size: size))
        let image = try #require(ctx.makeImage())

        let requests = ProtectionRequests()
        let recon = PDFStreamReconstructor(tempURL: url)
        try await TempFileHardening.$requestObserver.withValue({ requests.record($0, $1) }) {
            try await recon.begin(firstPageSize: size)
            try await recon.appendPage(PageOutput(image: image, size: size, textLayerEntries: nil))
            await recon.finalize()
        }

        #expect(await recon.writtenPageCount == 1, "the page was written, so the request is the finished file's")
        #expect(requests.levels(for: url) == [.complete],
                "finalize() asks for .complete on its temporary PDF once")
    }

    @Test("Each protection level maps to its own Foundation class")
    func eachLevelMapsToItsOwnClass() {
        #expect(TempFileProtection.complete.fileProtectionType == .complete)
        #expect(TempFileProtection.completeUntilFirstUserAuthentication.fileProtectionType
                == .completeUntilFirstUserAuthentication)
    }
}
