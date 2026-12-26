#!/usr/bin/env bash
# stored-faults.sh — judges stored faults (Mutants/<name>.patch), one after
# the other, on one simulator, from one checkout and one build folder.
#
# Usage:
#   TEST_BATCHED_SIM_UDID=<udid> Scripts/stored-faults.sh RedactionEngine|ResectaApp <output folder> <name>...
#   Scripts/stored-faults.sh --suites RedactionEngine|ResectaApp <name>...
#   Scripts/stored-faults.sh --self-test
#
# Every round is one run of Scripts/test-batched.sh over the suites that the
# patch's "Must go red" text names in this scheme, so the build, the watchdog
# and the counting are that runner's own:
#   1. the commit itself, with the suites of all the faults: it must be green,
#      or no fault is judged;
#   2. each fault: applied, built, run, taken out again; the tree must be clean
#      before the next one, or the job stops;
#   3. after every tenth fault, and after the last, the commit itself again with
#      the suites of the faults since the last such round. Only then do their
#      answers count: a round built on another's leftovers proves nothing.
# --suites prints what a name would run here, and what it names elsewhere.
#
# The answers, one line a fault in <output folder>/RESULTS.tsv, written anew
# after every round, so that a job cut off leaves what it had:
#   RED         at least one test of those suites failed, or stopped the test
#               app, and no run hung. Whether each test the patch names is red
#               is read from the logs.
#   GREEN       every suite ran to its end and none failed: nothing caught it.
#   NO-BUILD    the planted code does not compile.
#   HUNG        a run was ended by the watchdog, whatever else was red in it.
#   NO-ANSWER   the runner reached no count, or no failure is one of those suites'.
#   NOT-APPLIED the patch does not fit the commit.
#   NOT-HERE    it names no suite that runs in this scheme on this machine, or
#               it changes which files are built.
#   NOT-RUN     the time was up, or the job had to stop before it.
# Only RED and GREEN are answers about the tests. Each round's logs, its suite
# list and its verdict file lie in <output folder>/<name>/ (head, control-<n>).
#
# Environment, beside the runner's own (TEST_BATCHED_*):
#   STORED_FAULTS_MINS  no new fault is started when it might not end within
#                       this many minutes (default 0: no limit).
#
# Exit codes: 0 every fault is RED and counts; 1 a fault is GREEN and counts;
# 2 anything else (nothing green, but not every fault has an answer).
#
# Compatible with the stock macOS bash 3.2.
set -uo pipefail

MAX_FAULTS=30        # a job: about an hour on a hosted three-processor Mac
CONTROL_EVERY=10
ROUND_MINS=25        # the runner's ceiling for one invocation

usage() { sed -n '3,10p' "$0"; exit 64; }
die() { echo "stored-faults: $*" >&2; exit 2; }
clean() { [ -z "$(git status --porcelain)" ]; }

# What each patch names: "<name>|<suites that run here>|<named, and not run here>"
# a line, suites as Target/Suite, separated by spaces. Read from the commit.
named_suites() { # scheme name...
    EXCLUDE="${TEST_BATCHED_EXCLUDE:-}" python3 - "$@" <<'PYEOF'
import os, re, subprocess, sys
targets = {"RedactionEngine": ("RedactionEngineTests", "RedactionCoreTests"), "ResectaApp": ("ResectaAppTests",)}[sys.argv[1]]
left_out = set(os.environ["EXCLUDE"].split())
for name in sys.argv[2:]:
    text = subprocess.run(["git", "show", f"HEAD:Mutants/{name}.patch"], capture_output=True, text=True, errors="replace").stdout
    head = re.split(r"^(?:diff --git|--- a/)", text, maxsplit=1, flags=re.M)[0]
    must = re.search(r"^Must go red:(.*?)(?=^[A-Z][A-Za-z ]*:|^Apply |\Z)", head, re.M | re.S)
    pairs = list(dict.fromkeys(re.findall(r"\b(\w+Tests)/(\w+)", must.group(1) if must else "")))
    here = [p for p in pairs if p[0] in targets and p[1] not in left_out]
    if re.search(r"^(?:new file mode|deleted file mode|rename from) |^\+\+\+ b/project\.yml$", text, re.M):
        here = []   # the generated project lists its files: such a patch needs a new one
    print("|".join([name, " ".join("/".join(p) for p in here), " ".join("/".join(p) for p in pairs if p not in here)]))
PYEOF
}

# RED needs a failed test of a suite that was asked for. When the test app never
# starts, the result bundle can hold one failure under the target's own name.
answer() { # round's folder, suites → "<answer> <tests> <failed>"
    python3 - "$@" <<'PYEOF'
import json, os, sys
asked = {s.split("/")[-1] for s in sys.argv[2].split()}
f = sys.argv[1] + "/failures.txt"
lines = open(f, errors="replace").read().splitlines() if os.path.exists(f) else []
named = [l for l in lines if asked & set(l.partition(" :: ")[2].split("/")[:-1])]
try:
    v = json.load(open(sys.argv[1] + "/verdict.json")); c = {k: v["counts"][k] or 0 for k in ("tests", "failed", "wedged")}
except Exception:
    print("NO-ANSWER 0 0"); sys.exit()
word = ("NO-BUILD" if v["verdict"] == "BUILD-FAILED" else "HUNG" if c["wedged"] else
        "RED" if v["verdict"] in ("FAIL", "PASS") and c["failed"] > 0 and named else
        "NO-ANSWER" if c["failed"] > 0 else
        "GREEN" if v["verdict"] == "PASS" and c["tests"] > 0 else "NO-ANSWER")
print(word, c["tests"], c["failed"])
PYEOF
}

# One run of the batched runner. Sets WORD, TESTS, FAILED and SECS. The logs
# of an earlier try at the same label are never mixed in: the folder is new.
round() { # label suites
    local label="$1" suites="$2" dir="$OUT/$1" t0=$SECONDS run f
    mkdir "$dir" || die "the folder $dir is there already"
    TEST_BATCHED_ONLY="$suites" TEST_BATCHED_DIAGNOSTICS=never \
        Scripts/test-batched.sh "$SCHEME" --timeout-mins "$ROUND_MINS" > "$dir/batched.log" 2>&1
    run="$(sed -n 's/^run dir: //p' "$dir/batched.log" | head -1)"
    if [ -n "$run" ]; then
        for f in "$run"/b[0-9]*.log "$run"/alone-*.log "$run"/suites.txt "$run"/failures.txt "$run"/summary.txt "$run"/verdict.json; do
            [ -f "$f" ] && cp "$f" "$dir/"
        done
    fi
    read -r WORD TESTS FAILED <<< "$(answer "$dir" "$suites")"
    [ "$WORD" = NO-BUILD ] && [ -f "$run/build.log" ] && cp "$run/build.log" "$dir/xcodebuild-build.log"
    SECS=$((SECONDS - t0)); [ "$SECS" -gt "$LONGEST" ] && LONGEST=$SECS
    # The simulator is up from the first round on; a run that hung has restarted it.
    if [ "$WORD" = HUNG ]; then unset TEST_BATCHED_BOOT_SETTLE_SECS; else export TEST_BATCHED_BOOT_SETTLE_SECS=0; fi
    echo "$(date -u +%H:%M:%S) $label: $WORD, tests=$TESTS failed=$FAILED, $SECS s"
}

judge() { # scheme output-folder name...
    SCHEME="$1"; OUT="$2"; shift 2
    local names=() here=() other=() word=() counts=() tests=() failed=() secs=() held=() union="" stop="" n i line k=0 rest rc=0
    [ $# -gt 0 ] || die "name at least one fault"
    [ $# -le $MAX_FAULTS ] || die "$# faults: at most $MAX_FAULTS a job"
    cd "$(git rev-parse --show-toplevel)" || exit 2
    clean || die "the tree is not clean before the first round"
    [ -z "${TEST_BATCHED_PRODUCTS:-}" ] || die "TEST_BATCHED_PRODUCTS is set: nothing would be built, so no fault would be in the app"
    for n in "$@"; do
        [[ "$n" =~ ^[A-Za-z0-9-]+$ ]] || die "not the name of a file in Mutants/: $n"
        git cat-file -e "HEAD:Mutants/$n.patch" 2>/dev/null || die "Mutants/$n.patch is not in this commit"
        case " ${names[*]:-} " in *" $n "*) die "$n is named twice" ;; esac
        names+=("$n")
    done
    mkdir -p "$OUT" && OUT="$(cd "$OUT" && pwd -P)" || exit 2
    [ -z "$(ls -A "$OUT")" ] || die "the output folder is not empty: $OUT"
    while IFS='|' read -r n line rest; do
        i=${#here[@]}; here+=("$line"); other+=("$rest"); word+=("NOT-RUN"); counts+=("no"); tests+=(0); failed+=(0); secs+=(0)
        [ -n "$line" ] || word[i]="NOT-HERE"
        for n in $line; do case " $union " in *" $n "*) ;; *) union="$union $n" ;; esac; done
    done < <(named_suites "$SCHEME" "${names[@]}")
    [ ${#here[@]} -eq ${#names[@]} ] || die "the patches could not be read"

    table() {
        local j
        { printf 'fault\tanswer\tcounts\ttests\tfailed\tseconds\tsuites run\tnamed, not run here\n'
          for j in "${!names[@]}"; do
              printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "${names[j]}" "${word[j]}" "${counts[j]}" "${tests[j]}" "${failed[j]}" "${secs[j]}" "${here[j]}" "${other[j]}"
          done; } > "$OUT/RESULTS.tsv"
    }
    control() { # the commit again; then the answers held back count
        local suites="" j s
        [ ${#held[@]} -gt 0 ] || return 0
        for j in "${held[@]}"; do for s in ${here[j]}; do case " $suites " in *" $s "*) ;; *) suites="$suites $s" ;; esac; done; done
        k=$((k + 1)); round "control-$k" "${suites# }"
        if [ "$WORD" = GREEN ]; then for j in "${held[@]}"; do case "${word[j]}" in RED|GREEN) counts[j]="yes" ;; esac; done
        else stop="the commit is $WORD after ${#held[@]} faults, so their answers do not count"; fi
        held=()
    }

    LONGEST=0
    if [ -n "$union" ]; then
        round head "${union# }"
        [ "$WORD" = GREEN ] || stop="the commit itself is $WORD"
    fi
    for i in "${!names[@]}"; do
        [ -z "$stop" ] || break
        n="${names[i]}"; [ -n "${here[i]}" ] || continue
        if [ "${STORED_FAULTS_MINS:-0}" -gt 0 ] && [ $((SECONDS + 2 * LONGEST)) -gt $((STORED_FAULTS_MINS * 60)) ]; then
            echo "the time is up before $n"; break
        fi
        if ! git apply "Mutants/$n.patch"; then
            word[i]="NOT-APPLIED"; clean || stop="the tree is not clean after $n"; continue
        fi
        round "$n" "${here[i]}"
        word[i]="$WORD"; tests[i]="$TESTS"; failed[i]="$FAILED"; secs[i]="$SECS"; held+=("$i")
        if ! git apply -R "Mutants/$n.patch" || ! clean; then
            stop="the tree is not clean after $n"; git status --short | head; break
        fi
        table; [ ${#held[@]} -lt $CONTROL_EVERY ] || { control; table; }
    done
    [ -n "$stop" ] || control

    table
    for i in "${!names[@]}"; do
        if [ "${counts[i]}" = yes ] && [ "${word[i]}" = GREEN ]; then rc=1
        elif [ "${counts[i]}" != yes ] || [ "${word[i]}" != RED ]; then [ $rc -eq 1 ] || rc=2; fi
    done
    echo; cut -f1-6 "$OUT/RESULTS.tsv"
    [ -z "$stop" ] || echo "STOPPED: $stop" | tee "$OUT/STOPPED.txt"
    echo "stored faults: ${#names[@]} named, $(cut -f2,3 "$OUT/RESULTS.tsv" | grep -c '^RED.yes$' || true) red and counted, commit $(git rev-parse HEAD), $SECONDS s"
    return $rc
}

# --self-test: the rules above, each case in a fresh clone of a scratch
# repository whose batched runner is a stub. The stub reads code.txt, which
# the scratch patches change, and plays the word it finds there. Nothing is
# built and no simulator is used. The scratch folder is left where mktemp puts
# it; nothing here removes a folder.
self_test() {
    local me t bad=0 got w i c=0
    me="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
    t="$(mktemp -d)" && mkdir -p "$t/r/Scripts" "$t/r/Mutants" && cd "$t/r" || return 1
    git init -q . && git config user.name self-test && git config user.email self-test@example.invalid
    echo good > code.txt
    cat > Scripts/test-batched.sh <<'STUB'
#!/bin/bash
w="$(cat code.txt)"; n=$(( $(ls "$STUB_RUNS" | wc -l) + 1 )); d="$STUB_RUNS/$n"; mkdir "$d"
echo "run dir: $d"; echo "$TEST_BATCHED_ONLY" | tr ' ' '\n' > "$d/suites.txt"; echo "$w ${TEST_BATCHED_DIAGNOSTICS:-}" > "$d/b1.log"; echo "${TEST_BATCHED_BOOT_SETTLE_SECS:--}" > "$d/settle"
[ "$w" = good ] && [ "$n" -gt 1 ] && [ "${STUB_RED:-}" = control ] && w=red
[ "$w" = good ] && [ "$n" -eq 1 ] && [ "${STUB_RED:-}" = head ] && w=red
v() { printf '{"verdict": "%s", "counts": {"tests": %s, "failed": %s, "wedged": %s}}\n' "$@" > "$d/verdict.json"; }
f() { local s="${1:-$(sed -n '1s|.*/||p' "$d/suites.txt")}"; echo "FAIL b1 gating $s :: $s/one()" > "$d/failures.txt"; }
case "$w" in
    good|green) v PASS 5 0 0 ;; red) f; v FAIL 5 2 0 ;; report-only) f; v PASS 5 1 0 ;; no-start) f RedactionEngineTests; v FAIL 1 1 0 ;; nobuild) echo "error: x" > "$d/build.log"; v BUILD-FAILED null null null ;;
    hang) v INCOMPLETE 0 0 1 ;; redhang) f; v FAIL 5 2 1 ;; empty) v INCOMPLETE 0 0 0 ;; silent) ;; leftover) f; echo x > left.txt; v FAIL 5 2 0 ;;
esac
STUB
    chmod +x Scripts/test-batched.sh
    for w in red report-only green nobuild hang redhang empty silent leftover no-start; do
        printf 'Property: x\nMust go red: RedactionEngineTests/%sTests one (a case); ResectaAppUITests/ScreenTests two\nApply in a scratch worktree.\n\ndiff --git a/code.txt b/code.txt\n--- a/code.txt\n+++ b/code.txt\n@@ -1 +1 @@\n-good\n+%s\n' "$(echo "$w" | tr -d - )" "$w" > "Mutants/f-$w.patch"
    done
    for i in 1 2 3 4 5 6 7 8 9 10 11 12; do cp Mutants/f-red.patch "Mutants/g-$i.patch"; done
    sed 's/^-good$/-other/' Mutants/f-red.patch > Mutants/f-unfit.patch
    sed 's/RedactionEngineTests/ResectaAppTests/' Mutants/f-red.patch > Mutants/f-app.patch
    printf 'Must go red: RedactionEngineTests/redTests one\n\ndiff --git a/new.txt b/new.txt\nnew file mode 100644\n--- /dev/null\n+++ b/new.txt\n@@ -0,0 +1 @@\n+x\n' > Mutants/f-newfile.patch
    git add -A && git commit -qm one || return 1
    case_of() { # wanted-exit "wanted answer/counts ..." name... (the answers in the order of the names)
        local want="$1" words="$2" rc=0; shift 2
        c=$((c + 1)); o="$t/out-$c"; mkdir "$t/runs-$c"; git clone -q "$t/r" "$t/clone-$c" || return 1
        ( cd "$t/clone-$c" && STUB_RUNS="$t/runs-$c" "$BASH" "$me" RedactionEngine "$o" "$@" ) > "$t/log-$c" 2>&1 || rc=$?
        got="$(sed 1d "$o/RESULTS.tsv" 2>/dev/null | awk -F'\t' '{printf "%s%s/%s", (NR > 1 ? " " : ""), $2, $3}')"
        if [ "$rc" = "$want" ] && [ "$got" = "$words" ]; then echo "  ok   $* → ${got:-refused}, exit $rc"
        else echo "  FAIL $*: got '$got' exit $rc, wanted '$words' exit $want"; tail -8 "$t/log-$c" | sed 's/^/       /'; bad=1; fi
    }
    local o
    case_of 0 "RED/yes RED/yes" f-red f-report-only
    case_of 1 "RED/yes GREEN/yes" f-red f-green
    case_of 2 "NO-BUILD/no HUNG/no HUNG/no NO-ANSWER/no NO-ANSWER/no RED/yes" f-nobuild f-hang f-redhang f-empty f-silent f-red
    [ -s "$o/f-nobuild/xcodebuild-build.log" ] && [ "$(cat "$o/f-red/b1.log")" = "red never" ] && [ "$(cat "$o/f-red/suites.txt")" = RedactionEngineTests/redTests ] \
        || { echo "  FAIL each round leaves its own logs and runs its own suites, without diagnostics"; bad=1; }
    echo "  the test app never started, one failure under the target's name:"
    case_of 2 "NO-ANSWER/no RED/yes" f-no-start f-red
    echo "  finished products set, so nothing would be built:"
    export TEST_BATCHED_PRODUCTS=/tmp/x.xctestrun
    case_of 2 "" f-red f-green; unset TEST_BATCHED_PRODUCTS
    case_of 2 "NOT-APPLIED/no NOT-HERE/no NOT-HERE/no RED/yes" f-unfit f-app f-newfile f-red
    case_of 2 "RED/no RED/no NOT-RUN/no" f-red f-leftover f-green
    echo "  the simulator rests again after a run that hung, and only then:"
    case_of 2 "RED/yes HUNG/no RED/yes" f-red f-hang g-1
    got="$(cat "$t/runs-$c"/[1-5]/settle | tr '\n' ' ')"; [ "$got" = "- 0 0 - 0 " ] || { echo "  FAIL the rest before each round: '$got'"; bad=1; }
    case_of 2 "" f-red no-such-fault
    case_of 2 "" f-red ../f-red
    case_of 2 "" f-red f-red
    echo "  a suite left out on this machine:"
    TEST_BATCHED_EXCLUDE=redTests; export TEST_BATCHED_EXCLUDE
    case_of 1 "NOT-HERE/no GREEN/yes" f-red f-green; TEST_BATCHED_EXCLUDE=""
    echo "  the time up after the first round:"
    export STORED_FAULTS_MINS=1 SECONDS=70
    case_of 2 "NOT-RUN/no NOT-RUN/no" f-red f-green; STORED_FAULTS_MINS=0; SECONDS=0
    echo "  the commit itself red:"
    export STUB_RED=head
    case_of 2 "NOT-RUN/no NOT-RUN/no" f-red f-green
    echo "  the commit red after the faults:"; STUB_RED=control
    case_of 2 "RED/no GREEN/no" f-red f-green; STUB_RED=""
    echo "  twelve faults: the commit again after the tenth and after the last:"
    case_of 0 "$(printf 'RED/yes %.0s' 1 2 3 4 5 6 7 8 9 10 11)RED/yes" g-1 g-2 g-3 g-4 g-5 g-6 g-7 g-8 g-9 g-10 g-11 g-12
    [ -d "$o/control-1" ] && [ -d "$o/control-2" ] && [ ! -d "$o/control-3" ] && [ "$(ls "$t/runs-$c" | wc -l | tr -d ' ')" = 15 ] \
        || { echo "  FAIL one head round, twelve faults, two controls"; bad=1; }
    [ "$bad" -eq 0 ] && echo "stored-faults --self-test: PASS" || echo "stored-faults --self-test: FAIL"
    return "$bad"
}

case "${1:-}" in
    --self-test) self_test; exit $? ;;
    --suites) [ $# -ge 3 ] || usage; shift; case "$1" in RedactionEngine|ResectaApp) named_suites "$@" ;; *) usage ;; esac ;;
    RedactionEngine|ResectaApp) [ $# -ge 3 ] || usage; judge "$@"; exit $? ;;
    *) usage ;;
esac
