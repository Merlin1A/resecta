import Foundation

/// Error type for pipeline failures. Used as the associated value in
/// DocumentState.Phase.failed(error:returnPhase:).
///
/// Each case corresponds to a pipeline stage and carries only non-sensitive
/// metadata (page indices, step names). Document content, file names, and
/// paths are NEVER included in error values.
public enum PipelineError: Sendable, LocalizedError {
    case importError(ImportFailure)
    case detectionError(DetectionFailure)
    case redactionError(RedactionFailure)
    case verificationError(VerificationFailure)
    case exportError(ExportFailure)

    // MARK: - Per-stage failure types

    public enum ImportFailure: Sendable {
        case corrupt
        case passwordProtected
        case tooLarge(bytesRead: Int)
        case unsupportedFormat
        case invalidPageDimensions(pageIndex: Int)
        // The import-time active-content walk (`ActiveContentScan`) saw
        // JavaScript or a launch action at one of the locations it covers.
        // Its own case so the refusal is not reported as a damaged file.
        case activeContent(location: ActiveContentLocation)
    }

    public enum DetectionFailure: Sendable {
        case ocrUnavailable
        case timeout(pageIndex: Int)
        case visionError(pageIndex: Int)
        // Signed gazetteer manifest verification failed. The bundled
        // `gazetteer_manifest.json` did not match its Ed25519 signature, the
        // signature file is missing, the public key is malformed, or the
        // verification primitive rejected the signature. Engine degrades to
        // manual-redaction-only for the session (banner / toast).
        case detectionCorpusInvalid
    }

    public enum RedactionFailure: Sendable {
        // The memory half of the rasterizer's pre-flight only: the page's
        // raster at the effective DPI does not fit the three-bitmap
        // estimate. Geometry refusals have their own case below.
        case insufficientMemory(pageIndex: Int)
        // The geometry half of the rasterizer's pre-flight: a side under
        // 10 pt or over 5,000 pt, or a non-default `/UserUnit`. Such a page
        // passes import (which checks 0 < side <= 5,000 pt only) and is
        // refused at redaction; it used to be reported under the memory
        // label.
        case unsupportedPageGeometry(pageIndex: Int)
        // The run's plan for the page holds a box that cannot be applied as
        // planned: its exposure is not the one every rule of this release
        // gives (`RunRecord.Confirmed.firstPageWithBoxThatCannotShowLength`).
        // The run is refused at its start, before any page is built.
        case boxCannotShowLength(pageIndex: Int)
        case bitmapCreationFailed(pageIndex: Int)
        case fillVerificationFailed(pageIndex: Int)
        // The box-place check at run entry: a box on the page could not be
        // confirmed where it was drawn (`RunRecord.Page.boxPlacesConfirmed`).
        // Refused before any page is drawn; not retried, since its answer
        // does not depend on the quality.
        case boxPlaceUnconfirmed(pageIndex: Int)
        case renderTimeout(pageIndex: Int)
        // Pre-flight reject before CGContextDrawPDFPage, which is a
        // synchronous C call with no cancellation points.
        case pageTooLarge(pageIndex: Int)
        // The page's own two sides, read from its page data, are not the
        // sides the run's record holds (or the record made no plan for it):
        // refused before the page is rendered.
        case pageSidesNotAsRecorded(pageIndex: Int)
        // At run entry, before any file is written: a page's regions as
        // drawn are not all in the run's plan or refused by admission, or
        // admission refused one. The run stops there.
        case boxesNotPainted(pageIndex: Int)
        case reconstructionFailed
    }

    public enum VerificationFailure: Sendable {
        /// Verification ended before it had a result for every check. `check`
        /// names the scheduled check that stored no result; when several
        /// stored none, it names the first of them in schedule order, the
        /// order the report lists its checks. It is nil when the failure is
        /// not a check's (the output has no pages, does not load, or the
        /// error came from elsewhere).
        case engineCrash(check: VerificationLayer?)
    }

    public enum ExportFailure: Sendable, CaseIterable {
        case diskFull
        case writeFailed
        case filePurged  // Output file purged by iOS while app was backgrounded
    }

    // MARK: - LocalizedError (mechanism-description language)

    public var errorDescription: String? {
        switch self {
        case .importError(let f):
            switch f {
            case .corrupt: "This document could not be opened. The file may be damaged."
            case .passwordProtected: "This document needs a password to open, and none was entered."
            case .tooLarge: "This document is too large to process on this device."
            case .unsupportedFormat: "This file format is not supported. Resecta works with PDF files and JPEG, PNG and HEIC images."
            case .invalidPageDimensions(let p): "Page \(p + 1) has unsupported dimensions and cannot be processed."
            case .activeContent: "This document contains JavaScript or a launch action and was not imported."
            }
        case .detectionError(let f):
            switch f {
            case .ocrUnavailable: "Text recognition is not available on this device."
            case .timeout(let p): "Page \(p + 1) took too long to process and was skipped."
            case .visionError(let p): "Text recognition could not process page \(p + 1)."
            // Mechanism-description language — no outcome-promise wording.
            case .detectionCorpusInvalid: "Auto-detection is unavailable because the detection corpus failed signature verification. Manual redaction tools remain available."
            }
        case .redactionError(let f):
            switch f {
            // Memory only. The geometry refusal is its own case, so this
            // copy no longer carries the page-size clause.
            // Mechanism-description copy — no outcome-promise language.
            case .insufficientMemory(let p): "Page \(p + 1) could not be processed with the memory available; reducing output quality in Settings may help."
            case .unsupportedPageGeometry(let p): "Page \(p + 1) uses a page size or scale factor that is not processed. Pages must be between 10 and 5,000 points per side at the standard scale."
            case .boxCannotShowLength(let p): "Page \(p + 1) has a box that cannot be applied as planned. The redaction did not start, and nothing was exported."
            case .bitmapCreationFailed(let p): "Could not create image buffer for page \(p + 1)."
            case .fillVerificationFailed(let p): "Redaction fill verification failed for page \(p + 1). The page may not be fully redacted."
            case .boxPlaceUnconfirmed(let p): "A box on page \(p + 1) could not be confirmed where it was drawn. The page was not redacted."
            case .renderTimeout(let p): "Page \(p + 1) could not be rendered within the time limit."
            case .pageTooLarge(let p): "Page \(p + 1) has dimensions that exceed the safe rendering limit."
            case .pageSidesNotAsRecorded(let p): "Page \(p + 1)'s size could not be confirmed against the run's record. The page was not redacted."
            case .boxesNotPainted(let p): "A box on page \(p + 1) could not be planned for painting. The run stopped before any file was written."
            case .reconstructionFailed: "The redacted document could not be assembled."
            }
        case .verificationError: "Verification could not be completed."
        case .exportError(let f):
            switch f {
            case .diskFull: "Not enough storage to save the document."
            case .writeFailed: "Could not save the document."
            case .filePurged: "The redacted document was removed by the system. Please re-run the redaction pipeline."
            }
        }
    }

    /// Whether the user can retry after dismissing the error.
    public var isRecoverable: Bool {
        switch self {
        case .importError: false
        case .detectionError: true
        case .redactionError: true
        case .verificationError: true
        case .exportError(.diskFull): false
        case .exportError(.writeFailed): true
        case .exportError(.filePurged): true
        }
    }
}
