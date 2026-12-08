# Resecta

[![ci](https://github.com/Merlin1A/resecta/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Merlin1A/resecta/actions/workflows/ci.yml)

[![Download on the App Store](https://toolbox.marketingtools.apple.com/api/v2/badges/download-on-the-app-store/black/en-us?releaseDate=1786492800)](https://apps.apple.com/app/apple-store/id6786922787?pt=128267797&ct=github&mt=8)

Resecta is a free, open-source iPhone app that redacts PDFs on-device and then checks the output. It runs on iOS 26 or later, collects no data, and makes no network requests of its own.

A black box drawn over text can leave the text underneath readable. Resecta is designed to remove the text in the boxes you mark, not just cover it, and then checks the redacted PDF before you share it. How redaction has failed in practice, with sources: [Redaction by architecture](https://resecta.app/features/#redaction-by-architecture).

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="./.github/assets/readme-home-dark.png">
    <img src="./.github/assets/readme-home.png" width="300" alt="Resecta's home screen on an iPhone: Open a Document, Import Photos, and Try the Sample, above the line On-device, No tracking, Open source">
  </picture>
</p>

**App Store:** [Resecta on the App Store](https://apps.apple.com/app/apple-store/id6786922787?pt=128267797&ct=github&mt=8) · **Website:** [resecta.app](https://resecta.app)

**License:** [Apache License 2.0](./LICENSE)

**Latest release:** 1.3.1 — see the [CHANGELOG](./CHANGELOG.md). The `main` branch is ahead of that release: what has changed since is listed there under Unreleased, and where the app's behaviour differs, this page describes the release.

---

## What it is

Resecta is a focused PDF redaction tool that operates entirely on your device, for anyone who needs to remove sensitive content from PDFs before sharing them. What you mark is overwritten in the page's pixels — every page is rasterized and the file is rebuilt from those rasters — rather than covered with a box; a verification pass, on by default, then re-opens the output and checks it. The app makes no network requests of its own, does not create accounts, and does not collect analytics or telemetry.

**For reviewers.** The design reasoning and the check behind each claim are in [`ENGINEERING.md`](./ENGINEERING.md) (start at its "Where to start reading"); what the app defends and what it does not is [`THREAT-MODEL.md`](./THREAT-MODEL.md); the test tree is described under Testing below.

## What it does

The core workflow is:

**Import → View → Mark → Apply → Verify → Export**

1. **Import** a PDF from Files, or JPEG, PNG and HEIC images from Files or Photos, one page each; or open the bundled sample document. A password-protected PDF opens with its password; the redacted copy is not password-protected.
2. **View** pages and navigate the document.
3. **Mark** boxes for redaction by drawing rectangles, by marking a whole page from the page bar, or by selecting and applying results from Search (text, pattern, and multi-term matching) or Scan (on-device text detection).
4. **Apply** redaction. Every page is rasterized, marked or not — vector text and images are converted into flat bitmap data, the pixels under each box you mark are overwritten, and the rebuilt file is designed to leave the original text layer out. Source metadata (author, editing history and the rest) is stripped; the rebuilt file carries a producer tag replaced with a fixed value, timestamps rewritten to a fixed date and a file identifier derived from the file's own bytes, so the export is not metadata-free — see [`PRIVACY.md`](./PRIVACY.md).
5. **Verify.** By default, a multi-layer verification engine then scans the output for residual content using text extraction, OCR, binary string search across multiple encodings, structural analysis, and metadata checks, re-runs each search you applied on the output, checks on the original page that each box covers the whole match it came from, and runs a detection sweep on the output. The results list groups each check by its outcome and counts only passing checks as passed.
6. **Export** via the system share sheet.

## Two modes

- **Secure Rasterization** — produces image-only output and is the simplest approach for high-sensitivity documents. Verification runs as a 7-layer check.
- **Searchable Redaction** — keeps a rebuilt copy of the non-redacted text for selection and search (it can differ from the page: `KNOWN_ISSUES.md` KI-27 and KI-29), using a fresh monospace font designed to reduce the glyph-positioning side channels identified in academic research. Verification runs as a 12-layer check (the five additional checks cover the preserved-text layer).
  - If any unmarked text on a page shows no ink or almost none — white or near-white on white, invisible or nearly transparent, or under an opaque box drawn into the page — that page is exported as an image only.
  - The stated limits: text covered by a picture in the page, text under a cover filled with a pattern, text under a bar that is part of a scanned picture, and text that shows faintly through a box that is not fully opaque can still enter the text layer (`KNOWN_ISSUES.md` KI-18).

Both modes share the same pixel-destruction core. Settings holds the default mode and each document can override it; Paranoid Mode pins Secure Rasterization.

- Resecta does not delete or change your original. The original, and any copies iOS, iCloud, or other apps keep, stay where they were.
- Whatever the page itself shows and no box covers stays visible in the export, including marks that are hard to see, such as printer tracking dots or small changes in spacing. An annotation another app added over the page is the exception: the export leaves it out (`KNOWN_ISSUES.md` KI-37). Converting to grayscale does not remove printer tracking dots.
- A blur or mosaic in a picture on the page, or a marker stroke that is part of the page, stays as reversible as it was. A marker stroke, box, or stamp that another app added as an annotation is left out of the export, so what it covered shows (`KNOWN_ISSUES.md` KI-37). Draw a Resecta box over the area to remove what is under it.

On some scanned pages a box from Search or Scan can sit off the printed word, for example where the page's pictures together cover less than four fifths of it. Before you share, check that each box on a scanned page covers the printed word (`KNOWN_ISSUES.md` KI-33).

## Architecture

The end-to-end pipeline. The mode shapes the applied output and selects the verification pass:

```mermaid
flowchart LR
  A[Import PDF or image] --> B[View]
  B --> C[Mark: search, scan, or draw boxes]
  C --> E{Mode}
  E -->|Secure Rasterization| D1[Apply: rasterize / fill / strip document metadata]
  E -->|Searchable Redaction| D2[Apply: the same, plus a rebuilt text layer]
  D1 --> F[Verify - 7-layer pass]
  D2 --> G[Verify - 12-layer pass]
  F --> H[Export]
  G --> H[Export]
```

_All stages run on-device; the redaction pipeline makes no network calls. Verification is a check, not a substitute for human review of the output._

## On-device operation

- No network requests of its own: the source contains no `URLSession` or `NWConnection` usage (the check is in [How we verify these claims](#how-we-verify-these-claims)).
- No accounts, no analytics, no telemetry, no server-side components.
- On-device detection combines regex patterns and checksum validators, bundled gazetteers and context scoring, `NLTagger` named-entity recognition for names, and Vision for OCR.
- The sample document is bundled in the app — not downloaded.

Users are responsible for verifying that redaction output meets their specific requirements before sharing documents.

## Threat model

Resecta is designed to address specific risks that arise when sharing redacted documents. The list below names what is in scope and what is not; the full model — assets, adversaries, trust boundaries, accepted risks and a dated security-posture table — is [`THREAT-MODEL.md`](./THREAT-MODEL.md).

**In scope:**

- **Residual text after redaction.** Both modes are designed to rasterize every page and leave the original text layer out of the rebuilt file; Searchable Redaction adds a rebuilt layer designed to hold only unmarked text; on a scanned page a box can leave the word in it (`KNOWN_ISSUES.md` KI-24), and the rebuilt text can differ from the page (KI-27 and KI-29). The multi-layer verification pass then checks the output for redacted text that remains. The checks that read a page by text recognition can miss text on a poor scan, such as a blurred, low-resolution or faxed page, and a word left uncovered there that they do not read is not reported.
- **Document metadata leakage.** Author, editing history, tagged structure, and other source metadata fields are stripped from exported documents. The rebuilt file does carry a producer tag — replaced with a fixed value ("Resecta"), whose length in the file still follows the value the system wrote, which can differ between iOS versions — the writer's creation/modification timestamps, rewritten to a fixed date, and a file identifier derived from the file's own bytes; it is not metadata-free, and some Searchable exports keep the real export time and iOS version (`KNOWN_ISSUES.md` KI-26). See [`PRIVACY.md`](./PRIVACY.md).
- **Font-positioning side channels (Searchable Redaction).** The rebuilt text layer is drawn in a fresh monospace font on a uniform per-line pitch, designed to reduce the glyph-positioning side channels identified in academic research on PDFs that pair a page image with a hidden text layer.

**Out of scope:**

- **Compromised device.** Resecta runs on the user's device. If the device is compromised, the threat model assumes the attacker already has access to whatever the user is redacting.
- **Exploits of Apple's PDF and image frameworks.** Resecta does not sandbox them; a document crafted to exploit them is outside the scope of what this tool addresses.
- **Network adversaries.** Resecta makes no network requests of its own.
- **Human review of output.** Users are responsible for visually reviewing redacted documents before sharing. The verification pass is a check, not a substitute for review.

## How we verify these claims

Each claim in the map below is paired with a mechanical check in this repo. The map is the short version; the depth, the design reasoning, and the honest limits of each check are in [`ENGINEERING.md`](./ENGINEERING.md). Paths in the map that do not start with `Scripts/`, `Sources/` or `Tests/` are inside the engine package's sources or tests.

| Claim | Check |
| --- | --- |
| What you mark is destroyed, not covered | Per-box pixel readback after every fill (`Pipeline/PageRasterizer.swift`) — one wrong pixel fails the render, the app re-renders the page once at the lowest resolution tier (`Sources/ResectaApp/State/PipelineCoordinator+Rasterization.swift`), and a second failure fails the export; the classic annotation-over-text attacks are constructed and destroyed in `SecurityTests/FakeRedactionTests.swift` |
| The exported file is re-opened and re-checked | The 7/12-layer verification pass re-opens the output and scans its text, OCR of its rendered pages, the raw bytes across seven encodings (outside stream data) plus each page's decoded text, its structure and its metadata, re-runs each applied search on the output, and runs the app's structured detectors on the output to report what they flag — names and addresses are not swept (`Verification/VerificationEngine.swift`) |
| Placement survives rotated pages | A rotation × crop-box-origin test matrix positions its boxes with a transform written independently of the production code (`SecurityTests/RotatedPageCoordinateTests.swift`) |
| No network requests of its own | A source grep for networking symbols returns no code references (the sole hit is a comment); the pre-commit hook rejects those symbols on added Swift source lines (`Scripts/audit-lint.sh`) |
| The app's own copy is linted for overclaiming vocabulary | A banned-vocabulary lint walks the legal string catalog, the app's string literals, the verification checks' result copy and the shipping docs (`Tests/ResectaAppTests/LegalPhraseLintTests.swift`, `Scripts/claims-lint.sh`) |
| Bundled detection data is what the key holder signed | An Ed25519 signature over the gazetteer manifest is verified the first time the detectors are needed, then each listed file's size and SHA-256 digest against its manifest entry; a failure withholds the gated loaders and degrades detection, with a banner in the Scan interface (`Detection/GazetteerLoader.swift`, `Detection/Gazetteer/AssetIntegrity.swift`) |

## Project layout

App source lives in `Sources/ResectaApp/`. The redaction engine is an SPM package at [`Packages/RedactionEngine/`](./Packages/RedactionEngine/), consumed through standard SwiftPM (the package also builds on macOS for host-side tests; there is no macOS app).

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

   `ResectaApp.xcodeproj` is regenerated from `project.yml` via XcodeGen. Do not edit `project.pbxproj` by hand.

3. **Open in Xcode and build.**

   ```sh
   open ResectaApp.xcodeproj
   ```

   Select the **ResectaApp** scheme and an iPhone 17 simulator. Build with `⌘B`. The app target uses iOS 26 and the Swift 6 language mode (tools version 6.2); the `RedactionEngine` SPM package builds in the same mode under strict concurrency checking.

Tests and gates: [`CONTRIBUTING.md`](./CONTRIBUTING.md).

## Testing

The test tree is larger than the source tree: roughly 101,000 lines of Swift source to roughly 195,000 lines of test code, about 1.9×. Counted from the current tree:

- **Engine package** (`Packages/RedactionEngine/Tests`) — 3,146 Swift Testing `@Test` functions across 451 suites: the pipeline and rasterization, the verification layers, the security suites (fake redaction, pixel destruction, rotated-page coordinates, adversarial verification), search, detection, and the corpus measurement harnesses.
- **App target** (`Tests/ResectaAppTests`) — 3,306 `@Test` functions across 469 suites: the pipeline state machine, cancellation and restart races, view-level predicates, and the honesty guards that keep the docs and UI copy accurate.
- **UI / end-to-end** (`Tests/ResectaAppUITests`) — 386 XCUITest methods that drive the built app on a simulator (run from Xcode; the batched runner and CI build them without running them): the first-launch legal gate, search-to-redaction flows, the search re-check on the results screen, and the editor's handling of links inside a document.

Together the suites carry about 21,900 `#expect`/`#require` assertions. Beyond ordinary coverage, they pin the things this project cannot afford to regress: the named fake-redaction attacks (text under an opaque annotation must be destroyed at the text-layer, byte, and annotation level), the rotation × geometry placement matrix, fill-readback edge cases, cancellation and restart races, and the app's own copy — overclaiming is treated as a defect class with its own red tests. The reasoning behind that structure is in [`ENGINEERING.md`](./ENGINEERING.md).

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
