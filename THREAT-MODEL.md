# Threat model

What a file redacted with Resecta can still give away, what Resecta does about each way, and what stays yours to do. Nothing in it is a promise of an outcome: no tool can confirm that a redaction is complete.

It describes **Resecta 1.4.1**, and not 1.3.1: 1.3.1 also offers Searchable Redaction, an export with words to select and search, which can keep a word you covered. 1.4.0 and later have no such export. For 1.3.1, read [its own threat model](https://github.com/Merlin1A/resecta/blob/v1.3.1/THREAT-MODEL.md).

<a name="1-the-promise-and-why-the-promise-is-the-threat"></a>

## 1. In one screen

Resecta is a free iPhone app that works without a connection. You cover parts of a PDF or photo with boxes, and it makes a new file to share: the exported file.

**What it does.** The exported file holds one picture of each page, with each box painted solid into it: inside the paint there is only paint. Nothing else of the original is copied in but page sizes. What is printed outside the paint stays, however small. Form values, comments, stamps and shapes added over a page are left out, so text that one of them hid shows again. Ink that reaches past the paint stays; on a photo or scan, so can traces of covered ink beside it.

**What a box still shows.** Where it is, and its size, which follows the covered text. That can be enough to tell which name it was; boxes of one size read as one name.

**What it checks.** While the setting Verify Before Export is on, as it is unless you turn it off, the app tests each exported file, unless the checks are stopped or cannot finish: that each box is painted, and, by searching the file and reading its pictures for text, that text it knows you boxed does not turn up. Checks Passed means only that no check that ran found a fault; a check with nothing to look for counts as passed, and so does one that leaves only a note, such as a list of possible items still in view. It does not mean the file is safe to share.

**What it does not judge.** Whether you boxed everything you meant to, or each box sits on its ink. What the rest of the page gives away: taking the names out does not make the people in a document unidentifiable. Scan, the app's own search for names and numbers, misses some.

**Before you share, at least:**

1. In Resecta, before you redact, search for every form of each name and number: a surname alone, initials, another format. The exported file holds pictures, not text, so an empty search of it shows nothing.
2. Read what is left as a stranger would: do the words round a box give it away?
3. Take your last look at the exported file (Preview Redacted Document): the editor shows the original.

## How to read the rest

Below, a statement about the app opens with its kind, in bold, unless it only describes how the app works. S1 to S5 are part 3's five statements.

- **By construction:** it follows from how the file is made, on every route the app can take, unless the app or Apple's software under it has a fault.
- **Checked on each file:** the app tests it on each file it makes. The statement says when, what the check reads and what a pass does not mean.
- **Tested before release:** established before a release on documents made for testing, never on your file.
- **Reduced:** made harder, not closed. The measure is named, and what remains is said.
- **Open:** known and not closed.
- **Accepted:** known, with a recorded decision not to change it.
- **No tool can close:** true of every tool that keeps the rest of the page.
- **Not examined:** the project has not looked, and claims nothing.

<a name="2-assets--what-must-not-leak"></a>
<a name="3-adversaries--who-gets-what-and-when"></a>

## 2. Whose harm this document counts, and who reads the file

In this order:

1. **The people in the document.** What is under the boxes is mostly about other people. They chose nothing, see no warning, and carry the harm.
2. **You,** who answer for the file. Sometimes also its subject, or a sender who must not be known.
3. **The person who receives the file in good faith,** owed a file in which every removal shows, and nothing else is missing unmarked.
4. **A person wrongly named** by a confident guess at what a box covers.

For the last two this release does little (part 5; 4.5).

**The reader of the file** is assumed to have:

- the file, unlimited time and every tool;
- this app and its public source code: a reader can try a guess in the same app and compare. A guess that does not fit is ruled out; one that fits may still be wrong;
- a short list of what the covered text could be, or inside knowledge. Against a short list a small hint is enough, and what the few who fit have in common is learned even when no one name is;
- another copy (4.7);
- a language model, which for anyone reads what a page means, measures a box from the page's picture, and always answers: cheaper reading, not a new reader.

Nothing here depends on this document going unread.

## 3. What "redacted" means here

"It worked" is five statements. The first four are owed to you, and each can hold while the next fails. The fifth is owed to the person who receives the file.

| | Statement | Who can establish it |
|---|---|---|
| **S1 covered** | Everything you meant to hide is under paint in the file that leaves | You know what you meant. The app can test what it was told and could read (part 7) |
| **S2 removed** | What was under paint is gone from the file: each painted area holds only fill, and nothing else of the original is carried | The app: on every export it reads back each rectangle it painted, in the page's pixels, before they are compressed, or no file is made; with Verify Before Export on, it also reads the planned boxes in the finished file, and says where it could not (part 7). Ink beside the paint is S1: it is in view |
| **S3 nothing added** | The file depends only on what you left visible and on your choices | Nobody yet. The test would take made documents that differ only under the boxes and compare their exported files whole, before a release; this release has no such test |
| **S4 not worked out** | What is left visible, with what the reader holds, gives back neither what you covered nor who sent the file | Nobody. You lower the risk by covering more |
| **S5 nothing else lost** | Every removal shows as one, and nothing else is missing or changed without a mark | Nobody. In this release it does not hold (part 5) |

**Open:** every box can still show how long its text was. The standard the project means to reach is the same file for any covered text that leaves the rest of the page as it was.

## 4. What a file can still give away

Sections 4.1 to 4.7 are seven ways, not in order of weight and not a complete list. A second list, in order, is what the project judges to matter most, with no frequency measured: a mention left in view; a pass read as "safe to share"; a box off its ink; text back from under a stamp or form field; content the app cannot read; the rest of the page; a box's size; another copy; the wrong file sent; what you typed; a copy that names its sender.

### 4.1 Never covered: it is still in view

*Made example.* You search a letter for "Jane Doe" and box both matches. Page 3 still says "Ms Doe", and a QR code repeats her account number. *Who can change it:* you; Resecta in part.

- **Reduced (S1 covered):** while Verify Before Export is on, the app runs again each search and scan that still has a box, with the same engine; of names and addresses, it looks on the exported file only for those it knows you boxed, searched for or keep in Custom Terms. A search runs again as it was run, whatever its field holds when you tap Apply. A typed search that matched nothing runs again too, on the exported file only, unless a term in it is very short; for words with a letter the check cannot read, or a Regex search with an accented letter, the Search Re-check then reads "Could not verify", even if nothing in the file matches. A Scan's match that no box covers is as a rule reported while that Scan still has a box, though it may not be after a second Scan that does not list it (`KNOWN_ISSUES.md`, KI-61), if you left it unselected, or if only Scan's second reading listed it (row 27); a search's, only where text recognition (reading a picture for its text) reads it in the exported file. With *All terms must match* on, each term is looked for by itself on the pages the search listed (rows 21 and 27).
- **Reduced (S1 covered):** text under a stamp, shape, comment or form field of the original comes back into view in the exported file, which does not draw them: an ordinary stamped or filled-in page does this. A confirmation before each share names the pages where the app detects it, and misses some (rows 31 and 32).
- **Open:** other forms of a name, kinds Scan does not know, and what the app cannot read or misreads, such as handwriting, a stamp or a QR code, are not looked for; on iOS 27 Scan can miss names without saying so (rows 22 to 25 and 34; `KNOWN_ISSUES.md`, KI-22 and KI-52).
- **Open:** a box from Search or Scan is placed from the page's stored text or from text recognition, and only on some pages, mostly scans that carry hidden text, is it then moved onto the ink: it can sit beside its word while every check passes (row 26; on some such scans, a known fault, KI-33). In development runs on made pages with unusual fonts, Search found no match for a word in plain view, or listed a match and placed no box, or none on its second line (row 27). On iOS 26, in simulator tests, the copy of the document that Search and Scan read lost some of a page's text, so either may miss a word in plain view (`KNOWN_ISSUES.md`, KI-76).

*You can:* box by hand what the app cannot read; zoom in on each box in the exported file.

### 4.2 Still in the file

*Made example.* A black rectangle drawn over a name in a word processor leaves the name in the saved PDF, where it can be copied. *Who can change it:* Resecta.

- **By construction (S2 removed):** the exported file is new: one picture a page, each box painted solid into the pixels before the picture is compressed, and nothing copied from the original but each page's size. On every export the app reads back what it painted, or no file is made.
- **Tested before release (S2 removed):** the exported file holds no text, selectable or hidden (row 38).
- **Open:** a file made by a version up to 1.3.1 can keep a covered word as text (KI-18 and KI-24); updating does not mend it.
- **Reduced (S1 covered):** ink of a tall letter or a tail can reach past a box. A box from Search or Scan can be widened over ink that crosses its edge by two rules, the stronger on some boxes only (row 28).
- **Open:** the stronger rule is not tried on a box you moved or resized, a box from text recognition, a box on typed text whose letters the page gives no place for, a page that carries any invisible text, as a scan with hidden text does, a page that uses layers in a file where one is or may be off, or a page whose print Resecta reads as a picture: its largest stored picture has at least half as many pixels as the page has at 100 dpi, its pictures as painted cover four fifths of it, or its painting cannot be followed. The effect is not measured. On a shaded row the rule can have nothing to follow (not measured in the app). Likewise for light print on white paper: the stronger rule does not see light colours such as bright yellow, and neither rule sees pale grey, at least up to a quarter of the way to black (by the rules as written; not measured in the app). Nothing tells you when a widening stopped at its limit, was not tried, or found no ink under a box.
- **Open:** on a photo or scan, traces of covered ink can remain just outside a box, above all one drawn tightly by hand, because the picture was compressed before the box was painted; how strong is not measured.

*You can:* on a photo or scan, draw boxes with room to spare; no margin is known to be enough. In an older exported file, search for a covered word: a match where no such word is printed shows the file kept it; a match elsewhere can be a mention you did not cover; no match shows nothing.

### 4.3 The box and the gap

*Made example.* "Approved by ███████ on 3 May." Six people could have approved it. The box is as wide as the name, and "on 3 May" starts where the name ended: one of the six fits. *Who can change it:* Resecta, for the box; you, for the gap.

- **Open:** width alone can tell a common surname, one of a few possible answers such as a month, or how many digits a number has. Boxes of the same size are read as the same name, and each is one more measurement of it. A name boxed word by word, or in two typefaces, can show more than one box over it (row 47).
- **Open:** a box's edge can follow the covered ink, or ink under a neighbouring box, and its height can turn on that ink; the exported file can paint more than the editor showed (rows 48, 59, 90 and 91).
- **No tool can close:** where the next words sit, where later lines break, and how a column or a centred line was fitted to the covered text.

*You can:* cover the whole line where length matters; box a full name as one box; where a box's edge matters, draw one box yourself, well clear of the text: it is painted as drawn and not widened, and mid-line the next word still shows where the text ended.

### 4.4 The choice of boxes

*Made example.* A staff list has three of twelve salaries boxed. If the reader knows you boxed every salary above a certain sum, the nine in view are below it. *Who can change it:* you, in part.

- **No tool can close:** where a box shows, that something was removed there, and how many things; the kind of value, from the label before the box; the rule you followed; among printed choices such as Yes and No, which one was boxed.
- **By construction (S3 nothing added):** Resecta puts no label on a box, and writes no record of terms, counts, kinds or check results into the exported file or beside it.

*You can:* box every item of a kind; cover a value whole, not in part; among printed choices, cover every choice, not the chosen one.

### 4.5 The rest of the page

*Made example.* "The complaint was made by ████████, the only night nurse on Ward 6." *Who can change it:* you, by covering more.

- **No tool can close:** grammar and titles that fit few answers; totals that leave one figure to subtraction; a list's order, which places a covered row between its neighbours; facts that single out one person; the uncovered part of a photo. A language model does this reading for anyone, and its fluent wrong answer can name someone the document never mentions.

*You can:* have a second person who may see the original, and does not know the matter, read the exported file; when in doubt, cover more.

### 4.6 How it was made

*Made example.* An office prints each person's copy of a memo with slightly different line spacing, and the exported file still has it. *Who can change it:* Resecta, for the file's own details; you, for the marks you can see.

- **Checked on each file (S3 nothing added):** on every export the app reads the file back and keeps it only if its dates, the text naming the software that made it and its identifier are the app's own. A pass covers those fields only (row 40).
- **Open:** the file still tells of the system and the run that made it; pages of one file can differ in resolution with nothing said, and the same document and boxes can give two different files (row 43).
- **Accepted:** the file carries Resecta's name, which any tool could write: it tells a reader which app you use and shows a receiver nothing. Keeping the name is the project's decision.
- **Open:** marks that name a copy or its sender (shifted lines, a watermark, a copy number) stay where they are drawn into the page. Resecta looks for none; a tool can look only for marks it already knows.

*You can:* box the numbers, stamps and headers that name your copy. Marks you cannot see, you cannot box.

### 4.7 Other copies

*Made example.* You redact a claim form filled in by hand. The reader lays the blank form beside it: every printed word is known, so each box's place and size is read exactly. *Who can change it:* nobody; you, before the first share.

- **No tool can close:** the blank form; another redaction of the same document, where the reader takes both; the original; a file already shared, which a corrected file does not withdraw; a message that says what a box covers; better readers later.

*You can:* settle the boxes before the first share.

## 5. What the file loses

Each of these is **Open:**

- The exported file is pictures only: it has no text to select, search or have read aloud, no links or bookmarks, and no valid digital signature. The file itself carries no notice of this.
- Form values, and comments, stamps and signatures added on top of a page (annotations), are not drawn into the exported file, and nothing marks the gap. The app tells you, not the receiver, how many form fields store a value it can read, counting a field once for each place it is shown; it does not count what a field may show without storing it.
- Settings offers a white fill. On white paper a white box does not show as a removal.
- A box can cover words you did not choose (row 59).

## 6. A document may be built against you

Three parts of the app look at "the page" and do not see the same thing. **The editor** shows the original as Apple's PDF view draws it, with comments, stamps, shapes and form fields. **Search and Scan** read the characters the page stores or, on a scan or photo, what text recognition reads: from a picture of the page with its annotations and form fields drawn on it, so a word one of them hides can go unread (`KNOWN_ISSUES.md`, KI-81). Text recognition is asked for English only, so on a page in another script it can read nothing, or wrong letters (KI-89). **The exported file** is painted from the page's own content, without those.

A page can fall between the three by accident (4.1) or by design:

- *A cover the app does not name.* **Open:** a shape laid over text looks like a redaction in the editor, and the confirmation before a share does not name every cover: a line or other mark is named only where it hides at least three fifths of a word under it; an underline, strike-out or note never is; on a scan or photo a field, highlight or line that hides less than three fifths of its own area can be missed; and on a typed page a mark over a picture alone is never named (ten stored characters, even hidden ones, make a scan a typed page here). Against a document built for this, the confirmation is worth little.
- *Characters that are not the ink.* **Open:** a page can show one word and store another, or draw text as shapes. You search for what you see and are told "No matches" (row 24).

**Reviewing on a phone.** You see the editor's page, not the exported one, unless you open Preview Redacted Document; and print too small or faint to notice at a phone's size is still in the exported file.

## 7. What the checks establish

The checks run after each Redact while Verify Before Export is on; with it off, only when you tap Run Verification. Most checks read the exported file; two, Search Re-check and Detection Sweep, re-run the engine that placed the boxes.

| Question | Evidence | A pass means | A pass does not mean |
|---|---|---|---|
| **Removed** (S2) | The file's bytes and the run's record of its boxes | Box Fill read each planned box whole and found only fill; no text, comment, form, script or attachment was found where the checks read | That the boxes are where the content was. That all the paint was read: beyond a planned box, paint is read in whole blocks only, and colour only well inside the paint, in a small box possibly not at all |
| **Covered** (S1) | The original, the app's own search engine, text recognition of the file | That engine found, outside the boxes, none of the text you searched or scanned, and text recognition read there none of the text you boxed by hand on typed pages | Other forms; text never searched or not readable, such as text in Japanese or Arabic on an exported page (KI-89); another copy of a name with an accent where text recognition misreads its letters (KI-90); text under a box you drew on a scan or photo, or the printed words under one on a scan whose hidden text does not line up with the print (KI-85); most boxed text of one or two characters; what rows 21 and 27 say is left out |
| **Nothing added** (S3) | Row 40's read-back | Its fields are the app's own, nothing more: one file cannot answer the rest | — |
| **Nothing else lost** (S5) | The file and the run's record | The page count matches the original's, and each page's picture is the one the run recorded | That nothing else was lost (part 5) |

- **Open:** the copy you share is made from the file the checks read, by iOS's file copy when you tap Share, and nothing compares the two.
- **Open:** the checks share code, and Apple's PDF reader, with the part of the app that makes the file: where both misread a page the same way, the check passes. In development runs, a check that uses text recognition has found something on one run and not the next. On an exported page where text recognition reads no text, as it can where the only print is a single line, the three checks that use it count the page as read and can pass (`KNOWN_ISSUES.md`, KI-57); a Search Re-check that runs a search that matched nothing reads "Could not verify" instead if the page shows print outside its boxes. In tests of 1.4.0 with nine languages in other scripts, such as Japanese, Arabic and Greek, 16 of 17 exports read "Checks Passed" with a name left printed (KI-89); so did nine of nine with a name that has an accent, such as Müller, where the box was drawn by hand (KI-90). Since 1.4.1, Text Recognition of Each Page looks for most boxed names with an accent once more, and the three checks read "Could not verify" for a word they were told of and cannot read, but for the cases `VERIFICATION-SPEC.md` 2.3 names.
- **Open:** a check's row reads Passed, Nothing to check, Note, Warning, Could not verify, Needs review or Failed, and the first three count toward Checks Passed: a check with nothing to look for, and one that left only a Note, such as a list of possible items of a kind your scan did not cover (row 79).
- **Open:** no result of a check blocks a share. Before each share the app asks you to confirm when a row reads Failed, Needs review or Could not verify, or the checks did not run; and always for a cover it detects over unboxed text, for possible items the sweep lists outside your boxes, and for form fields that store a value. A Warning does not count toward Checks Passed, and the app asks nothing for it, nor when the results say that text under hand-drawn boxes was not read.

<a name="5-out-of-scope"></a>

## 8. Beyond the file

- **The original.** **By construction:** Resecta does not change or remove the file you imported: it stays in Files, Photos, Mail and your backups.
- **What you typed.** Custom Terms, saved searches and saved patterns can list the very things you mean to hide (rows 62 and 63).
- **The device.** Rows 64 to 70 say what is reduced, accepted and not examined on the phone.
- **Where you send it.** **Accepted:** once the file is handed to the share sheet, copies can exist outside the app's control: the receiver, an AI service included, can keep it, with anything the boxes missed, and nothing recalls it. The message and its sender are yours. **Open:** some AI assistants read only the text of a long PDF, and the exported file has none; do not upload the original instead.

## 9. What no redaction tool can do

A tool that keeps the rest of the page cannot answer for what is left in view, change what the reader holds, or recall a file.

Taking the names out of a document does not make the people in it unidentifiable. Whether a file meets a law, a rule or a contract is not something this document or the app can tell you.

<a name="4-trust-boundaries"></a>

## 10. What the app stands on

- **Apple's software.** **Accepted:** Apple's code reads every import inside the app's process, and a flaw there is outside what the app can fix (Appendix A lists what import refuses). **Open:** it also draws each page, reads its text and writes the exported file, so a new version of iOS can change any of these; that comments, stamps and fields stay out of a page's picture is one such behaviour.
- **The build.** The project has one maintainer and no outside audit. **Accepted:** the App Store binary is built and signed on the maintainer's machine, and no reproducible build lets anyone compare it with the source; you can check the source and build it yourself.
- **The detection data.** **Reduced:** at each start, before its first search or scan, the app checks a signature over the lists Scan reads. A pass shows that these are the bytes the maintainer's signing run listed, not that the installed app is untouched or the data's sources right. The lists of names, the licence and passport patterns and the context words are withheld and Scan says so if the signature or one of these fails; a verification without a scan says nothing. **Accepted:** some tables load whatever the result.
- **Other code.** **Tested before release:** a lint on every pull request searches the app's source for a fixed list of networking and link calls and allows two, the Mail and App Store links of row 70; the browser sheet, the rating prompt and other ways to reach the network are left to review; the app has no third-party code (Appendix B).

<a name="6-accepted-risks"></a>

## 11. Where the app stands

The state at the commit and date given in "About this document". A row keeps its number. Numbers below 21 are not used (earlier versions numbered their accepted risks from 1), and 67 and 78 are retired. The last column says what it would take to change a row; it is not a plan.

| No. | What can happen | Kind | What it would take |
|---|---|---|---|
| 21 | Another mention of the same name or number stays in view | Reduced (S1 covered): while Verify Before Export is on, each search that still has a box is run again on the exported file, and each scan except for names and addresses; a typed search that matched nothing is too, unless a term in it is very short, but on a scan text recognition can miss the same word again. A search runs again as it was run, whatever its field holds when you tap Apply. With *All terms must match* on, each term is looked for by itself on the pages the search listed; on any other page a term left in view is reported only where every term is. A Scan's match that no box covers is as a rule reported from the original while that Scan still has a box, though it may not be after a second Scan that does not list it (`KNOWN_ISSUES.md`, KI-61), if you left it unselected, or if only Scan's second reading listed it (row 27) | Other mentions looked for on every route, with a measured miss rate |
| 22 | Another form stays in view: a surname alone, initials, a nickname, a number written another way | Open (S1 covered) | The app looking for other forms |
| 23 | Visible content the app cannot read, or misreads, stays in view: handwriting, signatures, faces, stamps, small pictures on typed pages, text drawn as shapes, some print on a blurred, low-resolution or faxed scan, barcodes and QR codes | Open (S1 covered) | A reader for each kind of content, with its misses measured |
| 87 | In a scan, what a box covers shows on another page: show-through, bleed or the dent a pen left | Open (S1 covered): nothing looks for it | A reader for such traces, with its misses measured |
| 24 | An empty search is taken as "not in the document". In Resecta, a page can show one word and store another, and Search reads the stored one; on iOS 26 the copy it reads may also lose text the page stores (KI-76). In another app, a search of the exported file comes back empty unless that app runs its own text recognition, whether or not a name is still in view | Open (S1 covered): only a search with Include OCR Pages on, in a document with a page that stores little or no text, or none Search can read, adds "in the text Resecta could read". After export, the Search Re-check also runs a typed search that matched nothing, unless a term in it is very short, and names the page where text recognition reads the words (row 21) | The page's picture read and compared with its stored text |
| 25 | Scan's list is taken as complete: Scan has no kind for group, member, claim or policy numbers; on iOS 27 it can miss names without saying so (`KNOWN_ISSUES.md`, KI-22); where a font gives its letters no width, it can flag nothing on the page and show no notice (KI-52); how often it misses on real documents is not measured | Open (S1 covered) | Scan's misses on real documents measured and published |
| 26 | A box from Search or Scan sits beside its word while the checks pass | Open (S1 covered) | A check of ink against paint for every box, whoever placed it |
| 27 | A box from Search or Scan covers only part of its match | Reduced (S1 covered): while Verify Before Export is on, each search and scan that still has a box is run again on the original, and a box that covers only part of its match is reported. Some boxes are treated otherwise: one that Scan placed only from its second, uncorrected reading of a scan or photo is left out until it is moved or resized; one added with Add Nearby Match does not by itself make its Scan run again; and one from an earlier Scan, once a second Scan with other settings is applied (`KNOWN_ISSUES.md`, KI-61), may have no match to be compared with. If such a box is moved off its text, this comparison can miss it, and the checks of the exported file report the text only where text recognition reads it. Nor, as a rule, does this comparison report a Search match that boxes cover only in part on a page with no box from that search (`KNOWN_ISSUES.md`, KI-71). A line of a match that lies off the visible page, or to which the page gives no size, gets no box: observed on a made page, the match's second line set in a font that gives its letters no width, in the engine on macOS and on the iOS 26.4 and 27.2 simulators; in the file exported on macOS that line's letters stayed in print. A search's match with such a line and a box on another line is reported as only partly covered; a Scan's match, or one across a page break, is not checked for it | Every box compared with the text it was placed for |
| 28 | Ink of a covered letter reaches past the edge of a box from Search or Scan | Reduced (S1 covered): the box is widened over ink that crosses its edge, by at most a quarter of the paint's shorter side, unless the ink is too pale for the rule to see; a box left where it was placed, on typed text, is also tried by a stronger rule that follows the ink further (row 29 says where it is not). An item Scan missed, part covered by the widening, can go unread by the Detection Sweep, which can then pass: read from the code, not observed | The same check as row 26 |
| 29 | Ink stays past a box where the stronger rule, or any widening, is not tried: a box you drew, which is painted as drawn and never widened; a box you moved or resized; a box from text recognition; a box on typed text whose letters the page gives no place for; a page that carries any invisible text, as a scan with hidden text does; a page that uses layers in a file where one is or may be off; a page whose print Resecta reads as a picture (its largest stored picture has at least half as many pixels as the page has at 100 dpi, its pictures as painted cover four fifths of it, or its painting cannot be followed); a shaded row, where the rule can have nothing to follow; light print on white paper, where the stronger rule does not see light colours such as yellow and neither rule sees pale grey | Open (S1 covered): the effect is not measured in the app. The app does not tell you when a widening stopped at its limit, was not tried, or found no ink under a box | The same check as row 26 |
| 30 | Traces of covered ink stay beside a box on a photo or scan: compression that blurs fine detail (lossy compression) spread each mark into the paper round it, in the source and again when the app compresses an imported picture, before any box is painted | Open (S1 covered): how strong they are is not measured | No lossy step before the paint; a measured margin |
| 31 | Text under a shape, stamp, comment or form field of the original comes back into view in the exported file, which does not draw the cover | Reduced (S1 covered): a confirmation before each share names the pages where the app detects such a cover over text no box covers | One page, as shown, used by the editor, Search, the export and the checks |
| 32 | That confirmation does not name a cover: an underline, strike-out or note over text; a line or other mark that hides less than three fifths of each word under it; on a scan or photo, a field, highlight or line that hides less than three fifths of its own area; on a typed page, any mark over a picture alone | Open (S1 covered) | The same as row 31 |
| 33 | A box the editor showed is dropped, shrunk or moved in the exported file | Reduced (S1 covered): Redact does not start while a box is too thin to paint or lies off its page, or while the boxes differ from the ones the editor last drew; the run stops before a file is written when a drawn box is not in its plan or not where it was drawn; while Verify Before Export is on, Box Fill reads the planned boxes in the exported file and says where it could not | That last check on every export, whatever the setting; a test that compares the screen with the file |
| 34 | Content only looks covered: a blur, a mosaic or a see-through marker made in another tool | Open (S1 covered) | A warning |
| 35 | Print too small or faint to notice on a phone is read in the exported file | Not examined: how small or faint print can be and still be read there | A measured floor for legible print |
| 36 | A PDF can hold content in a layer that is switched off, and the editor, Search and the exported file may not treat such a layer alike | Not examined for the editor and the exported file; on a typed page Search reads its words (read from the code) | A test on documents made for it |
| 37 | Something of the original is copied into the file: fields, comments, attachments, scripts, metadata, earlier versions, a photo's side data | By construction (S2 removed): of the original, only each page's size is carried | Reopened by any output that carries a part of the original |
| 38 | The file keeps covered words as text | Tested before release (S2 removed): this release makes only picture-only files; the code that can write such text is still in the app's source, kept off by one rule that tests hold, and in a release build nothing calls it: the two places that prepare and draw that text are compiled into debug builds only | Reopened by any route to a file that holds text |
| 39 | Covered pixels are recovered from under a box | By construction (S2 removed): each box is painted solid into the page's pixels before the picture is compressed, and on every export the app reads each painted rectangle back, or no file is made | Reopened by a change to the paint, or to its place before compression |
| 40 | The file's dates, producer text or identifier carry the moment, the system or something of the original | Checked on each file (S3 nothing added): on every export, also with Verify Before Export off, the app reads the file back: its dates and its producer text (the text naming the software that made it) must be the app's fixed values, and its identifier the one computed from the file itself; a file that fails is not kept. A pass covers those fields only | Reopened by a field the check does not read |
| 41 | The file, or its name, carries what the app worked out or what the original was called: a label on a box; a list of terms, counts, kinds or check results; the original's file name | By construction (S3 nothing added): the app writes none of these into the file or beside it, and names the shared copy `redacted-` plus eight characters computed from the file's own bytes | Reopened by a second way out of the app |
| 42 | The file dates iOS gives the shared copy show when it was made or shared | Not examined | A look on a device |
| 43 | The file tells of the system and the run that made it: its resolution; pages that differ in resolution, with nothing said; parts Apple's software writes, which differ by device and by version of iOS; blank space after the producer text, which follows the length of the system's own; two runs of one job that differ, which can include how far a box is widened | Open (S3 nothing added) | Every field of the file fixed, at one resolution; identical files shown by a test before release |
| 96 | The file carries Resecta's name, which tells a reader which app you use; any tool could write the name, so it shows a receiver nothing | Accepted: keeping the name is the project's decision | — |
| 44 | A box is as wide as what it covers: a name picked from a short list, a common surname with no list, one of a few possible answers, the number of digits, the outline of a covered picture | Open (S3 nothing added): tests before release compare the boxes planned for some made pages that differ only in the covered text; none compares whole files | The same box whatever text it covers, shown by a test before release |
| 45 | The layout shows how far the covered text ran: the next word starts where it ended, and line breaks, columns, alignment and letter spacing were fitted to it | No tool can close (S4 not worked out) | — |
| 88 | A form is laid out by the person who will read it, so that each box and gap shows more | No tool can close (S4 not worked out) | — |
| 46 | An underline, a row of dots or a highlight left outside a box shows the text's extent | Open (S4 not worked out): nothing widens a box to take one in. Where one touches a box, the widening over ink follows it only as far as its limit (row 28), and the stronger rule does not follow a long straight run | A box that takes in the marks that belong to its text |
| 47 | A box's height, or one box for each word, shows capitals and tails, how many words there were and how long each was | Open (S3 nothing added): the app paints as one only neighbours that Search or Scan placed on a typed line and you have not moved | One box per run of text, at the line's height |
| 89 | Boxes of the same size are read as the same text, and one text boxed in several typefaces or sizes is measured once for each | Open (S3 nothing added) | The same as row 44 |
| 48 | A box's edge follows the ink of the text it covers: where the box was widened over ink; on a scan or photo, the recognised word or line; on a scanned PDF with its own hidden text, the printed word's ink where the app can locate it, else a wider area round the word or the hidden word's place | Open (S3 nothing added) | Paint decided from the rest of the page only |
| 90 | A box's edge follows ink under a neighbouring box, where two boxes touch or lie close | Open (S3 nothing added) | The same as row 48 |
| 91 | Whether a box takes its line's full height or stays tight turns on the ink of what it covers | Open (S3 nothing added) | The same as row 48 |
| 92 | The shape of the paint shows who placed a box, and so the kind of value: on typed text a box from Search or Scan can run on along its line over blank space, stopping short of the next word; a box you drew does not | Open (S4 not worked out) | One rule for every box |
| 49 | Where a box shows: that something was removed there, how many things, of what kind and by what rule; among printed choices, which one | No tool can close (S4 not worked out) | — |
| 50 | A value you covered only in part by hand, such as all but its last four digits or one word of a name, is completed | Open (S4 not worked out): the checks can report the rest of a word your box cuts on a typed page, or of a match of a search or scan you applied; nothing else looks at it | The app asking about the rest of a value |
| 51 | The words, sums, list order and facts left on the page give the covered text back | No tool can close (S4 not worked out) | — |
| 93 | A writer's style, left in view, names the writer | No tool can close (S4 not worked out) | — |
| 52 | A reader or a language model names the wrong person with confidence | No tool can close (S4 not worked out) | — |
| 53 | Marks in the page name the copy or its sender: shifted lines, printer dots, a watermark, a copy number | Open (S4 not worked out): Resecta does not look for them, and keeps every one that is drawn into the page | A search for known marks, which looks only for the kinds it knows |
| 54 | Another copy: the blank form, another redaction, the original, a file shared before a correction, a message sent with the file; better readers later | No tool can close (S4 not worked out) | — |
| 55 | Two exports of one document differ, and nothing warns you | Accepted: the app keeps no record of exports; a change to your boxes deletes the earlier export inside the app | — |
| 56 | Form values, comments, stamps and signatures kept as annotations are missing from the exported file with no mark | Open (S5 nothing else lost): the app tells you how many form fields store a value it can read; a signature field's drawing, and what a field may show without storing it, are not counted, and are mentioned only where the field is drawn as a cover over the page (row 31) | Forms that keep their values; every dropped kind marked, and named to you |
| 57 | The exported file has no text to select, search or have read aloud, no links or bookmarks and no valid digital signature, and does not say so | Open (S5 nothing else lost) | A mark in the file |
| 58 | A white box on white paper does not show as a removal | Open (S5 nothing else lost) | A fill that always shows |
| 59 | Words are covered that you did not choose: a whole recognised line under a box from Scan or a Regex search on a scan or photo, and under one from a typed search where a word got no box of its own; the lines a wrapped Scan match spans; the other words Cover Other Words takes; paint the export adds beyond the box the editor showed; a box placed for a word drawn at zero size, which can lie over other words (`KNOWN_ISSUES.md`, KI-43); a box that hangs over the page's left or bottom edge, which is painted moved onto the page | Open (S5 nothing else lost) | The editor showing each covered word before you redact |
| 60 | The original, or an earlier export, is sent in place of the exported file | Open: nothing in the app stops it | — |
| 61 | A locked original gives an exported file with no password | Reduced: the app says so at import and beside Share | — |
| 62 | Someone with your phone or a backup of it reads the lists you saved in the app (Custom Terms, saved searches, saved patterns), which can name the very things you hide | Reduced: the lists are kept under iOS's complete file protection, which locks them while the phone is locked, and are marked to stay out of backups, which is a request to iOS; each list has Delete All | One control that clears them all |
| 63 | A third-party keyboard reads what you type | Open | Refusing third-party keyboards |
| 64 | The document and every saved list are open to whoever holds or watches your unlocked phone, to a screenshot, and to a compromised phone, which can also read page pictures left in memory the app has let go: the app wipes only the pictures it draws and paints each page on while it makes the file, not the copies made from them | Accepted | — |
| 65 | The system's own copy of a file dropped onto the app stays on the device | Not examined | A look on a device |
| 66 | App-switcher snapshots or a screen recording show the document | Reduced: an overlay when the app leaves the foreground and a shield while the screen is recorded or mirrored, as far as iOS allows | — |
| 68 | Preferences other than the saved lists are in device backups | Accepted | — |
| 69 | A session that was interrupted leaves its files, the exported file among them, on the device | Reduced: a sweep when the app starts or comes back to the foreground removes them, once over an hour old | — |
| 70 | The system makes network requests that the app's own code does not: iOS fetches a name-recognition model, or a photo or file kept only in iCloud, by itself; Apple's rating prompt, which the app can ask iOS to show after a share, makes its own, and so do the browser sheet, Mail and the App Store, which the app hands off to | Accepted | — |
| 71 | The place the file goes keeps, indexes and recognises it; an AI service keeps it and knows which account sent it | Accepted | — |
| 72 | An AI assistant reads little of a picture-only file, and the original is uploaded instead | Open | — |
| 73 | Visible instructions in the page steer an AI assistant that reads the exported file | No tool can close | — |
| 74 | A pass is read as "safe to share" | Reduced: by words only, on the results screen and the app's own page about boxes | Results worded per question |
| 94 | "Redacted" is read as "nobody can be identified" | Reduced: by words only, on the results screen and the app's own page about boxes | — |
| 75 | A confirmation seen often is tapped through, and the file leaves: no result of a check blocks a share | Open: Share is off only while the boxes have changed since the file was made, or the file is gone | A check result that holds a share |
| 76 | A public sentence says more than the code does | Reduced: the app repository's documents and the app's own words are linted on every pull request against terms that promise an outcome; a marked line is exempt, and the lint does not show that a sentence is true | Each public sentence tied to a property that is checked |
| 77 | A flaw in Apple's parsers runs code inside the app | Accepted | — |
| 79 | A check that had nothing to look for, or that left only a Note, counts toward Checks Passed | Open | Whatever was not run or not looked for shown as its own result |
| 95 | A pass does not show that every part of the file was read | Open | Each check saying what it read |
| 80 | A check passes because it shares the maker's mistake, or Apple's reader | Open | Checks with their own reading of the bytes |
| 81 | The copy you share is not the file the checks read | Open: the shared copy is made from that file by iOS's file copy when you tap Share, and named from the file's bytes; nothing compares the two | The shared copy itself checked |
| 82 | A new version of iOS, or a release of the app, changes drawing, text reading or the writer, and breaks something that held | Open | Tests on real exports for each release and each version of iOS |
| 83 | The App Store build is not shown to be the public source: there is no reproducible build | Accepted | A reproducible build |
| 84 | Nobody outside the project has audited the code | Open | An outside review |
| 85 | The outside sources of the detection data make Scan miss chosen names or kinds | Open | A review of sources at each data release |
| 86 | Some detection tables load whatever the signature check says | Accepted | — |

<a name="8-how-to-report"></a>

## 12. How to report

Suspected vulnerabilities go through the channels in [`SECURITY.md`](./SECURITY.md): email `security@resecta.app`, or a private security advisory on this repository's Security tab. Please do not file public issues for security matters until disclosure has been coordinated, and reproduce with made documents, not real ones.

## About this document

It describes Resecta 1.4.1 as its source code stood on 2026-12-28, at commit `40fabda4`. It changes when the model changes; the release, date and commit change with it, and Appendix B is re-dated when it is re-checked. The project's working record is not published; what it knows that bears on a file you share is meant to be in this document and `KNOWN_ISSUES.md`.

See also [`VERIFICATION-SPEC.md`](./VERIFICATION-SPEC.md), [`PRIVACY.md`](./PRIVACY.md), [`KNOWN_ISSUES.md`](./KNOWN_ISSUES.md), [`ENGINEERING.md`](./ENGINEERING.md) and [`RELEASES/`](./RELEASES/).

## Appendix A. What import refuses

Untrusted bytes arrive as a PDF or an image (JPEG, PNG or HEIC) from Files, as photos from the system Photos picker, or dropped onto an open document, and are parsed by Apple's PDFKit, Core Graphics and Image I/O; text recognition runs through Apple's Vision framework. At the boundary, in the order the checks run except where a line says otherwise:

- a file over 50 MB (52,428,800 bytes) is refused: before its bytes are read where iOS reports its size on disk, and after they are read where iOS reports none (for a dropped file, after the check in the next line); a photo picked from Photos is loaded before its size is checked;
- a dropped payload whose leading bytes carry an image signature other than JPEG, PNG or HEIC is declined;
- the file is routed by its leading bytes (the type its extension declares is recorded, not trusted): an image signature other than JPEG, PNG or HEIC is refused before any decode, and anything else is validated by parsing its content; a dropped payload with no image signature that does not parse as a PDF is refused here, the same way as a file opened from Files;
- an image is decoded only when Image I/O reports one of the accepted types, as a single still image (for HEIC, its primary image); an animated image is refused, and so is a PNG that does not end with its closing chunk or a JPEG with no end marker after its first scan (a JPEG that carries a small preview picture has that picture's end marker, so one cut short can still be accepted and then opens with part of the picture missing; for a HEIC the app has no such check and relies on Image I/O); an image that declares more than 100 million pixels or a side under 42 pixels is refused before it is decoded; a larger image is downsampled at decode to at most 25 million pixels and 8,000 pixels on its long side; the decoded image is redrawn from its pixels into a new page at 300 pixels per inch, so embedded metadata, thumbnails, auxiliary images and a Live Photo's video are not carried into the document;
- a PDF that needs a password to open is opened only with the password you enter, and is refused if, once unlocked, it cannot be read in full (a check that runs after the page checks in the next two lines); a PDF protected only by an owner password opens without a prompt and the app says so; the exported file is not password-protected;
- a PDF of more than 500 pages, or with a page more than 5,000 points on a side, is refused;
- a PDF with a page whose dictionary cannot be read, with a side under 10 points, with a page-scale entry (`/UserUnit`) other than the default, or with a rotation that is not a right angle or that PDFKit and Core Graphics read differently, is refused;
- a PDF that carries JavaScript or a launch action at the top of its catalog, in the catalog's name tree, in the open action, in the catalog's additional actions, in a page's additional actions, in an annotation's action, in a non-widget annotation's additional actions, in a form field's additional actions (off a widget), or as the script of a rendition action is refused; a PDF with XFA form data or embedded files imports with a notice that form data and attachments are not carried into the exported file; other carriers and other action types are not refused at import, and the exported file carries none of them.

The redaction pass checks the same page geometry again before rendering each page. Images inside a PDF reach the exported file only as redrawn page pixels. The parsers themselves are Apple's, run inside the app's process, and are not sandboxed by the app.

<a name="7-security-posture"></a>

## Appendix B. Repository and release controls

As read on 2026-12-17, at commit `8d5c3c01`, unless a line gives a later date. Each line names how a reader can check the state; some checks need a role on the repository, as the note under the table says. States are what was true on the date given; the repository's settings pages and the files named are the source of truth after that. The state is recorded for the three public repositories (the app, the data pipeline and the sample-document generator) unless a line says otherwise.

| Control | State | How to check |
|---|---|---|
| Secret scanning | On | Each repository's Settings → Code security; or the GitHub API `security_and_analysis` field |
| Push protection | On | The same page |
| Dependabot alerts and security updates | On | The same page; `.github/dependabot.yml` lists the ecosystems that receive version updates |
| Private vulnerability reporting | On | The GitHub API's `repos/Merlin1A/resecta/private-vulnerability-reporting` answers `{"enabled": true}` without a login; the other two repositories answer at the same path, and each repository's Security tab shows "Report a vulnerability" |
| CodeQL code scanning (GitHub's static analysis) | In the app repository: on for Actions and Python on every change. The Swift analysis builds the Xcode project, so the app target and the engine package are both in its database; it runs weekly and by hand on GitHub's Intel macOS runner, where it last completed on 2026-12-17. The data-pipeline and sample-document repositories stay on the default setup (Actions and Python) | [`codeql.yml`](./.github/workflows/codeql.yml) in the app repository, and its runs on the Actions tab; each repository's Security tab → Code scanning; the Swift database's file list, through the code-scanning API |
| GitHub Actions allow-listed and pinned to full commit SHAs (the repository setting requires the pins) | On | Each repository's Settings → Actions → General; read any workflow file under `.github/workflows` |
| Branch rules on `main`: pull requests only; the required checks must pass on an up-to-date branch; no force-push or deletion | On; the admin role may bypass the ruleset on a pull request | The GitHub API's `repos/Merlin1A/resecta/rulesets`, readable without a login, lists each ruleset; its rules are at `rulesets/<id>`. The required checks are `pr-gate` and `sim-suite (ResectaApp)` in the app, `gate` in the data pipeline, and `build` and `lint` in the sample-document generator; the other two repositories answer at the same paths, and each repository's Settings → Rules shows the same rules to a repository role |
| Release tags matching `v*` cannot be updated, deleted or force-pushed once pushed | On since 2026-10-20 | The same rulesets listing, where the `release-tags` ruleset targets tags |
| The app's pull-request gate builds the app and runs the documented lints from the base branch | On; a pull request that changes only Markdown documents at the repository's root (other than `EULA.md` and `PRIVACY.md`, which the app bundles) or Markdown release records directly in `RELEASES/` skips the builds and runs every lint | The job list in `.github/workflows/ci.yml` |
| The app's unit-test suite runs on every pull request to `main` and is a required check | On since 2026-10-27 (`sim-suite (ResectaApp)`); a pull request that changes only Markdown documents at the repository's root (other than `EULA.md` and `PRIVACY.md`, which the app bundles) or Markdown release records directly in `RELEASES/` runs two wording rules, one on `README.md` and one on `README.md`, `ENGINEERING.md` and this file, under the same required check instead of the suite; the hosted run leaves out two of the app's suites, `PipelineCoordinatorSecurityTests` and `PageParallelRasterizationTests`, which a local run of the test runner runs | `.github/workflows/sim-suite.yml`, where `TEST_BATCHED_EXCLUDE` names the suites left out; the `main` ruleset lists the required checks |
| The regular-expression safety gate's accept/reject checks run in the engine package's test suite | On; that suite is set to run every Monday and on release tags, not on pull requests. A run needs a Mac from GitHub: the run on the `v1.4.0` tag (2026-12-17) and the weekly run of 2026-12-21 got none at first. Both were started again on 2026-12-21, and these checks passed in both; in the weekly run two tests of another part of the suite failed (`InkFitReadJoinTests`). Those two tests passed at the same commit on a developer's Mac, run with and without the simulator; why they failed on GitHub's Mac is not settled | `RegexGateFunctionalTests` in the engine package; `.github/workflows/sim-suite.yml` |
| Signed detection-data manifest with per-asset digests, and a pinned public-key fingerprint | On | [`KEY-MANAGEMENT.md`](https://github.com/Merlin1A/resecta-datapipeline/blob/main/KEY-MANAGEMENT.md) in the data pipeline repository: the fingerprint, the command that recomputes it, and how the key is held; in the engine package, `Detection/GazetteerLoader.swift` and `Detection/Gazetteer/AssetIntegrity.swift`, and the `SignedManifestTests`, `AssetTamperMatrixTests` and `ManifestPublicKeyPinTests` suites |
| Signing-key custody documented (location, backup, rotation, compromise procedure) | On | `KEY-MANAGEMENT.md` in the data pipeline repository |
| Release build checked for three named debug-only launch arguments, for one log message that only the code calling the old text-layer builder holds, and for bundled test fixtures before submission | Set out as a release step since 1.2.0; no release record holds its result; the check cannot show the build is free of the code that can write text into a file (row 38 in part 11) | `Scripts/release-flag-check.sh --archive` |
| Identity record of the archived release build: executable UUID and digest, linked libraries, imported symbols checked for networking symbols, entitlements, Info.plist keys, privacy manifest, per-file digests | On from 1.2.0 (a recorded release step; the 1.2.0, 1.3.0, 1.3.1, 1.4.0 and 1.4.1 records were each produced from the archive after submission, the 1.4.1 record after 1.4.1 went on sale on 2026-12-31) | [`RELEASES/1.4.1-identity.md`](./RELEASES/1.4.1-identity.md), [`RELEASES/1.4.0-identity.md`](./RELEASES/1.4.0-identity.md), [`RELEASES/1.3.1-identity.md`](./RELEASES/1.3.1-identity.md), [`RELEASES/1.3.0-identity.md`](./RELEASES/1.3.0-identity.md) and [`RELEASES/1.2.0-identity.md`](./RELEASES/1.2.0-identity.md), each made by `Scripts/release-identity.sh --archive` |
| Signed release tag in the app repository | On from v1.2.0; `v1.0.0` is a signed annotated tag, and `v1.1.0` is an unsigned lightweight tag | `git tag -v v1.4.1`, after the setup in [`SECURITY.md`](./SECURITY.md#verifying-a-release-tag); any other tag the same way (`git config gpg.ssh.allowedSignersFile .github/allowed_signers`, then `git tag -v <tag>`), with the key also published at `https://api.github.com/users/Merlin1A/ssh_signing_keys`; the tag's Verified badge on GitHub |
| Immutable releases in the app repository: a published release's tag and assets cannot change | On since 2026-10-20 | `gh release verify v1.4.0` (published 2026-12-17); v1.3.0, published 2026-10-27, is the first release published after the setting was turned on |
| Reproducible build of the App Store binary | None | Part 10; row 83 in part 11 |
| Public threat model | On (this document) | This file |
| `security.txt` and a published disclosure policy | On | `https://resecta.app/.well-known/security.txt` (expires 2027-04-19) |
| Mail authentication on the reporting domain | On since 2026-10-20; DMARC `p=reject`; SPF `-all` — receiving servers are asked to reject mail that fails the domain's checks | `dig +short TXT _dmarc.resecta.app` and `dig +short TXT resecta.app` |
| Secrets and access on the public repositories | No Actions secrets, variables or environments, so no workflow can sign or upload a build; one collaborator; no deploy keys or webhooks | The GitHub API's `actions/secrets`, `actions/variables`, `collaborators`, `keys` and `hooks` endpoints answer only to a repository role, and its `environments` endpoint answers without a login; the public contributors graph (the repository's Insights → Contributors, or the API's `repos/Merlin1A/resecta/contributors`) shows who has committed |

Some of these checks need a role on the repository. GitHub shows the code-security settings (secret scanning, push protection and Dependabot), the Actions settings, the code-scanning alerts and analyses, a ruleset's bypass list, and the `actions/secrets`, `actions/variables`, `collaborators`, `keys` and `hooks` endpoints only to repository roles; for anyone else, those lines are the maintainer's statement.
