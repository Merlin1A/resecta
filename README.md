# Resecta

[![ci](https://github.com/Merlin1A/resecta/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Merlin1A/resecta/actions/workflows/ci.yml)

[![Download on the App Store](https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us?releaseDate=1786492800)](https://apps.apple.com/app/apple-store/id6786922787?pt=128267797&ct=github&mt=8)

Resecta is a free, open-source iPhone app that redacts PDFs on-device and then checks the output. It runs on iOS 26 or later, collects no data, and makes no network requests of its own.

A black box drawn over text can leave the text underneath readable. Resecta is designed to remove the text in the boxes you mark, not just cover it, and then checks the redacted PDF before you share it. How redaction has failed in practice, with sources: [Redaction by architecture](https://resecta.app/features/#redaction-by-architecture).

Resecta removes what the boxes cover. What no box covers stays in the redacted PDF. A box removes the text under it, but its width can still show how long that text was. Verification is a check, not a substitute for your review.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/assets/readme-home-dark.png">
    <img src="./.github/assets/readme-home.png" width="300" alt="Resecta's home screen on an iPhone: Open a Document, Import Photos, and Try the Sample, above the line On-device, No tracking, Open source">
  </picture>
</p>

**App Store:** [Resecta on the App Store](https://apps.apple.com/app/apple-store/id6786922787?pt=128267797&ct=github&mt=8) · **Website:** [resecta.app](https://resecta.app)

**License:** [Apache License 2.0](./LICENSE)

**Version.** This page describes **Resecta 1.4.1**, in the App Store since 31 December 2026. What changed in it is in the [CHANGELOG](./CHANGELOG.md). For 1.3.1, read [the README of that version](https://github.com/Merlin1A/resecta/blob/v1.3.1/README.md).

**For reviewers.** What a redacted file can still give away, and what Resecta does about each way, is [`THREAT-MODEL.md`](./THREAT-MODEL.md); what each check reads, and what a pass does not mean, is [`VERIFICATION-SPEC.md`](./VERIFICATION-SPEC.md); the design reasoning and the check behind each claim are in [`ENGINEERING.md`](./ENGINEERING.md) (start at its "Where to start reading"); the test tree is described under Testing below.

---

## What it does

The core workflow is:

**Import → View → Mark → Redact → Verify → Share**

1. **Import** a PDF from Files, or JPEG, PNG and HEIC images from Files or Photos, one page each; or open the bundled sample document. A PDF can be up to 50 MB and 500 pages. A password-protected PDF opens with its password; the redacted copy is not password-protected.
2. **View** pages and navigate the document.
3. **Mark** boxes for redaction by drawing rectangles, by marking a whole page from the … menu, or by selecting and applying results from Search (text, pattern, and multi-term matching) or Scan (on-device text detection). Scan looks for 17 kinds of personal information, including names, addresses, phone numbers, email addresses, Social Security numbers, and card and account numbers (many are US formats). Search and Scan results arrive unselected; nothing is redacted without your selection. Review Boxes, in the … menu, steps through every box.
4. **Redact.** Every page, marked or not, is rasterized: its text, drawings and images are converted into one flat picture of the page, and the pixels under each box are overwritten with the fill colour. Before a page's pixels are compressed, the app reads back each rectangle it painted there; if one is still wrong after a second try, no file is made. The redacted PDF is built new from those pictures; apart from them, only each page's size is carried over from the original, so it has no text to select, search or copy. Source metadata (author, editing history and the rest) is stripped; the rebuilt file carries a producer tag replaced with a fixed value, timestamps rewritten to a fixed date and a file identifier derived from the file's own bytes, so the export is not metadata-free — see [`PRIVACY.md`](./PRIVACY.md).
5. **Verify.** While the setting Verify Before Export is on, as it is unless you turn it off, verification then runs 8 checks on the redacted PDF: Leftover Text & Markup, Scripts & Attachments, Author & File Details, Boxed Text in the File, Box Fill, Text Recognition of Each Page, Search Re-check, and Detection Sweep. Between them they read the file for text, markup, scripts, attachments and author details it should not hold; read each box's fill from the stored page picture; run text recognition (OCR) on each page; search the file, outside its streams, for the text the app knows you boxed; run each applied search and scan again, and a typed search that listed no match, unless a term in it is very short; and sweep the redacted PDF with the detectors, apart from those for names and addresses. The results screen gives each check's result under one title, such as Checks Passed or Needs Review.
6. **Share** the redacted PDF through the system share sheet. When a check failed, needs review, could not verify or did not run, Share asks you to confirm first; no result of a check blocks a share.

## What it does not do

- Resecta does not delete or change your original. The original, and any copies iOS, iCloud, or other apps keep, stay where they were.
- Whatever the page itself shows and no box covers stays visible in the export, including marks that are hard to see, such as printer tracking dots or small changes in spacing. An annotation another app added over the page is the exception: the export leaves it out (`KNOWN_ISSUES.md` KI-37).
- Resecta does not strengthen a blur, a mosaic or a marker stroke that is already part of the page: the export shows it as the page did, and what it hides can sometimes be recovered. A marker stroke, box, or stamp that another app added as an annotation is left out of the export, so what it covered shows (`KNOWN_ISSUES.md` KI-37). Draw a Resecta box over the area to remove what is under it.

On some scanned pages that carry their own text, a box from Search or Scan can sit off the printed word, for example where the page's pictures together cover less than four fifths of it, and every check can still pass. Before you share, check that each box on a scanned page covers the printed word (`KNOWN_ISSUES.md` KI-33).

**What a box can still show.** A box removes the text under it, but its width can still show how long that text was. That can be enough to tell which name or month it was, or how many digits an amount has. Where length matters, cover the whole line. The app's page What Boxes Can Show, opened from Settings and from the results screen, says more. Cover Other Words, in Settings under Redaction Boxes, is a new optional setting that, where it can, widens boxes Search or Scan placed on typed text. It is off by default. A widened box can cover the other words in its column on each line it touches, and it can still show about how long its text was. Cover Other Words is new: which boxes it widens, and how far, may change in later versions.

**What Checks Passed means.** Checks Passed means only that no check that ran reported an issue. In this version the checks do not show that they read every part of the file, and those that read the pages by text recognition are set for English only (KI-89). What remains can still identify someone. Look over the redacted PDF with Preview Redacted Document, on the results screen, before you share it: the editor shows the original.

**What stays yours to judge.** Whether you boxed everything you meant to, and whether each box covers the printed word. Search looks for the text you type and not for other forms of it, Scan misses some names and numbers, and taking the names out of a document does not make the people in it unidentifiable ([`THREAT-MODEL.md`](./THREAT-MODEL.md)).

## One export mode

Resecta has one export mode, Secure Rasterization. The redacted PDF is pictures only, with no text to select, search or have read aloud, no links or bookmarks and no valid digital signature. A court or regulator that requires searchable PDFs may refuse an image-only PDF.

**Searchable Redaction.** Through version 1.3.1, Resecta had a second mode, Searchable Redaction, which kept a rebuilt copy of the unmarked text in the export so that it could be selected and searched. Resecta no longer offers Searchable Redaction; every export uses Secure Rasterization, which produces image-only output. Dropping the mode focuses Resecta on removing what the boxes cover and checking the result. A new design for it, based on text recognition (OCR), was too much work for 1.4.0. A searchable export built that way may return in a later release.

A file that a version up to 1.3.1 made with Searchable Redaction can keep a covered word as text, and updating the app does not mend that file. Where it matters, redact the original again with the current version (`THREAT-MODEL.md`; `KNOWN_ISSUES.md` KI-18 and KI-24).

## Architecture

The end-to-end pipeline. Every document takes the same path:

```mermaid
flowchart LR
  A[Import PDF or image] --> B[View]
  B --> C[Mark: search, scan, or draw boxes]
  C --> D[Redact: rasterize / fill / read back / strip document metadata]
  D --> F[Verify - 8 checks]
  F --> H[Share]
```

_All stages run on-device; the redaction pipeline makes no network calls. Verification is a check, not a substitute for human review of the output._

## On-device operation

- No network requests of its own: the source contains no `URLSession` or `NWConnection` usage (the check is in [How we verify these claims](#how-we-verify-these-claims)).
- No accounts, no analytics, no telemetry, no server-side components.
- On-device detection combines regex patterns and checksum validators, bundled gazetteers and context scoring, `NLTagger` named-entity recognition for names, and Vision for OCR.
- The sample document is bundled in the app — not downloaded.
- The system services that can reach the network on their own are Apple's rating prompt, the name-recognition model iOS provides, and iOS downloading a photo or file stored only in iCloud before handing it to the app; the links the app shows open in Safari, Mail, or the App Store (`PRIVACY.md`; `THREAT-MODEL.md`, row 70).

Users are responsible for verifying that redaction output meets their specific requirements before sharing documents.

## Threat model

Resecta is designed to address specific risks that arise when sharing redacted documents. The list below names what is in scope and what is not; the full model — what "redacted" means as five statements, the ways a file can still give something away, what the checks establish, and a numbered table of where the app stands — is [`THREAT-MODEL.md`](./THREAT-MODEL.md).

**In scope:**

- **Residual text after redaction.** Resecta is designed to rasterize every page and leave the original text layer out of the rebuilt file. The verification pass then checks the output for redacted text that remains. The checks that read a page by text recognition can miss text on a poor scan, such as a blurred, low-resolution or faxed page, and a word left uncovered there that they do not read is not reported. They are set for English only: in tests of 1.4.0 on made pages in nine languages in other scripts, such as Japanese, Arabic and Greek, 16 of 17 exports read "Checks Passed" with a name left printed (KI-89 in [`KNOWN_ISSUES.md`](./KNOWN_ISSUES.md)). Since 1.4.1, a check that was told to look for a word it cannot read says "Could not verify", as a rule. The checks can still miss another copy of a name with an accent, such as Müller, where text recognition misreads its letters (KI-90).
- **Document metadata leakage.** Author, editing history, tagged structure, and other source metadata fields are stripped from exported documents. The rebuilt file does carry a producer tag — replaced with a fixed value ("Resecta"), whose length in the file still follows the value the system wrote, which can differ between iOS versions — the writer's creation/modification timestamps, rewritten to a fixed date, and a file identifier derived from the file's own bytes; it is not metadata-free. See [`PRIVACY.md`](./PRIVACY.md).
- **What a box still shows.** This remains: every box can still show how long its text was. Where it is, and its size, which follows the covered text, can be enough to tell which name it was. Boxes of the same width can be read as the same name, and each one is one more measure of it. Cover Other Words widens some boxes, and a widened box can still show about how long its text was.

**Out of scope:**

- **Compromised device.** Resecta runs on the user's device. If the device is compromised, the threat model assumes the attacker already has access to whatever the user is redacting.
- **Exploits of Apple's PDF and image frameworks.** Resecta does not sandbox them; a document crafted to exploit them is outside the scope of what this tool addresses.
- **Network adversaries.** Resecta makes no network requests of its own.
- **Human review of output.** Users are responsible for visually reviewing redacted documents before sharing. The verification pass is a check, not a substitute for review.

## How we verify these claims

Each claim in the map below is paired with a mechanical check in this repo. The map is the short version; the depth, the design reasoning, and the honest limits of each check are in [`ENGINEERING.md`](./ENGINEERING.md). Paths in the map that do not start with `Scripts/`, `Sources/` or `Tests/` are inside the engine package's sources or tests.

| Claim | Check |
| --- | --- |
| What you mark is destroyed, not covered | Per-box pixel readback after every fill (`Pipeline/PageRasterizer.swift`) — one wrong pixel fails the render, the app re-renders the page once at the lowest resolution tier (`Sources/ResectaApp/State/PipelineCoordinator+Rasterization.swift`), and a second failure fails the export; the fill and its readback are tested on their own in `SecurityTests/PixelDestructionTests.swift` |
| The exported file is re-opened and re-checked | The verification pass of 8 checks re-opens the output and scans its text, OCR of each page's stored picture, the raw bytes across seven encodings (outside stream data) plus each page's decoded text, its structure and its metadata, reads each box's fill from the stored picture (`Verification/VerificationEngine+BoxFill.swift`), re-runs each applied search on the output, and a typed search that listed no match unless a term in it is very short, and runs the app's structured detectors on the output to report what they flag — names and addresses are not swept (`Verification/VerificationEngine.swift`) |
| Every export is image-only, by every route | `PipelineMode.effective` returns Secure Rasterization for every input, whatever a stored setting or a launch argument asks for (`Sources/ResectaApp/State/PipelineCoordinator.swift`). A test exports a page that has text, opens the written file and checks each page: no text to select, no text-showing operator in its own content, no font, and no XObject that isn't a picture (`Tests/ResectaAppTests/EffectivePipelineModeTests.swift`) |
| The file's own details are the app's fixed values | On every export the finished file is read back, and it is kept only if its producer text, its dates and its identifier are the app's own (`Pipeline/MetaReadBack.swift`, `IntegrationTests/MetaReadBackTests.swift`, `Tests/ResectaAppTests/MetaReadBackGateTests.swift`) |
| A box on a turned page is painted where it was drawn | On pages turned 90°, 180° and 270°, the production rasterizer in Secure Rasterization renders a page with a box placed over its line of text the way the editor places one: the unfilled render shows the text, and with a white fill no dark pixel is left on the page (`VerificationTests/PageRotationGateTests.swift`). In the editor, on the same turns and on a turned page with an offset crop box, a box drawn over a word on screen is stored where Search places that word, a box from Search is drawn over its word, and a move or a resize is stored as it was made on screen; each word's place on screen comes from PDFKit's and UIKit's own conversions, not from the editor's own map (`Tests/ResectaAppTests/CanvasTurnedPageTests.swift`) |
| No network requests of its own | A source grep for networking symbols returns no code references (the sole hit is a comment); the pre-commit hook rejects those symbols on added Swift source lines (`Scripts/audit-lint.sh`) |
| The app's own copy is linted for overclaiming vocabulary | A banned-vocabulary lint walks the legal string catalog, the app's string literals, the verification checks' result copy and the shipping docs (`Tests/ResectaAppTests/LegalPhraseLintTests.swift`, `Scripts/claims-lint.sh`) |
| Bundled detection data is what the key holder signed | An Ed25519 signature over the gazetteer manifest is verified the first time the detectors are needed, then each listed file's size and SHA-256 digest against its manifest entry; a failure withholds the gated loaders and degrades detection, with a banner in the Scan interface (`Detection/GazetteerLoader.swift`, `Detection/Gazetteer/AssetIntegrity.swift`) |

## Project layout

App source lives in `Sources/ResectaApp/`. The redaction engine is an SPM package at [`Packages/RedactionEngine/`](./Packages/RedactionEngine/), consumed through standard SwiftPM (the package also builds on macOS for host-side tests; there is no macOS app).

The app no longer offers Searchable Redaction: `PipelineMode.effective` returns Secure Rasterization for every input. The engine code and its tests remain until they are removed.

## Contributor quickstart

1. **Clone and install hooks.**

   ```sh
   git clone https://github.com/Merlin1A/resecta.git
   cd resecta
   ./Scripts/install-hooks.sh
   ```

   The pre-commit hook is a symlink to `Scripts/audit-lint.sh`, which runs the mechanical checks described in [`CONTRIBUTING.md`](./CONTRIBUTING.md); the pre-push hook runs the checks the change touches. Never bypass them with `--no-verify`.

2. **Generate the Xcode project.**

   ```sh
   ./regenerate.sh
   ```

   This needs [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`). `ResectaApp.xcodeproj` is regenerated from `project.yml`. Do not edit `project.pbxproj` by hand.

3. **Open in Xcode and build.**

   ```sh
   open ResectaApp.xcodeproj
   ```

   Select the **ResectaApp** scheme and an iPhone 17 simulator. Build with `⌘B`. The app target uses iOS 26 and the Swift 6 language mode (tools version 6.2); the `RedactionEngine` SPM package builds in the same mode under strict concurrency checking.

Tests and gates: [`CONTRIBUTING.md`](./CONTRIBUTING.md).

## Testing

The test tree is larger than the source tree: roughly 100,000 lines of Swift source to roughly 202,000 lines of test code, about 2.0×. Counted from the current tree:

- **Engine package** (`Packages/RedactionEngine/Tests`) — 3,284 Swift Testing `@Test` functions across 477 suites: the pipeline and rasterization, the verification layers, the security suites (fake redaction, pixel destruction, rotated-page coordinates, adversarial verification), search, detection, and the corpus measurement harnesses.
- **App target** (`Tests/ResectaAppTests`) — 3,414 `@Test` functions across 501 suites: the pipeline state machine, cancellation and restart races, view-level predicates, and the honesty guards that keep the docs and UI copy accurate.
- **UI / end-to-end** (`Tests/ResectaAppUITests`) — 394 XCUITest methods that drive the built app on a simulator (run from Xcode, or one suite at a time with `Scripts/test-batched.sh ResectaAppUI`; the checks on a pull request build them without running them, and one suite, `DocumentLinkUITests`, runs weekly and on each release tag): the first-launch legal gate, search-to-redaction flows, the search re-check on the results screen, and the editor's handling of links inside a document.

Together the suites carry about 23,400 `#expect`/`#require` assertions. Beyond ordinary coverage, they pin the things this project cannot afford to regress: the named fake-redaction attacks (text under an opaque annotation must be destroyed at the text-layer, byte, and annotation level), where a box lands on a turned page, fill-readback edge cases, cancellation and restart races, and the app's own copy — overclaiming is treated as a defect class with its own red tests. The reasoning behind that structure is in [`ENGINEERING.md`](./ENGINEERING.md).

The commands that run both suites locally, and what the batched runner reports, are in [`CONTRIBUTING.md`](./CONTRIBUTING.md#running-the-tests).

**On GitHub Actions.** Every pull request runs two required checks: `pr-gate` (`ci.yml`), which builds the app, its unit- and UI-test bundles and the engine's test bundle without running them and runs the lint, count and hash checks, and `sim-suite (ResectaApp)`, which runs the app's unit suite on a hosted simulator. A pull request that changes only Markdown documents at the top of the repository or under `RELEASES/`, other than `EULA.md` and `PRIVACY.md` (the app bundles those two), skips the builds and the suite: `pr-gate` still runs every lint and check, and `sim-suite (ResectaApp)` runs the documents' claim checks instead. Both schemes (app and engine) run weekly and on release tags; a push that touches the engine package needs a passing run of the engine's whole test suite on the same tree, which the pre-push hook checks for, or an explicit batched run on a simulator (the `local-suites` status on each pushed commit names the schemes it ran). The full gate list is in [`CONTRIBUTING.md`](./CONTRIBUTING.md#what-every-change-passes).

## Contributing

- If Resecta is useful to you, starring the repo helps others discover it.
- Read [`CONTRIBUTING.md`](./CONTRIBUTING.md) for the gates every change passes and the changes that need an agreed plan before they land.
- Open bugs and implementation constraints are tracked in [`KNOWN_ISSUES.md`](./KNOWN_ISSUES.md).
- Security issues: please use [`SECURITY.md`](./SECURITY.md) — do not file public issues for vulnerabilities.
- Questions and support: support@resecta.app. Bugs: [GitHub issues](https://github.com/Merlin1A/resecta/issues); please don't attach real documents.

## License

Licensed under the Apache License, Version 2.0. See [`LICENSE`](./LICENSE) for the full text.
