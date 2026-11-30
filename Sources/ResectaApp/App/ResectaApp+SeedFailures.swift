import RedactionEngine

#if DEBUG
// The failures `--seedFailure` can seed, and the name each is spelled by:
// moved here whole from ResectaApp.swift, which is over its line limit.
extension ResectaApp {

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
        .redactionError(.boxesNotPainted(pageIndex: 0)),
        .redactionError(.reconstructionFailed),
        .verificationError(.engineCrash(check: nil)),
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
            case .boxesNotPainted: "redactionError.boxesNotPainted"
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
}
#endif
