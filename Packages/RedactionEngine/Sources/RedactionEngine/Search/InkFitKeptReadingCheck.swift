#if DEBUG
import CoreGraphics
import CryptoKit
import Foundation
import OSLog
import PDFKit

// Debug builds only: a Release build holds nothing of this file.
//
// The ink fit keeps what it read of a page, and the boxes it fitted there, by
// the page's key (`InkTokenCache.key`): the document session, the page's
// number, its text, facts of its largest picture, its shown size and its turn.
// The app starts a session at each document it opens. A test that makes
// several pages and starts none can give two of them one key, and the second
// is then judged by what was read of the first. This check compares the pages
// themselves and tells the test.
//
// A Debug build of the app holds it too, and there it writes one line to the
// log and shows the person nothing. It must never stop the app, and never
// change what a search returns: do not turn that line into a stop.

/// Told when two pages have one key. A test bundle holds a class of the name
/// `InkFitKeptReadingCheck.listenerName` that adopts this; it is looked up by
/// name, so no test has to set anything up. The app has no such class.
@objc protocol InkFitKeptReadingListener {
    /// The test that is running, for the message.
    static func whereNow() -> String
    static func tell(_ message: String)
}

/// What a page draws, as far as a reading kept for it depends on it, taken
/// without drawing: its visible box, the bytes of its content and of the forms
/// it reaches (where its picture and every hidden letter are placed), and the
/// bytes of its pictures. A file opened twice has the same both times, and so
/// have two copies PDFKit writes from one open document. Such a copy has what
/// the open document has on iOS 27 and macOS 27; on iOS 26 PDFKit writes the
/// page's content anew, so there the two differ.
struct InkFitPagePrint: Equatable, Sendable {
    var visibleBox: CGRect
    var content: [Data]
    var pictures: [Data]

    static let boxDiffers = "the place of their visible box on the sheet"
    static let contentDiffers = "where the page puts its picture or its hidden text"
    static let picturesDiffer = "the bytes of their pictures"

    func differences(from other: InkFitPagePrint) -> [String] {
        (visibleBox == other.visibleBox ? [] : [Self.boxDiffers]) + (content == other.content ? [] : [Self.contentDiffers])
            + (pictures == other.pictures ? [] : [Self.picturesDiffer])
    }

    static func read(_ page: PDFPage, cgPage: CGPDFPage) -> InkFitPagePrint {
        let walk = Walk()
        if let dictionary = cgPage.dictionary {
            var one: CGPDFStreamRef?, several: CGPDFArrayRef?
            if CGPDFDictionaryGetStream(dictionary, "Contents", &one), let one {
                walk.content.append(digest(one))
            } else if CGPDFDictionaryGetArray(dictionary, "Contents", &several), let several {
                for index in 0..<CGPDFArrayGetCount(several) {
                    var part: CGPDFStreamRef?
                    if CGPDFArrayGetStream(several, index, &part), let part { walk.content.append(digest(part)) }
                }
            }
            if case .found(let resources) = TextLayerExtractor.inheritedResources(of: dictionary) { walk.objects(of: resources) }
        }
        // The page's own content in its order, then forms and pictures by
        // name, since a dictionary is walked in no stated order.
        let forms = walk.forms.sorted { $0.place < $1.place }, pictures = walk.pictures.sorted { $0.place < $1.place }
        return InkFitPagePrint(visibleBox: page.bounds(for: .cropBox), content: walk.content + forms.map { $0.bytes },
                               pictures: pictures.map { $0.bytes })
    }

    /// The stream's bytes, its filter undone (a JPEG's as stored).
    private static func digest(_ stream: CGPDFStreamRef) -> Data {
        var format = CGPDFDataFormat.raw
        return Data(SHA256.hash(data: (CGPDFStreamCopyData(stream, &format) as Data?) ?? Data()))
    }

    /// The forms and pictures a page's resources reach, each by its path of names.
    private final class Walk {
        var content: [Data] = []
        var forms: [(place: String, bytes: Data)] = [], pictures: [(place: String, bytes: Data)] = []
        private var path: [String] = [], count = 0

        func objects(of resources: CGPDFDictionaryRef) {
            var held: CGPDFDictionaryRef?
            guard path.count < 8, CGPDFDictionaryGetDictionary(resources, "XObject", &held), let held else { return }
            CGPDFDictionaryApplyBlock(held, { name, value, info in
                guard let info else { return true }
                Unmanaged<Walk>.fromOpaque(info).takeUnretainedValue().object(String(cString: name), value)
                return true
            }, Unmanaged.passUnretained(self).toOpaque())
        }

        private func object(_ name: String, _ value: CGPDFObjectRef) {
            var stream: CGPDFStreamRef?, subtype: UnsafePointer<CChar>?
            guard count < 1_024, CGPDFObjectGetValue(value, .stream, &stream), let stream,
                  let dictionary = CGPDFStreamGetDictionary(stream),
                  CGPDFDictionaryGetName(dictionary, "Subtype", &subtype), let subtype else { return }
            count += 1
            path.append(name); defer { path.removeLast() }
            let place = path.joined(separator: "/")
            switch String(cString: subtype) {
            case "Image": pictures.append((place, InkFitPagePrint.digest(stream)))
            case "Form":
                forms.append((place, InkFitPagePrint.digest(stream)))
                var resources: CGPDFDictionaryRef?
                if CGPDFDictionaryGetDictionary(dictionary, "Resources", &resources), let resources { objects(of: resources) }
            default: break
            }
        }
    }
}

/// Holds, for each key, the page that first asked for a reading or a fit, and
/// compares every later page of that key with it. It only looks: it draws
/// nothing, keeps no page alive and changes no answer.
final class InkFitKeptReadingCheck: @unchecked Sendable {
    static let listenerName = "InkFitKeptReadingTold"
    static var listener: (any InkFitKeptReadingListener.Type)? {
        NSClassFromString(listenerName) as? any InkFitKeptReadingListener.Type
    }
    /// `Scripts/release-flag-check.sh` counts this line in both builds.
    static let headline = "two pages have one key in the ink fit's kept readings"

    /// The app's Debug build has no listener: one line in the log, with
    /// nothing of either page in it.
    static let shared = InkFitKeptReadingCheck(whereNow: { InkFitKeptReadingCheck.listener?.whereNow() ?? "" }, tell: { message in
        if let told = InkFitKeptReadingCheck.listener {
            told.tell(message)
        } else {
            DocumentSearcher.inkFitLogger.fault("ink fit: two pages have one key, and one was judged by what was read of the other")
        }
    })

    private struct Seen {
        let print: InkFitPagePrint
        let name: String, place: String
    }
    private let whereNow: @Sendable () -> String
    private let tell: @Sendable (String) -> Void
    private let lock = NSLock()
    private var first: [Int: Seen] = [:]
    private let looked = NSMapTable<PDFPage, NSNumber>.weakToStrongObjects()

    init(whereNow: @escaping @Sendable () -> String, tell: @escaping @Sendable (String) -> Void) {
        self.whereNow = whereNow
        self.tell = tell
    }

    func knows(_ key: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return first[key] != nil }

    /// Called where a page is about to be read or fitted under `key`, once for
    /// each page object. The main thread is let through: it shows only what a
    /// search kept, and that search's page was looked at.
    func look(_ page: PDFPage, cgPage: CGPDFPage, key: Int) {
        guard !Thread.isMainThread else { return }
        lock.lock()
        let known = looked.object(forKey: page) != nil
        if !known { looked.setObject(NSNumber(value: key), forKey: page) }
        lock.unlock()
        guard !known else { return }
        let asking = Seen(print: .read(page, cgPage: cgPage), name: Self.name(of: page), place: whereNow())
        lock.lock()
        let earlier = first[key]
        if earlier == nil { first[key] = asking }
        lock.unlock()
        guard let earlier, case let differences = asking.print.differences(from: earlier.print), !differences.isEmpty else { return }
        tell("""
            \(Self.headline), so this page is judged by what was read of the other one.
            The other page: \(earlier.name), first used in \(earlier.place).
            This page: \(asking.name), used in \(asking.place).
            They differ in \(differences.joined(separator: " and in ")).
            In a test, call DocumentSearcher.startNewInkFitSession() before each page it makes or opens: the app does so at each document it opens.
            If the app opened both, look for a way in that starts no session (ImportService.apply and DocumentState.resetForStartOver do).
            """)
    }

    private static func name(of page: PDFPage) -> String {
        let text = (page.string ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let number = page.document.map { "page \($0.index(for: page) + 1) of \($0.pageCount)" } ?? "a page of a closed document"
        return "\(number), \"\(text.prefix(60))\""
    }
}
#endif
