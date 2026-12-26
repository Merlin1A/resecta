#!/usr/bin/env bash
# test-batched.sh — canonical local test runner for this machine.
#
# Full single-invocation parallel runs (`xcodebuild test -scheme X`) drive one
# xctest process with Swift Testing in-process concurrency and have wedged the
# simulator runtime machine-wide three times on 2026-06-11 alone. This runner
# is the structural avoidance: build once, then serial suite-level batches via
# `test-without-building`, each under a watchdog, with perf-budget suites run
# completely alone and report-only (a named few alone and still gating).
#
# Perf-budget suites run alone and report-only; known-flaky timing/race
# suites are excluded from the gating batches by policy.
#
# Usage:
#   TEST_BATCHED_SIM_UDID=<udid> Scripts/test-batched.sh RedactionEngine|ResectaApp|ResectaAppUI [--batch-size N] [--timeout-mins M]
#   Scripts/test-batched.sh --self-test
#
# ResectaAppUI runs the UI-test target (Tests/ResectaAppUITests) through the
# app scheme, serially: one suite per invocation (--batch-size is fixed at
# 1), each under the same watchdog, with the same verdict file. UI tests
# drive the app on the simulator and cannot share it, so this mode never
# batches them; it is still the batched runner's build-once, invocation-by-
# invocation shape, never one full-parallel `xcodebuild test`.
#
# Environment:
#   TEST_BATCHED_SIM_UDID  required — the simulator every invocation runs on,
#                          and the only one this script ever shuts down or
#                          erases. There is no resolution by device name: two
#                          runs on one machine each own their own simulator.
#   TEST_BATCHED_DD        DerivedData for this run (default <repo>/.dd), so
#                          a build elsewhere never invalidates a run in flight.
#   TEST_BATCHED_STALL_SECS  seconds of no output before an invocation is
#                          killed (default 180). A hosted runner without
#                          Neural Engine access runs OCR-heavy tests many
#                          times slower than a Mac and widens this; the
#                          per-invocation ceiling (--timeout-mins) still
#                          bounds each batch.
#   TEST_BATCHED_EXCLUDE   suite names (space-separated) that are NOT run on
#                          this runtime: a suite that hangs on the hosted
#                          virtual machine (the verification pass of a full
#                          pipeline run never returns there, and the test's
#                          own time limit cannot end a hang inside a system
#                          framework) is named here by the workflow, left
#                          out of the batches, named in the log and
#                          counted in the VERDICT line as `excluded=N`, so a
#                          verdict that skipped a body is never read as one
#                          that proved it. Empty locally: the pre-push hook
#                          runs them on a push that needs their scheme.
#   TEST_BATCHED_RECOVERY  what the recovery after a wedge does to the
#                          simulator: `reboot` (default) shuts it down and
#                          boots it again; `erase` also erases it first. An
#                          erase wipes the simulator's provisioned assets
#                          (the name model, the Vision data files) and
#                          forces a cold boot, which on a hosted runner
#                          outlasts the stall allowance and wedges the next
#                          batch in turn.
#   TEST_BATCHED_ONLY      when set, the space-separated suites (or
#                          Target/Suite) to run, and no other. A name that
#                          no suite has is refused, as is a list of nothing
#                          but spaces. The verdict's scheme
#                          reads "<scheme> (named suites)", so it never
#                          stands for a run of the whole scheme.
#   TEST_BATCHED_PRODUCTS  when set, the .xctestrun file of a finished
#                          build-for-testing (made on another machine, say):
#                          nothing is built here, and every invocation runs
#                          those products. `built-from.txt` beside it holds
#                          the commit they were built from; the run is
#                          refused unless this checkout is at that commit.
#                          The check compares the commit alone and cannot
#                          see a changed tree, so the verdict's scheme reads
#                          "<scheme> (finished products)" and never stands
#                          for a run that built the commit itself.
#   TEST_BATCHED_VERDICT_DIR  when set, the run's verdict files (below) are
#                          also copied to <dir>/<run dir name>/.
#   TEST_BATCHED_BOOT_SETTLE_SECS  seconds of idle after the simulator
#                          reports booted, before the first batch (default
#                          15). A test host launched into a simulator still
#                          coming up hangs before its first test.
#   TEST_BATCHED_DIAGNOSTICS  `never` or `on-failure`: whether xcodebuild
#                          collects the simulator's own diagnostics (its log
#                          archive, crash reports and service state) after an
#                          invocation with a red test. Empty (default) leaves
#                          the products' setting, on-failure. The collection
#                          starts when the tests have ended and takes from
#                          half a minute to several minutes on a hosted Mac;
#                          Scripts/stored-faults.sh turns it off, since every
#                          round there is meant to be red. The tests' results,
#                          messages and output are kept either way.
#
# Exit codes:
#   0  all reds (if any) are on the exclusion list, no incomplete batches
#   1  at least one red outside the exclusion list (offenders printed)
#   2  no gating reds, but >=1 invocation wedged, or hit a test-host launch
#      refusal or a launch hang twice — those suites are unverified,
#      coverage incomplete; or completed with no result bundle, or one that
#      cannot be read (unread); or a gating invocation ran no test (empty);
#      or the run counted no test at all — a run that verified nothing is
#      never a pass;
#      also when TEST_BATCHED_SIM_UDID is unset (nothing ran)
#
# A launch hang — the watchdog fires before the log shows any suite or
# test-run start line, so the test host never came up and no test ran — is
# simulator infrastructure: the invocation runs once more on the same
# simulator after the recovery's reboot and is listed as launch-retried, not
# counted as a wedge. A second launch hang is a wedge. An invocation that
# started a test and then hung is a wedge, never retried.
#
# Recovery after a wedge is scoped to this run: the run's own xcodebuild and
# its descendants are killed, then only $TEST_BATCHED_SIM_UDID is shut down
# (and erased, with TEST_BATCHED_RECOVERY=erase), booted again and waited
# for, so the next invocation starts on a booted simulator. Nothing here
# signals another run's processes or simulators.
#
# Logs and .xcresult bundles land under /tmp/test-batched-<scheme>-<stamp>/.
# Logs are spam-filtered (attributedStringScaled framework noise) and size-
# bounded; the per-batch .xcresult is the forensic source of record. Beside
# them, a run that reaches its verdict (or fails its build) writes
# verdict.json, summary.txt (the totals and VERDICT lines as printed) and a
# nonce; the pre-push hook reads them (see write_verdict).
#
# Compatible with the stock macOS bash 3.2. Uses /usr/bin/grep throughout
# (`grep` is shimmed to ugrep on this machine and mangles some flag combos).

set -euo pipefail

GREP=/usr/bin/grep

# ──────────────────────────────────────────────────────────────────────────
# Editable classification block — see the triage doc before changing.
#
# PERF-ALONE: suites asserting wall-clock / ratio / percentile budgets.
# Excluded from batches; each runs completely alone AFTER the batches,
# REPORT-ONLY (their reds never set the exit status — a red here is read by
# hand, never gated). "Completely alone" is load-bearing: StressCorpusTests
# has been red when paired with even one other suite.
PERF_ALONE_RedactionEngine="CancellationLatencyTests PixelBufferZeroizeTimingTests ReverseRationalePerformanceTests StressCorpusTests ApplyPhaseMemoryStressTests ParallelLayerExecutionTests DetectionRasterizeOverlapTests Layer2OCRParallelismTests SearchRecheckParallelismTests PageImageInkFitStallTests"
PERF_ALONE_ResectaApp="PageParallelRasterizationTests PageParallelRasterizationScheduleTests PageParallelRasterizationTimingTests"
PERF_ALONE_ResectaAppUI=""

# ALONE-GATING: perf-alone suites (above) whose reds still gate. Each runs
# completely alone after the batches like the rest of the list, and a red in
# it fails the run as a batch red does. Every entry carries a reason, an
# owner and an end condition.
# - PageImageInkFitStallTests: a stalled Vision lane releases its own page
#   within the page's limit while other pages fit; the release is judged in
#   seconds, and in a batch the other suites' reads and renders delay the
#   released read's caller past the pin's slack. Owner: Merlin1A. Ends when
#   the lane reports the stalled read's release itself (the pin reads that,
#   not a clock), or at the review on 2027-01-31, whichever comes first.
# - PageParallelRasterizationTests: page order through a 50-page full
#   pipeline run, about a minute alone against its three-minute limit; batch
#   load would race the limit. Owner: Merlin1A. Ends when the run is measured
#   inside a batch within half its limit, or at the review on 2027-01-31,
#   whichever comes first.
# - PageParallelRasterizationScheduleTests: two of its tests post the
#   process-wide memory warning, which lowers the DPI cap and clamps
#   parallelism on every live coordinator in the test host, and three assert
#   the cap or bound from before a warning; other suites post the warning
#   too. Owner: Merlin1A. Ends when a test's warning reaches only its own
#   coordinator, or at the review on 2027-01-31, whichever comes first.
# Their timing sibling, PageParallelRasterizationTimingTests, stays
# report-only (perf-alone and on the exclusion list below).
ALONE_GATING_RedactionEngine="PageImageInkFitStallTests"
ALONE_GATING_ResectaApp="PageParallelRasterizationTests PageParallelRasterizationScheduleTests"
ALONE_GATING_ResectaAppUI=""

# Exclusion list (suite granularity): reds here do not gate the exit
# status even inside normal batches.
# The last four assert wall-clock bounds that move with a neighbouring
# build or run on the same machine (two runs share one host): report-only.
NON_GATING="ScreenCaptureShieldTests PageParallelRasterizationTimingTests StressCorpusTests ImportServiceCancelTests ReDoSFuzzTests RegexSearchHardeningTests CoverageHistogramTests SearchDebounceCancelTests"
# ──────────────────────────────────────────────────────────────────────────

BATCH_SIZE=28          # ~25-32 suites per batch
TIMEOUT_MINS=15        # hard per-invocation ceiling
STALL_SECS="${TEST_BATCHED_STALL_SECS:-180}"   # kill if the log stops growing this long
RECOVERY="${TEST_BATCHED_RECOVERY:-reboot}"    # reboot | erase (see the header)
EXCLUDE="${TEST_BATCHED_EXCLUDE:-}"            # suites not run on this runtime (see the header)
ONLY="${TEST_BATCHED_ONLY:-}"                  # the only suites to run; empty = all of the scheme (see the header)
PRODUCTS="${TEST_BATCHED_PRODUCTS:-}"          # a finished .xctestrun; empty = build here (see the header)
DIAGNOSTICS="${TEST_BATCHED_DIAGNOSTICS:-}"    # never | on-failure; empty = as built (see the header)
BOOT_WAIT_SECS=300     # how long the recovery waits for the simulator to report booted
BOOT_SETTLE_SECS="${TEST_BATCHED_BOOT_SETTLE_SECS:-15}"   # idle after boot, before the first batch
POLL_SECS=10           # the watchdog's poll interval
LAUNCH_MARKER="^Test Suite '|^◇ Test run started"   # the test host came up: a suite or the test run started
LOAD_WARN=8            # 1-min load average warning threshold
LOG_CAP_BYTES=20000000 # per-batch filtered-log size bound

usage() { sed -n '3,76p' "$0"; exit 64; }

# ── Suite enumeration (runtime, from Tests sources) ──────────────────────
# Every top-level (column-0) type whose body carries a `@Test` function — with
# or without a `@Suite` attribute (Swift Testing runs a bare type holding
# `@Test` functions as an implicit suite, and `-only-testing:` addresses it by
# type name) — plus XCTestCase subclasses, plus a column-0 `extension` of such
# a type whose body carries a `@Test` function (a test file split across
# several files keeps its functions in extensions of the one suite type; the
# runner addresses the type, so the extension's tests run with it).
# Attribute-only detection used to miss implicit suites and the multi-line
# `@Suite(` form, so their tests never ran under this runner. Validated
# 2026-08-27 against the live trees: engine 207, app 209. The modifiers a
# declaration may carry include `nonisolated`, the form every UI-test class
# takes (`nonisolated final class …: XCTestCase`); adding it on 2026-11-05
# left the unit trees' lists unchanged (engine 309, app 335) and found the
# UI tree's 32 suites.
enumerate_suites() { # test-source-dir — one suite name per line, sorted
    python3 - "$1" <<'PYEOF'
import os, re, sys

ATTRS = re.compile(r'^(?:@\w+(?:\([^)]*\))?\s*)+')
MODS = r'(?:(?:private|fileprivate|internal|public|final|nonisolated)\s+)*'
TYPE_DECL = re.compile(r'^' + MODS + r'(?:class|struct|enum|actor|extension)\s+(\w+)')
XCTEST_DECL = re.compile(r'^' + MODS + r'class\s+(\w+)\s*:\s*[^{]*\bXCTestCase\b')
TEST_ATTR = re.compile(r'^\s+@Test\b')

suites = set()
for dirpath, _, files in os.walk(sys.argv[1]):
    for fn in sorted(files):
        if not fn.endswith('.swift'):
            continue
        lines = open(os.path.join(dirpath, fn), encoding='utf-8',
                     errors='replace').read().splitlines()
        current = None   # the column-0 type whose body the scan is inside
        for line in lines:
            decl = ATTRS.sub('', line) if line.startswith('@') else line
            m = XCTEST_DECL.match(decl)
            if m:
                suites.add(m.group(1)); current = None; continue
            m = TYPE_DECL.match(decl)
            if m:
                current = m.group(1); continue
            if line.startswith('}'):
                current = None; continue
            if current and TEST_ATTR.match(line):
                suites.add(current)
for s in sorted(suites):
    print(s)
PYEOF
}

# A scheme can test more than one target: the engine scheme tests the engine
# and its Foundation-only core. Each pair is `Target=test-source-dir`; every
# suite is printed as `Target/Suite`, the form `-only-testing:` takes, so a
# suite is addressed by the target it is in. The first pair is the scheme's
# own and its folder must exist (the caller checks); a later pair whose
# folder is absent is left out, so a tree from before the core target runs.
# The exclusion, perf-alone and gating lists and the OFFENDERS line name bare
# suites, so a suite name is used in one target only.
enumerate_targets() { # Target=dir... — one `Target/Suite` per line
    local pair t d
    for pair in "$@"; do
        t="${pair%%=*}"; d="${pair#*=}"
        [ -d "$d" ] || continue
        enumerate_suites "$d" | sed "s|^|$t/|"
    done
}

# ── Verdict file ──────────────────────────────────────────────────────────
# write_verdict PASS|FAIL|INCOMPLETE|BUILD-FAILED <summary line>... writes,
# beside the run's logs: `nonce` (uuidgen), `summary.txt` (the summary lines
# exactly as printed) and `verdict.json` — the scheme, the verdict, the counts,
# the commit and tree the run started on (START_HEAD / START_TREE, captured
# before the build) and the commit it ended on, whether tracked files were
# clean at both ends, the engine package's tree, the simulator with its
# runtime version and build, the Xcode build, the DerivedData path, the run
# dir, the nonce, the summary lines and the start and end times. With
# TEST_BATCHED_VERDICT_DIR set the three files are copied there too. The
# pre-push hook accepts a PASS for the same tree in place of a re-run and
# re-reads `nonce` and `summary.txt` from the run dir the verdict names.
# The writer never changes the exit code: a failure is printed and passed over.
write_verdict() { # verdict summary-line...
    TBV_SCHEME="${VERDICT_SCHEME:-${SCHEME:-}}" TBV_RUN_DIR="${RUN_DIR:-}" TBV_DD="${DD:-}" \
    TBV_SIM_UDID="${SIM_UDID:-}" TBV_HEAD="${START_HEAD:-}" TBV_TREE="${START_TREE:-}" \
    TBV_CLEAN="${START_CLEAN:-}" TBV_STARTED="${STARTED:-}" \
    TBV_TESTS="${TOT_TESTS:-}" TBV_SUITES="${TOT_SUITES:-}" TBV_FAILED="${TOT_FAILED:-}" \
    TBV_KNOWN="${TOT_KNOWN:-}" TBV_WEDGED="${WEDGED:-}" TBV_EXCLUDED="${#EXCLUDED[@]}" \
    TBV_LAUNCH_RETRIED="${LAUNCH_RETRIED:-}" \
    TBV_COPY_DIR="${TEST_BATCHED_VERDICT_DIR:-}" \
    python3 - "$@" <<'PYEOF' || true
import datetime, json, os, re, shutil, subprocess, sys, uuid

e = os.environ

def run(*argv):  # (exit code, stdout); a missing tool reads as a failure
    try:
        p = subprocess.run(argv, capture_output=True, text=True, timeout=120)
        return p.returncode, p.stdout
    except Exception:
        return 1, ""

def num(key):
    try:
        return int(e.get(key, ""))
    except ValueError:
        return None

def sim_info(udid):
    # Two installed runtimes can share one identifier (26.4 and 26.4.1):
    # every available match is recorded, joined, so a change to either moves it.
    info = {"udid": udid or None, "runtime_version": None, "runtime_build": None}
    try:
        devices = json.loads(run("xcrun", "simctl", "list", "devices", "-j")[1])["devices"]
        runtimes = json.loads(run("xcrun", "simctl", "list", "runtimes", "-j")[1])["runtimes"]
    except Exception:
        return info
    rid = next((k for k, ds in devices.items() for d in ds if d.get("udid") == udid), None)
    match = [r for r in runtimes if rid and r.get("identifier") == rid and r.get("isAvailable", True)]
    if match:
        info["runtime_version"] = "+".join(sorted(str(r.get("version")) for r in match))
        info["runtime_build"] = "+".join(sorted(str(r.get("buildversion")) for r in match))
    return info

try:
    verdict, lines = sys.argv[1], sys.argv[2:]
    run_dir = e["TBV_RUN_DIR"]
    head = e.get("TBV_HEAD") or None
    rc, out = run("git", "rev-parse", "-q", "--verify", "HEAD")
    head_end = out.strip() if rc == 0 and out.strip() else None
    rc, out = run("git", "status", "--porcelain", "--untracked-files=no")
    clean_end = rc == 0 and out == ""
    rc, out = run("git", "rev-parse", "-q", "--verify", (head or "HEAD") + ":Packages/RedactionEngine")
    engine_tree = out.strip() if rc == 0 and out.strip() else None
    m = re.search(r"Build version (\S+)", run("xcodebuild", "-version")[1])
    rc, out = run("uuidgen")
    nonce = out.strip() if rc == 0 and out.strip() else str(uuid.uuid4()).upper()
    doc = {
        "source": "test-batched.sh",
        "scheme": e.get("TBV_SCHEME") or None,
        "verdict": verdict,
        "head": head,
        "head_end": head_end,
        "tree": e.get("TBV_TREE") or None,
        "tracked_clean_start": e.get("TBV_CLEAN") == "true",
        "tracked_clean_end": clean_end,
        "engine_tree": engine_tree,
        "counts": {"tests": num("TBV_TESTS"), "suites": num("TBV_SUITES"),
                   "failed": num("TBV_FAILED"), "known_issues": num("TBV_KNOWN"),
                   "wedged": num("TBV_WEDGED"), "excluded": num("TBV_EXCLUDED"),
                   "launch_retried": num("TBV_LAUNCH_RETRIED")},
        "sim": sim_info(e.get("TBV_SIM_UDID", "")),
        "xcode_build": m.group(1) if m else None,
        "dd": e.get("TBV_DD") or None,
        "run_dir": run_dir,
        "nonce": nonce,
        "summary_lines": lines,
        "started": e.get("TBV_STARTED") or None,
        "ended": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    }
    with open(os.path.join(run_dir, "nonce"), "w") as f:
        f.write(nonce + "\n")
    with open(os.path.join(run_dir, "summary.txt"), "w") as f:
        f.write("".join(l + "\n" for l in lines))
    tmp = os.path.join(run_dir, "verdict.json.tmp")
    with open(tmp, "w") as f:
        json.dump(doc, f, indent=2, sort_keys=True)
        f.write("\n")
    os.replace(tmp, os.path.join(run_dir, "verdict.json"))
    print("verdict file: " + os.path.join(run_dir, "verdict.json"))
    if e.get("TBV_COPY_DIR"):
        dest = os.path.join(e["TBV_COPY_DIR"], os.path.basename(run_dir.rstrip("/")))
        os.makedirs(dest, exist_ok=True)
        for name in ("verdict.json", "summary.txt", "nonce"):
            shutil.copy2(os.path.join(run_dir, name), dest)
        print("verdict file copied to: " + dest)
except Exception as exc:
    print("verdict file NOT written (the exit code is unchanged): %s" % exc, file=sys.stderr)
PYEOF
}

# The pre-flight's reading of the process list ("pid args" lines on stdin):
# prints the pid of each xcodebuild that runs tests on simulator $1, a `test`
# or `test-without-building` whose arguments name `id=$1` as a whole
# destination key (so one id that begins another is not taken for it). A
# `build-for-testing`, or any other xcodebuild that only compiles, is left
# alone: a build-for-testing in another checkout names the simulator as its
# destination and never runs on it.
test_offenders() { # udid
    awk -v id="id=$1" '
        { x = 0; hit = 0; act = 0
          for (i = 2; i <= NF; i++) {
              if ($i ~ /(^|\/)xcodebuild$/) x = 1
              p = index($i, id)
              c = substr($i, p + length(id), 1)
              if (x && p && (p == 1 || substr($i, p - 1, 1) == ",") && (c == "" || c == ",")) hit = 1
              if (x && ($i == "test" || $i == "test-without-building")) act = 1
          }
          if (hit && act) print $1 }'
}

# --self-test: the lane-safety rules against this file and one dry
# invocation. Exit 0 = every rule holds; 1 = a rule drifted (named).
self_test() {
    # A text is given to `grep -q` with <<<, never through a pipe: grep stops at
    # its first match, and a writer cut off by that reads, under pipefail, as
    # "not there".
    local fails=0 me="$0" body pat n
    # 1. The script refuses to run without the simulator pin (exit 2).
    n=0; env -u TEST_BATCHED_SIM_UDID bash "$me" ResectaApp >/dev/null 2>&1 || n=$?
    if [ "$n" -eq 2 ]; then echo "self-test: refuses without TEST_BATCHED_SIM_UDID (exit 2) OK"
    else echo "self-test: expected exit 2 without TEST_BATCHED_SIM_UDID, got $n" >&2; fails=1; fi
    # 2. Recovery never touches other simulators or other runs' processes.
    #    (The patterns are assembled so this function's own text cannot match.)
    body="$(sed -n '/^recover_sim()/,/^}/p' "$me")"
    n=0
    for pat in "shutdown ""all" "pkill -9 ""-x" "killall"; do
        if $GREP -q -- "$pat" <<< "$body"; then
            echo "self-test: recover_sim contains '$pat'" >&2; n=1
        fi
    done
    pat="simctl ""shutdown ""all"
    if $GREP -q -- "$pat" "$me"; then echo "self-test: '$pat' present outside recover_sim" >&2; n=1; fi
    if [ "$n" -eq 0 ]; then echo "self-test: recovery scoped to its own process tree and \$SIM_UDID OK"; else fails=1; fi
    # 3. Both xcodebuild invocations carry the per-run DerivedData path.
    n="$($GREP -cE '^[[:space:]]*(if (.* )?! )?xcodebuild .*-derivedDataPath "\$DD"' "$me" || true)"
    if [ "$n" -eq 2 ]; then echo "self-test: -derivedDataPath on both xcodebuild calls OK"
    else echo "self-test: expected 2 xcodebuild calls with -derivedDataPath \"\$DD\", found $n" >&2; fails=1; fi
    # 4. The four wall-clock suites are report-only.
    for pat in ReDoSFuzzTests RegexSearchHardeningTests CoverageHistogramTests SearchDebounceCancelTests; do
        case " $NON_GATING " in *" $pat "*) ;; *) echo "self-test: $pat is not in NON_GATING" >&2; fails=1 ;; esac
    done
    [ "$fails" -eq 0 ] && echo "self-test: the four wall-clock suites are report-only OK"
    # 5. The suite enumerator reads `extension` blocks: a @Test inside a
    #    column-0 extension of a type is enumerated under that type; a type
    #    with a @Test in its body still is; an extension with no @Test is not.
    local tdir got
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    printf 'import Testing\nstruct ExtensionOnlyHost {}\n\nextension ExtensionOnlyHost {\n    @Test func inExtension() {}\n}\n' > "$tdir/ExtensionOnly.swift"
    printf 'import Testing\nstruct PlainType {\n    @Test func inBody() {}\n}\n\nextension PlainType {\n    func helper() {}\n}\n' > "$tdir/Plain.swift"
    printf 'import Testing\nstruct NoTests {}\n\nextension NoTests {\n    func helper() {}\n}\n' > "$tdir/NoTests.swift"
    got="$(enumerate_suites "$tdir" | tr '\n' ' ')"
    rm -rf "$tdir"
    if [ "$got" = "ExtensionOnlyHost PlainType " ]; then echo "self-test: enumerator reads extension blocks (ExtensionOnlyHost, PlainType; NoTests absent) OK"
    else echo "self-test: enumerator expected 'ExtensionOnlyHost PlainType', got '$got'" >&2; fails=1; fi
    # 6. The stall allowance and the recovery shape are read from the
    #    environment with the local defaults; the recovery boots the
    #    simulator again and waits for it; the erase is behind the knob.
    n=0
    $GREP -qE '^STALL_SECS="\$\{TEST_BATCHED_STALL_SECS:-180\}"' "$me" \
        || { echo "self-test: STALL_SECS is not read from TEST_BATCHED_STALL_SECS with the default 180" >&2; n=1; }
    $GREP -qE '^RECOVERY="\$\{TEST_BATCHED_RECOVERY:-reboot\}"' "$me" \
        || { echo "self-test: RECOVERY is not read from TEST_BATCHED_RECOVERY with the default reboot" >&2; n=1; }
    body="$(sed -n '/^recover_sim()/,/^}/p' "$me")"
    $GREP -q 'xcrun simctl boot "\$SIM_UDID"' <<< "$body" \
        || { echo "self-test: recover_sim does not boot the simulator again" >&2; n=1; }
    $GREP -q 'simctl bootstatus "\$SIM_UDID" -b' <<< "$body" \
        || { echo "self-test: recover_sim does not wait for the simulator to boot" >&2; n=1; }
    got="$($GREP -B1 'simctl erase "\$SIM_UDID"' <<< "$body" || true)"
    $GREP -q '"\$RECOVERY" = "erase"' <<< "$got" \
        || { echo "self-test: the erase in recover_sim is not behind TEST_BATCHED_RECOVERY=erase" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: stall allowance + recovery shape from the environment; recovery boots and waits; erase opt-in OK"; else fails=1; fi
    # 7. The runtime exclusion list is read from the environment, applied
    #    before batching, and every VERDICT line carries `excluded=`.
    n=0
    $GREP -qE '^EXCLUDE="\$\{TEST_BATCHED_EXCLUDE:-\}"' "$me" \
        || { echo "self-test: EXCLUDE is not read from TEST_BATCHED_EXCLUDE" >&2; n=1; }
    $GREP -q 'if in_list "\$s" "\$EXCLUDE"; then EXCLUDED+=("\$s")' "$me" \
        || { echo "self-test: the exclusion is not applied before batching" >&2; n=1; }
    [ "$($GREP -c 'VERDICT: .* excluded=\${#EXCLUDED\[@\]}' "$me")" -eq 2 ] \
        || { echo "self-test: a VERDICT line does not carry excluded=" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: runtime exclusion list from the environment, applied before batching, named in the verdict OK"; else fails=1; fi
    # 8. The verdict file is written right before the build-failure exit and
    #    each verdict exit (in that order: BUILD-FAILED, FAIL, INCOMPLETE,
    #    PASS), and a dry call writes every field, the nonce and the summary.
    n=0
    got="$(awk '
        /^if .*! xcodebuild build-for-testing/ || /^if \[ -n "\$OFFENDERS" \]/ { on = 1 }
        on && $1 == "exit" { printf "%s>%s ", prev, $2 }
        on && NF { prev = ($1 == "write_verdict") ? $2 : "-" }
        /echo "build ok"; fi$/ { on = 0 }' "$me")"
    [ "$got" = "BUILD-FAILED>1 FAIL>1 INCOMPLETE>2 PASS>0 " ] \
        || { echo "self-test: write_verdict does not precede each verdict exit (got '$got')" >&2; n=1; }
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    mkdir -p "$tdir/run" "$tdir/copy"
    got="$(cd "$(dirname "$me")/.." && EXCLUDED=() && SCHEME=ResectaApp RUN_DIR="$tdir/run" DD="$tdir/dd" \
        SIM_UDID=SELF-TEST START_HEAD=0 START_TREE=0 START_CLEAN=true STARTED=0 \
        TOT_TESTS=3 TOT_SUITES=1 TOT_FAILED=0 TOT_KNOWN=0 WEDGED=0 \
        TEST_BATCHED_VERDICT_DIR="$tdir/copy" write_verdict PASS "totals: dry" "VERDICT: dry" 2>&1)"
    python3 - "$tdir" <<'PYEOF' || { echo "self-test: the dry verdict file is incomplete (writer said: $got)" >&2; n=1; }
import json, os, sys
t = sys.argv[1]
d = json.load(open(os.path.join(t, "run", "verdict.json")))
need = ("source scheme verdict head head_end tree tracked_clean_start tracked_clean_end engine_tree "
        "counts sim xcode_build dd run_dir nonce summary_lines started ended").split()
missing = [k for k in need if k not in d]
missing += ["sim." + k for k in ("udid", "runtime_version", "runtime_build") if k not in d.get("sim", {})]
missing += ["counts." + k for k in ("tests", "suites", "failed", "known_issues", "wedged", "excluded", "launch_retried")
            if k not in d.get("counts", {})]
assert not missing, missing
assert d["source"] == "test-batched.sh" and d["verdict"] == "PASS" and d["counts"]["tests"] == 3
assert open(os.path.join(t, "run", "nonce")).read().strip() == d["nonce"] != ""
assert open(os.path.join(t, "run", "summary.txt")).read().splitlines() == d["summary_lines"] == ["totals: dry", "VERDICT: dry"]
assert open(os.path.join(t, "copy", "run", "verdict.json")).read() == open(os.path.join(t, "run", "verdict.json")).read()
PYEOF
    rm -rf "$tdir"
    if [ "$n" -eq 0 ]; then echo "self-test: write_verdict precedes the build-failure and verdict exits; a dry call writes every field OK"; else fails=1; fi
    # 9. A launch hang (the watchdog fires before any suite or test-run start
    #    line) runs once more after the recovery and is listed launch-retried,
    #    not wedged; a second launch hang is a wedge; an invocation that
    #    started a test and then hung is a wedge with no retry. Driven through
    #    run_invocation with a stub xcodebuild (the Nth call plays the Nth
    #    word of the plan) and a stub xcrun on PATH; nothing real is launched.
    n=0
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    mkdir -p "$tdir/bin"
    cat > "$tdir/bin/xcodebuild" <<'STUB'
#!/bin/bash
n=$(( $(cat "$TB_STUB_DIR/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$TB_STUB_DIR/calls"
xc=""; while [ $# -gt 0 ]; do [ "$1" = "-resultBundlePath" ] && xc="$2"; shift; done
set -- $TB_STUB_PLAN; shift $((n - 1)); what="${1:-pass}"
echo "Writing result bundle at path:"
case "$what" in
    hang) exec sleep 600 ;;
    midhang) echo "Test Suite 'Selected tests' started at now."; echo "◇ Test run started."; exec sleep 600 ;;
    *) echo "Test Suite 'Selected tests' started at now."; echo "◇ Test run started."; mkdir -p "$xc"; exit 0 ;;
esac
STUB
    printf '#!/bin/bash\nexit 0\n' > "$tdir/bin/xcrun"
    chmod +x "$tdir/bin/xcodebuild" "$tdir/bin/xcrun"
    tb_case() { # plan → "state retry wedged calls" of one invocation
        rm -rf "$tdir/run" "$tdir/calls"; mkdir -p "$tdir/run"
        PATH="$tdir/bin:$PATH" TB_STUB_DIR="$tdir" TB_STUB_PLAN="$1" bash -c '
            eval "$(sed -n -e "/^descendants()/,/^}/p" -e "/^recover_sim()/,/^}/p" -e "/^run_invocation()/,/^}/p" "$1")"
            eval "$(/usr/bin/grep -E "^LAUNCH_MARKER=" "$1")"
            GREP=/usr/bin/grep; SCHEME=S; XCB_SCHEME=S; DEST=id=SELF-TEST; DD="$2/dd"; TEST_TARGET=T; RUN_DIR="$2/run"
            LOG_CAP_BYTES=100000; TIMEOUT_MINS=15; STALL_SECS=2; POLL_SECS=1; BOOT_WAIT_SECS=5; RECOVERY=reboot
            SIM_UDID=SELF-TEST; WEDGED=0; FAILURES_FILE="$2/run/failures.txt"; : > "$FAILURES_FILE"
            R_LABEL=(); R_NSUITES=(); R_TESTS=(); R_PASSED=(); R_FAILED=(); R_SKIPPED=()
            R_KNOWN=(); R_STATE=(); R_SECS=(); R_XCRESULT=(); R_MODE=(); R_RETRY=()
            parse_xcresult() { echo "COUNTS 1 1 0 0 0"; }
            run_invocation b1 gating SuiteA >/dev/null 2>&1
            echo "${R_STATE[0]} ${R_RETRY[0]:-none} $WEDGED $(cat "$2/calls")"
        ' _ "$me" "$tdir"
    }
    got="$(tb_case "hang pass")"
    [ "$got" = "completed launch-retried 0 2" ] || { echo "self-test: a launch hang then a pass expected 'completed launch-retried 0 2', got '$got'" >&2; n=1; }
    got="$(tb_case "hang hang")"
    [ "$got" = "wedged launch-retried 1 2" ] || { echo "self-test: two launch hangs expected 'wedged launch-retried 1 2', got '$got'" >&2; n=1; }
    got="$(tb_case "midhang pass")"
    [ "$got" = "wedged none 1 1" ] || { echo "self-test: a hang after a test started expected 'wedged none 1 1', got '$got'" >&2; n=1; }
    rm -rf "$tdir"
    if [ "$n" -eq 0 ]; then echo "self-test: a launch hang is retried once (launch-retried, not a wedge); a second launch hang and a mid-run hang are wedges OK"; else fails=1; fi
    # 10. Every alone-gating suite is on its scheme's perf-alone list and off
    #     the exclusion list, and the alone loop runs it gating.
    n=0
    for pat in $ALONE_GATING_RedactionEngine; do
        case " $PERF_ALONE_RedactionEngine " in *" $pat "*) ;; *) echo "self-test: $pat is alone-gating but not perf-alone" >&2; n=1 ;; esac
        case " $NON_GATING " in *" $pat "*) echo "self-test: $pat is alone-gating and in NON_GATING" >&2; n=1 ;; esac
    done
    for pat in $ALONE_GATING_ResectaApp; do
        case " $PERF_ALONE_ResectaApp " in *" $pat "*) ;; *) echo "self-test: $pat is alone-gating but not perf-alone" >&2; n=1 ;; esac
        case " $NON_GATING " in *" $pat "*) echo "self-test: $pat is alone-gating and in NON_GATING" >&2; n=1 ;; esac
    done
    got="$($GREP -A2 'if in_list "\$s" "\$ALONE_GATING"; then' "$me" || true)"
    $GREP -q 'run_invocation "alone-\$s" "gating" "\$q"' <<< "$got" \
        || { echo "self-test: the alone loop does not run an alone-gating suite gating" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: alone-gating suites are perf-alone, off the exclusion list, and run gating OK"; else fails=1; fi
    # 11. The page-parallel rasterization correctness tests gate: the
    #     page-order suite and the schedule suite are alone-gating, and only
    #     the timing suite is report-only. Each name is a suite the
    #     enumerator finds, so a rename cannot drop a suite out of the gate.
    n=0
    local app_suites
    app_suites="$(enumerate_suites "$(cd "$(dirname "$me")/.." && pwd)/Tests/ResectaAppTests")"
    for pat in PageParallelRasterizationTests PageParallelRasterizationScheduleTests PageParallelRasterizationTimingTests; do
        $GREP -qx -- "$pat" <<< "$app_suites" || { echo "self-test: $pat is not an enumerated app suite" >&2; n=1; }
    done
    for pat in PageParallelRasterizationTests PageParallelRasterizationScheduleTests; do
        case " $ALONE_GATING_ResectaApp " in *" $pat "*) ;; *) echo "self-test: $pat is not alone-gating" >&2; n=1 ;; esac
    done
    case " $NON_GATING " in *" PageParallelRasterizationTimingTests "*) ;; *) echo "self-test: PageParallelRasterizationTimingTests is not report-only" >&2; n=1 ;; esac
    if [ "$n" -eq 0 ]; then echo "self-test: the rasterization correctness suites gate and only its timing suite is report-only OK"; else fails=1; fi
    # 12. A scheme that tests two targets lists each suite under its own
    #     target: a suite planted in the core's folder is listed with the core
    #     target, one in the engine's folder with the engine target; with the
    #     core's folder absent the engine's suites alone are listed; and a
    #     `Target/Suite` reaches xcodebuild as `-only-testing:Target/Suite`.
    n=0
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    mkdir -p "$tdir/eng" "$tdir/core"
    printf 'import Testing\nstruct EngineSide {\n    @Test func a() {}\n}\n' > "$tdir/eng/E.swift"
    printf 'import Testing\nstruct CoreSide {\n    @Test func b() {}\n}\n' > "$tdir/core/C.swift"
    got="$(enumerate_targets "EngT=$tdir/eng" "CoreT=$tdir/core" | tr '\n' ' ')"
    [ "$got" = "EngT/EngineSide CoreT/CoreSide " ] \
        || { echo "self-test: two targets expected 'EngT/EngineSide CoreT/CoreSide', got '$got'" >&2; n=1; }
    got="$(enumerate_targets "EngT=$tdir/eng" "CoreT=$tdir/absent" | tr '\n' ' ')"
    [ "$got" = "EngT/EngineSide " ] \
        || { echo "self-test: an absent core folder expected 'EngT/EngineSide', got '$got'" >&2; n=1; }
    unlink "$tdir/eng/E.swift"; unlink "$tdir/core/C.swift"; rmdir "$tdir/eng" "$tdir/core" "$tdir"
    body="$(sed -n '/^run_invocation()/,/^}/p' "$me")"
    $GREP -q 'args+=("-only-testing:\$s")' <<< "$body" \
        || { echo "self-test: run_invocation does not pass a Target/Suite through as it is" >&2; n=1; }
    $GREP -q '^        TEST_TARGETS="\$TEST_TARGET=\$TEST_SRC RedactionCoreTests=Packages/RedactionEngine/Tests/RedactionCoreTests"$' "$me" \
        || { echo "self-test: the engine scheme does not list the core's test target" >&2; n=1; }
    $GREP -q '^TEST_TARGETS="\${TEST_TARGETS:-\$TEST_TARGET=\$TEST_SRC}"$' "$me" \
        || { echo "self-test: a scheme with no pair of its own does not default to its one target" >&2; n=1; }
    got="$($GREP -A1 '^TEST_TARGETS=""   # set by the scheme below, never read from the environment$' "$me" || true)"
    $GREP -qx 'case "\$SCHEME" in' <<< "$got" \
        || { echo "self-test: the scheme's targets are not cleared right before the scheme case (read from the environment)" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: each target's suites are listed under that target, an absent core folder is left out, and Target/Suite is addressed as it is OK"; else fails=1; fi
    # 13. The UI-test mode: refuses without the simulator pin like the
    #     others; runs the UI-test target through the app scheme, one suite
    #     per invocation whatever --batch-size says; both xcodebuild calls
    #     name the scheme variable the mode sets; the enumerator finds the
    #     UI suites (XCTestCase subclasses), DocumentLinkUITests among them.
    n=0
    local rc=0
    env -u TEST_BATCHED_SIM_UDID bash "$me" ResectaAppUI >/dev/null 2>&1 || rc=$?
    [ "$rc" -eq 2 ] || { echo "self-test: ResectaAppUI expected exit 2 without TEST_BATCHED_SIM_UDID, got $rc" >&2; n=1; }
    body="$(sed -n '/^    ResectaAppUI)$/,/;;/p' "$me")"
    for pat in 'XCB_SCHEME="ResectaApp"' 'TEST_TARGET="ResectaAppUITests"' 'TEST_SRC="Tests/ResectaAppUITests"'; do
        $GREP -qF -- "$pat" <<< "$body" || { echo "self-test: the ResectaAppUI mode does not set $pat" >&2; n=1; }
    done
    $GREP -qx '\[ "\$SCHEME" = "ResectaAppUI" \] && BATCH_SIZE=1' "$me" \
        || { echo "self-test: the ResectaAppUI mode does not fix the batch size at 1 after the options" >&2; n=1; }
    [ "$($GREP -cE '^[[:space:]]*(if .*! xcodebuild build-for-testing |RUN_FROM=\()-scheme "\$XCB_SCHEME"' "$me")" -eq 2 ] \
        && [ "$($GREP -cE '^[[:space:]]*xcodebuild test-without-building "\$\{RUN_FROM\[@\]\}" ' "$me")" -eq 1 ] \
        || { echo "self-test: an xcodebuild call does not take -scheme \"\$XCB_SCHEME\"" >&2; n=1; }
    local ui_suites
    ui_suites="$(enumerate_suites "$(cd "$(dirname "$me")/.." && pwd)/Tests/ResectaAppUITests")"
    $GREP -qx DocumentLinkUITests <<< "$ui_suites" \
        || { echo "self-test: the enumerator does not find DocumentLinkUITests in the UI-test tree" >&2; n=1; }
    # Counted: the enumerator's UI suites are exactly the XCTestCase classes
    # the tree declares, counted here by a pattern of their own.
    local ui_declared ui_found
    ui_declared="$($GREP -rhE '^[[:space:]]*(nonisolated[[:space:]]+)?(final[[:space:]]+)?class[[:space:]]+[A-Za-z0-9_]+[[:space:]]*:[^{]*XCTestCase' \
        "$(cd "$(dirname "$me")/.." && pwd)/Tests/ResectaAppUITests" | $GREP -c .)"
    ui_found="$(printf '%s\n' "$ui_suites" | $GREP -c .)"
    [ "$ui_found" -gt 0 ] && [ "$ui_found" -eq "$ui_declared" ] \
        || { echo "self-test: the enumerator lists $ui_found UI suites; the tree declares $ui_declared XCTestCase classes" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: ResectaAppUI runs the UI-test target serially (one suite per invocation, $ui_found suites, as many as the tree declares) through the app scheme OK"; else fails=1; fi
    # 14. A run that verified nothing never reads PASS: an invocation that
    #     completed with no result bundle (unread), a gating one that ran no
    #     test (empty) and a run with no invocation at all each read
    #     INCOMPLETE, exit 2; a good invocation beside an unread one is still
    #     INCOMPLETE, with the good one's tests counted; two good ones PASS.
    #     Driven through run_invocation and the summary with a stub xcodebuild
    #     (the Nth call plays the Nth word: pass3, pass0 or nobundle) and the
    #     result read stubbed to match; nothing real is launched.
    n=0
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    mkdir -p "$tdir/bin"
    cat > "$tdir/bin/xcodebuild" <<'STUB'
#!/bin/bash
n=$(( $(cat "$TB_STUB_DIR/calls" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$TB_STUB_DIR/calls"
xc=""; while [ $# -gt 0 ]; do [ "$1" = "-resultBundlePath" ] && xc="$2"; shift; done
set -- $TB_STUB_PLAN; shift $((n - 1))
echo "Test Suite 'Selected tests' started at now."; echo "◇ Test run started."
[ "${1:-pass3}" = "nobundle" ] || mkdir -p "$xc"
exit 0
STUB
    printf '#!/bin/bash\nexit 0\n' > "$tdir/bin/xcrun"
    chmod +x "$tdir/bin/xcodebuild" "$tdir/bin/xcrun"
    tb_verdict() { # plan → "verdict rc unread=N empty=N tests=N" of a whole dry run
        rm -rf "$tdir/run" "$tdir/calls"; mkdir -p "$tdir/run"
        PATH="$tdir/bin:$PATH" TB_STUB_DIR="$tdir" TB_STUB_PLAN="$1" bash -c '
            eval "$(sed -n -e "/^descendants()/,/^}/p" -e "/^recover_sim()/,/^}/p" -e "/^run_invocation()/,/^}/p" -e "/^in_list()/,/^}/p" "$1")"
            eval "$(/usr/bin/grep -E "^(LAUNCH_MARKER|NON_GATING)=" "$1")"
            GREP=/usr/bin/grep; SCHEME=S; XCB_SCHEME=S; DEST=id=SELF-TEST; DD="$2/dd"; TEST_TARGET=T; RUN_DIR="$2/run"
            LOG_CAP_BYTES=100000; TIMEOUT_MINS=15; STALL_SECS=30; POLL_SECS=1; BOOT_WAIT_SECS=5; RECOVERY=reboot
            SIM_UDID=SELF-TEST; WEDGED=0; UNREAD=0; EMPTY=0; EXCLUDED=(); FAILURES_FILE="$2/run/failures.txt"; : > "$FAILURES_FILE"
            R_LABEL=(); R_NSUITES=(); R_TESTS=(); R_PASSED=(); R_FAILED=(); R_SKIPPED=()
            R_KNOWN=(); R_STATE=(); R_SECS=(); R_XCRESULT=(); R_MODE=(); R_RETRY=()
            parse_xcresult() { set -- $TB_STUB_PLAN; shift $(( $(cat "$TB_STUB_DIR/calls") - 1 )); if [ "$1" = pass0 ]; then echo "COUNTS 0 0 0 0 0"; else echo "COUNTS 3 3 0 0 0"; fi; }
            write_verdict() { :; }
            k=1; for w in $TB_STUB_PLAN; do run_invocation "b$k" gating "Suite$k" >/dev/null 2>&1; k=$((k + 1)); done
            ( eval "$(sed -n "/^# ── Summary/,\$p" "$1")" ) > "$2/summary.out" 2>&1; rc=$?
            v="$(/usr/bin/grep -E "^VERDICT: " "$2/summary.out" | tail -1)"
            set -- $v; printf "%s %s" "${2:-none}" "$rc"
            for k in unread empty tests; do printf " %s" "$(printf "%s\n" "$v" | /usr/bin/grep -oE " $k=[0-9-]+" | tr -d " ")"; done
        ' _ "$me" "$tdir"
    }
    for x in "nobundle|INCOMPLETE 2 unread=1 empty=0 tests=0" "pass0|INCOMPLETE 2 unread=0 empty=1 tests=0" \
             "|INCOMPLETE 2 unread=0 empty=0 tests=0" "pass3 nobundle|INCOMPLETE 2 unread=1 empty=0 tests=3" \
             "pass3 pass3|PASS 0   tests=6"; do
        got="$(tb_verdict "${x%%|*}")"
        [ "$got" = "${x#*|}" ] || { echo "self-test: a dry run of '${x%%|*}' expected '${x#*|}', got '$got'" >&2; n=1; }
    done
    rm -rf "$tdir"
    if [ "$n" -eq 0 ]; then echo "self-test: a run with an unread or empty invocation, or no test at all, reads INCOMPLETE (exit 2), never PASS; two good invocations PASS OK"; else fails=1; fi
    # 16. The pre-flight refuses a test run already on this simulator and
    #     lets a compile in another checkout that names it as destination through.
    n=0
    [ "$($GREP -c 'ps -Ao pid=,args= | test_offenders "\$SIM_UDID"' "$me")" -eq 1 ] \
        || { echo "self-test: the pre-flight does not read the process list through test_offenders" >&2; n=1; }
    $GREP -qE '^stale="\$\(pgrep -f' "$me" && { echo "self-test: the pre-flight still matches every xcodebuild by pattern" >&2; n=1; }
    got="$(test_offenders SIMB-1 <<'PS' | tr '\n' ' '
101 /Applications/Xcode-26.6.app/Contents/Developer/usr/bin/xcodebuild build-for-testing -scheme ResectaApp -destination id=SIMB-1 -derivedDataPath /x/dd -quiet
102 xcodebuild test-without-building -xctestrun /x/a.xctestrun -destination id=SIMB-1 -only-testing:ResectaAppTests/A
103 /usr/bin/xcodebuild test -scheme RedactionEngine -destination platform=iOS Simulator,id=SIMB-1
104 xcodebuild test-without-building -xctestrun /x/a.xctestrun -destination id=OTHER-2
105 xcodebuild build -scheme ResectaApp -destination id=SIMB-1
106 bash Scripts/test-batched.sh ResectaApp test id=SIMB-1
107 xcodebuild test-without-building -destination id=SIMB-10
PS
)"
    [ "$got" = "102 103 " ] || { echo "self-test: test_offenders read '$got', not '102 103 '" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: the pre-flight refuses a test or test-without-building already on this simulator and passes over a compile that names it OK"; else fails=1; fi
    # 17. Finished products: with none named the invocations take the scheme;
    #     named and built from this commit they are what runs, and the build
    #     step is behind the same setting; a missing file, a missing note of
    #     the commit and another commit's products are each refused.
    n=0
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    : > "$tdir/T.xctestrun"
    tb_from() { # products, this checkout's commit → what the invocations run from, or "refused"
        PRODUCTS="$1" START_HEAD="$2" XCB_SCHEME=S bash -c '
            eval "$(sed -n "/^RUN_FROM=(-scheme/,/^fi\$/p" "$1")"; echo "${RUN_FROM[*]}"' _ "$me" 2>/dev/null || echo refused
    }
    got="$(tb_from "" c1)"
    [ "$got" = "-scheme S" ] || { echo "self-test: no products named expected '-scheme S', got '$got'" >&2; n=1; }
    got="$(tb_from "$tdir/T.xctestrun" c1)"
    [ "$got" = "refused" ] || { echo "self-test: products of an unnamed commit were not refused (got '$got')" >&2; n=1; }
    echo c1 > "$tdir/built-from.txt"
    got="$(tb_from "$tdir/T.xctestrun" c1)"
    [ "$got" = "-xctestrun $tdir/T.xctestrun" ] || { echo "self-test: products of this commit expected '-xctestrun', got '$got'" >&2; n=1; }
    got="$(tb_from "$tdir/T.xctestrun" c2)"
    [ "$got" = "refused" ] || { echo "self-test: another commit's products were not refused (got '$got')" >&2; n=1; }
    got="$(tb_from "$tdir/absent.xctestrun" c1)"
    [ "$got" = "refused" ] || { echo "self-test: a missing products file was not refused (got '$got')" >&2; n=1; }
    rm -rf "$tdir"
    $GREP -q '^if \[ -z "\$PRODUCTS" \] && ! xcodebuild build-for-testing ' "$me" \
        || { echo "self-test: the build step is not behind TEST_BATCHED_PRODUCTS" >&2; n=1; }
    #     Such a run's verdict carries a scheme name of its own, alone and
    #     beside named suites; a run with neither setting carries the scheme.
    for x in "||S" "P||S (finished products)" "|A|S (named suites)" "P|A|S (finished products, named suites)"; do
        got="${x#*|}"
        got="$(PRODUCTS="${x%%|*}" ONLY="${got%%|*}" SCHEME=S bash -c '
            eval "$(sed -n "/^verdict_scheme()/,/^}/p" "$1")"; verdict_scheme' _ "$me" 2>/dev/null || echo failed)"
        [ "$got" = "${x##*|}" ] || { echo "self-test: products and named suites '${x%|*}' expected the scheme name '${x##*|}', got '$got'" >&2; n=1; }
    done
    if [ "$n" -eq 0 ]; then echo "self-test: finished products run only when built from this very commit, nothing is built then, and the verdict does not stand for the scheme OK"; else fails=1; fi
    # 18. Named suites: a bare name and a Target/Suite each keep their suite
    #     and no other; a name no suite has is refused; such a run's verdict
    #     carries a scheme name of its own, which the pre-push hook does not
    #     take for the whole scheme.
    n=0
    tdir="$(mktemp -d "${TMPDIR:-/tmp}/test-batched-selftest.XXXXXX")"
    tb_only() { # names → the suites kept, or "refused"
        printf 'T/Alpha\nT/AlphaBeta\nC/Gamma\n' > "$tdir/s"
        bash -c 'GREP=/usr/bin/grep; eval "$(sed -n "/^only_named()/,/^}/p" "$1")"; only_named "$2" $3' _ "$me" "$tdir/s" "$1" 2>/dev/null \
            && tr '\n' ' ' < "$tdir/s" || echo refused
    }
    for x in "Alpha|T/Alpha " "C/Gamma Alpha|C/Gamma T/Alpha " "Alph|refused" "Alpha Delta|refused" "T/Gamma|refused" "  |refused"; do
        got="$(tb_only "${x%%|*}")"
        [ "$got" = "${x#*|}" ] || { echo "self-test: named suites '${x%%|*}' expected '${x#*|}', got '$got'" >&2; n=1; }
    done
    rm -rf "$tdir"
    $GREP -qx 'VERDICT_SCHEME="\$(verdict_scheme)"' "$me" && [ "$($GREP -c '^    VERDICT_LINE="VERDICT: [A-Z]* scheme=\${VERDICT_SCHEME:-\$SCHEME} ' "$me")" -eq 3 ] \
        && $GREP -q '^    TBV_SCHEME="\${VERDICT_SCHEME:-\${SCHEME:-}}" ' "$me" \
        || { echo "self-test: the verdict does not carry the scheme name verdict_scheme gives" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: named suites run alone, an unknown name is refused, and the verdict does not stand for the scheme OK"; else fails=1; fi
    # 19. The diagnostics setting: read from the environment, empty by
    #     default, and then no option reaches xcodebuild; any word but the two
    #     is refused.
    n=0
    $GREP -qE '^DIAGNOSTICS="\$\{TEST_BATCHED_DIAGNOSTICS:-\}"' "$me" \
        && [ "$($GREP -cE '^ +-resultBundlePath "\$xc" \$\{DIAGNOSTICS:\+-collect-test-diagnostics "\$DIAGNOSTICS"\} ' "$me")" -eq 1 ] \
        || { echo "self-test: the test invocation does not carry the diagnostics setting" >&2; n=1; }
    for x in "|" "never|[-collect-test-diagnostics][never]"; do
        got="$(DIAGNOSTICS="${x%%|*}" bash -c 'set -eu; for a in ${DIAGNOSTICS:+-collect-test-diagnostics "$DIAGNOSTICS"}; do printf "[%s]" "$a"; done')"
        [ "$got" = "${x#*|}" ] || { echo "self-test: diagnostics '${x%%|*}' expected '${x#*|}', got '$got'" >&2; n=1; }
    done
    got=0; TEST_BATCHED_DIAGNOSTICS=always bash "$me" ResectaApp >/dev/null 2>&1 || got=$?
    [ "$got" -eq 64 ] || { echo "self-test: an unknown diagnostics word expected exit 64, got $got" >&2; n=1; }
    if [ "$n" -eq 0 ]; then echo "self-test: diagnostics after a red are as built unless set, and only never or on-failure is taken OK"; else fails=1; fi
    [ "$fails" -eq 0 ] && { echo "self-test: PASS"; exit 0; }
    echo "self-test: FAIL" >&2; exit 1
}

[ $# -ge 1 ] || usage
[ "$1" = "--self-test" ] && self_test
case "$RECOVERY" in reboot|erase) ;; *) echo "TEST_BATCHED_RECOVERY must be reboot or erase (got $RECOVERY)" >&2; exit 64 ;; esac
case "$DIAGNOSTICS" in ''|never|on-failure) ;; *) echo "TEST_BATCHED_DIAGNOSTICS must be never or on-failure (got $DIAGNOSTICS)" >&2; exit 64 ;; esac
case "$STALL_SECS" in ''|*[!0-9]*) echo "TEST_BATCHED_STALL_SECS must be a whole number of seconds (got $STALL_SECS)" >&2; exit 64 ;; esac
SCHEME="$1"; shift
TEST_TARGETS=""   # set by the scheme below, never read from the environment
case "$SCHEME" in
    RedactionEngine)
        XCB_SCHEME="RedactionEngine"
        TEST_TARGET="RedactionEngineTests"
        TEST_SRC="Packages/RedactionEngine/Tests/RedactionEngineTests"
        TEST_TARGETS="$TEST_TARGET=$TEST_SRC RedactionCoreTests=Packages/RedactionEngine/Tests/RedactionCoreTests"
        PERF_ALONE="$PERF_ALONE_RedactionEngine"
        ALONE_GATING="$ALONE_GATING_RedactionEngine"
        SETTLE_SECS=0
        ;;
    ResectaApp)
        XCB_SCHEME="ResectaApp"
        TEST_TARGET="ResectaAppTests"
        TEST_SRC="Tests/ResectaAppTests"
        PERF_ALONE="$PERF_ALONE_ResectaApp"
        ALONE_GATING="$ALONE_GATING_ResectaApp"
        SETTLE_SECS=10   # app-host relaunch churn trips SBMainWorkspace without a settle
        ;;
    ResectaAppUI)
        XCB_SCHEME="ResectaApp"   # the UI-test target is in the app scheme
        TEST_TARGET="ResectaAppUITests"
        TEST_SRC="Tests/ResectaAppUITests"
        PERF_ALONE="$PERF_ALONE_ResectaAppUI"
        ALONE_GATING="$ALONE_GATING_ResectaAppUI"
        SETTLE_SECS=10   # each suite relaunches the app under test
        ;;
    *) echo "unknown scheme: $SCHEME (expected RedactionEngine, ResectaApp or ResectaAppUI)" >&2; usage ;;
esac
# A scheme that tests one target needs no pair of its own.
TEST_TARGETS="${TEST_TARGETS:-$TEST_TARGET=$TEST_SRC}"

while [ $# -gt 0 ]; do
    case "$1" in
        --batch-size)   BATCH_SIZE="$2"; shift 2 ;;
        --timeout-mins) TIMEOUT_MINS="$2"; shift 2 ;;
        *) echo "unknown option: $1" >&2; usage ;;
    esac
done
# The UI-test mode is serial by construction: one suite per invocation.
[ "$SCHEME" = "ResectaAppUI" ] && BATCH_SIZE=1

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$REPO_ROOT"
[ -d "$TEST_SRC" ] || { echo "missing test source dir: $TEST_SRC" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 is required (xcresult parsing + suite enumeration)" >&2; exit 1; }

# What the verdict file records as the run's starting point: the commit, its
# tree and whether tracked files are clean, read before the build does.
START_HEAD="$(git rev-parse -q --verify HEAD 2>/dev/null || true)"
START_TREE="$(git rev-parse -q --verify 'HEAD^{tree}' 2>/dev/null || true)"
START_CLEAN=false
[ -z "$(git status --porcelain --untracked-files=no 2>/dev/null || echo unreadable)" ] && START_CLEAN=true
STARTED="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

# The destination simulator is pinned by id, never resolved by name: with two
# runs on one machine a name match can land on — and the recovery below can
# erase — a simulator another run owns.
[ -n "${TEST_BATCHED_SIM_UDID:-}" ] || { echo "TEST_BATCHED_SIM_UDID required (no name resolution)" >&2; exit 2; }
SIM_UDID="$TEST_BATCHED_SIM_UDID"
xcrun simctl list devices -j | $GREP -q "\"$SIM_UDID\"" \
    || { echo "PRE-FLIGHT: no simulator with udid $SIM_UDID" >&2; exit 1; }
DEST="id=$SIM_UDID"
DD="${TEST_BATCHED_DD:-$REPO_ROOT/.dd}"

# Where the invocations take their tests from: the scheme built below, or
# finished products, which must be of this very commit.
RUN_FROM=(-scheme "$XCB_SCHEME")
if [ -n "$PRODUCTS" ]; then
    [ -f "$PRODUCTS" ] || { echo "PRE-FLIGHT: TEST_BATCHED_PRODUCTS names no file: $PRODUCTS" >&2; exit 1; }
    built_from="$(head -1 "$(dirname "$PRODUCTS")/built-from.txt" 2>/dev/null || true)"
    if [ -z "$built_from" ] || [ "$built_from" != "$START_HEAD" ]; then
        echo "PRE-FLIGHT: the products were built from '${built_from:-an unnamed commit}', this checkout is at '$START_HEAD'" >&2
        exit 1
    fi
    RUN_FROM=(-xctestrun "$PRODUCTS")
fi

STAMP="$(date +%Y%m%d-%H%M%S)"
RUN_DIR="/tmp/test-batched-${SCHEME}-${STAMP}"
mkdir -p "$RUN_DIR"
echo "run dir: $RUN_DIR"

# ── Pre-flight ────────────────────────────────────────────────────────────

# A test run still on this simulator (an xcodebuild test or
# test-without-building whose arguments carry its id) stalls every later run
# on it: refuse. A compile that names it as destination (another run's
# build-for-testing) never runs on it and is left alone, as are test runs
# aimed elsewhere.
stale="$(ps -Ao pid=,args= | test_offenders "$SIM_UDID" | tr '\n' ' ')"
if [ -n "$stale" ]; then
    echo "PRE-FLIGHT: xcodebuild test run(s) already on simulator $SIM_UDID: $stale" >&2
    echo "  (a stale run against this simulator stalls every later run on it — stop it first)" >&2
    exit 1
fi

LOAD1="$(sysctl -n vm.loadavg | awk '{print $2}')"
if [ "$(printf '%.0f' "$LOAD1")" -gt "$LOAD_WARN" ]; then
    echo "PRE-FLIGHT WARNING: 1-min load average is $LOAD1 (> $LOAD_WARN)." >&2
    echo "  Perf-budget suites are report-only, but batch wall time will inflate. Proceeding." >&2
fi

echo "simulator: $SIM_UDID (pinned via TEST_BATCHED_SIM_UDID)"

SUITES_FILE="$RUN_DIR/suites.txt"
enumerate_targets $TEST_TARGETS > "$SUITES_FILE"   # the pairs hold no spaces: split on purpose

TOTAL_SUITES="$(wc -l < "$SUITES_FILE" | tr -d ' ')"
[ "$TOTAL_SUITES" -gt 0 ] || { echo "suite enumeration produced nothing — check $TEST_SRC" >&2; exit 1; }
for pair in $TEST_TARGETS; do
    t="${pair%%=*}"
    n="$($GREP -c "^$t/" "$SUITES_FILE" || true)"
    echo "enumerated $n suites in $t"
done
echo "enumerated $TOTAL_SUITES suites in all"

in_list() { # word, space-separated list
    local w="$1" l="$2" x
    for x in $l; do [ "$x" = "$w" ] && return 0; done
    return 1
}

only_named() { # suites-file names... → keeps the named suites in the file; a name no suite has is refused
    local f="$1" x missing="" kept; shift
    [ $# -gt 0 ] || { echo "PRE-FLIGHT: TEST_BATCHED_ONLY is set and names no suite" >&2; return 1; }
    kept="$(for x in "$@"; do $GREP -xE "([^/]*/)?$x" "$f" || echo "?$x"; done | sort -u)"
    missing="$(printf '%s\n' "$kept" | sed -n 's/^?//p' | tr '\n' ' ')"
    [ -z "$missing" ] || { echo "PRE-FLIGHT: TEST_BATCHED_ONLY names no suite of this scheme: $missing" >&2; return 1; }
    printf '%s\n' "$kept" > "$f"
}
verdict_scheme() { # the scheme as the verdict names it: a run of finished products or of named suites never reads as the scheme's own
    local how="${PRODUCTS:+finished products}"
    [ -z "$ONLY" ] || how="${how:+$how, }named suites"
    echo "$SCHEME${how:+ ($how)}"
}
VERDICT_SCHEME="$(verdict_scheme)"
if [ -n "$ONLY" ]; then
    only_named "$SUITES_FILE" $ONLY || exit 1     # the names hold no spaces: split on purpose
    echo "named suites only (TEST_BATCHED_ONLY): $(tr '\n' ' ' < "$SUITES_FILE")"
fi

BATCHABLE=()
ALONE=()
EXCLUDED=()
while IFS= read -r q; do   # q = Target/Suite; the lists below name bare suites
    s="${q#*/}"
    if in_list "$s" "$EXCLUDE"; then EXCLUDED+=("$s")
    elif in_list "$s" "$PERF_ALONE"; then ALONE+=("$q"); else BATCHABLE+=("$q"); fi
done < "$SUITES_FILE"
echo "batchable: ${#BATCHABLE[@]}   perf-alone: ${#ALONE[@]}   excluded on this runtime: ${#EXCLUDED[@]}"
[ "${#EXCLUDED[@]}" -gt 0 ] && echo "excluded (TEST_BATCHED_EXCLUDE; not run here, not verified here): ${EXCLUDED[*]}"

# ── Build once ────────────────────────────────────────────────────────────

[ -n "$PRODUCTS" ] || echo "build-for-testing ($SCHEME) ..."
BUILD_LOG="$RUN_DIR/build.log"
if [ -z "$PRODUCTS" ] && ! xcodebuild build-for-testing -scheme "$XCB_SCHEME" -destination "$DEST" -derivedDataPath "$DD" \
        > "$BUILD_LOG" 2>&1; then
    echo "BUILD FAILED — tail of $BUILD_LOG:" >&2
    tail -40 "$BUILD_LOG" >&2
    write_verdict BUILD-FAILED "BUILD FAILED — tail of $BUILD_LOG:"
    exit 1
fi
if [ -n "$PRODUCTS" ]; then echo "finished products, nothing built here: $PRODUCTS"; else echo "build ok"; fi

# ── Batch execution with watchdog ─────────────────────────────────────────

descendants() { # pid — every process below it, deepest first
    local c
    for c in $(pgrep -P "$1" 2>/dev/null || true); do descendants "$c"; echo "$c"; done
}

recover_sim() { # xcodebuild-pid — this run's process tree and this run's simulator, nothing else
    local xcb="$1" tree t0 bp
    tree="$(descendants "$xcb")"
    echo "  recovery: killing this run's xcodebuild ($xcb) and its process tree, resetting simulator $SIM_UDID ($RECOVERY)" >&2
    kill -TERM "$xcb" 2>/dev/null || true
    sleep 5
    kill -KILL "$xcb" $tree 2>/dev/null || true   # the tree is a pid list, unquoted on purpose
    sleep 2
    xcrun simctl shutdown "$SIM_UDID" 2>/dev/null || true
    if [ "$RECOVERY" = "erase" ]; then
        xcrun simctl erase "$SIM_UDID" 2>/dev/null || true
    fi
    # Boot it again here and wait, so the next invocation starts on a booted
    # simulator instead of booting one silently under the watchdog.
    xcrun simctl boot "$SIM_UDID" 2>/dev/null || true
    t0=$SECONDS
    xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null 2>&1 &
    bp=$!
    while kill -0 "$bp" 2>/dev/null; do
        if [ $((SECONDS - t0)) -ge "$BOOT_WAIT_SECS" ]; then
            echo "  recovery: simulator $SIM_UDID did not report booted within ${BOOT_WAIT_SECS}s; continuing" >&2
            kill "$bp" 2>/dev/null || true
            break
        fi
        sleep 5
    done
    wait "$bp" 2>/dev/null || true
    echo "  recovery: simulator $SIM_UDID booted again ($((SECONDS - t0))s)" >&2
}

# Before the first batch: the simulator booted — `bootstatus -b` boots a shut
# down one and returns when its boot has finished, SpringBoard included —
# then a short idle, so batch 1 never launches its test host into a
# simulator still coming up. The recovery after a wedge boots and waits too.
settle_sim() {
    local t0=$SECONDS bp
    xcrun simctl bootstatus "$SIM_UDID" -b >/dev/null 2>&1 &
    bp=$!
    while kill -0 "$bp" 2>/dev/null; do
        if [ $((SECONDS - t0)) -ge "$BOOT_WAIT_SECS" ]; then
            echo "  settle: simulator $SIM_UDID did not report booted within ${BOOT_WAIT_SECS}s; continuing" >&2
            kill "$bp" 2>/dev/null || true
            break
        fi
        sleep 2
    done
    wait "$bp" 2>/dev/null || true
    [ "$BOOT_SETTLE_SECS" -gt 0 ] && sleep "$BOOT_SETTLE_SECS"
    echo "settle: simulator $SIM_UDID booted, ${BOOT_SETTLE_SECS}s idle before the first batch ($((SECONDS - t0))s)"
}

# Results accumulated as parallel indexed arrays (bash 3.2 — no assoc arrays).
R_LABEL=(); R_NSUITES=(); R_TESTS=(); R_PASSED=(); R_FAILED=(); R_SKIPPED=()
R_KNOWN=(); R_STATE=(); R_SECS=(); R_XCRESULT=(); R_MODE=(); R_RETRY=()
FAILURES_FILE="$RUN_DIR/failures.txt"; : > "$FAILURES_FILE"
WEDGED=0
UNREAD=0   # completed, but no result bundle or one that cannot be read
EMPTY=0    # a gating invocation that completed and ran no test

parse_xcresult() { # xcresult-path label mode(gating|report-only)
    local xc="$1" label="$2" mode="$3"
    xcrun xcresulttool get test-results summary --path "$xc" --compact 2>/dev/null \
        | LABEL="$label" MODE="$mode" python3 -c '
import json, os, sys
try:
    s = json.load(sys.stdin)
except Exception:
    print("COUNTS -1 -1 -1 -1 -1"); sys.exit(0)
print("COUNTS", s.get("totalTestCount", -1), s.get("passedTests", -1),
      s.get("failedTests", -1), s.get("skippedTests", -1),
      s.get("expectedFailures", -1))
for f in (s.get("testFailures") or []):
    ident = f.get("testIdentifierString") or f.get("testName") or "?"
    suite = ident.split("/")[0]
    print("FAIL", os.environ["LABEL"], os.environ["MODE"], suite, "::", ident)
'
}

run_invocation() { # label mode suite...
    local label="$1" mode="$2"; shift 2
    local nsuites=$#
    local args=() s
    for s in "$@"; do   # `Target/Suite` as enumerated; a bare suite is the scheme's own target's
        case "$s" in */*) args+=("-only-testing:$s") ;; *) args+=("-only-testing:$TEST_TARGET/$s") ;; esac
    done

    local attempt=1 state log xc start now retried=""
    while :; do
        local tag="$label"
        [ "$attempt" -gt 1 ] && tag="$label-r$attempt"
        local raw="$RUN_DIR/$tag.raw.log"
        log="$RUN_DIR/$tag.log"
        xc="$RUN_DIR/$tag.xcresult"
        state="completed"
        local lastsize size lastprogress
        start="$(date +%s)"
        xcodebuild test-without-building "${RUN_FROM[@]}" -destination "$DEST" -derivedDataPath "$DD" \
            -resultBundlePath "$xc" ${DIAGNOSTICS:+-collect-test-diagnostics "$DIAGNOSTICS"} "${args[@]}" > "$raw" 2>&1 &
        local pid=$!
        lastsize=0; lastprogress="$start"
        while kill -0 "$pid" 2>/dev/null; do
            sleep "$POLL_SECS"
            now="$(date +%s)"
            size="$(stat -f%z "$raw" 2>/dev/null || echo 0)"
            if [ "$size" != "$lastsize" ]; then lastsize="$size"; lastprogress="$now"; fi
            if [ $((now - start)) -gt $((TIMEOUT_MINS * 60)) ]; then
                echo "  WATCHDOG: $tag exceeded ${TIMEOUT_MINS}m — killing" >&2
                state="wedged"; break
            fi
            if [ $((now - lastprogress)) -gt "$STALL_SECS" ]; then
                echo "  WATCHDOG: $tag produced no output for ${STALL_SECS}s — killing" >&2
                state="wedged"; break
            fi
        done
        # The watchdog fired before any suite or test-run start line: the test
        # host never came up (a launch hang, handled below).
        if [ "$state" = "wedged" ] && ! $GREP -qE "$LAUNCH_MARKER" "$raw" 2>/dev/null; then
            state="launch-hang"
        fi
        if [ "$state" = "wedged" ] || [ "$state" = "launch-hang" ]; then
            recover_sim "$pid"
            wait "$pid" 2>/dev/null || true
            [ "$state" = "wedged" ] && WEDGED=$((WEDGED + 1))
        else
            wait "$pid" || true   # nonzero on test failure — counted via xcresult
        fi
        now="$(date +%s)"

        # Log hygiene: strip framework spam, bound size, drop the raw capture.
        { $GREP -v 'attributedStringScaled' "$raw" 2>/dev/null || true; } \
            | tail -c "$LOG_CAP_BYTES" > "$log" || true
        rm -f "$raw"

        # A launch hang is simulator infrastructure: no suite ran. Run it once
        # more on the same simulator, which the recovery just rebooted, and
        # list it as launch-retried; a second launch hang is a wedge.
        if [ "$state" = "launch-hang" ]; then
            if [ "$attempt" -eq 1 ]; then
                echo "  LAUNCH HANG (no test started — sim infra, no suite ran): retrying once" >&2
                retried="launch-retried"
                attempt=2
                continue
            fi
            state="wedged"
            WEDGED=$((WEDGED + 1))
        fi

        # A test-host install/launch refusal (SBMainWorkspace "Busy" /
        # "Application failed preflight checks") is simulator infrastructure,
        # not a test red — zero suites actually ran. Observed on back-to-back
        # ResectaApp host relaunches 2026-06-11. Retry once after a settle;
        # a second refusal marks the invocation incomplete (exit-2 class).
        if [ "$state" = "completed" ] \
                && $GREP -q 'Failed to install or launch the test runner' "$log"; then
            if [ "$attempt" -eq 1 ]; then
                echo "  LAUNCH FAILURE (test-host install/launch — sim infra, no suite ran): retrying once" >&2
                xcrun simctl shutdown "$SIM_UDID" 2>/dev/null || true
                sleep 10
                attempt=2
                continue
            fi
            state="launch-failed"
            WEDGED=$((WEDGED + 1))
        fi
        break
    done

    # Counts and failure detail only come from completed invocations — a
    # wedged/launch-failed batch verified nothing, and its xcresult carries
    # a synthetic failure entry that must not gate.
    local counts="-1 -1 -1 -1 -1"
    if [ "$state" = "completed" ] && { [ -d "$xc" ] || [ -f "$xc" ]; }; then
        local parsed
        parsed="$(parse_xcresult "$xc" "$label" "$mode" || true)"
        counts="$(printf '%s\n' "$parsed" | $GREP '^COUNTS' | head -1 | cut -d' ' -f2- || true)"
        [ -n "$counts" ] || counts="-1 -1 -1 -1 -1"
        printf '%s\n' "$parsed" | $GREP '^FAIL' >> "$FAILURES_FILE" || true
    fi
    set -- $counts
    # A completed invocation verified nothing when its counts could not be
    # read, or when a gating one ran no test: neither may pass as green.
    if [ "$state" = "completed" ] && [ "$1" = "-1" ]; then
        state="unread"; UNREAD=$((UNREAD + 1))
    elif [ "$state" = "completed" ] && [ "$1" = "0" ] && [ "$mode" = "gating" ]; then
        state="empty"; EMPTY=$((EMPTY + 1))
    fi
    R_LABEL+=("$label"); R_NSUITES+=("$nsuites"); R_TESTS+=("$1")
    R_PASSED+=("$2"); R_FAILED+=("$3"); R_SKIPPED+=("$4"); R_KNOWN+=("$5")
    R_STATE+=("$state"); R_SECS+=("$((now - start))")
    R_XCRESULT+=("$xc"); R_MODE+=("$mode"); R_RETRY+=("$retried")

    echo "  $label: state=$state tests=$1 passed=$2 failed=$3 skipped=$4 known-issues=$5 (${R_SECS[${#R_SECS[@]}-1]}s)${retried:+ $retried}"
    echo "  xcresult: $xc"
    if [ "$mode" = "report-only" ] && [ "$3" != "0" ] && [ "$3" != "-1" ]; then
        echo "  REPORT-ONLY red — never gates locally; read it by hand"
    fi
}

NBATCH=$(( (${#BATCHABLE[@]} + BATCH_SIZE - 1) / BATCH_SIZE ))
echo "running $NBATCH batches of <=$BATCH_SIZE suites, then ${#ALONE[@]} perf-alone suite(s)"
settle_sim

i=0
b=1
while [ "$i" -lt "${#BATCHABLE[@]}" ]; do
    chunk=("${BATCHABLE[@]:$i:$BATCH_SIZE}")
    echo "batch b$b/${NBATCH} (${#chunk[@]} suites):"
    run_invocation "b$b" "gating" "${chunk[@]}"
    i=$((i + BATCH_SIZE))
    b=$((b + 1))
    # Back-to-back test-host relaunches intermittently trip SBMainWorkspace
    # ("Application failed preflight checks") on the app scheme — give the
    # previous host instance a beat to tear down.
    [ "$SETTLE_SECS" -gt 0 ] && [ "$i" -lt "${#BATCHABLE[@]}" ] && sleep "$SETTLE_SECS"
done

if [ "${#ALONE[@]}" -gt 0 ]; then
    for q in "${ALONE[@]}"; do
        s="${q#*/}"
        [ "$SETTLE_SECS" -gt 0 ] && sleep "$SETTLE_SECS"
        if in_list "$s" "$ALONE_GATING"; then
            echo "perf-alone $s (completely alone, gating):"
            run_invocation "alone-$s" "gating" "$q"
        else
            echo "perf-alone $s (completely alone, report-only):"
            run_invocation "alone-$s" "report-only" "$q"
        fi
    done
fi

# ── Summary ───────────────────────────────────────────────────────────────

echo ""
echo "── summary ($SCHEME) ──────────────────────────────────────────────"
TOT_TESTS=0; TOT_FAILED=0; TOT_KNOWN=0; TOT_SUITES=0; WEDGED_LABELS=""; RETRIED_LABELS=""; LAUNCH_RETRIED=0
j=0
while [ "$j" -lt "${#R_LABEL[@]}" ]; do
    printf '%-32s %-12s suites=%-3s tests=%-5s failed=%-3s known=%-3s %ss\n' \
        "${R_LABEL[$j]}" "${R_STATE[$j]}[${R_MODE[$j]}]" "${R_NSUITES[$j]}" \
        "${R_TESTS[$j]}" "${R_FAILED[$j]}" "${R_KNOWN[$j]}" "${R_SECS[$j]}"
    if [ "${R_TESTS[$j]}" != "-1" ]; then
        TOT_TESTS=$((TOT_TESTS + R_TESTS[j]))
        TOT_KNOWN=$((TOT_KNOWN + R_KNOWN[j]))
        TOT_SUITES=$((TOT_SUITES + R_NSUITES[j]))
        [ "${R_FAILED[$j]}" != "-1" ] && TOT_FAILED=$((TOT_FAILED + R_FAILED[j]))
    fi
    [ "${R_STATE[$j]}" != "completed" ] && WEDGED_LABELS="$WEDGED_LABELS ${R_LABEL[$j]}(${R_STATE[$j]})"
    if [ -n "${R_RETRY[$j]}" ]; then
        RETRIED_LABELS="$RETRIED_LABELS ${R_LABEL[$j]}"; LAUNCH_RETRIED=$((LAUNCH_RETRIED + 1))
    fi
    j=$((j + 1))
done

# Gating offenders: failed suites from gating invocations, off the exclusion list.
OFFENDERS=""
EXCUSED=""
if [ -s "$FAILURES_FILE" ]; then
    while IFS= read -r line; do
        set -- $line               # FAIL label mode suite :: ident
        mode="$3"; suite="$4"
        if [ "$mode" = "gating" ] && ! in_list "$suite" "$NON_GATING"; then
            case " $OFFENDERS " in *" $suite "*) ;; *) OFFENDERS="$OFFENDERS $suite" ;; esac
        else
            case " $EXCUSED " in *" $suite "*) ;; *) EXCUSED="$EXCUSED $suite" ;; esac
        fi
    done < "$FAILURES_FILE"
fi

echo ""
TOTALS_LINE="totals: tests=$TOT_TESTS suites=$TOT_SUITES failed=$TOT_FAILED known-issues=$TOT_KNOWN wedged=$WEDGED excluded=${#EXCLUDED[@]}"
echo "$TOTALS_LINE"
[ "${#EXCLUDED[@]}" -gt 0 ] && echo "excluded on this runtime (not verified here; the pre-push hook runs them on a push that needs their scheme): ${EXCLUDED[*]}"
[ -n "$EXCUSED" ] && echo "non-gating reds (perf-alone or on the exclusion list — never gate locally):$EXCUSED"
[ -s "$FAILURES_FILE" ] && { echo "failure detail:"; sed 's/^/  /' "$FAILURES_FILE"; }
[ -n "$WEDGED_LABELS" ] && echo "incomplete invocations (suites NOT verified — re-run or salvage):$WEDGED_LABELS"
[ -n "$RETRIED_LABELS" ] && echo "launch-retried invocations (a launch hang, run once more after a reboot; not wedges):$RETRIED_LABELS"

if [ -n "$OFFENDERS" ]; then
    echo "OFFENDERS:$OFFENDERS"
    VERDICT_LINE="VERDICT: FAIL scheme=${VERDICT_SCHEME:-$SCHEME} tests=$TOT_TESTS suites=$TOT_SUITES gating-failures-in:$OFFENDERS"
    echo "$VERDICT_LINE"
    write_verdict FAIL "$TOTALS_LINE" "$VERDICT_LINE"
    exit 1
elif [ "$WEDGED" -gt 0 ] || [ "$UNREAD" -gt 0 ] || [ "$EMPTY" -gt 0 ] || [ "$TOT_TESTS" -eq 0 ]; then
    VERDICT_LINE="VERDICT: INCOMPLETE scheme=${VERDICT_SCHEME:-$SCHEME} tests=$TOT_TESTS suites=$TOT_SUITES wedged=$WEDGED unread=$UNREAD empty=$EMPTY excluded=${#EXCLUDED[@]} (no gating reds in completed batches)"
    echo "$VERDICT_LINE"
    write_verdict INCOMPLETE "$TOTALS_LINE" "$VERDICT_LINE"
    exit 2
else
    VERDICT_LINE="VERDICT: PASS scheme=${VERDICT_SCHEME:-$SCHEME} tests=$TOT_TESTS suites=$TOT_SUITES known-issues=$TOT_KNOWN gating-failures=0 excluded=${#EXCLUDED[@]}"
    echo "$VERDICT_LINE"
    write_verdict PASS "$TOTALS_LINE" "$VERDICT_LINE"
    exit 0
fi
