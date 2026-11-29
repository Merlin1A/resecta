import Foundation
import SwiftUI
import RedactionEngine

// Provides localizedTitle and localizedRecovery for FailedStateView.
// All copy uses mechanism-description language.

extension PipelineError {

    /// Short headline for FailedStateView (1 line).
    var localizedTitle: String {
        switch self {
        case .importError(let f):
            switch f {
            case .corrupt:
                "Document Could Not Be Opened"
            case .passwordProtected:
                "Password-Protected Document"
            case .tooLarge:
                "Document Too Large"
            case .unsupportedFormat:
                "Unsupported File Format"
            case .invalidPageDimensions:
                "Invalid Page Dimensions"
            case .activeContent:
                "Document Contains Active Content"
            }

        case .detectionError(let f):
            switch f {
            case .ocrUnavailable:
                "Text Recognition Unavailable"
            case .timeout:
                "Detection Timed Out"
            case .visionError:
                "Detection Could Not Complete"
            // Mechanism-description copy.
            case .detectionCorpusInvalid:
                "Detection Corpus Verification Failed"
            }

        case .redactionError(let f):
            switch f {
            case .insufficientMemory:
                "Not Enough Memory"
            case .unsupportedPageGeometry:
                "Unsupported Page Geometry"
            // Provisional words; not reachable in this release.
            case .boxCannotShowLength:
                "Box Could Not Be Applied"
            case .bitmapCreationFailed:
                "Image Buffer Error"
            case .fillVerificationFailed:
                "Redaction Verification Failed"
            case .boxPlaceUnconfirmed:
                // The sibling's title: the box-place check is a verification.
                "Redaction Verification Failed"
            case .renderTimeout:
                "Rendering Timed Out"
            case .pageTooLarge:
                "Page Dimensions Exceeded"
            case .pageSidesNotAsRecorded, .boxesNotPainted:
                "Redaction Stopped"
            case .reconstructionFailed:
                "Document Assembly Failed"
            }

        case .verificationError:
            "Verification Could Not Complete"

        case .exportError(let f):
            switch f {
            case .diskFull:
                "Not Enough Storage"
            case .writeFailed:
                "Could Not Save Document"
            case .filePurged:
                // KI-4: iOS reclaimed temp file while backgrounded
                "Document No Longer Available"
            }
        }
    }

    /// Multi-line recovery description for FailedStateView body.
    var localizedRecovery: String {
        switch self {
        case .importError(let f):
            switch f {
            case .corrupt:
                // Broadened copy covers the read-failure family — damaged
                // file, file locked by another app, temporary I/O
                // unavailability. Mechanism-description compliant: names
                // what the engine observed (could-not-read), enumerates
                // the common mechanisms without promising a root cause.
                // The PipelineError hierarchy in this package is fixed;
                // a granular .ioError(reason:) case would be a future
                // addition, not a change here.
                "The file could not be read. It may be damaged, locked by another app, or temporarily unavailable."
            case .passwordProtected:
                "The document was not opened because its password was not entered. Choose the file again to enter the password."
            case .tooLarge(let bytes):
                // The byte cap throws with a count over the cap; the page cap
                // throws with the file's own (smaller) count, so the page
                // sentence is the one that is true then.
                bytes > ImportLimits.standard.maxBytes
                    ? "This file is approximately \(bytes / (1024 * 1024)) MB. Try a smaller file: a PDF with fewer pages, or a smaller image."
                    : "This document has more than \(ImportLimits.standard.maxPages) pages. Try a document with fewer pages."
            case .unsupportedFormat:
                "Resecta works with PDF files and JPEG, PNG and HEIC images. Other formats are not supported."
            case .invalidPageDimensions(let p):
                "Page \(p + 1) has dimensions outside the supported range. A page must be between 1 and 5,000 points; an image must be at least 42 pixels on its shorter side and no more than 100 megapixels."
            case .activeContent:
                // Mechanism description: names what the import walk saw and
                // what the app does with it. Not the damaged-file copy.
                "This document contains JavaScript or a launch action. Resecta does not import documents with active content. Print or export the document to a new PDF from another app, then import it again."
            }

        case .detectionError(let f):
            switch f {
            case .ocrUnavailable:
                "The on-device text recognition system is not available. You can still draw redaction regions manually."
            case .timeout(let p):
                "Page \(p + 1) took longer than expected to process. You can try again or draw regions manually."
            case .visionError(let p):
                "Text recognition encountered an issue on page \(p + 1). You can try again or draw regions manually."
            // Mechanism description. Tells the user
            // what the engine did (signature check failed → corpus not
            // loaded → manual tools remain).
            case .detectionCorpusInvalid:
                "The detection corpus did not pass signature verification, so detection is unavailable for this session. Manual redaction tools remain available."
            }

        case .redactionError(let f):
            switch f {
            case .insufficientMemory(let p):
                "Page \(p + 1) could not be processed due to available memory. Try reducing output quality in Settings, or close other apps and try again."
            case .unsupportedPageGeometry(let p):
                // Mechanism description: names the three page properties
                // the import and the rasterizer refuse and the range they
                // process.
                "Page \(p + 1) uses a page size, scale factor or rotation that is not processed. Pages must be between 10 and 5,000 points per side at the standard scale, rotated by a right angle. Export the page from another app at a standard size and rotation, then import it again."
            case .boxCannotShowLength(let p):
                // Provisional words; not reachable in this release. No retry
                // advice, since a retry meets the same plan.
                "Page \(p + 1) has a box that cannot be applied as planned. The redaction did not start, and nothing was exported."
            case .bitmapCreationFailed(let p):
                "An image buffer could not be created for page \(p + 1). Try reducing output quality in Settings."
            case .fillVerificationFailed(let p):
                "Redaction fill verification did not pass for page \(p + 1). The redaction may not be complete. Try again or reduce output quality in Settings."
            case .boxPlaceUnconfirmed(let p):
                // Refused as the run starts redacting, before any page is
                // drawn or any file written; neither a retry nor a lower
                // quality helps.
                "A box on page \(p + 1) could not be confirmed where it was drawn. Redaction stopped before any file was written."
            case .renderTimeout(let p):
                "Page \(p + 1) could not be rendered within the time limit. Try reducing output quality in Settings."
            case .pageTooLarge(let p):
                "Page \(p + 1) has dimensions that exceed the safe rendering limit. This may indicate a non-standard or damaged PDF."
            case .pageSidesNotAsRecorded(let p):
                "Page \(p + 1)'s size could not be confirmed. The page was not redacted, and nothing was exported."
            case .boxesNotPainted(let p):
                "A box on page \(p + 1) could not be planned for painting. Redaction stopped before any file was written."
            case .reconstructionFailed:
                "The redacted document could not be assembled. Your redaction regions are preserved — you can try again."
            }

        case .verificationError(.engineCrash(let check)):
            if let check {
                "\(VerificationRowModel.title(for: check)) could not finish, so this PDF has no verification result. Run Verification again, or share it without verification."
            } else {
                "Verification could not finish, so this PDF has no verification result. Run Verification again, or share it without verification."
            }

        case .exportError(let f):
            switch f {
            case .diskFull:
                "There is not enough free storage on this device to save the document. Free up space and try again."
            case .writeFailed:
                "The document could not be written to storage. Try again, or check available storage."
            case .filePurged:
                // KI-4: copy specific to this failure case
                "The temporary working copy is no longer accessible. iOS is designed to periodically reclaim temporary storage."
            }
        }
    }

    /// SF Symbol name appropriate for the error severity.
    var severitySymbol: String {
        switch self {
        case .detectionError(.timeout), .detectionError(.ocrUnavailable):
            "exclamationmark.triangle.fill"  // Warning-level (recoverable, non-critical)
        case .importError(.passwordProtected):
            "lock.fill"  // The card beneath the password sheet reads locked, not damaged
        default:
            "xmark.circle.fill"  // Error-level
        }
    }

    /// Color for the severity symbol (typed `Color`,
    /// replacing the stringly "orange"/"red" + string-compare at the call
    /// site; AA text-tier shades since the symbol renders beside text copy).
    var severityColor: Color {
        switch self {
        case .detectionError(.timeout), .detectionError(.ocrUnavailable),
             .importError(.passwordProtected):
            ResectaTokens.SemanticColor.warnText
        default:
            ResectaTokens.SemanticColor.failText
        }
    }
}
