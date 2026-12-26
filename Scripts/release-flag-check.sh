#!/bin/sh
# release-flag-check.sh — binary-level proof that the DEBUG-only launch-arg
# surfaces are compiled out of Release (1.2 instrumentation plan I-8).
#
# Method: code under `#if DEBUG` is not compiled in Release, so its launch-arg
# string literal cannot appear in the Release binary. A `strings` census over
# the built app binary is therefore a proof independent of the test runner
# (which only ever builds Debug). The `--openSavedSearches` sim-drive hook
# (SearchAndRedactSheet, under `#if DEBUG`) is the positive control that the
# method detects a literal when one IS compiled in.
#
# Usage:
#   Scripts/release-flag-check.sh                # Release: 0 of the arg
#                                                # Debug:  >=1 of the arg
#   Scripts/release-flag-check.sh --archive PATH/ResectaApp.app
#                                                # the archived app itself: the
#                                                # arg, the builder literal, the
#                                                # skipped-page hook argument, the
#                                                # update page's test argument and
#                                                # the kept-reading check's literal
#                                                # 0 in its code images and
#                                                # no UITestFixtures file name
#                                                # anywhere in the bundle. Run at
#                                                # the archive SHA; its two
#                                                # result lines go in the
#                                                # release record.
#   Scripts/release-flag-check.sh --self-test    # the census and the fixture
#                                                # check on synthetic bundles;
#                                                # no build.
#
# Also prints the `#if DEBUG` census over Sources/ (drift alarm, not a gate).
set -eu
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
GREP=/usr/bin/grep

DEBUG_ARG='--openSavedSearches'

# The old Searchable text-layer builder is compiled in Debug builds only
# (its two call sites, in PageRasterizer.prepareTextLayer and
# PDFStreamReconstructor, sit under `#if DEBUG`). A log literal found only
# inside the builder's call site: 0 in Release, >=1 in Debug.
BUILDER_LITERAL='whose drawn cell lay inside a redaction region were dropped from the text layer'

# The skipped-page UI test hook's argument (the census below says why):
# 0 in Release, >=1 in Debug.
HOOK_ARG='--uitestOCRSkipPage'

# The update page's test argument: it clears the page's stored state so a
# test launch decides who sees the page. Its reader sits in the app's
# `#if DEBUG` launch hooks: 0 in Release, >=1 in Debug.
UPDATE_ARG='--undecidedUpdatePage'

# The ink fit's check that a kept reading answers for its own page is compiled
# in Debug builds only (InkFitKeptReadingCheck). The first line of what it
# tells: 0 in Release, >=1 in Debug.
KEPT_LITERAL="two pages have one key in the ink fit's kept readings"

SCRATCH="$(mktemp -d /tmp/release-flag-check.XXXXXX)"
trap 'rm -rf "$SCRATCH"' EXIT

FAIL=0

# Census every code image in an .app: the main binary plus any top-level
# dylib. Under Xcode's debug-dylib layout the Debug main binary is a thin
# launcher stub and ALL app code (and its literals) lives in
# ResectaApp.debug.dylib — a main-binary-only census reads 0 forever.
# Sets N_DEBUG_ARG, N_BUILDER, N_HOOK_ARG, N_UPDATE_ARG and N_KEPT.
census_app() {
    APP="$1"
    IMAGES="$APP/ResectaApp"
    for d in "$APP"/*.dylib; do
        [ -e "$d" ] && IMAGES="$IMAGES $d"
    done
    N_DEBUG_ARG=0; N_BUILDER=0; N_HOOK_ARG=0; N_UPDATE_ARG=0; N_KEPT=0
    for img in $IMAGES; do
        n="$(strings "$img" | $GREP -c -- "$DEBUG_ARG" || true)"
        N_DEBUG_ARG=$((N_DEBUG_ARG + n))
        n="$(strings "$img" | $GREP -c -- "$BUILDER_LITERAL" || true)"
        N_BUILDER=$((N_BUILDER + n))
        n="$(strings "$img" | $GREP -c -- "$HOOK_ARG" || true)"
        N_HOOK_ARG=$((N_HOOK_ARG + n))
        n="$(strings "$img" | $GREP -c -- "$UPDATE_ARG" || true)"
        N_UPDATE_ARG=$((N_UPDATE_ARG + n))
        n="$(strings "$img" | $GREP -c -- "$KEPT_LITERAL" || true)"
        N_KEPT=$((N_KEPT + n))
    done
}

# The UI-test fixtures are committed and Release strips them from the
# bundle by file name (project.yml); count the fixture file names found
# anywhere in an .app. $2 = the fixtures directory. Sets N_FIXTURES,
# N_FIXTURE_NAMES and FIXTURE_HITS.
fixtures_in_app() {
    APP="$1"; FIXTURE_DIR="$2"
    N_FIXTURES=0; N_FIXTURE_NAMES=0; FIXTURE_HITS=""
    for f in "$FIXTURE_DIR"/*; do
        [ -f "$f" ] || continue
        name="$(basename "$f")"
        N_FIXTURE_NAMES=$((N_FIXTURE_NAMES + 1))
        hit="$(/usr/bin/find "$APP" -name "$name" | head -1)"
        if [ -n "$hit" ]; then
            N_FIXTURES=$((N_FIXTURES + 1)); FIXTURE_HITS="$FIXTURE_HITS ${hit#"$APP"/}"
        fi
    done
}

# The archived app: the two result lines for the release record.
archive_check() {
    APP="$1"
    if [ ! -d "$APP" ] || [ ! -e "$APP/ResectaApp" ]; then
        echo "RELEASE-FLAG-CHECK FAIL: not an app bundle with a ResectaApp binary: $APP"
        exit 2
    fi
    census_app "$APP"
    fixtures_in_app "$APP" "$ROOT/UITestFixtures"
    echo "archive counts: $DEBUG_ARG=$N_DEBUG_ARG text-layer builder literal=$N_BUILDER $HOOK_ARG=$N_HOOK_ARG $UPDATE_ARG=$N_UPDATE_ARG kept-reading check literal=$N_KEPT"
    echo "archive fixtures: $N_FIXTURES of $N_FIXTURE_NAMES UITestFixtures file names present${FIXTURE_HITS:+ (}${FIXTURE_HITS# }${FIXTURE_HITS:+)}"
    [ "$N_DEBUG_ARG" -eq 0 ] && [ "$N_BUILDER" -eq 0 ] && [ "$N_HOOK_ARG" -eq 0 ] && [ "$N_UPDATE_ARG" -eq 0 ] \
        && [ "$N_KEPT" -eq 0 ] && [ "$N_FIXTURES" -eq 0 ]
}

if [ "${1:-}" = "--archive" ]; then
    [ $# -ge 2 ] || { echo "usage: $0 --archive PATH/ResectaApp.app" >&2; exit 64; }
    if archive_check "$2"; then echo "RELEASE-FLAG-CHECK PASS (archive)"; exit 0; fi
    echo "RELEASE-FLAG-CHECK FAIL (archive)"
    exit 1
fi

if [ "${1:-}" = "--self-test" ]; then
    ok=1
    make_app() { mkdir -p "$SCRATCH/$1.app"; printf '%s\n' "$2" > "$SCRATCH/$1.app/ResectaApp"; }
    make_app clean "plain launcher text"
    make_app fixture "plain launcher text"
    cp "$ROOT/UITestFixtures/test_sample.pdf" "$SCRATCH/fixture.app/"
    make_app literal "release build $DEBUG_ARG"
    make_app builder "release build $BUILDER_LITERAL"
    make_app hook "release build $HOOK_ARG=0"
    make_app update "release build $UPDATE_ARG"
    make_app kept "release build $KEPT_LITERAL"
    archive_check "$SCRATCH/clean.app" >/dev/null || ok=0
    archive_check "$SCRATCH/fixture.app" >/dev/null && ok=0
    archive_check "$SCRATCH/literal.app" >/dev/null && ok=0
    archive_check "$SCRATCH/builder.app" >/dev/null && ok=0
    archive_check "$SCRATCH/hook.app" >/dev/null && ok=0
    archive_check "$SCRATCH/update.app" >/dev/null && ok=0
    archive_check "$SCRATCH/kept.app" >/dev/null && ok=0
    fixtures_in_app "$SCRATCH/fixture.app" "$ROOT/UITestFixtures"
    [ "$N_FIXTURES" -eq 1 ] || ok=0
    if [ "$ok" -eq 1 ]; then
        echo "release-flag-check --self-test: OK (a clean bundle passes; a bundled fixture, a compiled-in launch argument, the text-layer builder's literal, the skipped-page hook argument, the update page's test argument and the kept-reading check's literal each fail)"
        exit 0
    fi
    echo "release-flag-check --self-test: DRIFTED — the census or the fixture check misread a synthetic bundle" >&2
    exit 1
fi

count_in_binary() {
    # $1 = configuration
    CONFIG="$1"
    xcodebuild -project "$ROOT/ResectaApp.xcodeproj" -scheme ResectaApp \
        -configuration "$CONFIG" -sdk iphonesimulator \
        -destination 'generic/platform=iOS Simulator' build \
        SYMROOT="$SCRATCH/$CONFIG" CODE_SIGNING_ALLOWED=NO -quiet \
        > "$SCRATCH/$CONFIG-build.log" 2>&1 || {
            echo "RELEASE-FLAG-CHECK FAIL: $CONFIG build failed (log: $SCRATCH/$CONFIG-build.log)"
            tail -30 "$SCRATCH/$CONFIG-build.log"
            exit 2
        }
    APP="$(/usr/bin/find "$SCRATCH/$CONFIG" -name ResectaApp.app -type d | head -1)"
    if [ -z "$APP" ]; then
        echo "RELEASE-FLAG-CHECK FAIL: $CONFIG ResectaApp.app not found under $SCRATCH/$CONFIG"
        exit 2
    fi
    census_app "$APP"
    echo "$CONFIG images: $IMAGES"
    echo "$CONFIG counts: $DEBUG_ARG=$N_DEBUG_ARG text-layer builder literal=$N_BUILDER $UPDATE_ARG=$N_UPDATE_ARG kept-reading check literal=$N_KEPT"
}

check() {
    # $1 label, $2 actual, $3 expectation (zero|nonzero)
    if [ "$3" = "zero" ] && [ "$2" -ne 0 ]; then
        echo "RELEASE-FLAG-CHECK FAIL: $1 expected 0, got $2"; FAIL=1
    fi
    if [ "$3" = "nonzero" ] && [ "$2" -eq 0 ]; then
        echo "RELEASE-FLAG-CHECK FAIL: $1 expected >=1, got 0"; FAIL=1
    fi
}

echo "== Release =="
count_in_binary Release
check "Release $DEBUG_ARG" "$N_DEBUG_ARG" zero
check "Release text-layer builder literal" "$N_BUILDER" zero
check "Release $UPDATE_ARG" "$N_UPDATE_ARG" zero
check "Release kept-reading check literal" "$N_KEPT" zero

echo "== Debug =="
count_in_binary Debug
check "Debug $DEBUG_ARG (method positive control)" "$N_DEBUG_ARG" nonzero
check "Debug text-layer builder literal (method positive control)" "$N_BUILDER" nonzero
check "Debug $UPDATE_ARG (method positive control)" "$N_UPDATE_ARG" nonzero
check "Debug kept-reading check literal (method positive control)" "$N_KEPT" nonzero

echo "== #if DEBUG census (drift alarm, not a gate) =="
$GREP -rn '#if DEBUG' "$ROOT/Sources" | sed "s|$ROOT/||" || true
N_DEBUG="$($GREP -rn '#if DEBUG' "$ROOT/Sources" | wc -l | tr -d ' ')"
echo "#if DEBUG sites in Sources/: $N_DEBUG"

# The skipped-page UI test hook: `--uitestOCRSkipPage=N` makes the search
# run's account take page N as too large to scan, so the page reads as not
# searched. Its branch in PageSearchCoverage.takenUnderUITestHook sits under
# `#if DEBUG` on the live path of every report (the search run's coverage
# sink): a Release image holding the argument could change what a run says
# it read.
# 0 in Release, >=1 in Debug. HOOK_ARG is set at the top.
echo "== skipped-page hook =="
for CONFIG in Release Debug; do
    HOOK_APP="$(/usr/bin/find "$SCRATCH/$CONFIG" -name ResectaApp.app -type d | head -1)"
    N_HOOK_ARG=0
    for img in "$HOOK_APP/ResectaApp" "$HOOK_APP"/*.dylib; do
        [ -e "$img" ] || continue
        n="$(strings "$img" | $GREP -c -- "$HOOK_ARG" || true)"
        N_HOOK_ARG=$((N_HOOK_ARG + n))
    done
    echo "$CONFIG counts: $HOOK_ARG=$N_HOOK_ARG"
    if [ "$CONFIG" = Release ]; then check "Release $HOOK_ARG" "$N_HOOK_ARG" zero
    else check "Debug $HOOK_ARG (method positive control)" "$N_HOOK_ARG" nonzero; fi
done

if [ "$FAIL" -ne 0 ]; then
    echo "RELEASE-FLAG-CHECK FAIL"
    exit 1
fi
echo "RELEASE-FLAG-CHECK PASS"
