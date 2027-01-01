# Verification specification

What Resecta's checks read in an exported file, what each result means, and what a pass does not mean. Nothing in it is a promise of an outcome: no check can confirm that a redaction is complete.

It describes **Resecta 1.4.1**, and not 1.3.1: among other differences, 1.3.1 has no Box Fill check. The names, the statements S1 to S5 and the four questions are those of [`THREAT-MODEL.md`](./THREAT-MODEL.md), "the threat model" below; a row cited by number is in its part 11.

## 0. What a pass means

The exported file holds each page as one picture. The checks run after each Redact while the setting Verify Before Export is on; with it off, only when you tap Run Verification. Each check that finishes ends with one result, and the results screen gives them one title.

**Checks Passed** is that title when every check reads Passed, Note or Nothing to check. Beside it the app says: "Checks Passed means only that no check that ran reported an issue." "In this version the checks do not show that they read every part of the file." "What remains can still identify someone." It also says: "The checks that read the pages by text recognition are set for English only."

| Question | When its checks read Passed | A pass does not mean |
|---|---|---|
| **Removed** (S2): is what was under a box gone from the file? | In each page's picture, the area each box must cover has exactly the fill's brightness, black or white; colour is judged only well inside the paint. Text recognition, at a confidence of 0.5 or more, read no word at least half inside a box. No text, comment, bookmark, form, script, attachment or author detail was found where the checks read (2.1, 2.2) | That a box is where its content was. That every part of the file, or all of the paint, was read |
| **Covered** (S1): do the boxes cover what you meant? | Outside the boxes, the app's own search and text recognition read none of the text the app knows you boxed, and no match on the original was reported as not fully covered (2.3) | That another form of a name is covered, or text you never searched, or text the app cannot read. Under a box you drew on a scan or photo the app knows no text |
| **Nothing added** (S3): does the file depend only on what you left visible? | The file's dates, the name of the software that made it and its identifier are the app's own (2.1). Beyond those, nothing: no check on one file can answer it (2.7) | That nothing can be learned from a box: it can still show how long its text was |
| **Nothing else lost** (S5): is anything else missing or changed without a mark? | The file has as many pages as the original, and each page's picture is the one recorded when the file was made (2.6) | That nothing else was lost. That the copy you share is the file the checks read (1.1) |

Under Checks Passed a check can instead read Note or Nothing to check, and its sentence in the table then does not apply: on a scan with only hand-drawn boxes, two checks have nothing to look for. Any other title is not a pass: one Could not verify makes it Some Checks Incomplete, or a more serious title (4.2).

Five things stand beside every pass:

1. **A pass is not "safe to share".** No check judges what the rest of the page gives away (S4), or what a box's place and size give away.
2. **The checks are not a second opinion.** They share code, Apple's PDF reader and Apple's text recognition with the parts of the app that place the boxes and make the file: where both misread a page the same way, the check can pass (5.1).
3. **The checks are not told what you meant to hide.** They are told your boxes, the searches and scans recorded for them, and typed searches that listed no match (1.2), and the coverage checks run again the same search engine, detectors and text recognition (2.4).
4. **"Nothing to check" and a Note count toward Checks Passed** (3.2). One Note is a word that text recognition read inside a box, over pixels of nearly one colour (2.2).
5. **No check's result withholds the file in this release** (6.1).

### How to read the rest

- **Each rule ends with a `Status:` line** that opens with one of the threat model's kinds. *Checked on each file:* the app tests it on each file it makes. *Tested before release:* established on documents made for testing, never on your file. *Reduced:* made harder, not closed. *Open:* known and not closed. A test is named by its suite in the app's repository; some suites run only weekly, on release tags or on a developer's Mac.
- Check names and words in quotation marks are the app's in 1.4.1.
- **The run** is the part of the app that makes the exported file when you tap Redact, and its **record** what it notes down as it does. **The pass** is one run of the checks. **A planned box** is the rectangle the run must cover for one or more of your boxes; it can paint more than that. **A typed page** stores ten characters of text or more, as a scan with hidden text or a typed header can too; **a scan or photo** here is any page that stores fewer.

## 1. What the pass is handed

**1.1 The exported file.** The checks read it from the app's workspace, more than once in a pass, and record no digest of what they read. The copy you share is made from it when you tap Share; nothing compares the copy with what the checks read.
Status: Open. No check binds its result to the bytes it read, or to the copy you share (row 81).

**1.2 What the checks know of your request.** Only what the run hands them, from the app's memory:
- every box as the run took it from the editor when you tapped Redact, and the planned boxes made from them (the run's record);
- the boxes as handed to the painter, clamped to the page (Redact does not start while a box is too small to paint or lies off its page);
- each search and scan that still has a box, and rarely one without (2.3), as recorded at Apply, with its options and a scan's unselected results; and a sweep of the run's own, without names and addresses;
- for Search Re-check alone, a typed search that listed no match, but for those 2.3 names;
- the text the app knows was boxed: the matched text of a box from Search or Scan; the text of a result you applied that got no box of its own because another box already covers it; as a rule, the other values Scan reads within the text of an item it lists, such as an account number in an address; for a license number, a passport number or an email address from Scan, also the shorter part of it that 1.4.0 looked for; a typed search's words, unless it is a pattern; and the words a box you drew touches on a typed page. On a scan with hidden text these are the stored words that lie under the box; where the hidden text does not line up with the print, they can be a neighbour's words, or none, and not the ones you boxed (`KNOWN_ISSUES.md`, KI-85). If the box touches one word in all, that is the word. If it touches more, they are the touched words of each line together, where a line has two or more, and each touched word that passes this rule: it has a digit; or it is not on the app's list of common words and either has four characters or more, or is two or three letters with only the first a capital ("Lee"). So when a box touches several words, a word that does not pass ("an", "IBM", "total") and is the only one it touches on its line is not among them.

They are not told: a search that matched nothing and that 2.3 leaves out; another spelling of a name or number, beyond what a re-run pattern or detector reads; a record number or license plate without its label, where Scan lists the two as one item, such as "MRN: 51234567", and does not also read the number there by itself (`KNOWN_ISSUES.md`, KI-97); the words under a box you drew on a scan or photo, or under a box that covers a whole page; anything you meant to cover and did not box. The results list the hand-drawn boxes on pages that store fewer than ten characters of text. A box over a whole page is at most counted, under Boxed Text in the File; one that gave no words on a page with more text is not.
Status: Open (S1 covered). What you meant to hide is not an input of any check.

## 2. What each check reads

On a file this release makes, the pass compares the page count (2.6) and then runs the eight checks named in 2.1 to 2.3.

**2.1 Nothing else of the original in the file** (S2 removed). The exported file is made new: one picture a page, and nothing copied from the original but each page's size (by construction: the threat model, 4.2). The checks look for what such a file should not hold:
- *Leftover Text & Markup,* through Apple's PDF reader: text the reader extracts from a page, an annotation, a bookmark, a form.
- *Scripts & Attachments,* through Apple's PDF reader: encryption; a script, action, attachment, form or rich media named in the catalog; an attachment or script in its name tree; an action on a page. In the file's bytes: a second end-of-file marker, which a revised file has.
- *Author & File Details,* through Apple's PDF reader: a title, author, subject, keywords or creator entry, or one outside the standard entries: "Failed". The producer text, which names the software that made the file, and the two dates must be the app's fixed values, and the identifier the one computed from the file: else "Needs review", or "Could not verify" where one cannot be read. The threat model files these under S3 (row 40).
- *Boxed Text in the File:* the text the app knows was boxed (1.2), in several encodings, in every string outside the file's streams, as stored: a string in hex or with escapes is not decoded first.

Some of this reads only as a Warning: a metadata stream, name tree, layers, application data or base address in the catalog; a `/Trapped` entry or an XMP packet; your boxed text where another character touches it inside a string, or in the Exif part of a page picture. For a Warning alone Share asks nothing (4.1). For what stands in the catalog or in a picture's Exif part, Box Fill also reads "Could not verify" (2.2), and then Share asks. Boxed text joined to letters or digits in a string can go unreported.

On every export, whatever the setting, the run keeps the finished file only if a read-back shows the same fixed values and identifier (the threat model, 4.6). The blank space after the producer text follows the length of the system's own, and no check reads for that (row 43).

A pass does not mean:
- that a kind of content these lists do not name is absent: these checks do not report it, and Box Fill (2.2) refuses only what it does not know in the catalog, the page tree, a page or its picture;
- that an object the pages never draw is absent: most checks have Apple's reader's view of the file, and of the checks above only the string search, the end-of-file count, the search for an XMP packet and the identifier's recomputation read raw bytes;
- that text the reader does not extract is absent, such as text drawn as shapes or in a font the reader cannot map to characters;
- that the file's streams were searched for your text, or decoded for an XMP packet: the byte search skips them, but for the Exif part of each page picture;
- that every list was read to its end: a check that reports something can stop there.

Status: Checked on each file whose page count matches (S2 removed), while Verify Before Export is on; Boxed Text in the File only when the run knows some boxed text. Tested before release: `OutputObjectAllowListTests` (one-page test documents; a source marker in hex or in a trailer string is outside it), `EffectivePipelineModeTests` (every run is pictures only), `MetaReadBackTests`, `MetaReadBackGateTests` (the read-back).

**2.2 Under each box** (S2 removed). The run reads its own paint back, and two checks read each page's stored picture.

*The painter's read-back.* On every export, also with Verify Before Export off, the run reads back each rectangle it painted, in the page's pixels before they are compressed, or no file is made (row 39). With the setting off it is the paint's only test, and it reads the painter's own work, not the file.

*Box Fill* reads the stored picture's coded data with the app's own code, without decoding a pixel, against the run's record. A page is accepted only when the file is one revision, its keys and drawing instructions are on the writer's own lists, the page draws one picture, once, over the whole page, and the picture's SHA-256 is the one the run recorded. The lists allow invisible text beside the picture; this release writes none. Then, for each planned box at least partly on its page:
- every brightness block of 8 by 8 pixels that the planned box touches must be exactly the fill;
- where the run painted more than the planned box, every block wholly inside that paint must be exactly the fill too. Up to seven rows or columns of pixels at each edge of the paint lie in no such block and are not judged;
- every colour block wholly inside the paint must carry no colour; one only partly inside is not judged. Where colour is stored at half size such a block is 16 pixels a side, so a small box can hold none, and then no colour is judged.

A box that is not exactly the fill reads "Needs review". A page that is not accepted, a box that cannot be judged, a box of yours outside the planned box made for it, and a pass with no record each read "Could not verify", or stand in the caption of a "Needs review". A planned box wholly off its page passes unjudged, and a page made below the resolution you chose is judged at its own: neither is said (row 43).

*Text Recognition of Each Page* decodes each JPEG picture stored on the page at no more than 4,096 pixels a side and runs Apple's text recognition on it. Text read with a confidence of at least 0.5 and at least half of a word's area inside a box reads "Failed"; but where the pixels under that word are nearly one colour, a colour this check learns from the middle of the box itself, it is a Note, which counts toward Checks Passed.

A pass does not mean:
- that a box is where its content was: all three take their boxes from the run;
- that ink beside a box is gone: ink left outside the paint is in view (S1, 2.3);
- that Box Fill is a second opinion throughout: it opens the file, reads each page's keys and drawing and locates each picture through Apple's PDF reader; its planned boxes are the run's; and its rule from box to pixels is a second copy of the painter's, so `PixelPaintDifferentialTests` shows a drift between the two, not a rule wrong in both;
- that text recognition reads what a person can: it misses some handwriting, marks and small print, and some print on a poor scan, such as a blurred, low-resolution or faxed page; it can read a space inside a number with hyphens, or split a widely spaced number into pieces, and a check that reads by it can then miss the number; it is asked for English only, so of a page in another script, such as Japanese or Arabic, it can read nothing or wrong letters (`KNOWN_ISSUES.md`, KI-89), and it can drop an accent or misread such a letter (KI-90), and it can lose print on the line right above or below a box (KI-102); and it is Apple's recogniser, the one Search uses on a scan or photo, at a faster setting;
- that a second pass would read the same: in development runs a check that uses text recognition has reported on one run what it did not on the next;
- that Box Fill stays quiet on a correct file. The app says so beside such a result: "This check is new and has not yet been shown to stay quiet on correct files."

Status: Checked on each file (S2 removed), while Verify Before Export is on: Box Fill, Text Recognition of Each Page; on every export: the painter's read-back. Tested before release, Box Fill only: `BoxCheckTests`, `BoxCheckRuleTests`, `BoxCheckDrawingTests`, `PageImageReadTests`, `BoxFillRowTests`, `BoxFillOwnRecordTests`; two tests in the second are disabled. No test is named here for the other two.

**2.3 Coverage** (S1 covered). Four checks look for text that should be under a box and is not, each only for what it was told (1.2) or, in the sweep, what its detectors know.
- *Search Re-check* runs again, on every page of the exported file, each typed search that still has a box, as it was run, whatever its field holds when you tap Apply. A search whose every selected result was already under a box is as a rule not run again, because Apply is then off. It also runs, on the exported file only, a typed search that read the document to its end and listed no match. Left out are a Text search for one or two characters (for one, in Chinese, Japanese or Korean), a Multi-term search that holds such a term or in which any term listed a match, a search that listed a match when you ran it with other options, words you typed on the way to a longer search that also ran to its end, and a search you make after Redact. A match reads "Needs review", and the row says to draw a box over it. On a scan, text recognition can miss the same word again: "Passed" does not mean that the word is not there. For words with a letter that this reading does not return, or a Regex search with an accented letter, the check reads "Could not verify", even if nothing in the file matches. It reads one-page copies that Apple's PDF reader makes from the file, through the app's own search engine with text recognition on. A match that remains reads "Needs review". For a typed search so does a match you chose not to box: the app does not say which matches those are; it gives only counts. With *All terms must match* on, each term is looked for by itself on the pages the search listed; on any other page a match is reported only where every term is still there. It also runs each applied search and scan again on the original (two scans usually count as one, with the settings of the one applied last) and compares the matches on the pages that carry its boxes, at 288 points spread over each match, so that a bare strip of up to a twelfth of a line's height along its top or bottom is not seen: a match covered by 2% of its area or more and by less than 98% reads "Failed", unless less than 2% of it is covered once the boxes that each fully cover another match are left out (for a box from Search or Scan, the other match must be one of what it was placed for that you did not leave unselected). On any page, a scan's match no box covers as a rule reads "Needs review", though it may not after a second scan that does not list it (`KNOWN_ISSUES.md`, KI-61), if you left it unselected, or if only Scan's second reading listed it. The message is "1 match has no redaction box on page 1"; the detail ends "If you deleted the box yourself, nothing more is needed." The original is read in a copy written out and reopened by Apple's PDF reader, as Search reads it. When the copy cannot be made or stays locked the comparison does not run; when a page with such boxes cannot be read whole, which includes one on which text recognition reads no text, only the matches read on it are compared. A page that this copy still shows with another turn or size than the open document is not read either, with or without a box on it. In each of these cases the check reads "Could not verify" unless it also has a match to report.
- *Detection Sweep* runs each applied scan again on the same copies with that scan's settings (two scans usually count as one, as above), less names and addresses and the results you left unselected in any scan you applied from, other than those that were given a box from Search or Scan, or were already under a box when you applied from that scan. It also runs every detector but those for names and addresses, at the settings in force when you tapped Redact, and keeps what falls in kinds no applied scan covered. An item left in a kind your scan covered reads "Needs review"; one of another kind is a Note, listed as a possible item.
- *Text Recognition of Each Page* reports boxed text it reads outside every box, and the start or end of boxed text read at a box's edge: "Needs review".
- *Boxed Text in the File* reports boxed text in the text Apple's PDF reader extracts from a page: "Needs review".

**The first three also say when they cannot read a word they were told to look for.** In 1.4.0 they could pass there (`KNOWN_ISSUES.md`, KI-89 and KI-90).
- Where such a word holds a letter that the check's reading does not return, as in a name in Japanese, the check reads "Could not verify" and says so, or says it beside a stronger result. Which letters count was measured on the iOS 26.4.1 and iOS 27.2 simulators, on pages made for the test.
- Text Recognition of Each Page also looks for the boxed text with the more accurate reading that Search uses, and reports a copy it reads outside every box: "Needs review". The faster reading can lose an accent, as in "José" or "Müller", and print on the line right above or below a box. The more accurate reading loses such print less often, but it can, so a copy there can still go unreported (`KNOWN_ISSUES.md`, KI-102). For a word with a letter such as "ç" or "ß" the check also says that it could not look for it.
- Detection Sweep compares a word or name on your Always Flag list also without accents, and then only with a whole word. For a term or pattern it cannot look for, it names the pages where one could stand: each page that Search reads by text recognition or that holds a large picture, each page whose stored text it cannot read, and each page whose stored text holds one of the letters in question, or a form of it. For a pattern, the letters in question are all those that text recognition can lose, and for one with a letter such as "ß" it names every page. If it cannot open the original, it names every page.
- A pattern, on that list or in a Regex search, is compared with its accents, and text recognition can lose one. So a pattern with an accented letter counts as one the check cannot look for, and so does a Regex search with an accented letter in one of its matches.

A pass does not mean:
- that the boxes sit on the ink: a box from Search or Scan is placed from the page's stored text or from text recognition, and the re-run on the original reads the page the same way (2.4);
- that a typed search's match no box touches is covered: the comparison reads it as one you left unselected, unless a box placed for that text on the page touches no match of it; nor a scan's with no place on the page, or of a scan with every box deleted;
- that every box was compared: the comparison leaves out a box that only Scan's second reading of a scan or photo placed; for a box added with Add Nearby Match no search is run again; and after a second scan with other settings, a box from the earlier one may have no match to be compared with;
- that every line of a match has a box: one without area on the page gets none and, on a made page, showed in the exported file; only a typed search's boxed match on one page then reads "Failed";
- that the detectors looked again for names and addresses in the exported file: the sweep leaves them out;
- that the sweep read every item: paint past a box (2.2) can cover part of an unboxed item, which can then go unread;
- that every page of the original was read again: if one has no box from a search or scan and cannot be read, Search Re-check does not say so (it does for a page with another turn or size, see above);
- that every page was read: an exported page on which text recognition reads no text, as it can on a page whose only print is a single line or is in Chinese or Thai (KI-89), counts as read, and Search Re-check, Detection Sweep and Text Recognition of Each Page can each pass (`KNOWN_ISSUES.md`, KI-57). One exception: when it runs a search that listed no match, Search Re-check reads "Could not verify" for such a page if the page shows anything darker than a light gray more than 8 points outside its boxes, a speck on a scanned blank sheet included;
- that very short text was looked for: the two checks that take boxed text leave out text of one or two characters, two-character Chinese, Japanese or Korean text apart. Boxed Text in the File then reads "Could not verify" and says so, unless it has more to report; Text Recognition of Each Page says nothing, and in the tests for KI-89 it did not read Chinese, Japanese or Korean;
- that every word a check cannot read is said: none is said for a box you drew on a scan or photo, whose words the app does not know (1.2). For a term on your Always Flag list, Detection Sweep does not name a page whose stored text gives other letters than its print, one that draws the term as shapes beside readable text, or one that holds it only in small pictures; and where text recognition loses the term's accent inside a longer or joined word, the sweep can pass;
- anything about what the checks were not told (1.2).

Status: Reduced (S1 covered), while Verify Before Export is on. What remains is the list above and rule 2.4.

**2.4 The re-runs are the engine that placed the boxes** (S1 covered). Search Re-check and Detection Sweep run the engine that placed the boxes: its search, detectors and text recognition. They can show a box moved, resized or left off a match the engine still reports. On the original they cannot show a match the engine misses, or a box off its ink; on the exported file they can, where text recognition reads the print, but not for a scan's names and addresses, and for a search that matched nothing only as 2.3 says. A document built against you (the threat model, part 6) can defeat them.
Status: Open (S1 covered). The re-runs have no reference but the engine that placed the boxes, and no check reads the original with code of its own.

**2.5 The pass itself.** The checks run on the device, inside the app. Their own code makes no network call; Apple's software that they call can make requests of its own (row 70). The text you boxed or searched is kept in fields apart from each check's message, and no share confirmation carries it (4.2). Nothing the checks conclude is written into the exported file or beside it (by construction: the threat model, 4.4).
Status: Tested before release: the networking names only, which the lint `Scripts/audit-lint.sh`, rule M-3, refuses on every pull request, two pinned links in Settings and lines marked exempt apart. Tested too: that a confirmation's list of checks (`VerificationShareHonestyTests`) and three checks' messages carry none of your text. The rest has no test.

**2.6 Pages and pictures** (S5 nothing else lost). Before any other check, the pass compares the exported file's page count with the original's, as Apple's PDF reader gives it for the app's open copy when the pass starts. If they differ the result is "Failed" on a single row, Page Count, and no other check runs. Where Box Fill passes, each page also draws the picture the run recorded (2.2).

A pass does not mean:
- that what the original showed beyond its page content is in the file: form values, comments, stamps and signatures kept as annotations are not drawn, and no check reads for them (the threat model, part 5);
- that each page's size and turn are the original's: on a page with a box, Box Fill holds the picture's pixel sides to the page sides the run recorded; a page without a box is held to nothing, and no check reads the original's sides for itself;
- that the copy you share is the file the checks read (1.1).

Status: Checked on each file, while Verify Before Export is on: the page count, and each page's picture against the run's record. S5 itself does not hold in this release (the threat model, part 3). Tested before release: `VerificationOrchestratorTests` (the page count).

**2.7 Nothing added** (S3). Would the file differ if the covered text were different? No check on one file can answer that, and none here tries: the dates and producer text are held to fixed values, and the identifier to one computed from the file (2.1). Every box can still show how long its text was (the threat model, part 3).
Status: Open (S3 nothing added). No check, and no test in this release that compares whole files for it.

## 3. What one result covers

**3.1 One result for each check.** A check ends with one result and one message, with the pages of what decided it and of any part it knows it could not read. Nothing records, page by page or box by box, what each check read, and a check with something to report gives the strongest of it and can stop there. No one statement on the screen lists what the checks read and did not: not all of this document's "A pass does not mean" lists are there.
Status: Open. A result says what was found, not what was read (row 95).

**3.2 "Nothing to check" counts as a pass.** A check with nothing to look for reads "Nothing to check": Boxed Text in the File when the app knows no boxed text, Search Re-check when it was handed no search or scan. That is decided from what the run handed over (1.2), not from the check's own reading of the file. There is one exception: where a page of the original was not read because its copy showed another turn or size (2.3), Search Re-check reads "Could not verify" also with no search or scan.
Status: Open. The title does not tell a check that did not look from one that looked and found nothing; the rows do (row 79).

**3.3 A read the check knows failed is not shown as passed.** Where a check could not open a page, read a value or run text recognition, or did not run, its row reads "Could not verify", or the "Failed" or "Needs review" it also found, with the unread part said beside it; a check that ends in an error reads "Failed" (4.1). An exported page on which text recognition reads no text counts as read, with one exception, and the checks that read it can pass (2.3; KI-57). A word that a check was told to look for and cannot read is not shown as passed either, but for the cases 2.3 names. The rule covers what a check tried to read: what no check tries to read (2.1, 2.2) is in no row.
Status: Tested before release: `CouldNotReadRowTests`, `CouldNotVerifyFlagTests`, `VerificationMastheadTests`, `VerificationShareHonestyTests`, `WordsNotLookedForTests`, `AccentedTermsTests`, `UnreadTermPagesTests`, `CustomTermsInTheSweepTests`.

## 4. Results and titles

**4.1 Results.** Each check's row reads one of:

| Result | Means |
|---|---|
| Passed | the check looked and reported nothing |
| Nothing to check | the check had nothing to look for (3.2) |
| Note | something to know that changes no title: possible items the sweep lists, or a word read inside a box over pixels of nearly one colour (2.2) |
| Warning | something the check found; for a Warning alone Share asks nothing. It can be your boxed text, beside other characters in a string or in the Exif part of a page picture (2.1) |
| Could not verify | part of the file, or of the original, could not be read; the check did not run (3.3), reached a limit or had nothing it could compare; it left out very short text (2.3); or Box Fill could not accept a page or judge a box (2.2) |
| Needs review | boxed text may still be readable, a search you ran still matches, an item of a kind your scan covered remains, a scan's match has no box, a box is not exactly the fill, or a file detail is not the app's fixed value |
| Failed | a check found what the file should not hold (2.1 to 2.3, 2.6), or ended in an error |

The first three count toward Checks Passed. Share asks first for the last three, and for possible items (4.2).
Status: Tested before release: `VerificationRowModelTests` (the words, and when Share asks), `StatusDerivationTests` (what counts toward Checks Passed).

**4.2 Titles.** Unless one of the table's last two applies, the title is the highest that any check reaches, in this table's order; a lower result under a higher title is in its row, not in the title.

| Title | When | Share |
|---|---|---|
| Checks Failed | any check reads Failed | asks first |
| Needs Review | one reads Needs review | asks first |
| Some Checks Incomplete | one reads Could not verify, or was skipped | asks first |
| Completed with Warnings | one reads Warning | does not ask |
| Checks Passed | every check reads Passed, Note or Nothing to check | does not ask |
| Checks Not Run | Verify Before Export was off, you tapped Stop, or the pass could not finish. If you leave the app while the checks run, no title shows: the editor returns, without Share, until Redact runs again | asks first |
| Out of Date | your boxes changed after the run, or the exported file is gone | is off until Redact runs again |

Whatever the title, Share also asks first when the app detects a cover in the original over text no box covers, when the sweep lists possible items, and when form fields that store a value were not carried into the file; and it asks again at every share. A confirmation lists each check that failed, needs review, could not verify or was skipped, by its title, result and pages; for the sweep's possible items it gives their pages, and their number only when no scan was applied.
Status: Tested before release: `StatusDerivationTests`, `VerificationMastheadTests` (order and titles), `VerificationResultsShareGateTests`, `BoxFillShareTests`, `PossibleItemsConfirmTests`, `ShareConfirmRearmTests`, `VerificationShareHonestyTests` (when Share asks, and what a confirmation carries).

## 5. What the checks share with the run

**5.1 Shared code, shared readers, and the run's word.** The checks are built into the same module as the code that makes the file, and nothing in the build keeps the two apart. Apple's PDF reader, picture decoder and text recognition, through which the checks read (2.1 to 2.3), are the run's too; so are the search engine and its detectors (2.4), the text folding Search uses, and the rule for admitting and clamping boxes. What the run hands the checks (1.2) is mostly taken on its word:

| From the run | Tested against |
|---|---|
| your boxes as the run took them; each page's mode, here always pictures only; the boxes as handed to the painter; the boxed text; the applied searches and scans, their settings, the unselected results, the typed searches that listed no match and the run's own sweep; the copy of the original | nothing |
| the original's page count | the file's page count (2.6) |
| the writer's fixed values and its routine for the identifier | the file, through that routine (Author & File Details) |
| the planned boxes and page sides | each of your boxes on a page must lie inside the planned box made for it (Box Fill) |
| the rectangles the run says it painted | the picture: a report can add blocks to what is judged and never removes one (Box Fill) |
| each picture's SHA-256 | the file's bytes (Box Fill) |

Status: Open. No check has a PDF reader or a text recogniser from outside the app and Apple's frameworks (row 80).

## 6. Sharing

**6.1 No check's result withholds the file in this release.** No check's result blocks, disables, renames or withholds the exported file, and every confirmation lets you continue. Share is off only while the results are out of date or the file is gone (4.2); while the pass runs, a progress screen stands in place of the results and of Share, and if you leave the app during it the editor does: a state of the run, not a result.
Status: Open. The threat model counts this among what is open (part 7; row 75).

## 7. What this document does not give

This document names tests and gives no rate of misses or of false alarms for any check. The project's working record lists 58 leaks and near-leaks up to 3 December 2026, outside the old searchable export, 4 of them in code never merged: when they happened no check reported 53 of them, and 5 were reported in part. That is a count of recorded cases, not a rate.

## About this document

It describes Resecta 1.4.1 as its source code stood on 2026-12-28, at commit `40fabda4`. It changes when the checks change, and the release, date and commit change with it.

See also [`KNOWN_ISSUES.md`](./KNOWN_ISSUES.md).
