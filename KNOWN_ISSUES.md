# Known Issues

> Tracked bugs, spec gaps, and implementation constraints.
> Severity: Critical / High / Medium / Low–Medium / Low.
> When fixed, move to the **Fixed** section with the resolution and date.
>
> Open entries hold for the current App Store release (1.4.1). An entry whose "Affects" line begins with Resecta 1.4.0 was written and tested for that version. A line "Fixed in 1.4.1 …" in it says what 1.4.1 changes and what is left; an entry with no such line is still open in 1.4.1. An entry whose fix is on `main` but not yet released stays open until the release that carries the fix.
>
> Resecta 1.4.2 and later will require iOS 27. Version 1.4.1 is the last for iOS 26. Where an entry says a fix is planned for 1.4.2, that fix will need iOS 27.

---

## Open

### KI-1: CGPDFContext Cannot Replace Written Pages (High)
**Affects:** PDF reconstruction, verification

Once `CGPDFContext` writes a page via `endPDFPage()`, it cannot be replaced or removed.
Fill verification therefore runs on the bitmap before a page is written; a failure
re-renders the page once at the lowest resolution tier (150 DPI), and a second
failure fails the run. The post-export
verification pass never rewrites pages. A two-pass architecture that verifies the
whole file in memory before writing is deferred to a later release.

---

### KI-2: PDFPage.characterBounds(at:) Regression (High)
**Affects:** Text-layer handling
**Apple radar:** FB14843671

`PDFPage.characterBounds(at:)` regressed in iOS 18.

**Workaround:** Character positions are extracted through `PDFSelection`
(`TextLayerExtractor.extractCharacters`).

**iOS 26 recheck (2026-06-14):** Still present on the
iOS 26 SDK. The A/B probe `PDFKitTextLayerTests.characterBoundsDirectVsWorkaround_iOS26`
compares the direct API against the workaround on a zero-origin Courier fixture:
`characterBounds(at:)` returns non-degenerate rects but disagrees with the
PDFSelection bounds on every glyph (agree 0/10, max delta ≈ 5.05 pt). A ~5 pt
per-glyph error on a 12 pt face is a redaction-placement risk, so the workaround
is retained and KI-2 stays open. The probe is GREEN while the regression persists
and flips RED if a future SDK fixes the API — the trigger to retire the workaround
and close this issue.

---

### KI-5: os_proc_available_memory() Lags for CGImage (Low)
**Affects:** Rasterization, pipeline integration

`os_proc_available_memory()` does not accurately reflect CGImage allocations due to
mmap/copy-on-write backing. It is not reliable for eviction thresholds; it is used
only for admission pre-flights with a fixed headroom.

**Workaround:** Evict on `didReceiveMemoryWarning` notification, not memory readings.
**Additional mitigation (2026-04-02):** `DocumentSearcher` enforces a `maxOCRPixelDimension` cap of 10,000 pixels. Pages exceeding this threshold in either axis at 300 DPI are skipped for OCR search rather than allocated, and the search results carry a banner naming the affected pages ("Pages 3 and 5 were too large to scan for text — image content there was not searched."). This prevents oversized bitmap crashes in the search path.
**Additional mitigation (2026-05-12):** A `maxOCRPixelCount` ceiling of 36,000,000 pixels (≈ 144 MB RGBA8) supplements the per-axis cap. The per-axis check alone admits a 10000 × 10000 thumbnail (~ 400 MB RGBA8) on near-axis-cap pages; the pixel-count cap skips OCR for those pages too, surfaced through the same too-large-to-scan banner.

---

### KI-9: Per-Page Render Timeout Reports, Not Bounds (Low–Medium)
**Affects:** Redaction pipeline (page rasterization)

Page rendering goes through a synchronous C call with no cancellation points, so the
per-page timeout cannot interrupt a draw in progress — it reports `renderTimeout` for
the affected page only once the draw completes, however long that takes. A page whose
content stream expands through deeply nested Form XObjects (many drawing operators
from a small file) can hold the render well past the timeout, and the Stop Processing
button is likewise ineffective for the duration of that one page's draw. The
documented input caps (payload size, page count, page dimensions) bound input size,
not per-page drawing work.

**Workaround:** None in-app once a page's draw is underway — force-quit if a run
holds far past its progress. The run still fails with `renderTimeout` naming the
page when the draw completes; no output is produced from a failed run.

---

### KI-10: Rectangle Edges Do Not Align to Text Rows (Low)
**Affects:** Rectangle draw tool

While drawing, moving or resizing, a rectangle's edges align to the edges of the boxes beside it; alignment to recognized text rows is not available.

---

### KI-11: Barcodes and QR Codes in Images Are Not Read (Medium)
**Affects:** Image import · Scan · verification

A barcode or QR code in a photo is not read or flagged: text recognition reads printed characters, and neither Scan nor verification decodes codes. A code that carries personal data (a boarding pass, the PDF417 block on an ID card) stays readable in the redacted copy unless you draw a box over it.

---

### KI-12: Some Non-ASCII Passwords Do Not Unlock a Document (Low)
**Affects:** Import (password-protected PDFs)

A password that contains accented Latin letters, such as ä or é, does not open a PDF encrypted with 128-bit or 256-bit AES, even when it is the correct password: PDFKit refuses it, and the password sheet reports that the password did not open the document. A 256-bit AES PDF whose password is written in Chinese characters opens, but Search on that document can stop with "Could not prepare the document for search", and the preview of matches as you type shows nothing, because PDFKit returns no copy of the unlocked document for Search to read.

**Workaround:** Open the PDF with its password in another app, save a copy without a password, and import that copy.

---

### KI-13: Some Images on Typed Pages Are Not Read by Search (Low–Medium)
**Affects:** Search (typed pages that also carry images)

**Narrowed in 1.4.0:** Search now also reads a page's pictures when together they cover at least four fifths of the page (see KI-40), and says when it left small pictures unread, as in "Small pictures on 1 page, such as logos and stamps, were not searched." Still affected: a small picture, such as a thumbnail photo, a logo or a stamp, is still not read; a small picture written inline in the page's drawing instructions is not read and not counted in that line; and text drawn as outlines is not read.

On a page with a text layer, Search also reads the page's images for text when one image holds at least 250,000 pixels, or at least half as many pixels as the page itself has at 100 dpi; when the page's pictures together cover at least four fifths of it, or how they are painted cannot be followed; or when the page's text layer is very short for its size (a stamp or a Bates line over a scan). Otherwise it does not read text in a smaller image (a thumbnail-sized photo), in an image written inline in the page's drawing instructions, or in text drawn as outlines rather than as characters. When you have applied at least one result of a typed search, the check after export reads every page of the redacted copy for that term and can report it if it is left in such an image. Since 1.4.1 it does the same for a typed search that listed no match, unless a term in it is very short. Names found by Scan are not checked that way.

**Workaround:** Draw a box over the image. The checks do not look for another copy of what such a box covers; see KI-106 for what to do as well.

---

### KI-14: The No-Match Message Does Not Qualify Another App's OCR Text (Medium)
**Affects:** Search (scanned PDFs whose text layer was made by another app's OCR)

When Search reads pages by text recognition and a search returns no match, the message says how many pages were read that way, because a misread word does not match. A scanned PDF whose invisible text layer was made by another app's OCR is counted as a page with text, so a search with no match on it shows the plain "No occurrences in the document" message, although that layer can hold the same misreads.

**Workaround:** Check scanned pages by eye, or search a shorter part of the term.

---

### KI-15: A Word Split by a Hyphen Across Two Lines Is Not Matched Whole (Low)
**Affects:** Search

**Fixed in 1.4.0 for most such words:** Search now matches a word that a hyphen splits across two lines, whether you type it whole or with its hyphen. Still affected: a word split beside a digit, between a small letter and a capital, or beside a letter of a script with no capitals, which matches only when you type it with its hyphen, as a case number or a double surname is typed; a word whose line-end hyphen is stored as a soft hyphen, which matches only when you type it whole; a word split across the end of a page; a search in Regex mode; and a phrase with more than one such word, when you type one of them whole and another with its hyphen.

Before 1.4.0, a word that a hyphen splits across two lines was matched as two separate words, so a search for the whole word did not match it. The same held for a name or a number that breaks after its own hyphen, such as a double surname or a case number.

**Workaround:** Search for each part, or draw a box over the word.

---

### KI-16: A Photo Kept Only in iCloud Does Not Import Offline (Low)
**Affects:** Import (Photos)

A photo whose full-size copy is kept only in iCloud, as with Optimize iPhone Storage, has to be downloaded by iOS before Resecta can read it. Without a network, iOS cannot download it, and the import stops with "The file could not be read. It may be damaged, locked by another app, or temporarily unavailable." One such photo stops the whole pick.

**Workaround:** Connect to a network and pick the photos again, or open each photo in the Photos app first so iOS downloads it.

---

### KI-117: A HEIC File That Holds Several Pictures Is Imported as One Page (Low)
**Affects:** Resecta 1.4.0 and 1.4.1, import, for a HEIC or HEIF file that holds more than one picture.

A HEIC or HEIF file can hold more than one picture, for example a form of several pages that another app saved as a picture. Resecta imports the file's main picture as one page and does not say that the file held more. (A JPEG or PNG that holds more than one picture is refused instead.) Nothing is changed in the original. But a page you meant to redact can be missing from what you redact and share.

**Workaround:** After you import, compare the number of pages with the original. Save one picture for each page, or print the pages to a PDF, and import that.

**Fix:** Planned for 1.4.2, which will say at import how many pictures the file held.

---

### KI-17: On a Photo or Scanned Page, a Search Box Covers the Whole Line (Low–Medium)
**Affects:** Search (text read from a picture: a photo, a screenshot, a scan, or a photo on a typed page); hand-drawn boxes on pages with no text layer

**Narrowed in 1.4.0:** A Text search on a photo or scanned page now boxes the words it matched. A box placed by Scan or by a Regex search still covers every line that holds the match, and so does the part of a Text match that touches a word that text recognition gave no box of its own.

On a page that is a picture, such as a photo, a screenshot or a scan without its own text, Search reads the text with on-device text recognition. Before 1.4.0, and still in the cases above, a box placed from a Search or Scan match on such a page covers the whole line that holds the match, so the other words on that line are covered too. In 1.4.1, Scan can also list a word on a scan in two rows where 1.4.0 listed it in one (KI-105). By the code, the box of a ticked row covers the word whether or not the other row is ticked, so to keep such a word readable, untick every row that names it, or remove the box before you tap Redact.

A box you draw by hand on a page with no text layer (a photo, a screenshot or a scan without its own text) is not read by any check: no words are captured under it, so the checks cannot tell what it covers. The Boxed Text in the File check notes how many hand-drawn boxes added no term (a box that covers its whole page, or one on a page with no text layer). The results also list the second kind, under "Text under hand-drawn boxes not read", with links to their pages. A box drawn over a picture on a typed page is not listed there; for both kinds, see KI-106.

**Workaround:** Before you tap Redact, select the box and drag its handles in to the word, leaving a margin around its letters: a box drawn to the edges of the letters can leave part of them readable. A box that fits a word shows how long the word was. Where that matters, leave the box as wide as the line. If Scan listed something else on the same line, keep the box over both: the second result may have no box of its own (KI-97). Check the page in the preview before you share. For a box you drew by hand on a page with no text layer, check in the preview that the box covers what you meant. If the editor says "Some boxes here may miss part of a word" (in 1.4.0: "Some boxes here are larger than their words"), check each box on that page and do not shrink it: a smaller box can leave part of a word readable. Where print shows beside a box, draw another box over the print.

---

### KI-19: A Filled PDF Form Exports with Its Field Values Removed (Low–Medium)
**Affects:** Export (PDF forms whose fields were filled in before you opened them)

A value typed into a PDF form is kept with its field, not drawn into the page itself. Resecta rebuilds the redacted copy from the page's own content, so the copy carries no field values: a filled form exports with its fields blank. Resecta does not draw field values into the page it exports. The notice shown at import says how many fields that store a value are not carried into the copy. A tick or a value that a field only shows, a signature's drawing and a button's picture are not counted.

**Workaround:** Flatten the form in another app before you import it, so its values become part of the page, then mark any values you need to redact and check the preview before you share.

---

### KI-110: Resecta Does Not Open a Fillable Form That Carries Scripts (Low)
**Affects:** Resecta 1.4.0 and 1.4.1, import, for a PDF that holds JavaScript. Many fillable forms do. Earlier versions have not been tested.

Many fillable PDF forms carry small programs, called scripts, that add up totals or check what is typed into a field. Resecta does not open a PDF that holds a script or an action that starts another program. It stops at import and says: "This document contains JavaScript or a launch action. Resecta does not import documents with active content. Print or export the document to a new PDF from another app, then import it again."

This is meant. Resecta does not run such content, and it does not try to tell a harmless script from a harmful one: a file that holds either is refused. The rule also refuses ordinary forms whose scripts do nothing more than arithmetic.

By a count outside the app, with a model of this rule, 14 of 19 blank fillable forms published by government offices in the United States, Canada and the United Kingdom would be refused.

In a test with 1.4.1 on the iOS 26.4.1 simulator, a blank tax form, as the office that issues it publishes it, was refused with the message above. The same form, filled in and printed to a new PDF on a Mac, was imported: what had been typed into it was on the page, Search listed it, and after Redact it was covered. Printing to a new PDF on an iPhone has not been tested, and 1.4.0, which has the same rule, has not been run.

**Workaround:** On a Mac: print the form to a new PDF and import that file.

On an iPhone or iPad (tested with Apple's own viewer and made test forms on the iOS 26.4.1 simulator): open the form, choose Share, then Print; change the paper size in the print options; then share the print preview to Files, and import that file. Printing without changing an option saves the same file again, and Resecta refuses it again. The new file shows every field as plain text, also fields the form itself hides, so read each page before you redact.

A simpler way that also works: take a screenshot of each filled page and import the pictures. The copy is then only as sharp as the screen, and it shows whatever else was on the screen.

Do not use the viewer's own Export for this. As a PDF it keeps what you filled in as form fields, which Resecta's copy leaves out (Resecta tells you so). As a picture it saves a form of several pages as one file, of which Resecta opens only the first page.

Whichever way you take, check in the new file that everything you filled in is there before you import it.

---

### KI-20: On iOS 27, Text Read from Images Can Differ (Medium)
**Affects:** Search in text read from a picture (a scan, photo or screenshot) on iOS 27

**Narrowed in 1.4.0:** a search of two or more words now also matches where text recognition reads two of them as one, when the reading still shows where one word ends, such as a small letter followed by a capital ("JaneDoe") or a letter beside a digit. Still affected: a word read wrongly; two words read as one where they meet between two small letters, at a capital followed by a small letter, inside a run of capitals or between two digits, or where one of them is a single letter or digit, such as a middle initial; and the taller box beside a border line on a scan that carries its own hidden text.

On iOS 27, text read from images (scans and photos) can differ from iOS 26: a word may be read wrongly, or two words read as one, so Search may miss a term on such a page; check the page in the preview before sharing. On a scan or photo that carries its own hidden text, a Search box over a small word next to a border line can be drawn taller than the word on iOS 27, and Resecta then says the box was widened. Where text recognition reads no text on a scanned page in its first reading, Scan lists nothing from that page, though Search also uses a second, faster reading there and can list words; Resecta then says "Text recognition found no text on page 3, but the page may not be blank. Check it by eye.", with the page's own number. How often a page reads so has not been measured.

**Workaround:** Check each such page in the preview before sharing, and draw a box over anything Search missed.

---

### KI-21: A Multi-Word Search Can Miss Text Split Within One Scanned Line (Medium)
**Affects:** Search in text read from a picture (a scan, photo or screenshot), on iOS 26 and iOS 27

On a scanned page, a name that iOS reads as two separate pieces of one line may not be found by a multi-word search; search each word of it on its own as a fallback.

**Workaround:** Search each word of the name on its own, check each such page in the preview before sharing, and draw a box over anything Search missed.

---

### KI-22: On iOS 27, Name Detection Can Miss Names (Medium)
**Affects:** Names in Search and Scan on iOS 27

**Narrowed in 1.4.0:** each Scan now first checks that the system's name model tags a name in a fixed sample sentence, and when it tags none, Resecta says "Name detection degraded — the on-device name model isn't available on this device. Other detectors still run." Still affected: a name model that tags the sample but misses names in your document gives no notice.

On iOS 27, the system's name model can be unavailable or unreliable. After the iPhone has been on for a long time Resecta may detect no names and says so; in some sessions it can miss names without a notice. Restarting the iPhone may bring name detection back.

**Workaround:** Check each page in the preview before sharing, search for each name you need removed, and draw a box over anything Scan missed.

---

### KI-107: On a Short Line of a Form, Scan Can List Only One Word of a Name, or None of It (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Scan, at every Detection Sensitivity setting, for a name on a short line of a form, after a label such as "Patient:" or "Client:". Tested on a Mac, and with the code for 1.4.1 on the iOS 27.2 simulator, on typed pages; not tested on iOS 26. KI-22 is about a name model that is missing or unreliable on iOS 27; here the model is at work and still leaves these words out. Earlier versions have not been tested.

Scan looks for a name in two ways. The system's name model marks single words it takes for names. And after one of a few labels it knows, such as "Patient:" or "Plaintiff:", Scan reads the words after the label as one name. On a short line of a form, with no sentence around the name, the name model marks fewer words, above all a name that is also an everyday word, such as Price, Young, Rose or Stone. Scan then lists only one word of the name, or none of it.

**Only one word.** In "Patient: Susan Price" the name model marks "Susan" and not "Price". Scan lists one Name row that reads "Susan". The label's reading held both words, but where the two give a result in the same place Scan keeps the one it is more sure of, which is the name model's, and drops the other whole. After Apply, "Price" has no box and stays printed.

**None of it.** In "Client: Linda Young" the name model marks neither word, and "Client:" is not a label Scan knows. Scan lists nothing for the line.

No check reports either: the Detection Sweep does not look for names.

In a test on a Mac with the 1.4.0 code and the code for 1.4.1, which gave the same results line for line, ten made-up names were each put after eight labels, one line to a typed page: 80 lines. At Balanced, which is the default, and at Sensitive, Scan listed both words on 43 lines, only the first name on 16, and nothing on 21; at Conservative, on 37, 16 and 27. "Susan Price" and "Ellen Whitefeather" lost the surname after every label. "Linda Young", "David Rose" and "Emily Stone" were listed only after "Patient:" and "Plaintiff:". "John Smith" and "Michael Brown" were listed whole every time. A name alone on its line, and one after "Signed:", tried once each, were not listed. In a sentence, such as "Susan Price signed the form on Monday.", both words were listed. The names were picked for the test, and half of them are everyday words, so real forms can differ. On the iOS 27.2 simulator the code for 1.4.1 gave the same result on 78 of the 80 lines; at Balanced and at Sensitive, Scan listed both words on 44 lines, only the first name on 15, and nothing on 21.

In an earlier count with the 1.4.0 code on a Mac, at Balanced, on 1,100 made-up documents with typed pages that held 2,837 made-up names of two words each, a word of the name had no box for 201 names. For 113 of them the reading Scan dropped held that word. Of the made-up names, those chosen as American Indian and Alaska Native names were covered whole 448 times of 547, those of the four other groups 94 to 97 times in 100. The dropped reading is one of two counted causes of that difference. The labels in those documents are ones Scan knows.

At the Conservative setting Scan does not use the label at all, and this is meant: it lists a name only where the name model marks the word and Resecta's own list of names supports it. In the count on 1,100 documents, at Conservative, a word of the name had no box for 1,064 of the 2,837 names.

**Workaround:** Search for each name you know is in the document; do not wait for Scan to list it. Run a Text search for each word of the name, tap Select All, then Apply. Then read each Name row in Scan's list against the page: where a row holds only part of a name, search for the word it left out, or draw a box with Rectangle over it. Changing the setting does not mend this: Sensitive drops the same reading, and Conservative lists fewer names. Look at each page in the preview before you share.

---

### KI-28: On a Scanned Page That Reads Sideways or Upside Down, a Multi-Word Search Can Miss Text That Runs onto the Next Line (Medium)
**Affects:** Search in text read from a picture (a scan, photo or screenshot)

**Fixed in 1.4.0 for most such pages:** Search now matches a phrase that runs onto the next line on a scan whose print reads sideways, upside down or at a slant, where at least three lines of two or more words run the same way. Still affected: a page with fewer such lines, such as a short label, and a line set at a different angle from the rest of the page, such as a stamp.

Before 1.4.0, and still in the cases above, a name, address or other phrase that ends one line and continues on the next, on a scanned page whose print reads sideways or upside down as the page is shown, is not found by a search for the whole phrase. No box is placed on it, so it stays readable in the export. Verification can miss it too: since 1.4.1 its Search Re-check also runs a typed search that listed no match, but it looks for the phrase the same way.

**Workaround:** Search each word of the phrase on its own, check each such page in the preview before sharing, and draw a box over anything Search missed.

---

### KI-33: On Some Scanned Pages, a Box From Search or Scan Can Sit Off the Printed Word (High)
**Affects:** Search and Scan (scanned pages that carry their own text: the printed word; in a Searchable export made with 1.3.1 or earlier, also a neighbouring word's hidden copy)

**Narrowed in 1.4.0.** Resecta now moves the box onto the printed word on two more kinds of scanned page: where the scanner stored the page as many pictures that together cover at least four fifths of it, and where visible text lies under pictures that cover at least four fifths of the page. Still affected: a scanned page whose pictures cover less of the page than that; a page whose pictures are stored with a transparency mask, drawn see-through or drawn as a repeating fill over visible text; a line of text that starts outside the picture and runs under it; and text hidden in another way, such as white text.

Some scanned PDFs carry a layer of text with the picture of each page, which is what makes them searchable. That layer does not always line up with the printed words: a word's hidden copy can sit a little to one side of where it is printed. On some scanned pages Resecta does not move a box from Search or Scan onto the printed word, for example where the scanner stored the page as many small pictures, or where the text lies under the picture and is not invisible. There a box placed from a Search or Scan match, and left where it was placed, covers the text's place, not the print. Part of the printed word, or all of it, can stay readable, and the hidden copy of a neighbouring word whose print the box covers can stay in a Searchable export, where it can be selected, copied, and searched. Verification can miss the printed part: every check can pass. Nothing in the app says that a box was not moved onto the print. In the editor, before you export, the box sits off the printed word, and the preview shows the print beside the fill.

**Workaround:** Before you export, check that each box on a scanned page covers the printed word. Where print shows beside a box, leave that box where it is and draw another box by hand over the print. Check each page in the preview before you share. On a page that holds the same name more than once, check that every copy has a box: see KI-96.

**In 1.4.0:** Resecta no longer offers Searchable Redaction, so a neighbouring word's hidden copy no longer stays in an export; the printed word can still stay readable, as described.

---

### KI-37: Text Under an Annotation in the Original Is Visible in the Export, and Share Does Not Always Say So (Low–Medium)
**Affects:** Export (documents with annotations over text, such as highlights, form fields, boxes or stamps)

**Narrowed in 1.4.0:** a line drawn across text, or an annotation of a kind Share did not check before (other than an underline, a strike-out, a squiggly line, a note, a link or a pop-up, which are never named), is named in Share's "Share with covered text?" question when its drawing hides at least 60% of any one word under it, on a page whose text layer reads.

An annotation, such as a highlight, a form field, a box or a stamp, is kept with the page, not drawn into the page itself. Resecta rebuilds the redacted copy from the page's own content, so the exported file is built without annotations, and text an annotation covered in the original is visible in the export unless a redaction box covers it. For most annotations a notice at import says so, and when you tap Share, Resecta asks "Share with covered text?" and names the pages where an annotation covers text that no redaction box covers. On a page whose text layer does not read, such as a scan or photo, that question can miss a highlight or a form field that is much larger than the text it hides: one drawn over a word or a line at its edge and clear over the rest of its area. The page is then not named at Share, and for a form field with no value the notice at import can be missing too. On a scan that also holds ten or more characters of stored text, such as "Page 3 of 12" added by an app or the scan's own hidden text, the question covers only a mark with some of that text under it. No check looks for such text: the checks read the exported file, where the annotation is gone and the text is ordinary page text. A check can report it when you applied a search for the same words, or when it is a kind the Detection Sweep looks for. On a scan, Search and Scan can miss the text too (KI-81).

A redaction box that stops a little short of an annotation can still count as covering it. Resecta tests 48 spots spread over the annotation, 12 across and 4 down, and takes it for covered when a box lies on every one; it does not compare the whole areas. So a box can end up to an eighth of the annotation's height short of its top or bottom, or a little short at its sides, and a narrow gap can lie between two boxes. The page is then not named at Share or in the results, and the text the annotation hid in that strip is readable in the export. On a tall annotation, such as a dark box over half a page, the strip can hold several lines. In a test of this rule with the code for 1.4.1 on the iOS 26.4.1 simulator, a box that left a tenth of an annotation's height open, a strip 40 points high on a Letter page, counted as covering it; three lines of print fit in such a strip. The 1.4.0 code, which has the same rule, has not been run.

**Workaround:** Before you tap Redact, draw a box with Rectangle over any text an annotation covers that must stay hidden. Where the whole annotation must stay hidden, draw the box past each of its edges, not just up to them. Check each such page in the preview before you share: the preview shows the redacted copy, which has no annotations.

---

### KI-38: A Phrase That Continues on the Next Page Is Not Found by Search (Low–Medium)
**Affects:** Search

**Fixed in 1.4.0 for most such phrases:** Search now matches a phrase that starts on the last line of one page and continues on the first line of the next, with a box on each page. It looks past a running header or footer of up to three lines that is the same on both pages apart from its digits. Still affected: a Regex search; a phrase where either page is read by text recognition, such as a scan or a photo; a phrase that takes more than one line on either page, such as a name and address on three lines; a phrase with other text between its two parts, such as a footnote, a longer header or footer, a header that starts on the second page, or a page number in Roman numerals or in words; and a phrase whose first line on the new page is like one of the first three lines of the page before, or whose last line on the old page is like one of the last three lines of the new page, such as the same city in an address list. Inside one page the same happens where each line begins with its number, as in a deposition transcript: a name that runs from the end of one line onto the next has that number between its two words, and a search for the whole name does not list it; this has not been tested.

Before 1.4.0, Search read one page at a time. Then, and still in the cases above, a name, address or other phrase that starts on the last line of one page and continues at the top of the next is not found by a search for the whole phrase. No box is placed on it, so it stays readable in the export. If the phrase appears nowhere else, Search shows its no-match message; if it does, nothing marks the one at the page break. Verification does not report it: since 1.4.1 its Search Re-check also runs a typed search that listed no match, but it reads the exported pages one at a time. Where Search did list such a phrase and neither of its two boxes is there, because you left the match unticked or deleted both boxes, while the same search was applied in other places, the Search Re-check does not report the phrase either, though it is printed; where only one of the two boxes is missing, it does. This has not been tested.

**Workaround:** Search each word of the phrase on its own, check the last line of each page and the first line of the next in the preview before sharing, and on a page with numbered lines the end of each line, and draw a box over anything Search missed.

---

### KI-40: On a Scan Stored as Many Small Pictures, Search Does Not Read the Picture (Medium)
**Affects:** Search (scanned pages that carry their own text)

**Fixed in 1.4.0 for most such pages:** Search now also reads a page's images for text when its pictures together cover at least four fifths of the page, however many pieces they are stored in. A scanned page whose pictures cover less than four fifths of the page can still be affected.

On a page with a text layer, Search also reads the page's images for text when one image holds at least 250,000 pixels, or at least half as many pixels as the page itself has at 100 dpi, or when the page's text layer is very short for its size. Some scanners store a page's picture as many narrow strips, each smaller than that. Before 1.4.0, and still where the strips together cover less than four fifths of the page, Search reads such a page's own text and does not read the picture, with or without Include OCR Pages. A word that is printed on the page but missing from that text, or spelled differently in it, is not found, and nothing in the app says the picture was not read. No box is placed on it, so it stays readable in the export. When you have applied at least one result of the same search, the check after export reads every page of the redacted copy for that term and can report it. Since 1.4.1 it does the same for a typed search that listed no match, unless a term in it is very short. Where text recognition does not read the word as you typed it, it is not reported, and every check can pass.

**Workaround:** On a scanned document, look over each page for the words you searched for, check each such page in the preview before sharing, and draw a box over anything Search missed.

---

### KI-41: On Some Typeset Pages, a Multi-Word Search Can Miss Text on a Tightly Set Line (Medium)
**Affects:** Search on typed pages whose lines are justified, such as pages made with pdfTeX, which many LaTeX documents use

**Fixed in 1.4.0 for most such lines:** a search of two or more words now also matches where the page runs the words together, wherever the letters show where one word ends and the next begins: a small letter then a capital, a letter beside a digit, or a mark such as a comma. Still affected: a Regex search; words that meet between two small letters, inside a run of capitals or between two digits; a one-letter or one-digit word, such as a middle initial; and, with Whole word on, a phrase run into a neighbouring word.

On such a page, the text the page carries can leave out the space between words on a tightly set line: "between Halvorsen Marine Supply, Inc." is read as "betweenHalvorsenMarineSupply,Inc." Search matches what you type against that text. Before 1.4.0, and still in the cases above, a search for two or more words, such as a full name or a company name, does not match them on that line. No box is placed there, so the words stay readable in the export. When you have applied at least one result of the same search elsewhere in the document, the checks after export read every page of the redacted copy for that text and can report it: Text Recognition of Each Page and Search Re-check can flag the page, and the results then read Needs Review. Since 1.4.1 the Search Re-check also runs a typed search that listed no match, unless a term in it is very short, and can flag the page. Text Recognition of Each Page is not told of such a search.

**Workaround:** Search each word of the name on its own with Whole word off, check each such page in the preview before sharing, and draw a box over anything Search missed.

---

### KI-43: A Word Drawn at Zero Size Can Get a Box Over Other Words (Low)
**Affects:** Search and Scan (typed pages that carry a word drawn at zero size, as in a tampered or unusual file)

**Narrowed in 1.4.0:** on pages whose drawing Resecta can follow letter by letter, where a word drawn at zero size starts a printed line, a box for a printed word at the end of that line now reaches the word's last letter. Still affected: a box for the zero-size word itself is still placed where the system's PDF reader reports it and can cover printed words you did not search for; and on other pages (see KI-44), a box at the end of such a line can still stop short of its last letter.

A PDF page can carry a word drawn at zero size: the word is part of the page's text, but nothing of it is printed. When Search or Scan matches such a word on a page that also has printed text, the box is placed where PDFKit, the system's PDF reader, reports the word, and that box can lie over printed words you did not search for. When you apply it, those words are covered in the export. The box shows in the editor, and the covered words show in the preview before you share. No check after export reports it. When such a word starts where a printed line starts, a box for a printed word at the end of that line can also stop short of the word's last letter, so part of that letter stays printed in the export. The word cannot be read from what is left, and no check after export reports this either.

**Workaround:** Before you tap Redact, check that each box Search or Scan placed covers only what you searched for. Where one covers other words, select the box and drag its handles in, or delete it. Check also that each box covers the whole of the word you searched for; where one stops short, drag its handle out over the rest of the word.

---

### KI-44: On Text Drawn Back Over Itself, a Box Can Miss the First Letter of a Word (Low)
**Affects:** Search and Scan (typed pages where text is drawn back over text printed before it, as some form fillers and overprinted documents do)

**Fixed in 1.4.0 on pages whose drawing Resecta can follow letter by letter:** Search and Scan now take the box out to the word's first letter where the page draws it. Still affected: a page that draws any of its text in a font other than a simple Type 1 or TrueType font (a composite font, as many East Asian documents use, or a font drawn by its own procedures); a page whose text the system's PDF reader gives in another order than the page draws it; a page that draws the word's first letter rotated, slanted or mirrored (as when a page makes italic by slanting an upright font); and a page built in one of a few rarer ways Resecta does not follow.

A PDF can move its drawing position back over text it has already printed, so that a word is printed partly over the one before it. Before 1.4.0, and still on the pages named above, when Search or Scan matches a word drawn this way, the box is placed where PDFKit, the system's PDF reader, reports the word, which can start after the word's first letter. When you apply it, that letter stays printed in the export. The rest of the word is covered. The checks after export do not report the letter as readable. Ordinary letter spacing does not cause this.

**Workaround:** Before you tap Redact, check that each box covers the whole of the word you searched for; where one stops short, drag its handle out over the rest of the word, or draw a box over it with Rectangle.

---

### KI-49: When an Address Appears Twice on One Page, Scan Can Miss the Second Copy (Medium)
**Affects:** Scan (an address that appears twice on one page, on typed or scanned pages)

**Fixed in 1.4.0 for most such pages:** Scan now places and boxes each copy of an address that appears more than once on a page on its own lines, on typed and scanned pages, including where the page's text runs one line into the next. Still affected: where the page's own lines cannot place a repeated address, a copy can still take the first copy's box, and is then left without a box of its own.

Before 1.4.0, and still where the page's own lines cannot place a repeated address, Scan can place a box on the first copy of an address and none on the second. No box is placed on the second copy, so it stays readable in the export. Not every page with a repeated address is affected.

**Workaround:** Where an address appears more than once on a page, check before you tap Redact that each copy has its own box, and draw a box with Rectangle over any copy that has none. Check each such page in the preview before sharing.

---

### KI-105: Scan Can List the Same Address, Name or Number Twice (Low)
**Affects:** Resecta 1.4.0 and 1.4.1, Scan, on typed pages and on scans. Earlier versions have not been tested.

Scan can list something that is printed once in two rows or more. It is mostly an address. There are two kinds:

- **One row holds more than the other**, such as a label or the line above the address. This was seen on typed pages and on scans.
- **Both rows have the same words**, or nearly the same. This was seen on scans and on typed pages with a picture, and there also with a name or a phone number.

The boxes of such rows lie on each other. Two rows can also be two copies on the page, and the list does not say which it is.

Each row has its own tick, and a ticked row gets its box. If you tick both, both places are covered, mostly with two boxes, and Apply counts each box. So the number of results it says it marked can be higher than the number of things on the page. To leave the text printed, untick both.

In 1.4.1, on a scan or photo, the results can also ask you to look where nothing is wrong. With both rows ticked, every line of an address can be covered, and the Search Re-check still says "1 match has no redaction box" and names the page. This was seen in the app on the iOS 26.4.1 simulator on one made-up page, with "18 HARBOR ST" above "LA MESA CA 91942"; 1.4.0 does not list that address there. It did not come on a tilted page with the same address, or on three pages with another city or house number. By the app's rules it takes a house number with no other digits than 0, 1, 5 and 8. Look at that page in Preview Redacted Document: if everything you ticked there is covered, nothing more is needed.

In a test on a Mac, Scan ran at Balanced on 43 typed pages and on 376 pages that were scans, or made to look like scans (28 files, versions of two made-up documents). The 1.4.0 code and the code for 1.4.1 listed an address twice on the same pages: one row held more than the other on 27 of the typed pages and 220 of the scanned ones, and both had the same words on 78 of the scanned ones. On 6 other scanned pages the code for 1.4.1 listed a name or a phone number twice that the 1.4.0 code listed once. On the iOS 26.4.1 and iOS 27.2 simulators, the code for 1.4.1 listed addresses twice as well. No iPhone was used.

**Workaround:** Go by the page, not by the number of rows. Tap each of the two rows and look at the place it shows. If both show the same print, treat them alike: tick both, or untick both. If they show two copies, check that each copy you want covered has its box. Look at the page in the preview before you share the file.

---

### KI-52: Where a Font Gives Its Letters No Width, Search or Scan Can Miss a Word (Medium)
**Affects:** Resecta 1.4.0, Search and Scan, on typed pages that print a word in a font whose own table gives every letter no width, as in a damaged or unusual file.

A PDF font carries a table of how wide each of its letters is. In some damaged or unusual files, such as ones made by a broken converter, that table gives every letter in the font no width. What Resecta does then depends on the page:

- **Every letter on the page has no width, and its words are drawn in one piece**, so their letters print on top of each other. Search and Scan match nothing on the page, and each says "Text recognition found no text on page 1, but the page may not be blank. Check it by eye." The words stay printed unless you cover them yourself.
- **The letters of such a word are placed one by one, apart from each other.** Scan can flag nothing on the page and shows no notice. On the page tested, an e-mail address set this way among ordinary lines gave "No items flagged", and the address stayed printed. A word typed into Search and set the same way was found and covered. On another page made for a test, Search did not list an address set this way.
- **Such a word is drawn in one piece among ordinary lines.** Its letters print on top of each other at one spot. Search and Scan found it. On one page tested the export covered it; on another, the match was listed with no box, and a match with no box is not covered.
- **A phrase runs onto a second line set in such a font.** On the page tested, a typed search for a name ran onto such a line: its first line got a box, and the second line got none and stayed printed. For a match from a Text, Multi-term or Regex search, the Search Re-check then reads Failed: "1 match is only partly covered by its redaction box on page 1." A Scan match, or a match that runs across a page break, is not checked this way.

**Workaround:** Where Resecta says "Check it by eye", or where Scan flags nothing on a page you can see holds something to remove, draw a box over it with Rectangle and export again. Before you share an export, open it and check that each word you meant to remove is covered.

---

### KI-53: On a Line Printed as a Mirror Image, a Word Found by Search Can Be Left Partly Uncovered (Medium)
**Affects:** Resecta 1.3.0 and 1.3.1, Search, on typed pages that print a line as a mirror image, as in a damaged or deliberately made file. Measured for Secure Rasterization; Searchable Redaction exports have not been tested. Earlier versions have not been checked. Resecta 1.4.0 was measured on such lines with boxes from Search and Secure Rasterization, and left no part of the searched word printed; in 1.4.0, boxes from Scan and scanned pages have not been tested.

**Fixed in 1.4.0 for Search on typed pages, as far as tested:** the paint of a box Search places on such a line is now checked against the ink of the letters it covers, as a box on an upright line is. Measured on 13 typed pages with a line reversed left to right or flipped top to bottom, in type from 8 to 48 points, exported with Secure Rasterization at 150 and 300 DPI: 1.4.0, with Cover Other Words on and off, left no part of the searched word printed in any of its 52 exports, where 1.3.1 left 5 to 36% of the word's ink printed in each of its 26 exports of the same pages. The measurement ran Resecta's redaction engine on a Mac, not the app on an iPhone. Not tested in 1.4.0: a box placed by Scan, and a scanned page.

A PDF page can print a line as a mirror image: reversed left to right, so that its letters face the other way and the line reads from right to left, or flipped top to bottom. When Search matches a word on such a line, the box is placed where PDFKit, the system's PDF reader, reports the word. On such a line that place is shifted up or down from the printed letters, so the box covers only part of their height. In 1.3.0 and 1.3.1, a box from Search grows over ink that crosses its edge before it is filled, but by no more than about a quarter of the box's height. The letters run past the box by more than that, so part of the word stays printed in the export.

On the pages tested, with the word printed in 24-point type, the letters ran about 12 points (about a sixth of an inch) past the edge of the box Search placed, and about a third of the word's ink stayed printed, in a strip along the top or the bottom of the word. This was the same for a line reversed left to right and for one flipped top to bottom. On lines turned upside down, sideways or at a slant, but not mirrored, the whole word was covered. Boxes placed by Scan were not tested.

**Workaround:** Update to 1.4.0. If you use 1.3.1 or an earlier version, or if in 1.4.0 the box on such a line was placed by Scan or the page is a scan, open the exported file before you share it and check that each word you boxed is covered. Where one is not, draw a box over it with Rectangle and export again. If the page is turned, see KI-47 first.

---

### KI-54: VoiceOver Cannot Draw, Move, or Resize a Box (Medium)
**Affects:** The editor, with VoiceOver on

With VoiceOver, you can select a box and delete it, but you cannot draw, move, or resize one.

**Workaround:** Use Search or Scan to place boxes.

---

### KI-55: On a Page Laid Out in Two Columns, Scan Can Leave a Line of an Address Out (Medium)
**Affects:** Scan (addresses on pages laid out in two columns, such as a statement with an address on one side and an account summary on the other)

Scan builds an address from the lines of the page, and it reads each line across the whole width of the page. Where another column has words at the same height as the address, Scan reads them as part of the address's lines. The address can then be boxed together with the other column's words, which only covers more than you asked for, or one of its lines, such as the street line, can be left out of the address. A line left out gets a box only if another of Scan's detectors or a search of yours matches it.

**Workaround:** On a page laid out in two columns, check before you tap Redact that every line of each address has a box, and draw a box with Rectangle over any line that has none. Check each such page in the preview before sharing.

---

### KI-57: On a Page Text Recognition Reads as Empty, Verification Can Pass Without Reading It (Medium)
**Affects:** Verification (Text Recognition of Each Page, Search Re-check and Detection Sweep), on a page of the exported file that has print on it but on which text recognition reads no text, such as a page whose only print is a single line

A page exported with Secure Rasterization holds only a picture, so these three checks read it with text recognition. Text recognition can return no text for a page that has print on it; a page whose only print is a single line is one known case, and a page in Chinese or Thai can be another (KI-89). The checks then count the page as read, with nothing on it, so each can pass and the results can read "Checks Passed", although nothing on that page was read. A term left uncovered on such a page is not reported. Since 1.4.1 there is one exception: after a typed search that listed no match, unless a term in it is very short, the Search Re-check reads "Could not verify" where such a page shows print that no box covers. It can miss very light print and print right beside a box, and on a scan of a blank page a speck is enough for it.

**Workaround:** Before you share an export, open the exported file and look yourself at each page with little print, such as a page with a single line, and at each page in a script other than Latin (KI-89). Where a term you meant to cover is still printed, draw a box over it with Rectangle and export again.

---

### KI-59: A Never-Flag Term Inside a Longer Value Can Leave the Rest of That Value Without a Box (Low–Medium)
**Affects:** Resecta 1.4.0, Scan, with a word on the Never Flag list (Settings → Custom Terms) that is part of a longer value Scan detects, such as the letters of a license plate

Scan can read part of a longer value, such as the letters of a license plate, as a result of its own, and it can keep that part as the result and give it one box over the whole value. When that part is on your Never Flag list, Scan leaves its result out, and the rest of the value is then judged on its own. Scan lists a result only when it has enough evidence for it at your Detection Sensitivity setting, so the rest of the value, such as the plate's digits, can be left without a box.

**Workaround:** Before you tap Redact, check that each value holding a word on your Never Flag list has a box over the rest of it, and draw a box with Rectangle over any part that has none. Or leave that word off the Never Flag list.

---

### KI-60: A Number with Hyphens Can Go Unreported on an Exported Page When Text Recognition Reads a Space in It (Medium)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page, Detection Sweep, and the Search Re-check's re-run of a typed search on the exported page), on a page exported with Secure Rasterization that prints a number with hyphens, such as a Social Security number. Earlier versions have not been tested.

A page exported with Secure Rasterization holds only a picture, so these checks read it with text recognition. Text recognition can read a space beside a hyphen inside a number, such as "123- 45- 6789" for "123-45-6789". The checks do not match the number in that form, so they do not report it where it was left uncovered. This happens with ordinary printing: we first saw it on a Social Security number in a 9-point font.

Text Recognition of Each Page uses a fast text recognition. On 24 test pages, which print 45 numbers of seven digits or more with hyphens (a number printed more than once on a page is counted once), it read 16 of them with a space after a hyphen. The Detection Sweep and the Search Re-check use a more careful one, which read 1 of the 45 with a space beside a hyphen.

A number printed with very wide spaces between its characters can be missed too, because text recognition may read only parts of it. In 12 test exports that left such a number uncovered on two pages, Text Recognition of Each Page read Passed every time. The Search Re-check reported the number in the six exports where its box came from a typed search for it, and not in the six where the box was drawn. The Detection Sweep read "2 possible items remain on pages 2 and 3" in all 12. In another test, with other type sizes, the more careful text recognition often did not read such a number whole either.

**Workaround:** Before you share an export, open the exported file and look at each number with hyphens that you meant to cover, such as a Social Security number. Where one is still printed, draw a box over it with Rectangle and export again.

**Fixed in 1.4.1 in part:** Text Recognition of Each Page now also matches a number it reads with one space after a hyphen, and the Search Re-check of a Text or Multi-term search now also matches one read with one space after a hyphen or on each side of it. The Detection Sweep matches a phone number read in one of these ways on iOS 26 too, by the same rule as on iOS 27 (KI-91); for a Social Security number, an ITIN and some EINs, planned for a later version, after 1.4.1. It can still miss other numbers read this way, such as a card number or a date of birth. A number read with a space only before a hyphen, or printed with very wide spaces between its characters, can still be missed.

---

### KI-61: After a Second Scan, a Deleted Box From an Earlier Scan Can Go Unreported (Medium)
**Affects:** Resecta 1.4.0, Verification (Search Re-check and Detection Sweep), when Scan is run again on a document that already has boxes from an earlier Scan, something from the second Scan is applied, and one of the earlier Scan's boxes is then deleted. Earlier versions have not been tested.

The Search Re-check reports a match of an applied Scan that has no box, unless it is one of the results left unticked, and the Detection Sweep leaves those results out too. A second Scan lists again a value that a box from the earlier Scan already covers, and it lists that result unticked; it stays unticked unless you tap Select All. Once anything from the second Scan is applied, its unticked results count as results left unticked. If the earlier Scan's box over that value is then deleted, the value's match counts as left unticked, so neither check reports that it has no box.

The same can happen for another reason when the second Scan runs at a lower Detection Sensitivity and does not list the value at all: both checks then look with the second Scan's setting. In a test of the 1.4.0 code on the iOS 26.4.1 simulator, a Scan at Sensitive boxed the number 12-3456789. A second Scan at Balanced, which does not list it, was applied for an email address, and the box over the number was then deleted. The file was exported with no box over the number, and the results read Checks Passed. After one Scan only, the Search Re-check reported it. Raising Detection Sensitivity after a Scan, without running Scan again, does not add anything to the checks either: the Detection Sweep then reads the export at the new setting, but leaves out everything it reads of the kinds your Scan looked for, and can say that nothing further remains. This goes for 1.4.0 and 1.4.1; 1.4.0 has not been tested. In a test in the app with the code for 1.4.1, on the iOS 26.4.1 simulator, a Scan at Balanced listed 11 items and all were applied. With the setting then raised to Sensitive, the Detection Sweep said "nothing further"; a new Scan at Sensitive listed 18 items, among them dates that were still printed. After you change the setting, run Scan again and apply what it lists.

**Workaround:** If you have run Scan more than once on a document, open the exported file before you share it and check that each value an earlier Scan boxed is still covered.

**Fixed in 1.4.1 for a value the second Scan lists again:** if the box over it is deleted, the Search Re-check and the Detection Sweep read as they do after one Scan (the Detection Sweep does not look for names or addresses). Still affected: a value the second Scan does not list, as when it runs at a lower Detection Sensitivity. And if you search for part of a value, or for a longer phrase that holds it, delete the box that search placed, and then run Scan and leave the value unticked there, neither check reports it, unless that search still has another box.

---

### KI-104: A Search Whose Last Box Was Deleted Is Not Checked Again (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Verification (Search Re-check), when every box a typed search placed is deleted before Redact. Earlier versions have not been tested.

After Redact, the Search Re-check runs each typed search you applied again on the exported file and reports a match that is still there. It leaves out a search once every box it placed has been deleted. If you deleted the last box by mistake, the results may not tell you. When no other search or Scan was made, the check's row reads "Nothing to check" and "No searches to re-run." For a box you delete and replace with one of your own, see KI-113.

In a test on the iOS 26.4.1 simulator, with the 1.4.0 code and with the code for 1.4.1, a page had one word that was searched for and boxed, and an email address on another line. The address was covered, once with a box from Scan and once with a box drawn by hand, and the word's box was then deleted. Both times the file was exported with no box over the word, and the results read Checks Passed. When the word stood on the page twice and only one of its two boxes was deleted, the Search Re-check reported it.

The same goes for a Scan once every box it placed has been deleted. The Detection Sweep can still note a number, an email address or another value of a kind Scan knows, but the results can read Checks Passed all the same, and it does not look for names or street addresses. This was tested with one email address, with the code for 1.4.1.

**Workaround:** If you deleted boxes from a search, run that search again before you tap Redact. The new list does not show which matches already have a box, so tap each match and look at it on the page. Tick each one that should be covered and has no box, then tap Apply. The Search Re-check then runs that search again after Redact. Before you share the exported file, open it and check that what you meant to cover is covered. In a test with the code for 1.4.1, a search run again and applied to one of its two matches was checked again, and the match left without a box was reported. These steps have not been tested on screen.

**Fix:** Planned for a later version, after 1.4.1.

---

### KI-62: After a Second Scan, the Search Re-check Can Read Failed on a Correct Export (Low)
**Affects:** Resecta 1.4.0, Verification (Search Re-check), when Scan is run again on a page where an earlier Scan listed two values of one category, one of them applied and the other left unticked, and something from the second Scan is applied. Earlier versions have not been tested.

Tested in the app: Scan listed two email addresses on a page; one was applied and the other left unticked. Scan was then run again, and a phone number it listed was applied. Verification read Checks Failed, and the Search Re-check read Failed: "1 match is only partly covered by its redaction box on page 1." No box had been moved or deleted: the applied address kept its box, Box Fill and Text Recognition of Each Page passed, and the other address was left unticked on purpose.

The second Scan lists the applied address again, unticked, because a box already covers it (see KI-61). Once anything from that Scan is applied, the check counts that copy as a result you left unticked, so the box over the address no longer counts as that address's box. The check then treats the box as one that has moved off a value of the same category that you left unticked, and reports that value as only partly covered.

**Workaround:** If this row reads Failed after you ran Scan a second time, open the exported file and look at the page it names. If each value you applied is covered, and the value still printed is one you left unticked on purpose, the export is as you meant it.

**Fixed in 1.4.1 where the second Scan lists the applied value again:** a result no longer counts as left unticked because its value already has a box from an earlier Scan, and the Search Re-check reads Passed on such an export. Still affected: where the second Scan does not list that value, as when it runs at a lower Detection Sensitivity, the check can still read Failed on a correct export.

---

### KI-109: On a Scan or Photo, the Search Re-check Does Not Compare the Boxes Scan Placed for Some Numbers, and Can Pass Without Saying So (Low–Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Verification (Search Re-check), on a scan or a photo, for a box Scan placed on a number written only with the digits 0, 1, 5 and 8 after a word, as in "Call 515-555-0181". Earlier versions have not been tested.

After Redact, the Search Re-check also runs each applied search and each applied Scan again on the original pages. It compares every match of that run with the box over it, and reports a box that leaves part of its match open, such as a box that was moved or made smaller after Apply.

On a scan or a photo, Scan reads each line of print twice, because one of the two ways of reading turns such a number into letters. The check's own run reads the line only once. Such a number is not among its matches, and it leaves the box Scan placed for it out of the comparison.

If such numbers were all you applied from Scan and nothing else was applied, the check says so: "The re-run found none of the applied scan's matches on the original pages, so the coverage check compared nothing", and it does not pass. If a typed search was applied in the same document and one of its matches was compared, the check can pass, and nothing says that the Scan's boxes were not compared. A box for such a number is also left out without a word when the same Scan placed other boxes that were compared.

What goes unreported is that such a box, after you moved or resized it, no longer covers its whole number. The box as Scan placed it is filled, and the other checks run as usual. A real number written only with those four digits is rare; a toll-free number such as 1-800-555-0100 is one.

In a test of this check alone, on a Mac with the code for 1.4.1, a Scan whose only box was placed for a result of its second reading stood beside a typed search whose matches were compared, and the check passed and said nothing about the Scan. This has not been tried in the app, and the 1.4.0 code, which has the same rule, has not been run.

**Workaround:** If you moved or resized a box that Scan placed on a number, look at that number again before you tap Redact. Before you share, open Preview Redacted Document and look at each place where a Scan result was applied.

---

### KI-64: With "All terms must match" On, the Search Re-check Can Miss a Term Left Printed (Low–Medium)
**Affects:** Resecta 1.4.0, Search in Multi-term mode with "All terms must match" on, and Verification (Search Re-check). Resecta 1.3.1 has the same code; it has not been tested there.

With "All terms must match" on, Search lists a page only when every term of the search matches on it. The Search Re-check runs the search again on the exported file with the same setting, so on a page where one term is now covered, it lists nothing, even where another term of the search is still printed. This affects a match left without a box; a box that sits off its word is still reported. For pages that "Before You Redact" no longer names after such a search, see KI-108.

On a tested page, a Multi-term search for a first name and a surname was run with "All terms must match" on, and only the surname's result was applied. The first name stayed printed, and the Search Re-check read "Re-ran 1 search on the output — no remaining matches in the text the app can read." With the setting off, the same export read Needs review, with 1 match remaining.

**Workaround:** Before you share an export made with "All terms must match" on, open the exported file and check each term of the search on every page the search listed.

**Fixed in 1.4.1 on every page the search listed:** there, the Search Re-check now looks for each term by itself, so it reports any term still printed that it can read. Still affected: on a page the search did not list, it looks for all the terms together, so a page that shows only some of them is not reported. That includes a page the search did not reach because it stopped at its result limit, and a page it could not read.

---

### KI-108: After a Search With "All terms must match" On, Redact May Not Name Pages an Earlier Search for One of Its Words Did Not Read (Low–Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Search, when a search for a word did not read every page, and a Multi-term search that holds the same word, with the same options, is then run with "All terms must match" on. Earlier versions have not been tested.

When you tap Redact, Resecta can stop at "Before You Redact" and name the pages a search did not read in full, such as the pages after the one where you stopped it. A page is no longer named for a word once any search for that word, with the same options, has read it. A Multi-term search counts for each of its words.

With "All terms must match" on, a Multi-term search reads every page but lists a page only when all of its words match there. A page that holds one of the words alone is read and left off the list. It still counts as read for that word.

An example: you search for "Delia" and stop the search at page 10 of a long document. You then run a Multi-term search for "Delia" and "Rourke" with "All terms must match" on, and let it finish. Page 40 holds "Delia" without "Rourke". Neither search listed it, so it has no box, and when you tap Redact no page is named for "Delia".

The checks after export can still report the word. If you applied a result of the first search, the Search Re-check runs that search again on every page of the exported file and reports a match where text recognition reads it. If you applied results of the Multi-term search only, it does not look on a page that search did not list (KI-64).

In a test with the code for 1.4.1 on the iOS 26.4.1 simulator, after a search for a name was stopped part way, a search for that name and another with "All terms must match" on left page 3, which held the first name alone, unnamed at Redact. This was a test of the list of pages that Redact names, not of the app on screen, and the 1.4.0 code, which has the same rule, has not been run.

**Workaround:** Let a search run to its end before you rely on it, or run it again and let it finish. Where every copy of a word must be covered, search for that word by itself, with "All terms must match" off, tap Select All, then Apply. Before you share, open Preview Redacted Document and look through every page.

---

### KI-67: Scan Can Miss an Address Whose State Is Written in an Older Form or Does Not Fit Its ZIP Code, or Leave Its Street Without a Box (Medium)
**Affects:** Scan (United States addresses, on typed and scanned pages)

Scan builds an address from the lines around a ZIP code. It reads the state written just before the ZIP code and checks that it fits the ZIP. Resecta 1.4.0 could also read the wrong state or ZIP code on a line in capitals, with a state's name in the city or street, with "D.C.", or with another five-digit number before the ZIP code; 1.4.1 reads these (see CHANGELOG). Cases that remain include:

- **An older abbreviation of the state.** "12 Main St, Springfield, Ill. 62701" is listed only at the Sensitive setting, and "Peoria, Ill. 61602" on its own is not listed at any.
- **A state that does not fit the ZIP code.** The address is left off Scan's list when it is written in capitals ("12 MAIN ST, SPRINGFIELD, CA 62701"), when a comma follows its state ("12 Main St, Springfield, CA, 62701"), or when the street is not plain words followed by one such as "St" or "Ave" ("4 Broadway, Springfield, CA 62701", "123 5th Ave, Springfield, CA 62701"). Scan can still list it when another word on the ZIP code's line names the state that fits, as in "8710 WASHINGTON RD SPRINGFIELD CA 98741", though not always at the Conservative setting.
- **A military address.** Scan lists only the part that reads "APO AE 09096" (or FPO or DPO) and can leave the unit and box number without a box, on a typed page and, where they stand on a line of their own, on a scanned page.
- **A street line Scan does not recognize.** Where the street stands on a line of its own above the city, Scan can list the city, state and ZIP code and leave the street without a box. This goes for a street with no word such as "St" or "Ave" ("4741 Central"), or with one Scan does not know ("12 Cedar Plaza"); a house number with a letter ("123A Main St"); a numbered highway ("4500 Highway 61"); and some longer apartment or suite lines ("Suite 1200-B"). "4 Broadway" is recognized, "1600 NW Broadway" is not. In tests on a Mac and on the iOS 26.4.1 simulator, Scan left each of these except "4 Broadway" without a box above "Kansas City, MO 64108", on a typed and on a scanned page, at all three settings.

No box is placed on an address Scan does not list, or on a street line it leaves out, so it stays readable in the export. Verification does not report it: the Detection Sweep does not look for addresses.

**Workaround:** Do not rely on Scan alone for addresses. Before you tap Redact, check that every address on each page has a box over each of its lines. Where one has none, search for its street or ZIP code, or draw a box with Rectangle over it. Check each such page in the preview before sharing.

---

### KI-66: In Automated Screen Tests, the App Can Close While a Page's Text Is Read Through Accessibility (Low–Medium)
**Affects:** Resecta 1.4.0, the editor, when accessibility software reads the text of a PDF page just after the page comes into view. Seen only in automated screen tests on the iOS 26.4.1 simulator. Not seen with VoiceOver on an iPhone, in one check. Resecta 1.3.1 shows pages in the same Apple PDF view; it has not been tested there.

The editor shows each page in Apple's PDF view (PDFKit). That view offers the page's text, piece by piece, to accessibility software such as VoiceOver. Automated screen tests read hundreds of those pieces at a time. In such tests the app has closed while a piece was being read just after its page came into view: Apple's code that prepares the text to be spoken stopped the app while PDFKit was still analysing the same page. At that point the crash reports show Apple's code only (PDFKit and CoreGraphics) and none of Resecta's.

On 10 December 2026, on the iOS 26.4.1 simulator, one test class lost the app this way in 3 of 10 runs. The same night's runs on the iOS 27.2 simulator did not show it.

Checked by hand on an iPhone 17 with iOS 27.2.1 on 16 December 2026: with VoiceOver on, the content of ten pages was read straight after each page turn, and the app did not close. One check cannot show that VoiceOver never meets it.

If the app closes, the document is no longer open and the boxes placed in it are not kept.

**Workaround:** None is known. If the app closes while VoiceOver reads a page, open the document again.

---

### KI-68: Scan Can Miss an Always Flag Term Split Over Two Lines or Written With Another Kind of Apostrophe (Medium)
**Affects:** Resecta 1.4.0, Scan, with a term on the Always Flag list (Settings → Custom Terms), on typed and scanned pages. Resecta 1.3.1 misses such terms too. In a test of its code on the iOS 26.4.1 simulator, Scan did not list the term when it ran over two lines, on a typed page and on a scan that carries its own text, nor when it was typed with a straight apostrophe and printed with a curly one, on a typed page. No page was exported in these cases. The other way round, and the third case below, were not tested there.

Scan looks for a term on your Always Flag list as you typed it; capitals make no difference. Unlike Search, it does not read a line break between the term's words as a space, and it does not read a curly apostrophe or quotation mark as a straight one. In tests it missed a term in three cases:

- **The term runs over two lines.** With "Blue Heron" on the list, Scan did not list the term when "Blue" ended one line and "Heron" began the next, on a typed page or a scanned one.
- **The page uses the other kind of apostrophe.** With "Kid's Place" typed with a straight apostrophe, Scan did not list "Kid’s Place" printed with a curly one on a typed page, and the other way round.
- **The term is typed with a curly apostrophe and the page is scanned.** Text recognition read the printed apostrophe as a straight one, so Scan did not list the term, even where the page prints it with a curly one.

A term Scan does not list gets no box from it and can stay readable in the export. When these pages were exported with the term left uncovered, every check passed in all but one case: for a term typed with a straight apostrophe and printed with a curly one on a typed page, the Detection Sweep reported one item remaining, without showing the term. These tests ran the 1.4.0 code on a Mac and on the iOS 26.4.1 simulator, on pages made for them.

**Workaround:** Before you tap Redact, run a Text search for each term on your Always Flag list, and redact each match it lists. In the same tests this found and covered the term in every case. Before you share, open the exported file and look for each term.

**Fix:** Planned for a later version, after 1.4.1.

---

### KI-71: Many Very Thin Boxes Over One Word Can Leave It Readable While Checks Pass (Low)
**Affects:** Resecta 1.4.0, Verification (Search Re-check), after a typed search was applied. Resecta 1.3.1 has the same rule; it has not been tested there.

After a typed search, the Search Re-check compares each match with the boxes over it and reports a match that is only partly covered. It does not report one when every box over it covers less than 2 percent of it, even if those boxes together cover much more. Between the boxes, the word can still be readable in the exported file.

In a test on a Mac with the 1.4.0 code, a surname was covered only by boxes about 1 mm wide. With 32 of them, a third of the word was covered, the whole name could be read by eye, and every check passed, so the app would show "Checks Passed". With 12 boxes, the Search Re-check did report the name.

This takes dozens of very thin boxes, drawn by hand while zoomed in, over a word that has no box from the search. One ordinary box that covers only part of a word is still reported on a page that also holds a box from that search.

**Workaround:** Cover a word with one box over the whole of it, not with several thin ones. Before you share, open the exported file and look at each box.

**Fixed in 1.4.1 on a page that also holds a box from that search:** there, the Search Re-check reads the boxes over a match together, so it reports a match that several thin boxes cover only in part. Still affected: on a page with no box from that search, every check can still pass, also with one ordinary box that covers only part of a word (KI-113).

---

### KI-113: When You Replace or Delete a Box from Search, the Checks Can Pass with Part of the Word Left Printed (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Verification (Search Re-check), after a typed search was applied and one of its boxes was then deleted, or replaced by a box you drew. Tested in the app: a box you drew in place of one from Search, with 1.4.0 and with the code for 1.4.1; the other cases with the code for 1.4.1 only. Earlier versions have not been tested.

After Redact, the Search Re-check does two things for each typed search you applied. It compares each match on the original pages with the boxes over it, and reports a match that is only partly covered. And it runs the search again on the exported pages, with text recognition; a word is found there only where it can still be read whole. The comparison leaves out a page that holds no box from that search.

**You draw your own box in place of one from Search.** You search for a name and apply it on two pages. On the second page you delete the box and draw one by hand, a little too low. That page now holds no box from the search, so your box is not compared with the name. The top of the letters stays printed, text recognition may not read the name from them, and the results can read "Checks Passed". The same goes for a box you drew before the search: if it already covers a match, Apply adds no box there, and if you then make your box smaller, the part it leaves open is not compared.

**You delete the wider of two boxes.** You search for "Acme" and for "Acme Holdings", in one Multi-term search or one after the other, and apply both. Two boxes now lie over "Acme Holdings", one over the first word and one over both. If you delete the wider one because it looks like a duplicate, "Holdings" stays printed. After one Multi-term search, the box that is left covers "Acme" whole, and the Search Re-check then does not report "Acme Holdings", which that box covers only in part. After two searches, it leaves the page out for "Acme Holdings", as above, unless that search has another box there; if that search has no box left at all, it is not run again (KI-104). No check looks for "Holdings" by itself.

Text Recognition of Each Page can report letters left at the side of a box, but not always (KI-93).

In tests in the app on the iOS 26.4.1 simulator, a name in large print was searched for and boxed on two pages. On the second page, the box was deleted and one drawn by hand that left the upper half of the letters printed. With 1.4.0 and with the code for 1.4.1, the results read "Checks Passed" and did not name the page. With the code for 1.4.1 they read the same when the lower half was left printed, or only the topmost quarter. With half of the letters left, the name was easy to read in the exported file. In another test, with the code for 1.4.1, "Acme" and then "Acme Holdings" were searched for and applied, and the wider box, the only one of the second search, was deleted: the results read "Checks Passed" with "Holdings" printed. No iPhone was used.

The comparison alone was also tested on a Mac. With the 1.4.0 code and with the code for 1.4.1, a box over the lower half of a name was reported when the page also held a box from the search, and was not reported when it did not. With the code for 1.4.1 only, one Multi-term search found "Acme" and "Acme Holdings"; with only the box of "Acme" left, nothing was reported.

KI-71 describes the same rule for many very thin boxes, KI-104 a search whose last box was deleted, and KI-38 a phrase that runs over a page break.

**Workaround:** To change a box from Search, move it or drag its edges; do not delete it and draw a new one. It then still counts as a box from that search and is compared. Boxes that overlap do no harm, so leave them. If you have already deleted a box from a search, run that search again before you tap Redact, tick each match that should be covered, and tap Apply: a match that no box covers whole gets a new box. Before you share, open Preview Redacted Document and look at every edge of each box. In the same tests, the new search and Apply put a box over the whole name. A box that you move can also bring a warning on an export that is right: when a box from Search was moved down until the top of the name stood out above it, the export still had the whole name covered, but the results read "Checks Failed" and named the page. Look at the page they name.

---

### KI-72: On a Scanned Page, Scan or Search Can Miss a Number with Hyphens (Medium)
**Affects:** Resecta 1.4.0, Scan and Search (Text and Multi-term), on pages read with text recognition, such as a scan or a photo, that print a number with hyphens, such as a Social Security number or a phone number. Earlier versions, and a Regex search, have not been tested.

A scanned page holds only a picture, so Scan and Search read it with text recognition. Text recognition can put a space beside a hyphen where the page prints none, so a printed 502-19-7438 can be read as "502 - 19-7438". Scan can then fail to recognize the number and list nothing for it, and a search for the number as it is printed can fail to match it. Neither says that this number was missed. The number gets no box and stays printed in the export unless you cover it yourself.

Verification reads the exported page with text recognition too, so it can miss the number in the same way. In tests of the 1.4.0 code on a Mac, Scan missed 502-19-7438 on three scanned sample pages, and a search for it found it on all three. Exported with only Scan's boxes, all three still printed the number: one export passed every check, on one the Detection Sweep reported one item remaining, and on one Text Recognition of Each Page reported other text, not this number.

The same page can be read differently on another version of iOS. On the iOS 26.4.1 simulator, Scan listed this number on the same three pages. In another test on that simulator, with an earlier state of the code for 1.4.1, Scan missed other numbers.

**Workaround:** On a scanned page, look at each number with hyphens before you tap Redact, and draw a box with Rectangle over any that has none. To help locate one, search for a part of it with no hyphen, such as its last four digits, then draw a box over the whole number. The box from such a search can cover only part of the number: in the tests on the Mac, "502" or "502-19" stayed printed beside it, and no check reported that. Before you share an export, open the exported file and look at each number you meant to cover.

**Fixed in 1.4.1 for a Text or Multi-term search,** where text recognition reads one space after a hyphen or on each side of it, **and for a phone number in Scan** (KI-91). For a Social Security number, an ITIN and some EINs in Scan, planned for a later version, after 1.4.1. Scan can still miss other numbers read this way, such as a card number or a date of birth. A number read with a space only before a hyphen can still be missed.

---

### KI-73: Scan Can List Nothing Where Two Items Overlap on a Line (Medium)
**Affects:** Resecta 1.4.0, Scan. On pages read with text recognition, such as a scan or a photo, it can miss a date at the Conservative and Balanced settings of Detection Sensitivity, and an address at Conservative. On those pages and on typed pages, it can miss an account number at Conservative. Earlier versions have not been tested.

When two items overlap, Scan can keep only one of them, and then leave that one off the list because it is too weak for the setting. Neither is listed.

**A date, at Conservative and Balanced.** On a scanned page, Scan can take a whole line for one address when it holds a five-digit number, such as a ZIP code, a house number or a chart number, together with a street or a state. In tests, Scan listed nothing on these scanned lines, and the date of birth stayed printed in the export:
- "Chart 48213 DOB 04/12/1980 12 Main St"
- "DOB 04/12/1980 12345 Main St"
- "DOB 04/12/1980, Tacoma, WA 98402"

The Detection Sweep reported one item remaining on each of these exports, without showing the date. On the scanned line "DOB 04/12/1980 12 Main St", which has no five-digit number, Scan listed the date.

**An address, at Conservative.** In tests, Scan listed nothing on the scanned line "12 Main St, Tacoma, WA 98402, 219-09-9999". The address and the number stayed printed in the export, and every check passed. Without the number, Scan listed the address. The setting itself leaves out a number like 219-09-9999 that has no label such as "SSN".

**An account number, at Conservative.** Scan can read the number in "Acct 123456789" both as an account number and as a Social Security number. In tests, it listed neither, on a scanned and on a typed page. The number stayed printed in the export, and every check passed.

On typed pages, Scan listed the date or the address on the other lines above. These tests ran the 1.4.0 code on a Mac. All of them ran again on the iOS 26.4.1 simulator, where Scan listed the same items with the same number of boxes, and the checks gave the same results.

**Workaround:** Set Detection Sensitivity to Sensitive before you run Scan: in the tests, none of the dates, addresses and account numbers it had missed stayed printed. Or look at each line that holds a date, an address or an account number before you tap Redact, and draw a box with Rectangle over anything that has none. A Text search covers only the item you search for.

**Fixed in 1.4.1 for the date, the address and the account number:** where two items overlap and the setting leaves out the stronger one, Scan can now list the other. At Conservative, Scan still leaves out a number like 219-09-9999 that has no label.

---

### KI-74: A Search Term That Starts and Ends With the Same Word Can Leave a Second Match Printed (Low)
**Affects:** Resecta 1.4.0, Search (Text and Multi-term), on typed and scanned pages. Earlier versions, and a Regex search, have not been tested.

After each match, Search goes on looking from the end of that match. A second match that begins inside the first is not listed and gets no box. This takes a term that ends with the same word or characters it starts with, and a page that prints it twice in a row with that part shared.

In tests, a search for "Smith John Smith" on a line that reads "Smith John Smith John Smith" covered the first three words, and "John Smith" stayed printed in the export. A search for "Walla Walla" on "The Walla Walla Walla office" left one "Walla" printed.

Verification does not always report it. On some of the exported pages, Text Recognition of Each Page reported part of a redacted term beside a box; on others with the same words, no check reported it. These tests ran the 1.4.0 code on a Mac and on the iOS 26.4.1 simulator. On the Mac, the term printed once, or twice with other words between, was covered whole.

**Workaround:** After you redact the matches of such a term, look at the words beside each box. If part of the term is still printed, search for that part, such as "John Smith", and redact each match. In the tests this covered all of it.

**Fix:** Planned for a later version, after 1.4.1.

---

### KI-75: On a Typed Page, Scan Can Miss a Date or a Number Shown in a Picture Beside Typed Text (Medium)
**Affects:** Resecta 1.4.0, Scan, on typed pages where a picture on the same line as typed text shows an item, such as a pasted strip of a scan. A small picture, such as a stamp, may not be read at all (KI-13). Earlier versions have not been tested. For scanned pages, see KI-73.

On a typed page, Scan reads the typed text. Where the page holds a large enough picture, it also reads the page with text recognition. Where one line holds both, Scan can take the item in the picture for a repeat of the typed text and leave it off the list.

In tests, a page printed the typed address "12 Main St, Tacoma, WA 98402" with a picture beside it on the same line that reads "DOB 04/12/1980". At Conservative, Balanced and Sensitive, Scan listed the address twice and did not list the date. The date stayed printed in the export. The Detection Sweep reported one item remaining; the other checks passed. On seven other lines that mixed typed text and a picture, nothing stayed printed. On one of them, a picture with a Social Security number before a typed phone number, Scan did not list the Social Security number either: it was covered only because a second box for the phone number ran over the whole line.

These tests ran the 1.4.0 code on a Mac. On the iOS 26.4.1 simulator, Scan listed the same items on the line with the date, and the checks gave the same results; on the line with the Social Security number, it did list that number. One other line came out differently there: at Conservative, the typed name in "Patient Virginia Miller", beside a picture with a date of birth, stayed printed, and every check passed. At that setting Scan did not list the name on the Mac either; it was covered only because the box for the date ran over the whole line.

**Workaround:** Look at each line that holds a picture before you tap Redact, and draw a box with Rectangle over anything that has none. The checks do not look for another copy of what such a box covers; see KI-106 for what to do as well. Or search for the item as it is printed, such as "04/12/1980", and redact the match. In the tests, Search listed the date in the picture and its box covered it, on its own and after Scan. After Scan and that search, every check passed. If the search does not list the one in the picture, the picture may be too small to be read (KI-13): draw a box over the item.

**Fixed in 1.4.1 in part:** in tests on a Mac and on the iOS 26.4.1 simulator, the date on this line did not stay printed after Scan at any of the three settings, and every check passed. Scan still did not list the date itself: it was covered only by an address row whose box runs over the whole line. The Mac listed two such rows and the simulator one; if they are left unticked, the date has no box. On the line with the Social Security number, Scan listed that number at all three settings. On the simulator, the name in "Patient Virginia Miller" still stayed printed at Conservative, and every check passed.

---

### KI-101: On a Typed Page, a Regex Search Can Miss a Match That Runs into a Picture Beside Typed Text (Medium)
**Affects:** Resecta 1.4.0, Search (Regex), on typed pages where a picture on the same line as typed text shows part of the match, or another match, such as a pasted strip of a scan. A small picture, such as a stamp, may not be read at all (KI-13). Earlier versions have not been tested. For Scan on such a page, see KI-75.

On a typed page, Search reads the typed text. Where the page holds a large enough picture, it also reads the page with text recognition. Where one line holds both, a Regex search can take the longer match, which runs into the picture, for a repeat of the shorter one in the typed text, and leave it off the list. The words in the picture then have no box.

In a test, a page printed the typed words "Patient Name:" with a picture beside them on the same line that reads "Anna Smith". A Regex search for `Name:.*` listed only "Name:". After that match was redacted, "Anna Smith" stayed printed in the export. The Search Re-check and the six other checks that ran all passed; Box Fill did not run in the test.

Two separate matches on one line can go the same way if text recognition misreads the typed one. On a page with "Room 101" typed and "Room 202" in the picture, text recognition read both correctly, and a Regex search for `Room \d+` listed and covered both. The test then replaced what text recognition had read with a made-up version that had one letter wrong in the typed room ("Rcom 101"). Now "Room 202" was not listed, and it stayed printed. The checks were not run on that export. This shows what Search does after such a mistake, not how often text recognition makes one.

These tests ran the 1.4.0 code on a Mac and on the iOS 26.4.1 simulator, with the same results. No iPhone was used, and iOS 27 was not tested.

**Workaround:** Look at each line that holds a picture before you tap Redact, and draw a box with Rectangle over anything that has none. The checks do not look for another copy of what such a box covers; see KI-106 for what to do as well. Or search with Text for the words as they are printed, such as "Anna Smith", and redact the match. If that search does not list the words in the picture, the picture may be too small to be read (KI-13): draw a box over them. After Redact, also when the results read "Checks Passed", open Preview Redacted Document on the results screen and look at that line before you share. These steps have not been tested.

---

### KI-76: On iOS 26, Search May Miss a Word Written with Joined Letters, or Under a Redaction Mark That Has Not Been Applied (High)
**Affects:** May affect Resecta 1.4.0 and 1.4.1 on iOS 26 (seen with 1.4.0 on the iOS 26.4.1 simulator): Search (Text) on typed pages, and Scan (seen on one test page). On the iOS 27.2 simulator, the copy kept the text of every test page; Search and the export were not tested there. Earlier versions of Resecta read pages the same way and may be affected; they have not been tested.

Before it searches, Resecta makes its own copy of the open document. On iOS 26 that copy may lose or change some of the page's text, though the page on screen does not change. Search may then list fewer matches than the page holds, or none. The tests below ran on the iOS 26.4.1 simulator, not on a phone.

**Joined letters.** Some files write letter pairs such as "fi", "ff" and "fl" as one joined shape. In a test on such a page, Search found nothing for six words that were plainly printed, among them "difficult", "effort", "find" and "waffle-free". For five other words, such as "affidavit" and "office", it found some places and not others. Two other test files with joined letters were not affected. Every place Search did not find stayed printed in the export. <!-- LegalPhrases:safe -->

**Text under a redaction mark that has not been applied.** Some files carry a redaction mark that another app drew but did not apply. In the test file, the mark showed as a black box, and the text beneath it was still in the file. In a test, a search for the name under such a mark found nothing, and the name was printed in the export. When the file is opened, Resecta says that marks like this are not part of the export and that the content beneath them is included.

**A hidden hyphen.** Some files write a word with a hyphen that only shows when the word breaks at the end of a line. In a test on such a page, a search for "Johanson" found it in 3 of the 4 places it was printed. The fourth was left without a box.

**Scan.** In a test on a scanned page carrying another app's text layer, Scan listed one item fewer than the same Scan of the original file (an address). This was one made page.

**What the checks say.** When Search found a word in some places but not others, Text Recognition of Each Page and the Search Re-check may report the places it missed. They did in the test with joined letters. In 1.4.0 they do not report a word Search found nowhere; since 1.4.1 the Search Re-check also runs a typed search that listed no match, unless a term in it is very short, and can then name the page. In the test with the redaction mark, made before that change and with nothing on the page redacted, Text Recognition of Each Page reported no issues; the Search Re-check and the Detection Sweep did not apply.

**Workaround:** On iOS 26, before you tap Redact, look over each page for the words you searched for and the items you expect Scan to find. Draw a box with Rectangle over any that has no box, and over each black mark that came with the file. These steps have not been tested. <!-- LegalPhrases:safe -->

**Fixed in 1.4.1 in part:** the Search Re-check also runs a typed search that listed no match, unless a term in it is very short, and can then name the page. For a word with a letter the check cannot read, or a Regex search with an accented letter, it reads "Could not verify", even if nothing in the file matches. Search and Scan themselves are not changed for this in 1.4.1: they still read the copy. The fault was seen on iOS 26 only (the iOS 26.4.1 simulator); on the iOS 27.2 simulator, the copy kept the text of every test page.

---

### KI-78: Scan's Box Can Leave Part of a Number or an Email Address Printed (High)
**Affects:** Resecta 1.4.0, Scan, on pages with text you can select, which includes a scan that carries its own text. On a page that is only a picture, a box from Scan covers the whole line as text recognition read it (KI-17). In a test on a Mac, on one such page that showed "DL: 8205059A", the whole number was covered. The others below have not been tested on such a page. In tests on the iOS 26.4.1 simulator, part of the last letter of "DL: 8205059A" stayed printed on a typed page and on a scan that carries its own text, with the 1.4.0 code and with the 1.3.1 code. Nothing else here has been tested on earlier versions.

When a license or passport number ends in a letter, holds hyphens or spaces, or is longer than the pattern Scan knows, Scan can list only its first part and box only that part. In the same way, an email address with an apostrophe can lose its first letters, an account number that begins with a digit and letters can lose that beginning, and a phone number can lose a 1 printed in front of it. The rest, which can be most of the number, stays printed beside the box. The checks look for the part that was listed, so they can all pass with the rest still printed.

In tests with the 1.4.0 code on a Mac, on typed pages, at Conservative, Balanced and Sensitive, Scan listed "8205059" for "DL: 8205059A", "P1234567" for "Passport No: P1234567A", "V5527" for "Driver's License: V5527-7304-4172-06", "S1234" for "DL: S1234 56789 01234", 12 of the 13 digits of "DL: 0312345200141", and "brien@example.com" for "o'brien@example.com". At Sensitive, for "MRN Number: 12345678", it boxed the words "MRN Number" and left the number. Three of these pages were exported, at Balanced. The exports printed the lower right part of the "A" of the first number, "-7304-4172-06" of the hyphenated one and "o'" of the email address, and every check passed on each. With the setting Cover Other Words on, which is off unless you turn it on, all three were covered. Do not rely on it: on a scan, the setting leaves boxes as they are. On the iOS 26.4.1 simulator, at Balanced with the setting off, Scan also listed only "8205059" for "DL: 8205059A" and "V5527" for the hyphenated number. The digits of "7304-4172-06" stayed printed there, and no check reported them. Whether part of the "A" stayed was not measured in that test. In another test on that simulator part of it stayed printed, and no check reported it. In a test of what Scan lists, on a Mac and on the iOS 26.4.1 simulator, Scan listed the same part of each number and of the email address above, and at Sensitive it again boxed the words "MRN Number" and left the number. It also boxed only "305518" of the account number "7KQ-305518" and only "206-555-0134" of "Phone: 1-206-555-0134", at all three settings. No page of that test was exported.

**Workaround:** Before you tap Redact, zoom in and look at both ends of each box Scan placed on a number, of any kind, or on an email address. If any character, or part of one, is left outside:
- Run a Text search for the whole number or address, typed as the page prints it, then tick each match and tap Apply. The search places a box over the whole of it, and the checks then look for the whole of it.
- If the search does not list it, draw one box with Rectangle over the whole number or address, Scan's box included: start above and before its first character, and end below and well past its last. An edge you let go close to another box jumps to the edge of that box, so look again: no part of a character should show outside the boxes.

After Redact, open Preview Redacted Document and look at the whole of each such number or address before you share. If any part still shows, tap Keep Editing, draw one box with Rectangle over the whole number or address, as described above, and redact again. Then look at the new copy in the same way.

The search was tried on typed pages on the iOS 26.4.1 simulator with "8205059A" and "V5527-7304-4172-06": each time it placed a second box, no part of a letter or digit was left showing, and every check passed. The test did not look at the hyphens, so look at those yourself. The search was not tried on a scan that carries its own text, and the other steps were not tried. For numbers Scan did not list at all, see KI-79.

**Fixed in 1.4.1 for the license and passport numbers and the email address in the tests above:** the box now reaches both ends of the printed value. A license number printed in other groups with spaces, such as "V5527 7304 4172 06", and a passport number with a space or a hyphen in it can still be boxed only in part. So can the account number and the phone number above, and at Sensitive the words "MRN Number" can still be boxed without the number. Of two email addresses printed with nothing or only a dot between them, the "@" and domain of the second can stay printed, even where 1.4.0 covered them.

---

### KI-79: Scan Does Not List Some Phone, License, Passport and Account Numbers (Medium)
**Affects:** Resecta 1.4.0, Scan: for the numbers in the list below, at every Detection Sensitivity setting; for record, plate and account numbers, as said below the list. Tested on typed pages; scanned pages are read by the same rules and have not been tested. Earlier versions have not been tested.

For a phone number, Scan weighs the words beside it; for a license or passport number, it knows only some ways to write the label. After some common labels it lists nothing. By its rules it also leaves out a license number whose first group is short, such as "DL: 123 456 789" or "DL: S123-4567-8901", and a ten-digit phone number with no spaces, dashes or dots when no word such as Phone is near it; these have not been tested. On iOS 27 as on iOS 26, its rules also leave out a phone number with two or more spaces, or a space and a line end, together beside a hyphen or dot (KI-91); this has not been tested on a page. In tests with the 1.4.0 code on a Mac, it did not list:
- a phone number right after a label that ends in a colon, when no word such as Phone, Tel or Cell is near it: tested with "Home:", "Work:", "Mother:" and "Ref:";
- a phone number below a line with a label such as "Claim #:", with no such word near it;
- a license number after "Driver's License Number:", "Driver's License No.", "Driver’s License:" with a curly apostrophe, or "DL#:";
- a passport number after "Passport No." with a full stop, "Passport #:" or, for one that starts with 9, "Passport Number:";
- a Social Security number that follows two shorter numbers, as in "SSN 104 25 219-09-9998";
- a Social Security number that runs onto a second line right after a hyphen, such as "502-19-" at the end of one line and "7438" at the start of the next;
- a Social Security number printed twice in the same place, as some programs do to make it look bold, so that the file stores "502-19-7438502-19-7438";
- a Social Security number that the file stores joined to the digits of another line, as in "502-19-743812 Main Street", though the page shows the two on separate lines.

In the same tests and in a later one that also tried Conservative, "MRN: 12345678" and "License Plate: ABC1234" were listed at Sensitive, but not at Balanced, which is the default, or at Conservative. "Medical Record Number: 12345678" and "License Plate Number: ABC1234" were not listed at any setting. "Passport No: 512345678", a number of digits only, was not listed at Conservative; at the other two settings it was, as a Social Security number.

**In 1.4.1, on iOS 26:** Scan also leaves out a phone number written with "+1" and a space or a line end beside the hyphen or dot after the "+1", such as "+1 - 555-123-4567", in two places where 1.4.0 on iOS 26 listed it without its "+1": right after a label that ends in a colon, and where words for another kind of number, such as "Case number", begin 81 to 85 characters before it. In both, no word such as Phone, Tel or Cell is near the number. In tests on the iOS 26.4.1 simulator, on typed pages, with 14 such spellings: after "Home:", "Work:" and "Mother:", the 1.4.0 code listed the number at Conservative, Balanced and Sensitive, and the 1.4.1 code listed nothing. With "Home:" alone on the line above the number, the 1.4.1 code listed it at Sensitive only. With "Case number" beginning 81, 83 or 84 characters before the number, the 1.4.1 code listed nothing at any setting, and for 6 of the 14 spellings nothing at 85; at 83 characters it listed nothing in a picture of the page either. Other labels and other such words were not tested. A Text search for the number typed as the page prints it, with its "+1", found it after "Home:" in a test of the 1.4.1 code, on typed pages and in a picture of one, and its box covered the number and the "+1". The workaround below is the same.

The last three items of the list were tested on a Mac at Conservative, Balanced and Sensitive, with the 1.4.0 code and with the code for 1.4.1, and were listed at none of them; the same number printed once on one line was listed at all three. By Scan's rules a card number written with hyphens that runs onto a second line the same way is left out too; this has not been tested.

Scan also misses some account numbers, most of them printed in groups with hyphens. On pages made for a test, account numbers were printed in 14 places. At Balanced, Scan's boxes covered 7 of them whole and 2 in part (KI-78), and missed 5. "58-2047-3196" and "T-003927-02" were missed at all three settings, and so was the number in "Account: 4471-880-213", tested as a line by itself. This was tested with the 1.4.0 code, on a Mac and on the iOS 26.4.1 simulator.

The Detection Sweep uses the same rules on the exported page, so it is not expected to report most of these. It may report a license number after a label with a curly apostrophe, because text recognition can read that apostrophe as a straight one. This was not tested. In a later test on the iOS 26.4.1 simulator, Scan gave the same results for the labels above. The Detection Sweep has not been tested on iOS for them.

**Workaround:** Look through each page for numbers Scan did not list, and search for them, or draw a box with Rectangle over them.

---

### KI-115: Scan Does Not List a Birth Date, an Address or a Number Written in Some Ordinary Ways (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Scan, at every Detection Sensitivity setting unless a line below names one. Scan's rules for these are the same in both versions. Earlier versions have not been tested.

Scan knows each kind of item by a few written forms and by the words beside it. An item written another way gets no row in Scan's list, and so no box unless you place one. By Scan's rules it does not list:
- a date of birth written with the day or the year first, or with a full stop after a short month name, such as "3 Mar 1984", "03 March 1984", "1984-03-03", "25/12/1984" or "Mar. 3, 1984", also right after "Date of Birth:". It reads a date in numbers with the month first, such as "03/25/1984", and one written "March 25, 1984" or "Mar 25 1984";
- a Social Security number with no label of its own within five words, when a word for another kind of number stands there, such as "claim number", "case no", "account number", "policy number", "invoice" or "receipt";
- an employer identification number (EIN), such as "12-3456789", with no label Scan knows near it, as after "Tax ID:" or where text recognition does not read the label on a scan: at Balanced, which is the default, and at Conservative;
- an address printed with no ZIP code or other five-digit number, and an address that is not in the United States form, such as one in Canada or the United Kingdom (for the United States forms Scan misses, see KI-67);
- an account number printed in groups with spaces, such as "1234 5678 9012" (for groups with hyphens, see KI-79);
- a phone number within 80 characters of a label such as "Case No.", "Docket No.", "Account No." or "Policy No.", on the same line too, when no word such as Phone, Tel or Cell is near it (KI-79 names the number below a line with "Claim #:");
- many names, above all at Conservative (KI-107).

Scan also stops when its list holds 1,000 items, and does not read the pages after that. It says so with the list, in a line that begins "Showing first 1,000 results. Search stopped at page", and names the page.

The Detection Sweep uses the same rules on the exported page (KI-79), so no check after export is expected to report an item of the list above.

In tests with the 1.4.0 code and the code for 1.4.1 on a Mac, on typed pages of one line each, Scan listed nothing at Conservative, Balanced or Sensitive for the five dates above after "Date of Birth:", for "219-09-9998" after "claim number", "Policy number", "Receipt" or "account number", for "12 Main Street, Springfield, Illinois", "10 Downing Street, London SW1A 2AA" and "Account number: 1234 5678 9012", or for the phone number in "Case No. 24-1182 (206) 555-0143". "12-3456789" alone and after "Tax ID:" was listed at Sensitive only. The same items written in a form Scan knows were listed. Scanned pages, the limit of 1,000 items, an iPhone and a simulator were not tested.

**Workaround:** Look through each page for dates, addresses, names and numbers Scan did not list. Run a Text search for each as it is printed, tap Select All, then Apply, or draw a box with Rectangle over it. Where Scan says it stopped, do the same on the pages after the one it names. Look at each page in the preview before you share.

---

### KI-81: On a Scan, Search and Scan Can Miss a Word Under Another App's Mark, and the Export Prints It (High)
**Affects:** Resecta 1.4.0, Search and Scan, where the words are part of a picture (a scanned page, or a large picture on a typed page) and another app left a mark over them that is kept as an annotation, such as a black box, a black highlight, a pen stroke, a text box or a filled form field. Earlier versions have not been tested.

There, Search and Scan read a picture of the page with its annotations drawn on it, so a word under one can go unlisted. The export is made without annotations (KI-37), so it prints the word.

In a test on the iOS 26.4.1 simulator with the 1.4.0 code, nine kinds of mark each lay over a name and an email address on a scan. Search did not list the name, and Scan did not list the address, under a black square, a black highlight, a pen stroke, a white text box and a filled form field. Under a strike-out, Search did not list the name. Under a yellow highlight, an underline and a stamp that hid little of the name, both were listed. The export printed the name under all nine. A picture on a typed page and iOS 27 were not tested.

When you tap Share, Resecta can ask "Share with covered text?" and name the page. In the test its rule named the page for the first five of these marks and for the stamp, not for the strike-out. On a page that also holds ten or more characters of stored text, such as "Page 3 of 12" added by an app or a scan's own hidden text, it asks only about a mark with some of that text under it. It can miss other marks too (KI-37). If it does not ask, a word can still be uncovered.

After export, Text Recognition of Each Page passed on every test file. The Detection Sweep said on every one, the file with no mark included, that one possible item remains on the page; it does not check names or street addresses. In 1.4.0 a search that listed nothing is not run again after export, so the Search Re-check does not report the word; since 1.4.1 it runs such a typed search too, unless a term in it is very short, and can name the page. If the same search listed another copy and you applied it, those two checks, Text Recognition of Each Page and the Search Re-check, can report the copy left printed.

**Workaround:** Before you tap Redact, draw a box with Rectangle over each mark you cannot see through, and over any other mark with something under it that must stay hidden. Make each box cover the whole of every word the mark touches, not only the line of a strike-out or pen stroke. A white mark may not show on the page. So after Redact, open Preview Redacted Document and look at every page before you share: it shows the copy without the marks. If anything shows that should be covered, tap Keep Editing, draw a box over it and redact again. These steps have not been tested.

**Fixed in 1.4.1 in part:** the Search Re-check also runs a typed search that listed no match, unless a term in it is very short, and can then name the page. For a word with a letter the check cannot read, or a Regex search with an accented letter, it reads "Could not verify", even if nothing in the file matches. Search and Scan themselves can still miss a word under a mark.

---

### KI-82: Undo While a Finger Rests on the Page Can Leave a Box Drawn That Resecta No Longer Holds (High)
**Affects:** Resecta 1.4.0, the editor. Earlier versions have not been tested.

If you tap Undo with one finger while another finger rests on the page, the page can keep showing the boxes as they were before the Undo, also after you lift both. This happens with Rectangle or Add to Selection on, or while a finger holds a selected box. A box you undid can stay drawn although Resecta no longer holds it. A box whose move or resize you undid can stay drawn in its new place although Resecta holds it in the old one. If you then tap Redact, Resecta covers only the boxes it holds: the text under the box you see can be readable in the exported file. The same can happen with Command-Z on a keyboard.

For a box you drew by hand, no check says that it was not covered, because the checks work from the boxes Resecta holds. For a box from Search or Scan, the Search Re-check can report the match if Resecta still holds another box from the same search. The results page gives the number of boxes it covered in the whole document, for example "2 boxes can still show how long their text is." If it is lower than the number of boxes you saw on the pages before you tapped Redact, a box is missing. An undone move or resize does not change it. The Detection Sweep reads the exported file on its own, so it may list the text if it is a kind Scan knows, but it leaves out names and street addresses.

In a test on an iPhone with iOS 27.2.1 and Resecta 1.4.0 from the App Store, Rectangle was on and two boxes were on the page. One finger rested on the page while a second tapped Undo. Both boxes stayed drawn, and the page bar said "1 box". Redact ran at the first tap and asked nothing. In the exported file only one of the two was covered: the account number under the other was readable. The results page read "Needs Review" for other words in the document, and no line on it said that a drawn box had not been covered. Its list of possible items was not opened. On the iOS 26.4.1 simulator, with the code on `main` as it was before the fix, the same happened. There, when the Undo took back a move, the box stayed drawn in its new place, and the page bar's number did not change. In all these tests the touches were made by a test tool, not by hand. On the screen, a resize, Command-Z, Add to Selection and a finger holding a selected box have not been tested.

**Workaround:** Lift every finger from the page before you tap Undo. If you may have had a finger on the page, check that Rectangle is on, then tap an empty part of the page once, without dragging: the page then shows the boxes Resecta holds. On a document with more than one page you can also go to another page and back. The tap was tested on the simulator only; going to another page was not tested. Draw again any box that is missing. Before you share, open Preview Redacted Document on the results page and look at each place you meant to cover.

**Fixed in 1.4.1 in part:** when you lift a finger, the page now shows the boxes Resecta holds. While a finger rests on the page, the old box can still show.

---

### KI-119: With a Keyboard Attached, Keys Pressed While Search or Scan Is Open Can Move or Delete a Box on the Page Behind (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Search and Scan, with a keyboard attached.

In 1.4.1, as in 1.4.0: when a keyboard is attached, some keys you press while Search or Scan is open act on the page behind the sheet, where you may not see it.

- **With Scan open:** each press of an arrow key moves the selected box a little. Command-A selects every box on that page, and the arrow keys then move all of them. Command-Delete deletes the selected box. Command-Z takes back your last change, such as the last move of a box or the result you just applied, and Shift-Command-Z puts it back. At the sheet's smallest height, this can also happen to a box you did not select yourself: when you step to a result that is already applied, Resecta selects its box, and the arrow keys move it. The sheet then shows "Apply" for that result again instead of "Applied".
- **With Search open and the cursor in its search field:** each press of an arrow key moves the selected box a little instead of moving the cursor. Command-A selects every box on that page, not the word in the field, and the arrow keys then move all of them. Command-Delete and Command-Z touched no box in Search in any tested case.

A box is selected after you apply the current result from the sheet at its smallest height, after you step to a result that is already applied, or when you tap the box on the page. It stays selected when you then open Search or Scan, or tap the search field.

No notice says that a box moved, or that one box was deleted; for more than one there is a notice, such as "Deleted 2 boxes." In the list, a Scan result whose box was deleted, or a Search result whose box moved, loses its green check mark. A box you drew by hand is in no list.

If you then redact, the text that is no longer covered stays readable in the exported file. What the results say depends on the box:

- **A box that moved off its text:** in every tested case the results said "Checks Failed" and named the page. Do not share such a file.
- **A deleted box that came from a Scan result:** the results said "Needs Review", and the Search Re-check named the page.
- **A deleted box that you drew by hand:** the results said "Checks Passed". The checks work from the boxes Resecta holds, so none of them says that this one is gone. The same happens when you delete such a box with no sheet open.

Tested on the iOS 26.4.1 simulator with a simulated keyboard, on typed pages, and for the arrow keys in Search also on one clean scan. With Scan, the arrow keys and Command-Delete were tried at every height of the sheet, Command-A at half and full height, and Command-Z at half height. Two kinds of test were made: step by step through the app, and automated. Command-Delete was tried step by step only. That Command-Z takes the box of an applied result away and Shift-Command-Z puts it back was seen step by step, but not in the automated test. That the two keys take back and repeat the move of a box was seen in the automated test. That stepping to an applied Scan result selects its box, and that the arrow keys then move it, was seen only in automated tests, only in 1.4.1, and in two runs. In the second run the box had covered a number, and the results after the move said "Checks Failed"; a name found by Scan was not tried. In Search at its smallest height, the arrow keys did not move a box, step by step or in the automated test. In the automated test they did not move it after the sheet was closed either, so that test does not show that a box is safe there. At greater heights they did nothing with the cursor outside the field. In 1.4.0 only the arrow keys and Command-Delete were tried, and in Scan only at half height. Not tested with a real keyboard, on an iPhone or iPad, on iOS 27, or on a poor scan.

**Workaround:** With a keyboard attached, do not use it while Scan is open, and do not press the arrow keys or Command-A while Search is open. Before you tap Redact, close the sheet and go through the pages: each box should be where you placed it, and the page bar shows how many boxes the page has. If a box has moved, drag it back over the whole of its text. If it is gone, place it again: search or scan again and apply the result, or, if you drew it, draw it again. Do not tap Undo to bring it back: if an undo moved or took the box, Undo can take back one more step.

**Fix:** Planned for 1.4.2.

---

### KI-83: On Some Typed Pages, Search Misses Words You Can See (High)
**Affects:** Resecta 1.4.0, Search, on typed pages. Tested with Text. Multi-term, Regex and Scan read the same stored text and can miss such words too. Earlier versions have not been tested.

On a typed page Search reads the text the file stores, not the print. On some pages the two differ. Search then says there is no match for a word in plain view. Where it lists the word in other places, it does not say that one was missed.

In tests of the 1.4.0 code on the iOS 26.4.1 simulator, on pages made for the test, Search listed nothing for:
- **Letters set apart.** A heading that prints a name with a gap after each letter: neither the whole name nor the family name was listed.
- **Text spread to fill a narrow column.** In a column 90 points wide (1¼ inches) 5 of 19 long words were missed, and in one of 120 points 3 of 19. In columns of 150 and 400 points none was.
- **A joined "fi" that the file does not name.** The page prints "Griffith" and stores "Grifth". KI-76 describes another cause with the same result.
- **Accents stored apart from their letters,** as some typesetting programs write them: "José", "García" and "Muñoz". By its rules the Accents option does not help here; this has not been tested.
- **A word drawn as shapes,** as some design programs can save text. The page prints "Dunmore" and stores no text for it. Search did list a word on the same page whose text is stored.
- **Text in a font that does not say which letters it prints.** The page shows the text, but the file gives the app no letters for it. This was tested with the code for 1.4.1, not with 1.4.0, on pages made for the test. On the iOS 27.2 simulator, Search listed nothing for a name in such text, and Scan listed nothing for an email address and a phone number, while a line in another font at the top of the same page was read. On the iOS 26.4.1 simulator, Search and Scan listed nothing either where neither the file nor the font itself says which letters the font prints. Where the font itself still carries its table of letters, Search listed the name and Scan listed the email address and the phone number. After Scan alone on such a page, the results read "Checks Passed" with one note to read, "2 possible items remain.", and Share asks "Share with possible items left?" before it goes on. That note counted the email address and the phone number; names and addresses are not counted by it. What you can do: type the word in Search even where Search lists nothing, and redact. The results then read "Needs Review" and say that the word is still readable on its page, with the step to draw a box over it. This was seen in the app on the iOS 26.4.1 simulator, on one page and for one word. Copying such text in another PDF app may give nothing or wrong letters.

How common such pages are has not been measured. For a word that runs onto a second line, see KI-87.

If the same search listed another copy and you applied it, Text Recognition of Each Page and the Search Re-check can report the one left printed, where text recognition reads it as you typed it. Letters set apart may be read with their gaps; then both can miss it. In 1.4.0 a search that listed nothing is not run again after export. In a test of that code on the page with the word drawn as shapes, Search listed nothing for "Dunmore", and a box covered another word. After export the search was not run again: the Search Re-check read "Nothing to check". The exported page still showed "Dunmore" in plain view, and the results read "Checks Passed". Since 1.4.1 the Search Re-check also runs a typed search that listed no match, unless a term in it is very short: in a test of the 1.4.1 code on a page of this kind, it named the page, and the results read "Needs Review". The Detection Sweep may list the page if the value is of a kind Scan knows, such as an email address; it does not look for names or street addresses. The rest of this paragraph has not been tested on these pages.

**Workaround:** Before you tap Redact, look over each page for the words you searched for, and draw a box with Rectangle over the whole of any that has none. This step is the same for every kind of page above; you may not be able to see which kind you have.

Before that, two kinds of search can save you some of the drawing. Each gave a box over the whole word on one test page:
- **Letters set apart:** type the word with a space between each letter, as in "J e n s e n". A full name typed this way, "M a r i a J e n s e n", was listed as two matches, one for each name: tick both.
- **A joined "fi":** type the word without those two letters, as in "Grifth" for "Griffith".

Apply the matches of one search before you type the next: a new search clears any tick that is not applied, and so does closing Search. Then tap Dismiss and look at the page. If a box does not cover the whole word, draw one over all of it with Rectangle. After such a search the checks look for what you typed, "Grifth". They look for "Griffith" only if you searched for it too and applied a match; since 1.4.1 the Search Re-check alone also looks for it if that search listed none. By their rules they can all pass with another copy left printed; this has not been tested.

**A search for a shorter part only shows you where a word is. Do not apply it:** its box covers only the part, and it also lists other words, such as "Joseph". With Whole word off, search for the letters before the "fi" or the accent, such as "Grif" or "Jos". For one or two letters, press Return. Then tap Dismiss and draw your box over the whole word. Where letters are set apart, a shorter part does not help. On text spread to fill a narrow column it has not been tried.

For a word drawn as shapes these searches do not help, because none of it is stored (see also KI-13). When you draw a box yourself, the checks, by their rules, look for what the file stores under it: "Grifth" where the page prints "Griffith", and nothing at all for a word drawn as shapes; this has not been tested. Since 1.4.1 the Search Re-check, and no other check, also looks for what you typed in a search that listed no match. Even so, only the exported page shows whether every copy is covered.

After Redact, open Preview Redacted Document and look at each page before you share. If a word still shows, tap Keep Editing, draw a box over it with Rectangle, redact again and look again. Of these steps, only what the searches list and where their boxes lie has been tested, on one page made for each of three kinds: letters set apart, a joined "fi", and accents.

**Fixed in 1.4.1 in part:** the Search Re-check also runs a typed search that listed no match, unless a term in it is very short, and can then name the page where text recognition reads the word as you typed it. It does not run a search that was stopped before it had read every page, one whose words listed a match when you ran them with other options, or words you typed on the way to a longer search: if you search for "Smith" and right after it for "Smithson", and that search reads every page, "Smith" is not looked for, even if you meant both. In a Multi-term search one very short term is enough: after a search for "Okafor" and "Li" that listed no match, neither is looked for. Nor does it look again for a term of a Multi-term search if another term of that search listed a match and you applied nothing from it, or deleted every box it placed. For a word with a letter the check cannot read, or a Regex search with an accented letter, it reads "Could not verify", even if nothing in the file matches. It can still miss a name whose letters are set apart. Search itself can still miss every kind of word listed above.

---

### KI-84: A Space Too Many or Too Few in the Search Word Can Hide Places Where It Is Printed (Medium)
**Affects:** Resecta 1.4.0, Search: Text on typed pages, and Regex on typed pages and scans, with a space before or after the word; Text, Multi-term and Regex on scans, with no space after a comma. Tested with Text only. Earlier versions have not been tested.

**A space too many.** In 1.4.0, with a space typed or pasted after the word, Search lists only the places where a space follows it, and does not say that it left others out. Since 1.4.1 only a Regex search does so. In a test of the 1.4.0 code on the iOS 26.4.1 simulator, "Hartwell" with a space after it was listed at one of two places on a typed page: "Hartwell, clerk" was missed. Without the space, both were listed. On a scan, the same Text search listed both either way.

If no place has a space after the word, Search says there is no match. In 1.4.0 no check after export then looks for the word. Since 1.4.1 a Text search leaves that space out, and the Search Re-check also runs a Regex search that listed no match, but with its space, so it can miss the word again. In the test, where the one listed place had been redacted, the Search Re-check did not read Passed. That was a Text search. A Regex search is run again with its space, so by its rules the check can read Passed with the word still printed. The Regex case has not been tested.

On a typed page, a space before the word can hide places too. On another typed test page, with the word in three places, Search listed only one. On the page described above it listed both places, and one more that is not the word: the last letter of the line above. With Whole word on, the word with a space before or after it was listed nowhere on either page. Search then says there is no match. In 1.4.0 no check after export then looks for the word. Since 1.4.1 the Search Re-check runs the search again, with the space before the word; whether it then reports the word has not been tested.

**A space too few.** On a scan, text recognition can add a space that is not printed. In a test on such a page that printed "Price,Susan", a search for "Price,Susan" listed nothing, and a search for "Price, Susan" listed it. By the same rule a search can miss a word with a full stop inside it, such as "will.banks" or "J.P.Hartwell", and an email address, where text recognition puts a space after the full stop or before the @. On the iOS 26.4.1 and iOS 27.2 simulators these were listed; they were missed in tests on a Mac.

**Workaround:** Before you apply, delete any space before or after the word in the search field, then press Return. You cannot see a space at the end: if you are not sure, clear the field and type the word again. Check this also when you open a saved search. On a scan, search for a name with a comma twice, with and without a space after it, and do the same for an email address or for initials with full stops. Apply the matches of the first search before you type the second: a new search clears any tick that is not applied. Of these steps, only what each search lists has been tested.

**Fixed in 1.4.1 in part:** a Text search now leaves out a space typed after its words. A space after the word in a Regex search, a space before it, and a space that text recognition adds on a scan can still hide places.

---

### KI-114: After the Search Field Changes, the Results Listed or Ticked Can Belong to an Earlier Search (Low–Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Search with Text or Regex, when the words in the search field are changed after a search and the new search has not run. In the first case below, the Search Re-check of 1.4.0 could still report the pages it is on; in 1.4.1 it does not. Earlier versions have not been tested.

**Results of an earlier search stay listed.** Search runs by itself only when the field holds at least three characters. With one or two, it runs when you press Return or tap Search Anyway, a button under the field beside the line "Short terms may produce many results." Until it runs, the results of the search before stay listed, and Select All and Apply take those.

An example: you search for "Lee", and 12 results are listed. To search for a second name, you type "Wu" over it. No search runs. The 12 rows still listed are Lee's. A line with them reads "Matches this page: 2 · Total: 12": the 2 counts "Wu" on the page in view, the 12 counts "Lee" in the whole document. If you now tap Select All and Apply, every "Lee" gets a box and no "Wu" does.

In 1.4.1 nothing reports this after Redact. Apply records the search that listed the results, here "Lee", and the checks look for that. No search for "Wu" ever ran, so no check looks for "Wu", and the results can read Checks Passed while it is still printed.

1.4.0 could still report it. It recorded the words in the search field at the moment of Apply, here "Wu", so its Search Re-check looked for "Wu" in the export and read Needs Review. That record was itself a fault, which 1.4.1 mends: with it, the checks did not look for the search whose results were boxed (KI-63). The mend takes this one warning away.

**Ticked results go when the field is emptied.** If you tick results, do not tap Apply, and then empty the search field at once, by selecting all of it and deleting or cutting, the list is cleared and the ticks go with it. Nothing says so. When a new search replaces the list, Resecta does say it: "Search re-run — 12 selected matches cleared." While ticked results are listed, Redact stops with "Apply or clear the selected matches first". Once the list is cleared it no longer stops. The word you ticked has no box, and no check after export looks for it, because its search was never applied.

In a test in the app on the iOS 26.4.1 simulator, with "Lee" and "Wu" three times each on two typed pages, 1.4.1 read "Checks Passed" after these steps, and every "Wu" was still printed. 1.4.0 read "Needs Review" and "1 search still has matches", with the two pages, but did not name the word. The second case has not been tested.

**Workaround:** After you type or change the words in the search field, press Return, or tap Search Anyway where it is shown, and look at the rows before you tap Select All or Apply: each row shows the text it matched. Apply the results of one search before you type the next. If you emptied the field while results were ticked, run that search again and apply them. Before you share, open Preview Redacted Document and look for each word you searched for.

---

### KI-112: Search Misses a Word or Number Written With Other Signs Than the Ones You Typed (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Search, in the six cases below; two of them only with an option on. Tested with Text and Regex on a Mac, on typed pages; not tested on an iPhone or on iOS 26. Earlier versions have not been tested.

Search compares what you typed with the text of the page, sign for sign. It takes some signs for the same: with "Quotes & dashes" on, as it is when you open Search, a curly apostrophe counts as a straight one and a long dash as a hyphen. In the cases below it does not. Search then says there is no match, or lists the other places and does not say that it left one out. A place it does not list gets no box and stays printed unless you cover it yourself.

In tests on a Mac with the 1.4.0 code and the code for 1.4.1, on typed pages of one line each, Search listed nothing in these cases:

- **A number or word you pasted.** Some apps put marks that do not show before and after a number or word when you copy it. The field looks right. This was tried with a phone number and with a name. What to do: clear the field and type it yourself. Typed, the number was found.
- **A phone number with parentheses, with "Digit separators" on.** This option is off until you turn it on. It leaves out hyphens, spaces, dots, slashes and commas, but not parentheses: a search for "5550104477" did not list "(555) 010-4477", nor the other way round. What to do: turn the option off and type the number as the page prints it.
- **A minus sign for a hyphen, or an unusual apostrophe.** A search for "555-0144" did not list "555−0144", printed with a minus sign, as some programs write it. A search for "O'Brien" did not list the name printed with one of three other signs that look like an apostrophe (ʼ, ´ and `). On the page you cannot tell them apart. What to do: where a number or name in plain view is not found, search for a part of it without the sign, such as "0144" or "Brien", to see where it stands, and draw a box with Rectangle over the whole of it. This step has not been tested.
- **A Regex pattern with a curly apostrophe, curly quotation marks or a long dash,** which the iPhone's keyboard can put in place of the plain sign you type. Such a pattern found nothing, even where the page prints the same curly sign. What to do: type the plain sign. Touch and hold the key and choose it, or turn off Smart Punctuation in the iPhone's keyboard settings; these steps have not been tested. With a plain apostrophe the pattern found the name.
- **A raised number or a trademark sign right after the word, with "Whole word" on.** This option is off until you turn it on. With it on, "Hartwell" was not found before a raised footnote number or a plain one ("Hartwell¹", "Hartwell1"), and "Acme" was not found in "Acme™". What to do: search with "Whole word" off as well. With it off, the name was found.
- **Capitals and small letters in Greek, Turkish and German.** With "Case-sensitive" off, as it is when you open Search, a search for a Greek name that ends in the letter sigma, typed in capitals, did not list the same name in small letters, nor the other way round (ΠΑΠΑΔΟΠΟΥΛΟΣ, Παπαδοπουλος). A search for "istanbul" did not list "İstanbul". A search for "straße" did not list "STRASSE", nor the other way round. What to do: type the word with the same capitals and letters as the page prints it. This step has not been tested.

**Workaround:** For each case, see "What to do" above. In every case, before you tap Redact, look over each page for the words and numbers you searched for, and draw a box with Rectangle over the whole of any that has none.

---

### KI-85: On Some Scans With Hidden Text, the Checks Can Look for the Wrong Words Under a Box You Drew (Medium)
**Affects:** Resecta 1.4.0, the checks after export, for a box you drew by hand on a scan that carries its own hidden text (in another PDF app, its words can be searched), where that text does not line up with the printed words. Earlier versions have not been tested.

For a box you draw, Resecta takes the words to look for from the text stored under the box. Where a scan's hidden text does not line up with its print, these can be a neighbour's words, or none. The box itself covers what you see under it. But Text Recognition of Each Page can then ask you to review a word you never boxed, and the checks may not look for the word you did box. By the app's rules, the results do not tell you this about the box, and can read "Checks Passed"; only when no box and no search gave any words does Boxed Text in the File read "Nothing to check". This has not been tested.

In a test on the iOS 26.4.1 simulator with the 1.4.0 code, on a page made for the test whose hidden text lay 30 points along the line from the print, a box was drawn over the printed name "Lee". The checks looked for "Signed" and "Signed by", not for "Lee", and Text Recognition of Each Page asked for a review over those words. With a box over "Marisol Vance-Oduya" they looked for that name, and for "Contact" as well. By its rules, a second "Lee" elsewhere in the document with no box would not be reported; this has not been tested.

**Workaround:** If the results name a word you did not box, look at your box on that page in Preview Redacted Document. If it covers what you meant to cover, leave it where it is, even if the results say to adjust the box. They can also say to use text search to redact the word they name: that does not make the checks look for the word you did box. For a name or number that must be gone everywhere, do not rely on the checks: search for it, redact each match, and look at each page in the preview. Check that each box covers the printed word (KI-33), and draw a box over any copy that has none.

---

### KI-106: The Checks Do Not Look for What a Box You Drew Over a Picture Covers (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, the checks after export, for a box you drew by hand over a picture: on a page that is only a picture (a photo, a screenshot or a scan without its own text), and over a picture on a typed page (a photo, a stamp or a pasted scan). Earlier versions have not been tested.

For a box you draw, Resecta takes the words to look for from the page's own text under the box. A picture has no such text, and Resecta does not read the picture under the box. The box itself covers what you see under it. But the checks get no word from it, so they do not look for another copy of what it covers, and the results can read "Checks Passed" while that copy is still printed elsewhere.

What the results say depends on the page:

- **A page that is only a picture:** the results list the box under "Text under hand-drawn boxes not read".
- **A picture on a typed page**, where the box touches none of the page's typed text: the results do not count or list the box. Boxed Text in the File reads "Nothing to check" only if no box and no search gave the checks any word.

In a test in the app on the iOS 26.4.1 simulator, a box was drawn over a name in a picture on a typed page; the same name was typed on page 2 and had no box. 1.4.0 and 1.4.1 both read "Checks Passed". With the box over the typed name on page 2 instead, 1.4.1 read "Needs Review" and named the copy in the picture. With a Text search for the name, Select All and Apply, 1.4.1 covered page 2 too. No iPhone was used.

**Workaround:** For a name or number that must be gone everywhere, do not rely on a box you drew: also run a Text search for it before you tap Redact, tap Select All, then Apply. The checks then look for it on every exported page. They do not if you apply nothing from a search that listed a match; where it lists nothing, the Search Re-check in 1.4.1 still looks, unless the word is very short. Look through every page in Preview Redacted Document too, and draw a box over any copy that has none.

---

### KI-86: With Digit Separators On, a Search Box Can Miss Part or All of a Word or Number on Pages in Some Indian Scripts (High)
**Affects:** Resecta 1.4.0, Search (Text and Multi-term), with the option "Digit separators" on, for any word or number you search for. The option is off until you turn it on or open a saved search that has it on. It affects pages with text you can select, where words in Hindi, Bengali, Gujarati, Telugu or Malayalam stand anywhere earlier on the page. Other languages and earlier versions have not been tested.

With this option on, Search leaves out the spaces and hyphens on the page. In these scripts a word can end in a sign that then joins the first letter of the next word. After each such word, every later box on the page starts and ends one letter too early, and this adds up from line to line. So the end of a number can stay printed. By its rules, after ten such words the box can miss a ten-digit number altogether and cover other words, even on an earlier line. With Whole word on, the number may not be listed at all. Neither has been tested.

In a test of the 1.4.0 code on the iOS 26.4.1 simulator, a page made for the test printed "98765-43210" after Hindi words, and the search was for "9876543210". Search listed one match, and it held "श 98765-4321", without the last digit. The box it placed ended about one digit short of the end of the number. The page was exported with that box, and every check passed. In tests of the search alone on a Mac, on single lines of text, one to three digits were left out in Hindi, Bengali, Gujarati, Telugu and Malayalam. Longer pages have not been tested. How common such pages are has not been measured.

**Workaround:** Before you search, open Options in the Search sheet and check that "Digit separators" is off; a saved search can turn it on. Search for the word or number as it is printed, with its hyphens or spaces, once for each way it is printed. Apply the matches each time: a new search clears any you have only ticked. On the Hindi test pages that search listed the whole number.

If you have used the option on such a document, do not start by deleting its boxes: a box does not say which search placed it. Search again as above and apply; Resecta adds a box wherever no single box covers the whole match. Then look at each page. Where a word or number is not covered from end to end, look first at what else the short box on it covers, then delete that box: next to an old box, the edge you draw can jump to that box's edge. Then draw a box with Rectangle over the whole word or number, and another over anything else the old box covered that must stay hidden. Delete any other box only if everything under it may be read. After Redact, look at every page in Preview Redacted Document before you share. Apart from that search, these steps have not been tested.

**Fixed in 1.4.1:** the box now covers the whole word or number on such pages too. With the option on, Search now lists two words whose letters join in this way only when you type them as they are printed: with a space between them, or as one word. If a page may print them either way, search for both.

---

### KI-87: Search Can Miss a Word or a Number That Breaks Onto a Second Line With No Hyphen (High)
**Affects:** Resecta 1.4.0, Search, where a line ends inside the word with no hyphen. Tested with Text on typed pages; by their rules, Multi-term, Regex and a search of a scan miss such words too. For a word split by a hyphen, see KI-15. By its rules, Scan can list and box only the part of an email address or an account number that is on one line. That, and names in the languages below, has not been tested with Scan. Earlier versions have not been tested.

Search reads the end of a line as a space, so a word that runs onto the next line with no hyphen does not match what you type. In Chinese, Japanese, Korean and Thai text, ordinary paragraphs have such line ends. In other text it can happen to a value too long for a narrow column or table cell.

In tests of the 1.4.0 code on the iOS 26.4.1 simulator, on pages made for the test:
- One name in each of these four languages was printed 45 times, in paragraphs of five widths. Search missed 16 of the 180 copies: 2 in Chinese, 7 in Japanese, 4 in Korean and 3 in Thai. Every copy it missed ran onto a second line, and every copy on one line was listed.
- An email address and a 20-digit number each broke at the edge of a narrow column. Search said there was no match for either.

By its rules, Search does not say that it missed a copy when it lists others, and the copy stays printed in the export. The Search Re-check runs the same search, since 1.4.1 as a rule also when it listed no match, and Text Recognition of Each Page looks for the word on one line at a time, so both can miss the copy too. The Detection Sweep may list the page for part of an email address; it does not look for names or street addresses. None of this has been tested. In another test the checks did not read these four languages at all (KI-89).

**Workaround:** First apply the matches listed for the whole word: a new search clears any you have only ticked. Then, before you tap Redact, look at the ends of the lines on each page. Where the word runs onto a second line, draw a box with Rectangle over its part on each line.

A search for one part, such as the family name alone, may list the place. Press Return to run it: Search does not run one or two characters by itself. Use it to see where the word is, and do not apply it: its box covers only that part. Tap Dismiss, then draw your boxes. After Redact, open Preview Redacted Document and look at each page before you share. Of these steps, only the search for one part has been tested, on the email address and the number above, with parts that stood whole on one line: each was listed, and its box covered only that part. By its rules, Search does not list a part that itself runs onto the second line, so no match does not mean the word is not there.

---

### KI-89: In Japanese, Arabic, Greek and Other Scripts, the Checks Can Pass with a Name Left Printed, and Search Can Miss a Name in a Picture (High)
**Affects:** Resecta 1.4.0, for text that is not in Latin letters (A to Z), such as Japanese, Chinese, Korean, Thai, Arabic, Hebrew, Greek, Hindi or Russian, even where that is only part of a document: the checks after export that read the pages by text recognition, and Search on pages that are pictures, such as a scan or a photo. For names with accents in languages in Latin letters, see KI-90. A page that mixes languages has not been tested, nor have earlier versions.

Resecta 1.4.0 asks Apple's text recognition for English only, and one check, Text Recognition of Each Page, uses a setting that on iOS 26.4.1 reads Latin letters only. Of a page in another script recognition can return nothing, or wrong letters. The checks that read the exported pages this way can then miss a name that was left printed, and pass. This concerns copies that no box covers: in the tests below, each box covered the copy under it.

The tests ran on the iOS 26.4.1 simulator with the 1.4.0 code, on pages made for the test, with one name in each language. On a typed page the name was printed twice. One copy was covered and the other was left printed. The results are below. "Needs Review" is the right result here, because a name was left printed.

| Language | Box drawn by hand | One of two Search rows applied |
|---|---|---|
| English | Needs Review | Needs Review |
| Japanese, Chinese, Korean, Thai, Arabic, Hebrew, Greek | Checks Passed | Checks Passed |
| Russian | Checks Passed | Needs Review |
| Hindi | Checks Passed | not tested: Search did not list the name |

So in the nine languages other than English, 16 of 17 exports read "Checks Passed" with a name left printed. On these typed pages, where Search reads the text the file stores, it listed both copies in English and in eight of the nine languages, and none in Hindi.

On a page that was a picture, Search listed the name in English and in Russian, and in none of the other eight languages. No iPhone was used, and iOS 27 was not tested. Scan was not tested in these languages.

**Workaround:** Where any part of a document is in a script other than Latin, do not take "Checks Passed" to mean that every copy is covered.

- On a typed page, search for each name with "Whole word" off (KI-70) and apply every row, then look for copies Search did not list. In the Hindi test it listed none.
- On a page that is a picture, look for the names yourself and draw a box over each with Rectangle, the dashed rectangle in the toolbar.
- After Redact, open Preview Redacted Document on the results screen and read every page before you share. If a name still shows, tap Keep Editing, draw a box over it and redact again.

These steps have not been tested.

**Fixed in 1.4.1 in part:** where the checks know a word you covered and cannot read it, they now say "Could not verify" instead of passing. The Search Re-check also says so for a word you typed in a search that listed no match. They still cannot read it. For a box you drew on a page that is only a picture, they do not know the word and can still pass, and Search can still miss a name in a picture.

---

### KI-90: For a Name with an Accent, Such as Müller or Núñez, the Checks Can Pass with a Copy Left Printed (High)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), for words that hold a letter such as é, ü, ñ, ç, ß or Ł, when you boxed them by hand. By the app's rules the same goes for a name or street address boxed by Scan; this has not been tested. For such a name on your Always Flag list, also the Detection Sweep, and on a scan or photo Scan as well. Earlier versions have not been tested.

This check reads the exported pages with text recognition and looks for the words you boxed. In 1.4.0 it asks for English only (KI-89), and it can drop an accent or misread such a letter: "Muller" for "Müller", "Wei" for "Weiß". It takes the two for different words, so it does not report another copy of the name that has no box. Where a Search result was applied instead, another check, the Search Re-check, reported the other copy. The box you drew still covers what is under it.

The tests ran on the iOS 26.4.1 simulator with the 1.4.0 code, on pages made for the test in German, French, Spanish, Portuguese, Italian, Polish and Czech. Each page printed one of nine names twice: Müller, Weiß, François, Hélène, Núñez, João, Niccolò, Łukasz or Dvořák. One copy was covered and the other was left printed. With a box drawn by hand, all nine exports read "Checks Passed". With one of the two Search rows applied instead, all nine read "Needs Review", because the Search Re-check reported the other copy.

A typed English page gave the same two results. It printed "José Núñez" in two sentences. One copy was boxed by hand, with the box tight around the name and clear of the words beside it, and the export read "Checks Passed" with the other copy printed. A name without accents, tested in the same way, read "Needs Review". With one of two Search rows applied instead, "José Núñez" read "Needs Review" too, from the Search Re-check alone.

On pages that were pictures, Search listed eight of the nine names, and missed "Łukasz". No iPhone was used, and iOS 27 was not tested.

A name with an accent on your Always Flag list can be missed as well. Scan and the Detection Sweep compare it with its accents. On a scan or photo, where text recognition reads "Forli" for "Forlì", Scan does not list the name as one of yours. The Detection Sweep reads the exported pages with text recognition whatever the file was, so it can miss a copy left printed in the same way; for a typed file this has not been tested. A Text search compares without accents on a scan or photo, so run the search below for these names too.

This was tested on the same simulator with the 1.4.0 code, on nine pages that were pictures: three saved names, "Sánchez", "Forlì" and "GARCÍA", each at 8, 11 and 16 points and printed twice. These names were picked because text recognition had lost their accents on other test pages. On four of the nine pages Scan listed neither copy: "Forlì" at all three sizes and "Sánchez" at 16 points. It listed both copies of "Sánchez" at 8 and 11 points and of "GARCÍA" at all three sizes. In nine exports with one copy covered and the other left printed, the Detection Sweep passed for "Forlì" at all three sizes and reported the copy in the other six. In the three exports with "Forlì" left printed, the Search Re-check failed, but only for boxes the test had drawn by hand; no check spoke of the copy left printed. So the test does not show whether the results would otherwise have read "Checks Passed". In an earlier test with "García", at the same sizes, Scan listed both copies and the Detection Sweep reported the one left printed. An iPhone's Scan may still list such a name through its name detection, which this simulator does not have.

**Workaround:** For a name with an accent, search before you draw. Run a Text search for the name, typed with its accents, and apply every match. In the tests, where one of two matches was applied, the Search Re-check reported the other. Then draw a box by hand only over a copy Search did not list: on some typed pages it lists none of a name with an accent (KI-83), and on a scan or photo it can miss one.

The order matters. The Search Re-check runs a search that placed a box and, since 1.4.1, a typed search that listed no match, unless a term in it is very short. As a rule it does not run one whose every match your own boxes already cover: Apply then stays gray.

After Redact, open Preview Redacted Document on the results screen and read every page before you share. If a copy still shows, tap Keep Editing, draw a box over it and redact again. Apart from the search, these steps have not been tested.

**Fixed in 1.4.1 in part:** the checks now also look for names with most accents, such as Müller or Núñez. For letters such as ß, ç, ř or Ł, the results now say "Could not verify". For a box you drew on a page that is only a picture, the checks do not know the name and can still pass. A name on your Always Flag list is now also looked for without its accents, as a whole word; where the accent is lost inside a longer or joined word, the Detection Sweep can still pass.

---

### KI-91: On iOS 26, Scan Does Not List a Phone Number with a Space or a Line End Beside Its Hyphen (Medium)
**Affects:** Resecta 1.4.0 on iOS 26, Scan, for phone numbers that run onto a second line, where the first line ends with a hyphen or a dot inside the number, or the second line starts with one; and for phone numbers printed with a space beside a hyphen or a dot. Earlier versions have not been tested.

On iOS 26, Scan expects a single hyphen, dot, space or line end between the groups of a phone number. Where a line ends right after the hyphen, there are two, and Scan does not take the parts for one number. It lists nothing for it and does not say so, so the number gets no box and stays printed unless you cover it yourself. On a typed page, a number on one line with no space beside its hyphens or dots is not affected by this; for a scanned page, see KI-72. A number that breaks onto a second line at a space has not been tested.

In a test of the 1.4.0 code on the iOS 26.4.1 simulator, a typed page printed "(608) 555-" at the end of one line and "0192" at the start of the next. Scan listed neither part at Conservative, Balanced or Sensitive. On a Mac, the same code listed the number: there, and on iOS 27, Scan also takes a space or a line end beside a hyphen. This has not been tested on iOS 27.

By the same rule, Scan on iOS 26 also leaves out a phone number printed with a space before or after its hyphen, such as "(208) 555 - 0147". The Detection Sweep uses the same rule on the exported page, so it is not expected to report either kind. The other checks do not look for a number you did not box or search for, so the results can read Checks Passed while it is still printed. Of the cases that Scan leaves out, only a number that breaks right after its hyphen was tested on a page. The others, and what the checks then report, are taken from the app's code and have not been tested on a page.

**Workaround:** On iOS 26, first apply the matches Scan listed: a new search clears any you have only ticked. Then look on each page for a phone number with no box, at the ends of the lines and where a space stands beside a hyphen. Draw a box with Rectangle over it; where it runs onto a second line, draw one over its part on each line.

On a typed page, where the first line ends with the hyphen, a search can place both boxes instead: type the whole number as it is printed, with its hyphen and no space where the line ends, apply the match, and check that both lines have a box. After Redact, open Preview Redacted Document and look at each place before you share. These steps have not been tested.

**Fixed in 1.4.1 in part:** on iOS 26, Scan now lists such a phone number too, by the same rule as on iOS 27. One with two or more spaces, or a space and a line end, together beside its hyphen or dot can still be left out, on iOS 27 as on iOS 26. One written with "+1" and a space or a line end beside the hyphen or dot after it is no longer listed on iOS 26 right after a label such as "Home:", or where words such as "Case number" begin 81 to 85 characters before it (KI-79). On one tested scan, a plate number on the line below an address line that held a phone number with a space beside its hyphen was listed by the 1.4.0 code at Balanced, in a row named Address, and not by the 1.4.1 code; at Sensitive both covered it. By Scan's rules a Social Security number that runs onto a second line right after a hyphen is still not listed (KI-79).

---

### KI-92: When Other Words Stand Close to a Box You Drew, the Results Can Say to Adjust It Whether It Is Right or Too Short (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, boxes drawn by hand on pages with their own text. Earlier versions have not been tested.

Do not skip "Needs Review", and do not draw a box smaller to make it go away. The same message can appear for a box that is right and for one that is too short. Only looking at the page tells them apart, so follow the steps below before you share.

When you draw a box by hand, Resecta works out which words are under it, and the checks look for those words in the exported copy. It also counts a word on the same line that the box does not touch, if that word is within 3 points (about a millimeter) of the box. The space between two words is often no wider than that. So the words on either side of a name can count as covered while they are still printed, and the export can read "Needs Review" even where the box covers the whole name.

The results then say at the top, for example: Keep editing, then use text search to redact "by Maria Jensen in". Lower down they say "Part of boxed text is readable beside its box." That line, when you tap it, says "Adjust the box and redact again.", or "Adjust the boxes and redact again." when it names more than one text. The same words can also appear when a box really is too short, and then they are right. Look at the page first, by the steps below. If the box covers everything, leave it as it is: a box made smaller can leave part of a letter readable.

One message can also hide another. If the word beside the box is a longer word, a name or a number, the results can say instead "Text matching what you boxed is still readable." and name that word. If it names something you meant to cover, take it as true: that word can still be read on the page. In 1.4.0 the check gives one of these two messages for the whole document, and this one comes first. In a test of the 1.4.0 code, a box on page 1 covered a name whole, with the word "Hospital" beside it, and a box on page 2 left the last three letters of another name printed. The results named "Hospital" and page 1, and said nothing about page 2. When page 2 was exported by itself, they did report it. In 1.4.1 the results give both messages, each in a row of its own with its pages. Where the check reads Failed, they still do not name the part beside a box. So look at every box, not only at the one the results point to. A box that leaves only one or two letters printed may bring no message at all (KI-93).

In 1.4.1, a word beside the box can also bring a message of its own if it holds letters that text recognition does not read, such as "Łukasz" or a name in Russian: "Could not look for some covered words: this check cannot read some of their letters. Look for them on the exported pages yourself." The same message is right when a box covers such a word, so look at the page first here too. This was tested on the iOS 26.4.1 simulator: a box over "Maria Jensen" ended 2 points before "Łukasz", and the results read "Some Checks Incomplete".

In a test of the 1.4.0 code on the iOS 26.4.1 simulator, the name "Maria Jensen" stood between "by" and "in" in an English sentence, with a box over the whole name, in two typefaces and three sizes. Of 18 exports, 16 read "Needs Review", some with a little room at the sides of the name and some with none. With the name alone on its line, two more exports read "Checks Passed". The sentences quoted here are the ones the app's code gave in the tests; the screen itself was not looked at. What happens when a box covers part of the next word, or when the word beside the box is a name or a number, and what a box made with Duplicate does, are taken from the app's code and have not been tested. No iPhone was used, and iOS 27 was not tested.

A box that covers part of the next word can also read "Needs Review", because the rest of that word can still be read. If you did not mean to cover that word, leave the box as it is. If you did, make the box larger.

**Workaround:** Look at the new copy yourself, in this order.

1. Before you share, tap Preview Redacted Document on the results screen and go through every page, not only the pages the message names. At each box, zoom in, look along all its edges, and read what is printed just before and just after it.
2. If any part of a letter you meant to cover shows, that box is too short. Tap Keep Editing, make it larger, redact again and start again at step 1. The message can still be there when the box is right, so go by what you see on the page.
3. If nothing you meant to cover shows at any edge of any box, the boxes are right. Leave them as they are, with any space they have around the letters, and do not draw one smaller to make the message go away. Do step 4 before you share: another copy of the name can be printed where there is no box.
4. Read every line of the results as well: "Needs Review" can have more than one cause. The line at the top can quote the name together with the words beside it, as in "by Maria Jensen in". That does not tell you whether another copy is printed, so look for the name on every page of the preview. If you see a copy, tap Keep Editing, search for the name by itself, cover every copy, redact again and start again at step 1.

When no part of anything you meant to cover shows on any page, and the results ask for nothing beyond the lines quoted above, these messages alone are no reason to change a box. There is one exception: if "Text matching what you boxed is still readable." names a word you meant to cover, do not share yet. Take it as true, look again on the pages it gives until you see that word, cover it and redact again.

A box placed by Search does not count the words beside it. A box made with Duplicate counts them, as a drawn box does. For a name in a sentence, search first, and draw a box only over a copy Search did not list.

---

### KI-103: When the Word Beside a Box Matches the Start or End of a Boxed Text, the Results Can Say Part of It Is Readable Although It Is Covered (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Verification (Text Recognition of Each Page), with boxes from Search or Scan. By the app's code it can happen beside a box you drew by hand too; that has not been tested. Earlier versions have not been tested.

Do not skip "Needs Review", and do not delete a box or make it smaller to make the message go away. The same message is right when a box is too short. Only looking at the page tells the two apart.

A box that is too short leaves the first or last letters of a word printed beside it. So the check looks at the words beside each box: in front of a box for the start of any text you boxed, and behind a box for the end of one. An ordinary word can have the same letters. The results then read "Needs Review" and say "Part of boxed text is readable beside its box.", although every word you boxed is covered. For example:

| On the page | Boxed | What the check takes for a part |
|---|---|---|
| Letter sent to Martin in Boise | Martin | "in", the end of "Martin" |
| Paid by Anderson and Marek today | Anderson, Marek | "and", the start of "Anderson" |
| Call us at 1-800-555-0199 today, and an office at 1200 Main Street | 800-555-0199, 1200 Main Street | "1", the start of the address |

The boxed text the message quotes can stand on another page than the one it names. The line at the top of the results says to keep editing and to use text search to redact that text. Here that does not help, because the text already has its box.

In a test on the iOS 26.4.1 simulator, six short typed files like these brought the message, with the 1.4.0 code and with the code for 1.4.1. With one word or number changed in each so that no letters matched, as in "Martin at Boise", the same check passed all six. In all twelve, every boxed word was covered. The test read the result of the check, not the screen. The app's own sample shows the message too, when you tap Scan, Select All, Apply and then Redact: it quotes a text on page 3 that begins "In Case of Errors", because text recognition reads the "1" in front of a covered phone number as the letter "I". No iPhone was used, and iOS 27 and scanned pages were not tested. On an iPhone Scan can list names as well, so the results for the sample can differ.

In the last example and in the sample, the "1-" in front of the phone number stays printed, because the box starts after it. If you want it covered too, cover the whole number as KI-78 describes.

A box you drew by hand can bring the same message for another reason (KI-92).

**Workaround:**

1. Tap Preview Redacted Document on the results screen and go to the page the message names. Look at both ends of every box on that page, not only of a box over the text it quotes.
2. If any part of a word or a number you meant to cover shows, that box is too short. Tap Keep Editing, make it larger, and redact again.
3. If everything you meant to cover is covered, leave the boxes as they are. The message can still be there, so go by what you see on the page.
4. Read the other lines of the results too. "Needs Review" can have more than one cause.

**Fix:** Planned for a later version, after 1.4.1.

---

### KI-93: When a Box You Drew Ends Before the End of a Name, the Checks Can Pass with One or Two Letters Left Printed (Medium)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), for a box drawn by hand that leaves the last letters of a word outside it. Earlier versions have not been tested.

Before you share, open Preview Redacted Document and look at both ends of every box, also when the results read "Checks Passed".

If a box you drew is too short, the letters outside it stay printed in the exported copy. Text Recognition of Each Page reads the exported pages and looks beside each box for the start or the end of what you covered. For one letter, or for two with no other word on their line, text recognition can return nothing. The check then has nothing to report, the results can read "Checks Passed", and no message tells you to look at the box.

In a test of the 1.4.0 code on the iOS 26.4.1 simulator, a box over the name "Anna Marek" ended before its last one, two or three letters. The name was printed in one typeface, at 11 and at 16 points. The results were the same at both sizes:

| Letters left printed | Name alone on its line | Name in a sentence |
|---|---|---|
| k | Checks Passed | Checks Passed |
| ek | Checks Passed | Needs Review |
| rek | Needs Review | Needs Review |

So 6 of these 12 exports read "Checks Passed" with one or two letters of the name printed. With three letters left, the check reported it every time, and the results read "Needs Review". They did so too when the box covered another copy of the name on the page and this one was left whole. Letters left at the start of a name, a box that ends inside a letter, other names, other typefaces, and boxes placed by Search or Scan have not been tested. The boxes were placed by the test, not drawn with a finger. No iPhone was used, and iOS 27 was not tested.

On a page with no text of its own, such as a photo or a scan, the checks do not know what a box you drew covers, so as a rule they do not report letters left beside it. The results list such boxes under "Text under hand-drawn boxes not read" (KI-17).

**Workaround:** Do not take "Checks Passed" to mean that a box you drew is long enough. Look at it yourself.

1. Where Search lists the name, apply every match instead of drawing a box. A box from Search can also leave part of a word printed (KI-33), so look at it too in step 2. Draw a box only over what Search does not list. Start it before the first letter and end it past the last one, even if it then touches the next word. If another box is near, look again when you lift your finger: the edge can jump to that box.
2. After Redact, also when the results read "Checks Passed", tap Preview Redacted Document on the results screen and go through every page. Zoom in on each box, one you drew or one from Search, and look at both of its ends. A letter left there can stand right against the box.
3. If any part of a letter you meant to cover shows, tap Keep Editing, make that box larger and redact again. Then look at the new copy in the same way.

If the results then say to adjust a box that covers everything, see KI-92. These steps have not been tested.

---

### KI-94: Where Print Runs Sideways or Upside Down, the Checks Can Pass with a Copy of a Name Left Printed (Medium)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), where print runs sideways or upside down on the page as it is shown, for a name or another word you boxed by hand on a page with its own text, and for a name or street address Scan boxed. Earlier versions have not been tested.

Text Recognition of Each Page reads the exported pages and looks for the words you boxed, so that it can report another copy that has no box. It reads each page the way up it is shown. Where print runs sideways or upside down, such as a stamp in the margin or a table set sideways, it can fail to read it, and it does not say so. A copy of the name printed there is then not reported, and the results can read "Checks Passed". On a photo or a scan with no text of its own, the checks do not look for the words under a box you drew, whichever way the print runs (KI-17).

In a test with the 1.4.0 code on the iOS 26.4.1 simulator, this one check was run alone on a page made for the test. The check was told that a name had been boxed. The page printed that name once, and the only box lay over an empty corner. With the print upright, the check reported the name. With all the print on the page turned by 90, 180 and 270 degrees, it passed each time. On the iOS 27.2 simulator, also with the 1.4.0 code, this check passed on 16 pages whose print ran sideways or upside down and whose boxes had missed what they were for (KI-98): 4 with a word from a Text search, and 4 each with a number, a street address and a name from Scan. On the 8 pages with a street address or a name, every other check passed too, and the results read "Checks Passed". A page that is upright but for one turned line has not been tested, and neither has a whole export on iOS 26 with such a copy left printed. No iPhone was used in these tests; for one iPhone, see KI-98.

By the app's code, two other checks also look, with a more careful reading: the Search Re-check for a word you searched for and applied, and the Detection Sweep for numbers, email addresses and other values of a kind Scan knows, but not for names or street addresses. On the iOS 27.2 simulator, the Search Re-check named the word on the 4 pages that had it, and on the 4 with a number the Detection Sweep reported that one item remains. Each page had one line of clear print. On iOS 26 this has not been tested, so do not rely on it. By the code of 1.4.1, Text Recognition of Each Page itself also uses the more careful reading, for the covered words it knows. In tests on a Mac with the code for 1.4.1, on a 12-page file with all its print turned a quarter to the right, a quarter to the left or upside down, this check reported the same words and the same pages as on the upright file. Whether it does so on the simulator or on an iPhone has not been tested with that code. By the app's code, a page that is stored turned in the file but shown upright is not affected.

**Workaround:** On a document with print that runs sideways or upside down, search for each name with a Text search and apply every match before you draw any box. On a scan or a photo, Search can miss a name in such print, so look for it yourself. After Redact, tap Preview Redacted Document on the results screen and read the turned print too. If a name still shows, tap Keep Editing, draw a box over the whole of it and redact again. Then read the new copy in the same way, and look at both ends of that box. These steps have not been tested.

---

### KI-95: When You Make a Box from Search or Scan Wider to Cover Another Word, the Checks Do Not Look for That Word (Medium)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page and Boxed Text in the File), for a box placed by Search or Scan that you make wider by hand. Earlier versions have not been tested.

For a box you draw on a page with its own text, the checks look on the exported pages for the words under it, so that they can report another copy that has no box. A box from Search or Scan is still that search's box after you move or resize it, and the checks look only for what the search or the Scan matched. If you drag the box wider over another word, that word is covered there, but the checks do not look for it. If another copy of it is printed somewhere else with no box, the checks may not say so, and the results can read "Checks Passed".

In a test of the 1.4.0 code on the iOS 26.4.1 simulator, a box from a search for "Halvorsen" was given the size of "Marguerite Halvorsen". The list of words handed to the checks held "Halvorsen" and not "Marguerite". For a box drawn by hand over both words, it held both. The test looked at that list only: no file was exported, and what the results then say is taken from the app's code. A box from Scan has not been tested.

A number, an email address or another value of a kind Scan knows can still be listed by the Detection Sweep, but it does not look for names or street addresses. If you also searched for the other word and a box from that search is still there, the checks look for that word too.

**Workaround:** To cover another word, leave the box from Search or Scan as it is. Search for the other word as well and apply every match. Only if Search does not list it, draw a box of its own over it with Rectangle. An edge you let go close to another box can jump to the edge of that box, so check that the whole word is covered. If the results then say to adjust a box that covers everything, see KI-92. After Redact, open Preview Redacted Document and look for other copies of the word on every page. If one shows, tap Keep Editing, cover it and redact again. These steps have not been tested.

---

### KI-100: When a Name Is Joined to Other Letters, as in "Smith's" or "J.Smith", the Checks Can Pass with Another Copy of It Left Printed (Medium)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), for a box you draw by hand on a page with its own text, where the name is joined to other letters by an apostrophe, a period or, on iOS 26, a colon with no space, as in "Smith's", "J.Smith" or "Name:Smith". Earlier versions have not been tested.

When you draw a box by hand, Resecta works out which words are under it, and the checks look for those words on the exported pages, so that they can report another copy that has no box. What counts as one word is decided by iOS. By that rule "Smith's" and "J.Smith" are one word each, and on iOS 26 so is "Name:Smith". The checks then look for the whole of it and not for "Smith" by itself, even if your box covers "Smith" alone. If "Smith" is printed in another place with no box, they do not report it, and the results can read "Checks Passed". The box you drew still covers what is under it.

In a test with the 1.4.0 code on the iOS 26.4.1 simulator, the first page of a typed document had one box, and the second page printed "The bill was sent to Smith on Monday." with no box. The results read:

| Printed on the first page | Box over "Smith" alone | Box over the whole joined word |
|---|---|---|
| Smith's signature | Needs Review | Checks Passed |
| J.Smith | Checks Passed | Checks Passed |
| Name:Smith | Needs Review | Checks Passed |

None of these six exports named the copy on the second page. The two that read "Needs Review" said only that part of the boxed text is readable beside the box on the first page. With a space after the period or the colon ("J. Smith", "Name: Smith"), or with no 's ("Smith signed it"), all six exports read "Needs Review" and named the copy on the second page.

On the iOS 27.2 simulator the same test gave the same results, except for "Name:Smith". There it counts as two words, so both exports with it read "Needs Review" and named the copy on the second page. The boxes were placed by the test, not drawn with a finger, and no iPhone was used. Other signs between letters have not been tested; for a curly apostrophe, see also KI-80.

By the app's code, the checks do look for a name of three letters or more by itself if you also drew a box over it, and over no other word, in a place where it stands alone, or if you ran a Text search for it and a box from that search is still there. On a page with no text of its own, such as a photo or a scan, the checks do not look for the words under a box you drew (KI-17).

**Workaround:** Search before you draw. Run a Text search for the name by itself, such as "Smith", and apply every match. Then draw a box by hand only over a copy Search did not list. The order matters: as a rule, if boxes you drew already cover every match, Apply stays gray, and that search does not make the checks look for the name. If you have already drawn boxes, run the search all the same and apply what it lists.

After Redact, also when the results read "Checks Passed", open Preview Redacted Document on the results screen and look for the name on every page before you share. If a copy still shows, tap Keep Editing, cover it and redact again. These steps have not been tested.

---

### KI-102: When a Name Is Printed Again on the Line Right Above or Below a Box You Drew, the Checks Can Pass with That Copy Left Printed (High)
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), for a box you draw by hand on a page with its own text, where the same name or number is printed again on the line directly above or below the box. Earlier versions have not been tested.

When you draw a box by hand, the checks look for the words under it on the exported pages, so that they can report another copy that has no box. They read those pages with text recognition. Where a box ends very close to the next line of print, text recognition can return that line without the part beside the box, although you can read all of it. If another copy of the name stands there, as in a list that prints the same name on one row after another, the checks can miss it, and the results can read "Checks Passed". The box you drew still covers what is under it.

In a test with the 1.4.0 code on the iOS 26.4.1 simulator, "Maria Jensen" was printed twice on a typed page, in 11-point Helvetica. One copy had a box and the other had none, and each page was exported as a file of its own. In half of the files an amount stood far to the right on both lines; it made no difference. The results:

| Where the copy without a box stood | Files | "Checks Passed" |
|---|---|---|
| On the next line, the box ending 2.2 to 2.5 points from its letters | 28 | 0 |
| On the next line, the box ending 0.2 to 1.5 points from its letters (about half a millimeter or less) | 56 | 50 |
| On the next line, the box cutting less than 1 point into its letters | 28 | 28 |
| Far down the page | 14 | 0 |

All the other files read "Needs Review", and the results named the copy. Where another word stands right behind the name on the next line, as in "Maria Jensen signed", the checks can count that word as covered too, much as KI-92 describes for a word beside a box on the same line. The results can then read "Needs Review" and name that word. They did so in another test.

The boxes were placed by the test, not drawn with a finger, and no iPhone was used. The same test on the iOS 27.2 simulator gave the same results for every file. A number under a box you draw, other typefaces and other sizes have not been tested.

In a test like this one with Scan, Scan listed a number and its copy on the next line, and only the first was given a box. There another check, the Search Re-check, reported the copy on all 112 pages. For a copy that Scan does not list, see KI-97.

**Workaround:** Search before you draw. Run a Text search for the name by itself and apply every match. Then draw a box by hand only over a copy Search did not list. If you have already drawn boxes, run the search all the same and apply what it lists.

After Redact, also when the results read "Checks Passed", open Preview Redacted Document on the results screen and read the lines directly above and below each box. If a copy still shows, tap Keep Editing, cover it and redact again. These steps have not been tested.

**Fixed in 1.4.1 in part:** Text Recognition of Each Page now also uses the more accurate reading that Search uses, for the covered words it knows. A copy can still be missed, above all a name of one word, or one the box cuts into. In the same test with the changed code, none of the 126 files read "Checks Passed" on the iOS 26.4.1 simulator. On the iOS 27.2 simulator 4 did, all with the box cutting into the letters. Without the change it was 78 on each. With a name of one word, such as "Jensen", on the line next to the box, 24 of 168 files still did on iOS 26.4.1, 17 of them where the box cut into the letters; without the change it was 156. On iOS 27.2 it was 21 of 168, 19 of them where the box cut into the letters; without the change it was 156. For a box you drew on a page that is only a picture, the checks do not know the name and can still pass.

---

### KI-96: On a Scan with Hidden Text, a Search Box Can Cover the Wrong Copy of a Name (High)
**Affects:** Resecta 1.4.0, Search, on a scan that carries its own hidden text (in another PDF app, its words can be searched), where a page holds the same name more than once. Tested with a Text search, on pages made for the test. Boxes from Scan, real scans and earlier versions have not been tested. For a box that sits beside its word, see KI-33.

Such a scan holds its words twice: in the picture you see, and as hidden text that Search reads. Where it can, Resecta moves a box from the place of the hidden text onto the printed word. Where a page holds the same name more than once, the box of one match can land on another copy. Nothing in the editor marks it. The copy it was meant for then stays printed, unless another box covers it.

**When you apply only some of the matches,** the copy you chose can stay printed while another is covered, with "Include OCR Pages" on or off. In tests where every copy was printed right and one match was applied, this happened with the name in two columns side by side, and with one copy above the other where the hidden text lay a little above the print. The results do not tell you which copy was covered. In these tests they read "Needs Review" and named the word in both cases, because at least one copy is still readable either way: the one you chose, or one you left on purpose. Only the page shows which copy has the box. The results can also read "Checks Passed". They did in all 4 exports made with "Include OCR Pages" on where the name stood in two columns side by side and the page printed the chosen copy with one wrong letter ("Varia Jensen" for "Maria Jensen"): its box lay on the other copy.

**When you apply every match, with "Include OCR Pages" on,** as it is unless you turn it off, Resecta also reads the picture with text recognition, and adds a box where it reads the name and none is there yet. That covered every copy on the test pages but one kind: the hidden text held "Maria Jensen" in two columns side by side, and the page printed the left one with one wrong letter, "Varia Jensen". Both boxes lay on the other copy, "Varia Jensen" stayed printed, Redact asked nothing, and all 4 such exports read "Checks Passed". A copy that is printed right but that text recognition reads wrongly has not been tested; by the app's code, text recognition then adds no box for it.

**When you apply every match, with "Include OCR Pages" off,** copies that were printed right stayed printed too, on the same kinds of page as with only some matches applied. Redact then stops and asks about the page before it makes a file. In 22 exports the test went on anyway. In 13 of them a box lay on another copy, and a copy that was printed right stayed printed; all 13 read "Needs Review", and the Search Re-check said how many matches remain. In 1 more, a copy with no hidden text stayed printed, because Search had not listed it; it read "Needs Review" too. In 4 others, the copy with the wrong letter stayed printed; they read "Some Checks Incomplete", and nothing named that copy.

All of this was tested with the 1.4.0 code on the iOS 26.4.1 simulator, on pages chosen to show the fault. The searches were for one name, "Maria Jensen", in 11-point type, and on one kind of page for the surname "Jensen" alone, in 10-point type. How often it happens on real scans is not known. No iPhone was used, the app's screens were not looked at, and iOS 27 was not tested.

**Workaround:** After you tap Apply, tap Dismiss and look at the page before anything else: every printed copy you want covered must have a box on it, also the row above and below. Do not go by the number of matches or boxes, because two boxes on one copy can look like one. On any scan, leave "Include OCR Pages" on (in Search, under Options). If you want only some of the copies covered, tell them apart by the words around each match in the list, where these differ. The place the app shows when you tap a match can be the wrong copy too. In a long document, start with the pages where Search lists more than one match. Where a copy you want covered has no box, draw one over the whole of it with Rectangle, and leave the other boxes as they are; a copy you did not choose is then covered too. If Redact asks about a page because the option was off, tap Cancel, turn it on, search again, apply the matches you want, and look at the page again. After Redact, open Preview Redacted Document and look at every page before you share. If a copy you meant to cover still shows, tap Keep Editing, draw a box over it and redact again. These steps have not been tested.

**Fixed in 1.4.1 in part:** a box now stays with its own copy in more of these cases. Where Resecta cannot tell which copy a box belongs to, it draws a larger box and says so. A box can still land on another copy, or a copy can be left with no box, and Resecta may not say so. On most of the tested pages that is with "Include OCR Pages" off; where the same name or line is printed more than once, side by side or on rows one under the other, it can be with the option on as well. Where the hidden text lies far to the side of the print, even that larger box can leave part or all of the word printed, and the results may report only another copy, not this one. You still have to look at the page after you tap Apply: every printed copy you want covered must have a box over the whole of it.

**Still open in 1.4.1, as in 1.4.0: the same name or line printed twice, side by side or on two rows one under the other, with hidden text under only one copy.** The box of that match can land on the other copy, and the copy over the hidden text stays printed. Nothing in the editor marks it. In tests on pages made for this, the copy over the hidden text was printed with one wrong letter ("Varia Jensen" for "Maria Jensen"), standing in for a word that text recognition reads wrongly: the one box lay on the other copy and "Varia Jensen" stayed printed. The same happened with one short word printed twice on one row, one space apart and 12 points apart. The same happened with the two copies on rows one directly under the other: for a name at ordinary type size and row spacing, and for a name and an address line in larger type. There the hidden text lay 3 to 6 points below its line, which you cannot see on the page. With "Include OCR Pages" on, as it is unless you turn it off, Redact and Share asked nothing and the results read "Checks Passed". With it off, Redact asked about the page first and the results read "Some Checks Incomplete". On one test page where the second copy stood farther below (18 points, in 11-point type) and the hidden text lay level with its line, Resecta drew one widened box over both copies and said so. Where hidden text lies under both rows, 1.4.0 left the upper copy printed and showed "Checks Passed"; 1.4.1 draws widened boxes over both rows and says so. With three rows or more that does not always hold: see the next paragraph. Where only another word of that line was printed wrong, text recognition added a box over the copy when the option was on, and left it printed when it was off. On one more test page, an address line printed twice, right both times, one above the other: Resecta read one letter of the upper line wrongly, the one box lay on the lower line and the upper line stayed printed. With "Include OCR Pages" on, text recognition added a box over it; with it off, Redact asked about the page first and the results read "Needs Review" and named the search. A copy that every reading of the page gets wrong in the same letter has been tested only with the letter printed wrong. Tested with the 1.4.1 code on the iOS 26.4.1 simulator; with the 1.4.0 code, wherever the hidden text lay under one copy only, the boxes and the results were the same there; of those pages, the side-by-side ones gave the same boxes on a Mac, except the short-word pages, which were not run there. No iPhone was used, and iOS 27 was not tested.

**Also still open in 1.4.1, as in 1.4.0: the same name or line on three rows or more, as in a list or a column, even where every row has hidden text.** One of the rows can be left without a box and stay readable in the exported file. With "Include OCR Pages" on, as it is unless you turn it off, nothing in the app says so: on the test pages Redact and Share asked nothing, and the results read "Checks Passed". With it off, Redact and Share asked first and the results read "Some Checks Incomplete"; that was because a check could not read the page, and nothing named the row without a box. Two pages were made for this, with rows of 11-point type one directly under the other and the second row printed as "Varia Jensen", standing in for a name that text recognition reads wrongly. One had three rows, the last of them without hidden text. The other had six rows, all with hidden text, with one wrong letter in that of the fifth. With the hidden text 3 or 6 points below its line or 3 points above it, every row but the second had a box, and "Varia Jensen" stayed readable. With it level with its line, a widened box covered the second row, and Resecta said so. Search Re-check looked for "Maria Jensen", as it was searched, and had no match; what the checks say where the name is printed right and only read wrongly, these pages do not show. This was tested with the 1.4.1 code on the iOS 26.4.1 simulator. In the other tests only the boxes were looked at. With the hidden text 6 points above its line, a widened box covered the second row; by the app's code, Resecta says so. On a Mac, the page with three rows gave the same boxes; on the page with six rows, widened boxes covered the second row at every height. 1.4.0 left the second row without a box at every height except level, on the simulator and on a Mac; by the app's code, the notice about larger boxes does not come up there. No iPhone was used, and iOS 27 was not tested.

---

### KI-97: After You Redact with Scan, the Checks Can Pass with Another Copy of a Covered Number or Name Left Printed (High)
**Affects:** Resecta 1.4.0, and 1.4.1 in part (see the end of this entry), Verification, when you redact what Scan lists. Whether the same happens with the matches of a Search has not been tested, nor have real scans and earlier versions.

After you redact, Text Recognition of Each Page looks on the exported pages for the words you covered, so that it can report another copy that is still printed. Two things can keep a covered number or name from that check:

- **One box covers two results of Scan.** Resecta makes the box for one of them and none for the other. The checks are not told the words of the other, unless they are the same words or another box brings them, such as one over another copy.
- **A number stands inside a longer result,** such as an address. The checks look for that result as a whole, not for the number by itself.

If the same number or name is printed in another place and Scan did not list it there, it stays printed, and the results can still read "Checks Passed".

This was tested with the 1.4.0 code on the iOS 26.4.1 simulator, on three pages made so that Scan would not list the second copy. Every result that Scan listed was applied, and all three files read "Checks Passed":

- **On a scanned page, a Social Security number and an account number on one line.** There a box from Scan covers the whole line (KI-17). The checks were told only the Social Security number. The account number stood again lower down, with no words such as "Account number" beside it, and stayed printed.
- **The same with a Social Security number and a name.** The checks were told only the number. The name stood again lower down, in a sentence, and stayed printed.
- **On a typed page, an account number beside an address.** Scan listed the address with the number in it, and not the number by itself. The number stood again lower down, without such words beside it, and stayed printed.

In three comparison files the checks were told the number or the name; all three read "Needs Review" and named it.

How often this happens in real documents has not been measured. On an iPhone, Scan may list the name in the second place too, and applying that result covers it; the two cases with an account number do not depend on names. The results were applied by the test's code, not by taps, and no screen was looked at. No iPhone was used, and iOS 27 was not tested. For a box you draw by hand on a page that is a picture, see KI-17: no check reads the words under it.

**Workaround:** Search before you scan. Tap Search, run a Text search for the first name or number that must not stay readable, tap Select All, then Apply. The search sheet stays open: type the next one in place of the last and do the same. When all are done, tap Dismiss, and only then tap Scan. The order matters: if boxes already cover every match of a search, Apply stays gray, and that search does not make the checks look for the word.

If you have used Scan already, run the searches all the same: Search can list copies that Scan did not, but on a scanned page it can miss one too (KI-72). After Redact, open Preview Redacted Document and look at every page before you share. If a copy still shows, tap Keep Editing, draw a box over it with Rectangle and redact again.

In a test with a number on a typed page, with no Scan before it, a Text search listed both copies. One was left on purpose, and the checks reported it. The other steps have not been tested.

**Fixed in 1.4.1 in part:** when you apply results, the checks now also look for the words of a result that gets no box of its own because another box already covers it, and for a number that Scan recognizes inside an address it lists, such as a phone or account number. With this change, the results for the three pages above read "Needs Review" and named the copy that was left. The change reports that copy; it does not cover it. You still have to do that yourself, and a copy that text recognition reads wrongly can still go unreported. If boxes already cover every result you ticked, from Search or from Scan, Apply still stays gray, and ticking them does not make the checks look for their words.

**Still open in 1.4.1: a record number or license plate that Scan lists together with its label.** Scan lists "MRN: 51234567" as one result. The checks then look for "MRN: 51234567", not for the number by itself. A copy printed elsewhere without the label is not reported where Scan does not list it, and the results can read "Checks Passed". For the workaround above, type the number without its label.

This was tested with the 1.4.1 code on the iOS 26.4.1 simulator, on three typed pages made for the test, once at each setting: the result was applied, and a copy without the label was left. For the lines "Hospital admission, MRN: 51234567" and "Vehicle stopped at the gate, License Plate: ABC 1234", the results read "Checks Passed" at Conservative, Balanced and Sensitive. Without a word such as "hospital" or "vehicle" near the label, Scan may list such a number at Sensitive only (KI-79). With a number of nine digits in the first line, the copy was reported at Balanced and Sensitive, because Scan also reads nine digits as a Social Security number, but not at Conservative. A Text search for the number without its label, applied with no Scan before it, made the checks report the copy on all three pages. The results were applied by the test's code, not by taps. Real documents, scans, an iPhone and iOS 27 were not tested.

**Fix:** Planned for 1.4.2.

---

### KI-98: On an Unusual Kind of File on iOS 27, Boxes from Search and Scan Miss Their Words, and the Checks Can Pass (High)
**Affects:** Resecta 1.4.0 on iOS 27, Search and Scan, on a page whose turn the file stores as a decimal number. The PDF standard asks for a whole number, and we know of no common program that writes a decimal one; how many such files there are has not been measured. The sign you can see: after you tap Apply, a box lies in another place on the page and not on its word. The print of such a page can also run sideways or upside down. On iOS 27, a box that missed its word was seen on one iPhone, for a word from a Text search and for a street address from Scan. In tests on the iOS 27.2 simulator, the box missed its word for these two, and for a name and a number from Scan as well. On iOS 26.4.1, in tests on the simulator, the boxes of a Text search, and of Scan for a number, for a street address and for a name, lay on their words on all 20 such pages. Earlier versions of Resecta have not been tested.

A PDF can store a page with a note to turn it when it is shown. Where that note is written as a decimal number, iOS shows the page without the turn. On iOS 27, Search and Scan read a copy of the page that does have the turn. They list the right words, but place each box where the word would be on the turned page. In the editor and in the exported file, the box lies in another place on the page, and the word stays printed.

What the results say depends on how the box was made. In tests on a Mac and on the iOS 27.2 simulator, with every match or result applied:

- **After Scan, a street address stayed printed and the results read "Checks Passed",** on 4 of 4 pages. A name, on 4 more pages turned in the same ways, stayed printed on all 4, and the results read "Checks Passed" again. The print of these pages ran sideways or upside down.
- **After Scan, a Social Security number stayed printed too,** on 4 of 4 such pages. The results read "Needs Review", because the Detection Sweep reported that one item remains.
- **After a Text search, the word stayed printed** on 8 of 8 pages. The results read "Needs Review", and the Search Re-check named the word.

So on such a page, "Checks Passed" does not show that a street address or a name from Scan is covered. No check reported them. The Detection Sweep leaves out names and street addresses. The Search Re-check compares the boxes with the places Scan gave, which are wrong in the same way, and after a Scan it does not search the exported file again. Text Recognition of Each Page passed on all 8 of these pages (see KI-94), and Box Fill checks that each box is filled, not that it lies on its word.

These tests ran the 1.4.0 code on a Mac and on the iOS 27.2 simulator, on pages with one line of print, made for the test. They ran the code that searches, scans, redacts and checks, not the app's screens. In the same tests, pages with a turn stored as a whole number came out right: 0 and 90 for Search, 90 for Scan.

**On one iPhone with iOS 27.2.1,** three made files were tried by hand in Resecta 1.4.0. In the first, with its turn stored as a whole number, a word from a Text search was covered. In the second, Search listed a word; its box lay in another place on the page, the word stayed printed in the exported file, and the results read "Needs Review" and named the word. In the third, which printed only a street address, the one result Scan listed, the address, was applied; its box lay in another place on the page, the address stayed printed, and the results read "Checks Passed".

**Workaround:** Before you scan, run a Text search for each name and street address you know of, and apply it. If one stays printed, the results should then name it. Then scan and apply what you want covered. After that, tap Dismiss and go through each page. Look for every copy of each name, address and number that must not stay readable, and check that it is under a box. A box on other print does not count. Where one is not under a box, draw a box over the whole of it with Rectangle. Leave the misplaced boxes, although each blacks out whatever it lies on: without them, the checks can stop reporting a word or number that is still printed. If you need the print under one, first draw your own box over the word it missed, then delete the misplaced box, and read that whole page in the preview: the checks may no longer look for that word. This has not been tested.

After Redact, open Preview Redacted Document and read every page before you share, also when the results read "Checks Passed". If something you meant to cover still shows, tap Keep Editing, draw a box over it and redact again. If it still shows after that, do not share this file.

Of these steps, two were tested. After a Text search for one word, the results named the word that stayed printed, on a Mac, on the iOS 27.2 simulator and on the iPhone; a search for a full name or a whole address was not tried. And in a test on a Mac and on the iOS 27.2 simulator, a box put over a street address covered all of it in the exported file, on 4 of 4 such pages in each. The test placed that box, with no other box on the page; it was not drawn in the app. By the app's code, Rectangle places a box on the page as it is shown.

**Fixed in 1.4.1 for the place of the box:** Search and Scan now read such a page turned as it is shown, so a box from either lies on its word. Where their copy still shows a page with another turn or size, they do not read that page, and Resecta says that it could not be opened, although you can see it. Where print runs sideways or upside down, the checks can still pass with a copy of a name left printed (KI-94).

---

### KI-118: After You Close a Document, a Copy of It or Text from It Can Stay in the App's Memory Until You Quit the App (Medium)
**Affects:** Resecta 1.4.0 and 1.4.1, Search and Scan, in typed documents and in scans.

When Search or Scan reads a document, Resecta keeps what it works with in the app's memory. In 1.4.1, as in 1.4.0, some of it can still be there after you close the document, until you quit the app:

- **Typed pages:** the whole text of a page on which Search or Scan listed something. Other typed pages were not tested.
- **Scans that carry a hidden text layer** (a scan another app made searchable): a working copy of the document, one for each such document you search or scan. Words read from a page on which Scan listed something stay too, and in 1.4.1 the page's hidden text stays with them; by the app's code, Search does the same. In a test of each version, searching a second document did not remove the words of the first.
- **Any scan, after a typed search:** the text read from the pages of the document you closed last. By the app's code, the next search replaces it. After a Scan that listed nothing in a scan without hidden text, none was left in the places the tests looked at.

Resecta does not write any of this to storage, and none of it leaves your device. All of it is gone when the app is quit.

This was tested on the iOS 26.4.1 simulator, on pages made for the test. The working copy that Search left was still there 200 seconds after the document was closed in 1.4.1 and 60 seconds after in 1.4.0. The one that Scan left was still there after 10 seconds in 1.4.1; by the app's code, Scan does the same in 1.4.0. The text was still there after 10 seconds in both versions. Longer times have not been tested, and neither has an iPhone.

**Workaround:** Until 1.4.2: after you finish with a sensitive document, quit Resecta from the app switcher.

**Fix:** Planned for 1.4.2.

---

### KI-120: When You Drop a File Over an Open Document Just as a Search or Scan Starts, Resecta May Not Name a Page of the New File It Could Not Read (Low)
**Affects:** Resecta 1.4.0 and 1.4.1, Search and Scan, when you drag a file from another app and drop it over an open document.

Before a Search or Scan begins, Resecta makes a copy of the document to read from. If you drop a file over the open document in that moment, the new file takes its place, but the Search or Scan that was starting does not stop. It goes on where you cannot see it, and the pages it reads are recorded for the new file. A search also starts by itself about 0.3 seconds after the last letter you type, so it can begin just after the drop, while the sheet closes. It adds no box to the new file and shows no result there.

When you tap Redact, Resecta can stop at "Before You Redact" and name pages that a Search or Scan did not read in full. A page of the new file can then count as read because the late one read a page with the same number. So if the new file's own Scan could not read a page, Resecta may not name it before Redact, and the results screen does not mention it either. For a word you search, this needs a late Search for the same word.

In 1.4.1 the Search Re-check can also leave out a word. It looks in the exported file again for a typed search that listed no match. A test of 1.4.1 on the iOS 26.4.1 simulator showed that the list it works from leaves out a word that the late Search found in the first document, even if you later search the new file for that word yourself and no match is listed. The test read that list only: no file was exported, the re-check did not run, and the word was not in the new file. 1.4.0 does not look again for such searches at all.

Two tests of both versions on the iOS 26.4.1 simulator showed what happens to the pages. In one, a file was dropped while a Scan was starting, and the new file, whose page 2 was too large to read, was then scanned. Resecta had no page to name before Redact or on the results screen; without the late Scan it had page 2. In the other, a search began while its sheet closed after the drop, and page 1 of the new file counted as read. The tests chose the moment themselves, and the first held the Scan back for it. In a test build, a search took about a hundredth of a second to start on five pages of text and about a second on a 50 MB scan. Resecta takes a dropped file only when the Search or Scan sheet is closed or at its smallest height. It has not been shown that this can be reached by hand.

**Workaround:** Close the open document before you open another, instead of dropping a file over it. If you dropped a file while a Search or Scan was starting, close it, open it again from Home, and search or scan it there.

**Fix:** Planned for 1.4.2.

---

### KI-99: A Scan You Close Right After It Starts Can Count as Finished (Medium)
**Affects:** Resecta 1.4.0, Scan. Earlier versions have not been tested.

When you start a Scan, Resecta first makes a copy of the document to read from. If you tap Dismiss and the copy is still being made when the sheet has closed, the Scan does not stop. It goes on where you cannot see it, to the end of the document, and is recorded as finished. Its results are not kept, and you are not shown them.

When you tap Redact, Resecta can stop at "Before You Redact" and name pages that a Scan did not read in full. Once one Scan has read a page, the page is no longer named for another Scan, and the Scan you closed counts there like one whose results you saw. So a page that an earlier Scan left unread may not be named. By the app's code, the line on the results screen that begins "Before Redact" and counts the pages not searched in full leaves that page out too.

This was shown in a test of the 1.4.0 code on the iOS 26.4.1 simulator, with an 80-page document made for the test. The test recorded an earlier Scan as stopped on page 4 with no page read in full, and all 80 pages were named. A second Scan was then started and closed at once. When it had ended, no page was named. The test made the calls the app makes when the sheet closes; nobody tapped Dismiss.

If you drop a file over the open document while the copy is still being made, the closed Scan is counted for the new file. A test showed this by putting the next document in the open one's place at once. Pages of the new file may then not be named either (KI-120). It has not been tried by hand. By the app's code, this does not happen to a document you open from Home after you close the first.

The closed Scan adds no box. The checks after export do not tell you that a Scan was closed. The Detection Sweep can still list a number or an email address that was left on a page, but it does not look for names or street addresses.

A longer document takes longer to copy. How long it takes on an iPhone has not been measured.

**Workaround:** After you start a Scan, wait until it has finished before you tap Dismiss. While it runs, the sheet shows "Scanning page" with a page number; if the sheet is at its smallest height, pull it up to see that line. If you closed a Scan right after it started, tap Scan again and let it finish. Go through its results before you tap Redact, and read any line there that says a page was not searched: Resecta may not name that page again at Redact.

---

## Files made with Searchable Redaction in 1.3.1 or earlier

Resecta no longer offers Searchable Redaction from 1.4.0. The entries under this heading are still true of files already made with it in 1.3.1 or earlier; updating the app does not change those files. Where a workaround says to export with Secure Rasterization, that means redacting the original again: from 1.4.0 it is the only export mode.

### KI-18: A Bar or Cover Already in a Received Page Can Leave Text in a Searchable Export (Medium)
**Affects:** Searchable Redaction (documents that were blacked out before you opened them)

Searchable Redaction exports a page as an image only when it reads unmarked text there as showing no ink. Bars and covers of these kinds already in a received page can defeat that reading:

- a dark bar that is part of a scanned picture, whose scanning noise reads as ink, over a word the page's own OCR text layer still holds;
- a bar drawn over live text that is not fully opaque, so the text shows through faintly;
- a cover drawn over live text that is filled with a pattern, such as hatching or dots, or is a picture.

The page then keeps its text layer, the word under the bar or cover can be selected, copied and searched in the export, and verification reports it only if a detector in its final sweep flags it. The sweep reads the structured categories, and a detector can weigh the words around a number before it flags it; a name or an address is not swept. A cover that is an annotation, such as a highlight or a form field, is a different case: see KI-37.

**Workaround:** For a document that was already blacked out, export with Secure Rasterization, which keeps no text layer.

---

### KI-24: On a Scanned Page, a Box Can Leave the Word in a Searchable Export (High)
**Affects:** Searchable Redaction (scanned pages that carry their own text, such as a scan made searchable by OCR)

Some scanned PDFs carry an invisible layer of text over the picture of each page, which is what makes them searchable. That layer does not always line up with the printed words: a word's hidden copy can sit a little to one side of where it is printed. A box placed from a Search or Scan match of that text, and left where it was placed, removes the hidden copy where it is. A box you draw by hand, or one made with Duplicate Region, removes only the hidden text under the box itself; so does one placed where Resecta read the word from the page's picture because the hidden text spells it differently. A box from Search or Scan that you resize or move still removes the hidden copy it was placed for, and under its new place only the hidden text there. On such a page the hidden copy of the word you covered can stay in a Searchable export, where it can be selected, copied and searched. Verification reports it only if a detector in its final sweep flags it. The sweep reads the structured categories, and a detector can weigh the words around a number before it flags it; a name or an address is not swept. On some scanned pages the box itself can sit off the printed word: see KI-33.

**Workaround:** Export scanned documents with Secure Rasterization, which keeps no text layer.

---

### KI-26: Some Searchable Exports Keep the Real Export Time and iOS Version (Low)
**Affects:** Searchable Redaction

On Searchable exports that need a large fallback font, such as Chinese or Japanese text, the file keeps the real export time and iOS version instead of the fixed values: its Producer field names the iOS version and build, and its creation and change dates are the time of the export. Resecta looks for these values only in the last 256 KB of the file, and the large font can push them further from the end. No document content is affected. Document Metadata reports this as a warning: "Producer or timestamp fields were not rewritten to the fixed values". The results of such an export read Checks Failed, because Monospace Fonts reports the fallback font in the hidden text. When Verify Before Export is off, nothing reports it.

**Workaround:** Export the document again with Secure Rasterization, or treat the iOS version and the export time as visible to whoever receives the file.

---

### KI-27: A Searchable Export Can Write Some Letters Twice in Its Hidden Text (Low–Medium)
**Affects:** Searchable Redaction

A Searchable export carries a hidden copy of the page's text, which is what makes the file searchable. Where the original file draws two letters as one joined shape, as some typeset documents do for "fi", "fl" and "ff", the hidden copy can carry both letters twice: "Benefit" is written "Benefifit". The same can happen to a Thai syllable written with the vowel sign ำ and to an emoji made of several joined emoji. In the exported file a search for such a word can find nothing even though the word is printed on the page, and text copied from the file carries the doubles. The Character Count check can then warn on a file that is otherwise correct. Some Devanagari and Tamil marks can be missing from the hidden copy. The picture of the page is not affected. In the cases tested, a box that touched any part of such a joined shape removed all of its letters from the hidden copy. <!-- LegalPhrases:safe -->

**Workaround:** If wrong text in the file would matter, export with Secure Rasterization, which keeps no text layer; the file then has no text to search or copy.

---

### KI-29: In a Searchable Export, a Number Next to a Box Can Lose Digits in the Hidden Text (Low–Medium)
**Affects:** Searchable Redaction

The hidden copy of the page's text leaves out the characters closest to a box, on purpose: any character within three points (about a millimeter) of it, on a line the box touches. A number that stands beside a box, or on a line just above or below that the box reaches into, can lose the digits nearest the box that way, so "1290" can read "12" when it is copied or searched, while the page you see still shows the number, whole or in part. A word can lose the letters nearest a box the same way. No boxed text comes back, and no digit is added. In some files the hidden copy also loses the space between two words.

**Workaround:** If wrong text in the file would matter, export with Secure Rasterization, which keeps no text layer; the file then has no text to search or copy.

---

### KI-42: In a Searchable Export, Colour Emoji Can Show Twice (Low)
**Affects:** Searchable Redaction (pages whose text includes colour emoji)

A Searchable export carries a hidden copy of the page's text, drawn over the picture of the page, which is what makes the file searchable. Colour emoji in that hidden copy are not hidden: they are drawn as visible pictures. On the exported page each such emoji can then show twice, once in the picture of the page and once from the hidden copy, and one can lie partly over the edge of a box. No text or emoji that a box covers is drawn this way. The results of such an export read Checks Failed: Monospace Fonts reports the emoji font in the hidden copy.

**Workaround:** Export such a document with Secure Rasterization, which keeps no text layer; the file then has no text to search or copy.

---

## Fixed

### KI-63: Apply Records the Words in the Search Field, Not the Search Whose Results Are Shown (Low–Medium) — FIXED 2026-12-31
**Affects:** Resecta 1.4.0, Search and Verification (Search Re-check and Boxed Text in the File), when the words in the search field are changed after a search and the earlier results, still shown, are then applied. Resecta 1.3.1 has the same code; it has not been tested there.

When you tap Apply, Resecta places boxes over the results shown, but it records the search as the words in the search field at that moment, and verification checks the export against that record. Search runs by itself only when the field holds at least three characters, so if you change the field to fewer than three characters after a search, the earlier results stay on screen. The Search Re-check then runs the search again for the words in the field, so it does not report a match of the earlier search that has no box.

Tested in the app: after a search for "Smith", the field was changed to "Jo", and the "Smith" results were then applied. The Search Re-check read Needs review, "Your search “Jo” still has 1 match.", and Boxed Text in the File read Could not verify, "1 term too short to check."

**Workaround in 1.4.0:** Tap Apply only when the results shown are those of the words in the search field. If you have changed the field, run the search again before you apply.

**Fixed in 1.4.1:** Apply records the search that listed the results, whatever the search field holds when you tap Apply. For a Scan, it records the kinds and settings the Scan ran with. What the old record could still report, and 1.4.1 does not, is in KI-114.

---

### KI-69: A Search Term That Ends Inside a Joined Letter Can Leave Part of Its Last Letter Printed (Medium) — FIXED 2026-12-31
**Affects:** Resecta 1.3.1 and 1.4.0, Search, on typed pages, when the page continues the searched word with a vowel sign that joins the term's last letter into one written character. Measured in Gujarati and in Marathi (Devanagari script). Measured for Secure Rasterization; Searchable Redaction exports have not been tested. Earlier versions have not been checked.

In some scripts a letter and the vowel sign after it are written as one character: in Gujarati, શ and ે print as શે; in Marathi, म and ा print as मा. When you search for રમેશ on a page that reads રમેશે, or for राम on a page that reads रामाला, Search lists the match one letter short ("રમે", "रा"), and the box is placed over that shorter match. The term's last letter is outside the box.

On the pages tested, with the word printed in 24-point type:
- In 1.3.1, શ stayed printed whole in the export, with its vowel sign.
- In 1.4.0, a box from Search grows over ink that crosses its edge, so part of the letter was covered. About half the ink of શે stayed printed (the right side of શ, with the vowel sign above it), and of म its upright stroke stayed.
- On the Gujarati page every check after export passed. On the Marathi page the results read Some Checks Incomplete, because "रा" is too short for Boxed Text in the File to check; the Search Re-check passed.
- The app on an iPhone simulator with 1.4.0 showed the same: typed Search listed one match for each word, and the exported page kept the right side of શ with its vowel sign, and the upright stroke of म, printed beside the box. The results read Checks Passed on the Gujarati page and Some Checks Incomplete on the Marathi page. A Latin word searched the same way was covered whole.

The same words searched as a pattern were covered whole, as was a phone number found by Scan where a mark followed its last digit. Words in Latin script are not affected.

**Workaround in 1.4.0:** Before you share an export, open the exported file and look at the end of each boxed word. Where part of a letter is still printed next to a box, draw a box over it with Rectangle and export again.

**Fixed in 1.4.1:** a match of a typed search now runs to the end of the written character it reaches, so its box covers the whole letter with its vowel sign.

---

### KI-70: With Whole Word On, a Search Can Close the App When a Page Begins With Certain Letters (Medium) — FIXED 2026-12-31
**Affects:** Resecta 1.4.0, Search with "Whole word" on, on pages whose text begins with a letter built from several characters, as in Hindi, Hebrew with vowel marks, and some Korean. Resecta 1.3.1 stopped in the same way in a test of its search code; the 1.3.1 app itself has not been tested. Resecta 1.2.0 has the same check; it has not been tested.

Some letters are stored as several characters. The first letter of the Hindi title "श्री" is one: it holds the character "र". With "Whole word" on, when the search term matches from a point inside the first letter of a page's text, the app closes. On a page that begins with "श्री", entering only "र" is enough.

It can happen while you enter the term, on the page you are viewing, and when you run the search, on any page of the document. "Whole word" is off until you turn it on. A page whose text begins with a plain letter or a digit is not affected.

Seen on 18 December 2026 on the iOS 26.4.1 simulator, with pages made for the test in Hindi, Hebrew and Korean. With the same letters after another word, the app stayed open.

A Regex search with "Whole word" on can do the same, when a match of the pattern starts inside that first letter. On a Mac, the 1.4.0 code stopped in this way in the count shown while you type, which reads typed pages, and in a search of a typed page and of a scanned page. This case has not been tested on iOS.

If the app closes, the document is no longer open and the boxes placed in it are not kept.

**Workaround in 1.4.0:** Leave "Whole word" off when you search a document in one of these languages. If the app has closed, open the document again and place the boxes again.

**Fixed in 1.4.1:** with "Whole word" on, a Text, Multi-term or Regex search no longer closes the app on such a page.

---

### KI-77: The App Can Freeze When You Go Back to Home from an Open Document (Low–Medium) — FIXED 2026-12-31
**Affects:** Resecta 1.4.0, going back with Home from a document open in the editor. Resecta 1.3.1 closes a document in the same way; it did not freeze in 6 long runs.

Going back with Home can leave the app frozen: taps do nothing. In tests on the iOS 26.4.1 simulator, a long run opened and closed three or four documents one after another, most in under three minutes. 1.4.0 froze in 5 of 28 long runs in which the test tool read the screen through accessibility, and in none of 5 with plain touches. It did not freeze in 8 short runs that closed one document just after the app was opened. A long run with VoiceOver on from the start has not been tested.

**Workaround in 1.4.0:** Before you close a document, tap Redact and share or save the copy. Closing a document always clears it and its boxes from Resecta; the original file stays where it was. If the app stops responding, close it from the app switcher and open it again.

**Fixed in 1.4.1:** the app takes the document off the screen after the update that closes it, not inside it. In 20 long runs on the same simulator, the app with this change did not freeze.

---

### KI-80: Text Recognition of Each Page Can Miss a Word Printed with a Curly Apostrophe or a Dash (Medium) — FIXED 2026-12-31
**Affects:** Resecta 1.4.0, Verification (Text Recognition of Each Page), for words you boxed by hand, for names and addresses Scan boxed, and for terms on your Always Flag list. Earlier versions have not been tested.

This check reads the exported pages with text recognition and looks for the words you boxed. Text recognition can read a curly apostrophe as a straight one, and may read a dash as a hyphen. The check takes the two for different characters, so it can miss another copy of the word that has no box.

In a test with the 1.4.0 code on a Mac, the check was given a picture of a page that still showed "O’Brien" outside the box. Looking for the name as the page stored it, with the curly apostrophe, it passed. Looking for it with a straight apostrophe, it reported the name. Asked on its own, without a page, the rule it compares words with also missed a word stored with a dash in place of a hyphen, a soft hyphen or two spaces. None of this has been tested on iOS.

A Text or Multi-term search is not affected in this way while its option "Quotes & dashes" is on, as it is unless you turn it off: the Search Re-check runs that search again on the export and reads the two kinds of apostrophe as one. With the option off, it can miss the word too.

**Workaround in 1.4.0:** Search for the word with a Text search before you box it by hand, with the option "Quotes & dashes" on, and redact each match. As a rule, a search is not run again after export if boxes you drew already cover every match. Then look at the exported page.

**Fixed in 1.4.1:** Text Recognition of Each Page now compares a word you covered in the way a Text search with "Quotes & dashes" on does: it takes a curly apostrophe for a straight one and a dash for a hyphen, counts several spaces as one, and leaves out a soft hyphen.

---

### KI-88: After Undo and Redo of an Applied Search or Scan, Further Undos Can Remove Earlier Boxes Instead (High) — FIXED 2026-12-31
**Affects:** Resecta 1.4.0, the editor, when you go on using Undo after you have undone and redone an Apply from Search or Scan. Undo and Redo of other steps (drawing, moving, resizing, deleting or duplicating a box) are not affected. Earlier versions have not been tested.

When you apply results, tap Undo and then Redo, the applied boxes come back, but Undo can no longer take them away. The next Undo does nothing. The one after it takes back the step before the Apply: a box you drew by hand, every box of an earlier Apply, or a move, which puts the box back in its old place. Each further Undo takes back one more earlier step. The boxes of the later Apply stay, so the pages can still look done.

In tests of the 1.4.0 code on the iOS 26.4.1 simulator, Undo, Redo, Undo, Undo after an Apply did this with a box drawn by hand, with an earlier Apply on three pages, and with a box that had been moved. In another test of the same code, two files were exported after those steps: one had lost a box drawn by hand, the other the boxes of an earlier search on three pages. In both, the name under each lost box was printed on the page, the results read Checks Passed, and Share asked nothing. Undo and Redo alone, or with one more Undo, took no other box away. In all these tests Undo and Redo were called in code, not by taps on the screen.

**Workaround in 1.4.0:** After you have used Redo on applied results, do not tap Undo again. To take applied boxes away, delete them; Select All on Page also selects the boxes you drew.

If you have tapped Undo since that Redo, look at every page before you tap Redact, and draw a box with Rectangle over anything that has lost its box. If you have changed nothing since, Redo can put a lost box back (touch and hold Undo, then tap Redo): in a test of the 1.4.0 code it did so for a box drawn by hand. Look at every page after that too, because Redo repeats any step you had undone, also a delete. After Redact, open Preview Redacted Document and look at every page before you share. The other steps have not been tested.

**Fixed in 1.4.1:** after Undo and Redo of applied results, the next Undo takes those boxes away again, and no earlier step in their place.

---

### KI-34: On a Photo or Scan, Search Can Miss a Number or Code Whose Digits Look Like Letters (Medium) — FIXED 2026-12-17
**Affects:** Search in text read from a picture (a scan, photo or screenshot), on iOS 26 and iOS 27

On a page that is a picture, such as a photo, a screenshot or a scan without its own text, Search reads the text with on-device text recognition and then corrects characters that are often read for one another: 0 and O, 1 and I, 5 and S, 8 and B. The correction can change a number or code that was read correctly, and the text you type is not changed the same way, so the search finds nothing. A number made only of the digits 0, 1, 5 and 8, on a line that is mostly words, can be turned into letters: "Suite 100" is searched as "Suite IOO", so a search for "100" does not find it. A short code that mixes letters and digits can turn either way: "4B" is searched as "48". A suite, room or case number, an amount such as "$1,000" and a member ID can be missed this way. A number that holds a 2, 3, 4, 6, 7 or 9 and no letters, such as most phone numbers, is not changed. No box is placed on a number Search does not find, so it stays readable in the export. When a search finds nothing at all, its message says how many pages were read by text recognition and to check those pages by eye; when the same number is found elsewhere in the document, nothing marks the one that was missed. Before 1.4.1, a search that found nothing was not run again after export. <!-- LegalPhrases:safe -->

**Workaround:** On such a page, draw a box with Rectangle over each number or code you need removed, check each such page in the preview before sharing, and draw a box over anything Search missed.

Scan can miss a phone or Social Security number the same way: see KI-39.

**Fix:** 1.4.0 matches a typed number or code whose digits look like letters, such as "Suite 100", "$1,000" or "Apt 4B", on a photo or scan, both where it was read correctly and where some of its digits were read as look-alike letters.

---

### KI-35: A Search Match That Runs onto a Second Line Can Be Boxed on One Line Only (Medium) — FIXED 2026-12-17
**Affects:** Search (a name, address or other phrase that ends one line and continues on the next)

Where Search finds a name, address or other phrase that ends one line and continues on the next, it lists it as two rows with the same text, one for each line, and counts it as two matches. Each row is ticked and applied on its own. One line can then get a box while the other gets none: when you tick only one of the two rows, when you untick one of them after Select All, when you tap Apply with the search sheet lowered, which marks only the line you are on, or when you delete one of the two boxes afterwards. The line left without a box stays readable in the export. Verification does not report it as part of the match: its Search Re-check looks for the whole phrase, which the export no longer holds once one line is covered, and reads the line without a box as a match you chose not to redact; its OCR of Page Images check does not read the words on the line above or below a box as part of the match. Verification reports that line only if a detector in its final sweep flags it; a name or an address is not swept. <!-- LegalPhrases:safe -->

**Workaround:** When Search lists two rows on the same page with the same text, tick both before you tap Apply, or use Select All. With the search sheet lowered, step to the next result and apply it too. Before you tap Redact, check that each line of the phrase has its own box, and check the page in the preview before you share.

**Fix:** 1.4.0 lists a match that runs onto a second line as one row, with a box on each line, except where a line cannot be given one, as with a font that gives its letters no width (KI-52); ticking the row, or tapping Apply with the search sheet lowered, applies every line. If one of its boxes is later deleted, the Search Re-check reports the match as only partly covered; for a Text, Multi-term or Regex match on one page it does the same when one of its lines got no box.

---

### KI-36: On Scanned Pages That Carry the Same Text, a Search or Scan Box Can Be Placed from Another Page (Medium) — FIXED 2026-12-17
**Affects:** Search and Scan, in both export modes (scanned pages that carry their own text, such as a scan made searchable by OCR)

Some scanned PDFs carry an invisible layer of text over the picture of each page, which is what makes them searchable. On such a page Resecta moves a box from Search or Scan onto the printed word, and it keeps what it read of a page so that it need not read it twice. It tells pages apart by their text, their size and their picture, not by which page they are. When two scanned pages carry exactly the same text, such as a sheet scanned twice or a form that repeats, and Resecta cannot tell their pictures apart, a box on the second page can be placed from the first page's printed words. If the two pages print the word at different places, the box sits off the word, and part of the printed word, or all of it, stays readable in the export; the word's hidden copy is still removed. The other page can be in the same document or in one you opened earlier without closing the app in between. In the editor, before you export, the box sits off the printed word. Verification can miss it: its OCR of Page Images check reports the word only when it reads the whole word outside every box, or at least three of its letters beside a box, and its Search Re-check places its own box the same way.

**Workaround:** Before you tap Redact, check that each box Search or Scan placed on a scanned page covers the printed word. Where it does not, draw another box by hand over the word. Export scanned documents with Secure Rasterization, which keeps no text layer, and check each page in the preview before you share.

**Fix:** 1.4.0 places a box from Search or Scan on a scanned page that carries its own text only from that page's own printed words, never from another page of the same document or of a document opened earlier.

---

### KI-39: On a Photo or Scan, Scan Can Miss a Phone or Social Security Number Whose Digits Look Like Letters (Medium) — FIXED 2026-12-17
**Affects:** Scan in text read from a picture (a scan, photo or screenshot), on iOS 26 and iOS 27

On a page that is a picture, such as a photo, a screenshot or a scan without its own text, Search and Scan read the text with on-device text recognition and then correct characters that are often read for one another: 0 and O, 1 and I, 5 and S, 8 and B. KI-34 says what this does to Search. Scan makes the correction before its detectors read the line. A number in which every digit is 0, 1, 5 or 8, on a line that is otherwise mostly words, can be turned into letters: "Call 515-555-0181" is read by the detectors as "Call SIS-SSS-OIBI", so Scan does not list the phone number. A Social Security number can be missed the same way. A number with a 2, 3, 4, 6, 7 or 9 in any of its groups, such as "(208) 555-0147", or a date such as "01/05/1988", is not changed. No box is placed on a number Scan does not list, so it stays readable in the export. Verification can miss it too: its Detection Sweep runs the detectors again on the export, which reads the page the same way. A search for the number does not match it either.

**Workaround:** On such a page, draw a box with Rectangle over each phone, Social Security or other number you need removed, check each such page in the preview before sharing, and draw a box over anything Scan missed.

**Fix:** 1.4.0 also reads each line of a photo or scan as it was recognised, so Scan lists a phone or Social Security number in which every digit is 0, 1, 5 or 8, such as "Call 515-555-0181", and the Detection Sweep reports it if it is left readable in the export.

---

### KI-45: On a Scan, a Blank Line Through a Word Can Leave Part of It Uncovered (Medium) — FIXED 2026-12-17
**Affects:** Search and Scan on scanned pages

On a scanned page, Resecta fits each box to the word's ink in the scan. If a single row of the scan's pixels is completely white across the middle of a word, the box can be fitted to only the part of the word above that row. When you apply it, the lower part of the word's letters stays printed in the export, with either export mode, and the checks after export do not report it. On most real scans, a row through a word is rarely completely white.

**Workaround:** On scanned pages, before you tap Redact, check that each box covers the whole height of the word; where one does not, drag its handle down over the rest of the word, or draw a box over it with Rectangle.

On a page that is turned (see KI-47), don't use these steps; check the exported file instead.

**Fix:** 1.4.0 makes a box from Search or Scan on a scanned page that carries its own text cover every part of the printed word when a white row of the scan runs through it.

---

### KI-47: On a Turned Page, a Box You Draw, Move or Resize Can Miss the Text (High) — FIXED 2026-12-17
**Affects:** Resecta 1.0 through 1.3.1, on PDF pages saved turned inside the file. Both export modes, Secure Rasterization and Searchable Redaction.

Some PDFs, often scans, store a page sideways or upside down with a note to turn it when shown. Resecta shows these pages the right way up. On such a page, a box you draw with Rectangle, or any box you move or resize, is exported in a different place from where it is drawn. With either export mode, the text under the box stays readable in the exported page, and the checks after export can report a pass.

Boxes placed by Search or Scan, and left where they were placed, are exported over the right text. On the same pages, though, Resecta draws them on screen in the wrong place.

**How to tell if a page is affected:** Use Search for a word on the page. If the box it places is not drawn over the word it found, the page is affected.

**Workaround:** On an affected page, don't draw, move or resize boxes, and don't use KI-45's steps. Use Search and Scan, and leave their boxes where they are placed, even though they look misplaced. Before you share any export, open the exported file and check that every box covers what it should.

**Fix:** 1.4.0 places every box on a turned page where it is drawn, and draws Search and Scan boxes over their text.

---

### KI-48: On a Very Large Page, a Very Thin Box Can Be Left Out of the Export (Medium) — FIXED 2026-12-17
**Affects:** Resecta 1.0 through 1.3.1, mostly on pages much larger than paper sizes, when the document has more than one box. Both export modes.

When you export, Resecta leaves out any box less than one thousandth of the page's height tall, or of its width wide. As long as the document has another box, it does this without saying so. The box stays on the page and in the count, and the text under it stays readable in the export. The checks after export may not report it.

On paper sizes up to A3, no box you draw is that thin. A box Search or Scan places is that thin only over one or two characters of print smaller than about 2 points. On a much larger page, such as one about 70 inches across, a box under about 5 points tall can be left out: a box Search or Scan places over small print, or, from 1.1, a box you draw at high zoom.

**Workaround:** On a large page, make each box at least as tall as normal text, and draw it with room around the words. Drag a Search or Scan box's handles out over the words around it. If the page is turned, see KI-47 first. Before you share the export, zoom in on it and check each small box.

**Fix:** 1.4.0 keeps every box at or above the size the export can fill, and does not start an export while any box would be left out; it names the page that holds it.

---

### KI-50: On a Typed Page Resecta Finds It Cannot Read, the Search Re-check Can Miss a Box That Covers Its Match Only in Part (Low) — FIXED 2026-12-17 <!-- LegalPhrases:safe -->
**Affects:** Resecta 1.3.0 and 1.3.1, the Search Re-check after an export, on a typed page that Resecta finds it cannot read and that has no picture Search also reads (KI-40 gives the rule), when the search ran with Include OCR Pages on. <!-- LegalPhrases:safe -->

Search reads such a page with text recognition, as it reads a scan, and places its boxes from that reading. After export, the Search Re-check runs each applied search again on the original pages and checks that the boxes cover the whole of each match. On such a page it reads the stored text instead. Where that text does not hold the word, or gives it no place on the page, the check finds no match there, counts the page as read, and does not report a box that covers its match only in part, as it does on other pages. The box itself is exported as placed; only the check is silent. On a page that also has such a picture, the check reads the page with text recognition as well and can report such a box. <!-- LegalPhrases:safe -->

**Workaround:** Before you tap Redact, check that each box covers the whole of the word you searched for; where one stops short, drag its handle out over the rest of the word, or draw a box over it with Rectangle.

**Fix:** 1.4.0 re-checks such a page the way Search read it: with text recognition, or, when Include OCR Pages is off, by saying that it could not read the page.

---

### KI-51: On A4 and Some Other Page Sizes, a Box You Draw, Move or Resize Can Sit a Tenth of a Point Off in the Export (Low) — FIXED 2026-12-17
**Affects:** Resecta 1.0 through 1.3.1, on pages whose sides are not a whole number of points, such as A4 paper and some cropped pages. Both export modes, Secure Rasterization and Searchable Redaction.

For a box you draw with Rectangle, or any box you move or resize, Resecta works out where the box is on the page from the size of the view the page is drawn in, and PDFKit, the system's PDF reader, rounds that size to a third of a point. On a page whose sides are not a whole number of points, such as A4 paper and some cropped pages, the box is stored, and so exported, up to about a tenth of a point (about 1/700 of an inch) from where it is drawn. Where a letter reaches to within that distance of the box's edge, a sliver of the letter can stay outside the box in the export, with either export mode. On a page whose sides are a whole number of points, such as US Letter, a box is exported where it is drawn. Boxes placed by Search or Scan, and left where they were placed, are not affected.

**Workaround:** On A4 and cropped pages, leave a little space between the text and each edge of a box you draw, move or resize. Any space you can see is far more than a tenth of a point. If the page is turned, see KI-47 first.

**Fix:** 1.4.0 stores every box you draw, move or resize where it is drawn. It checks this before it writes any file, and if the check fails, it stops and names the page.

---

### KI-8: Duplicate Regions from Multiple Scan Runs (Low) — FIXED (entry moved 2026-10-01)
**Resolution:** Scan results are applied through the same path as search results, which skips a result that one existing region already covers whole, so applying the same scan twice adds no second region. The entry was stale.

---

### KI-6: Multi-Selection State Model Missing (Low–Medium) — FIXED (entry moved 2026-08-25)
**Resolution:** `RedactionState.selectedRegionIDs` is a `Set<UUID>`; Select All / Deselect All and the "Add to Selection" toggle operate on the set (the app ships for iPhone only). The entry was stale.

---

### KI-7: Detection Orchestration Wrapper Undefined (Medium) — FIXED 2026-03-30
**Resolution:** `DetectionOrchestrator` implemented in `Packages/RedactionEngine/Sources/RedactionEngine/Detection/DetectionOrchestrator.swift` (per-page OCR and detection orchestration). The app's Scan interface runs the text detectors through the search engine and does not use it.

---

### KI-3: doc.text.redact SF Symbol Availability Unverified (Medium) — FIXED 2026-03-29
**Resolution:** The home screen, the first-launch agreement and the app-switcher placeholder draw the app's mark from shapes; no SF Symbol is looked up for it. (The runtime check for `doc.text.redact` with a `doc.viewfinder` fallback that stood here from 2026-03-29 is removed with it.)

---

### KI-4: Output File Purged While Backgrounded (Medium) — FIXED 2026-05-16
**Affects:** Pipeline integration

**Resolution:** Proactive purge re-run toast wired into
`DocumentEditorScenePhaseHandler` (`DocumentEditorView+ScenePhase.swift`). The handler observes `\.scenePhase`; on a
`.background → .active` transition while the current phase is
`.verified(report)`, the handler checks
`FileManager.default.fileExists(atPath: redactionState.outputURL?.path ?? "")`
and — if the output is missing — enqueues a `.warning` `ToastQueueManager`
toast with `actionLabel: "Re-run"` that invokes
`PipelineCoordinator.runFullPipeline(documentOverride:)`. The pre-existing
`canExport` Share-button disable remains in place as defense-in-depth.

---

### Earlier review fixes

- 2026-05-12 — regex pathological-shape gate and cooperative cancellation in regex search; image-import decode moved off the main actor (image input was removed in 1.2.0 and returned in 1.3.0 through a new loader); overlay long-press timer invalidated on view recycling.
- 2026-05-13 — whole-word regex range mapping fixed for non-ASCII text (a crash); the detection review's dismiss ordering fixed.
