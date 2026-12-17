#!/usr/bin/env bash
# audit-lint.sh — pre-commit gate (mechanical checks M-1, M-3..M-6; see
# CONTRIBUTING "What every change passes"), plus the script-local checks
# AL-1..AL-6 (XcodeGen sync · resources: no-op warn · sample-statement
# dual-copy byte identity · AL-4 retired with the bundled packet it compared ·
# silent test guards on added lines ·
# planning shorthand on added lines: a register-identifier token, a section
# sign with no standard or repository document named beside it, a Markdown
# file name the repository does not track, a package key, a working name, a
# planning-process word, a step token or the maintainer's first name in a
# comment, and a planning word in a test or source resource), and AL-7, a whole-tree
# refusal of PDFPage.characterBounds(at:) in the shipping source — numbering note at
# the AL-1 section below.
# Symlinked into .git/hooks/pre-commit by install-hooks.sh.
#
# Scope: staged Added/Modified files (`git diff --cached --diff-filter=AM`).
# Line-based checks (M-1, M-3, M-5) scan only the diff hunks added by this
# commit; pre-existing in-file content is not re-checked. M-4 walks each
# staged Swift file as a state machine. M-6 is a whole-file LOC count on
# staged files. M-3's second half is a whole-tree pass: every tracked Swift
# file of the shipping source (Sources/ and the engine package, the test
# trees excluded by name) is scanned for the call-shaped networking and
# hand-off symbols against a pinned list of known sites, in both modes.
#
# Range mode (CI): `--range A..B` (or the env AUDIT_LINT_RANGE=A..B) swaps
# the staged diff for the commit range A..B — the same rules over the lines
# the range adds, with the file list, the added-line scan and the new-file
# list all read from `git diff A..B`. AL-1 (pbxproj freshness) is skipped in
# range mode: the pbxproj is gitignored and CI regenerates it first. AL-6
# also reads each commit of the range on its own (`git diff-tree`), since a
# merge keeps its branch's commits: a line one commit adds and a later one
# removes is still in the history the range publishes.
#
# Usage: Scripts/audit-lint.sh                 (staged mode; the pre-commit hook)
#        Scripts/audit-lint.sh --range A..B    (range mode; the pull-request gate)
#        Scripts/audit-lint.sh --self-test     (the M-1 keyword rule, the M-3
#                                               whole-tree scanner and the AL-6
#                                               shorthand rules against synthetic
#                                               lines; exit 1 on drift). Run it
#                                               as `/bin/bash Scripts/audit-lint.sh
#                                               --self-test`: the gate runner's bash
#                                               is 3.2, the only one under which the
#                                               two "many files" descriptor tests
#                                               can drift
#
# Override markers (substring on the same line):
#   LegalPhrases:safe          → exempts a forbidden-phrase hit (M-1)
#   Networking:exempt SafariView → exempts a banned-symbol hit (M-3)
#   Shorthand:ok <reason>      → exempts a planning-shorthand hit (AL-6)
#
# M-1 in a .swift file skips a match that is Swift syntax rather than prose:
# `catch` / `do` at statement position (or a `catch` clause after code on the
# same line) and a `find(` / `finds(` call. Matches inside a `//` comment or
# anywhere else on the line still need the marker.
#
# Exit 0 on clean; exit 1 on any offence (per-line report on stderr).

set -euo pipefail

SELF="$(cd "$(dirname "$0")" && pwd -P)/$(basename "$0")"
REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

RANGE="${AUDIT_LINT_RANGE:-}"
SELF_TEST=""
while [ $# -gt 0 ]; do
    case "$1" in
        --range)
            [ $# -ge 2 ] || { echo "audit-lint: --range needs A..B" >&2; exit 64; }
            RANGE="$2"; shift 2 ;;
        --range=*) RANGE="${1#--range=}"; shift ;;
        --self-test) SELF_TEST=1; shift ;;
        -h|--help) awk 'NR > 1 { if (!/^#/) exit; print }' "$0"; exit 0 ;;
        *) echo "audit-lint: unknown option: $1" >&2; exit 64 ;;
    esac
done
if [ -n "$RANGE" ]; then
    case "$RANGE" in *..*) ;; *) echo "audit-lint: --range wants A..B, got '$RANGE'" >&2; exit 64 ;; esac
    RANGE_BASE="${RANGE%%..*}"
    git rev-parse --verify --quiet "${RANGE_BASE}^{commit}" >/dev/null \
        || { echo "audit-lint: range base '$RANGE_BASE' is not a commit" >&2; exit 64; }
    git rev-parse --verify --quiet "${RANGE##*..}^{commit}" >/dev/null \
        || { echo "audit-lint: range end '${RANGE##*..}' is not a commit" >&2; exit 64; }
fi

# The three git sources of truth, staged (hook) or ranged (CI).
diff_names() { # diff-filter
    if [ -n "$RANGE" ]; then git diff --name-only --diff-filter="$1" "$RANGE"
    else git diff --cached --name-only --diff-filter="$1"; fi
}
diff_added_hunks() { # path; with AL6_COMMIT set, that commit's own diff (AL-6's commit pass)
    if [ -n "${AL6_COMMIT:-}" ]; then git diff-tree -p -U0 --no-color --no-commit-id --root "$AL6_COMMIT" -- "$1"
    elif [ -n "$RANGE" ]; then git diff -U0 --no-color "$RANGE" -- "$1"
    else git diff --cached -U0 --no-color -- "$1"; fi
}
# The pre-change and post-change copies of a file (AL-2).
show_before() { # path
    if [ -n "$RANGE" ]; then git show "${RANGE_BASE}:$1" 2>/dev/null
    else git show "HEAD:$1" 2>/dev/null; fi
}
show_after() { # path
    if [ -n "$RANGE" ]; then git show "${RANGE##*..}:$1" 2>/dev/null
    else git show ":$1"; fi
}

FAIL=0
violate() { printf '%s\n' "$1" >&2; FAIL=$((FAIL + 1)); }
# Runs a check's producer ($2 on, its words) to its end and holds what it
# printed in READ_OUT, for the check to read once it has ended; a status
# other than 0 is an offence naming what was not read ($1), never "no
# offences" (a loop fed by `< <(...)` reads nothing from a producer that
# died, and the lint passed).
read_all() {
    local what="$1" rc
    shift
    READ_OUT=$("$@") && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || violate "audit-lint could not read $what (exit $rc): it was not checked"
    return 0
}

STAGED=()
if [ -z "$SELF_TEST" ]; then
    read_all "the paths the change adds or changes" diff_names AM
    while IFS= read -r path; do
        [ -z "$path" ] || STAGED+=("$path")
    done <<< "$READ_OUT"
    # Nothing added or changed at the end: done, unless the range holds a
    # commit, whose own added lines AL-6's commit pass still reads, or a
    # path list could not be read.
    if [ "${#STAGED[@]}" -eq 0 ] && [ "$FAIL" -eq 0 ]; then
        [ -n "$RANGE" ] || exit 0
        read_all "the commits of $RANGE" git rev-list --no-merges -n 1 "$RANGE"
        [ -n "$READ_OUT" ] || [ "$FAIL" -gt 0 ] || exit 0
    fi
fi

# The line scanner (perl; env-configured). Reads a unified diff and walks
# its added (+) lines, or with PLAIN=1 reads plain lines (the self-test).
# PATTERN = the regex, case-insensitive unless CASE_SENSITIVE=1; OVERRIDE = the same-line marker
# that exempts a line (empty disables); EXEMPT = a second regex that, when
# it matches anywhere on the line, exempts the line (empty disables);
# COMMENT_ONLY=1 = only the part of the line from its first `//` onward is
# matched, so a token in code or in a string literal passes and a line with
# no comment never offends; KEYWORD_EXEMPT=1 = the M-1 Swift
# rule: a match is skipped when it sits in the code part of the line
# (before any `//`) and is `catch` / `do` at statement position (only
# whitespace and an optional `}` before it; `do` also needs `{` or the
# line end after it), a `catch` clause after code on the same line
# (`… } catch {`, `… } catch let e as E {`, `… } catch is E {`), or a
# `find(` / `finds(` call. Every other match on the line still counts, so a
# `} catch { // ensures …` line is reported for its comment. Prints
# "<line>: <body>" per offending line.
SCAN_PERL='
    my $line  = 0;
    my $re    = $ENV{CASE_SENSITIVE} ? qr/$ENV{PATTERN}/ : qr/$ENV{PATTERN}/i;
    my $ovr   = $ENV{OVERRIDE} // "";
    my $plain = $ENV{PLAIN} // "";
    my $kw    = $ENV{KEYWORD_EXEMPT} // "";
    my $ex    = ($ENV{EXEMPT} // "") ne "" ? ($ENV{CASE_SENSITIVE} ? qr/$ENV{EXEMPT}/ : qr/$ENV{EXEMPT}/i) : undef;
    my $cmt   = $ENV{COMMENT_ONLY} // "";
    sub offends {
        my ($body) = @_;
        return 0 if $ovr && index($body, $ovr) >= 0;
        return 0 if $ex && $body =~ $ex;
        if ($cmt) {
            my $at = index($body, "//");
            return 0 if $at < 0;
            $body = substr($body, $at);
        }
        return ($body =~ $re) ? 1 : 0 unless $kw;
        my $code_end = index($body, "//");
        $code_end = length($body) if $code_end < 0;
        while ($body =~ /$re/g) {
            my ($word, $start, $end) = ($&, $-[0], $+[0]);
            my $exempt = 0;
            if ($start < $code_end) {
                my $before = substr($body, 0, $start);
                my $after  = substr($body, $end);
                if ($word eq "catch") {
                    $exempt = 1 if $before =~ /^\s*\}?\s*$/;
                    $exempt = 1 if $after =~ /^\s+(let|var|is)\b/ || $after =~ /^\s*\{/;
                } elsif ($word eq "do") {
                    $exempt = 1 if $before =~ /^\s*\}?\s*$/ && $after =~ /^\s*(\{|$)/;
                } elsif ($word eq "find" || $word eq "finds") {
                    $exempt = 1 if $after =~ /^\(/;
                }
            }
            return 1 unless $exempt;
        }
        return 0;
    }
    while (<>) {
        chomp;
        if ($plain) {
            print "$.: $_\n" if offends($_);
            next;
        }
        next if /^\+\+\+/ || /^---/;
        if (/^@@ -\d+(?:,\d+)? \+(\d+)(?:,\d+)? @@/) { $line = $1; next; }
        if (/^\+(.*)$/) {
            print "$line: $1\n" if offends($1);
            $line++;
        }
    }
'

# Walk added (+) lines from $1's staged diff. Match perl regex $2,
# skip lines containing override marker $3 (empty disables override);
# $4 = 1 applies the Swift keyword rule (M-1 on .swift files). The regex
# is case-insensitive unless the caller sets CASE_SENSITIVE=1 (AL-6); the
# caller's EXEMPT and COMMENT_ONLY pass through to the scanner.
scan_added() {
    local path="$1" pattern="$2" override="$3" keyword="${4:-}"
    diff_added_hunks "$path" \
        | PATTERN="$pattern" OVERRIDE="$override" KEYWORD_EXEMPT="$keyword" CASE_SENSITIVE="${CASE_SENSITIVE:-}" \
          EXEMPT="${EXEMPT:-}" COMMENT_ONLY="${COMMENT_ONLY:-}" perl -e "$SCAN_PERL"
}

# ── M-1 forbidden phrases (.swift / .xcstrings / .md) ───────────────────
# On .swift files the scanner's Swift keyword rule applies (SCAN_PERL
# above): `} catch {`, `do {` and `.find(` are syntax, not claims, and pass
# without a marker; the same words in a comment, a string or a doc line
# are still reported and still take `LegalPhrases:safe`.
M1_RE='\b(guarantee[ds]?|ensure[ds]?|impossible|find(?:s|ing)?|catch(?:es|ing)?|perfectly|flawlessly)\b|100%'
# M-3's whole-tree pattern (used by the self-test below and the M-3 section):
# the call-shaped networking and hand-off forms — a bare `Link(` (SwiftUI's
# link view; `NavigationLink(` is excluded by the look-behind), the Network
# framework's listener and browser, the Foundation and CFNetwork socket and
# stream constructors, the BSD socket calls as free functions (a member call
# such as `publisher.connect(` is excluded by the same look-behind), the
# `openURL` environment action, `UIApplication.shared.open(`, an
# `import Network` line, and the five symbols of the added-line rule in any
# code position. String literals are blanked and the comment part of a line
# is dropped before the match, so a comment or a PDF name such as
# `/Subtype /Link` never counts.
M3_TREE_RE='(?<![\w.])(?:Link|NWListener|NWBrowser|NSURLConnection|CFSocketCreate\w*|CFStreamCreate\w*|CFReadStreamCreate\w*|CFWriteStreamCreate\w*|socket|connect|getaddrinfo)\(|\bopenURL\b|UIApplication\.shared\.open\(|^\s*import Network\b|\b(?:URLSession|URLRequest|NWConnection|NWPathMonitor|WKWebView)\b'
# The known sites, one per line: `path|symbol|anchor|reason`. Each pin names
# ONE site: a hit matches it when the path and the symbol are the pin's and
# the anchor (an identifier of the call, such as its destination) appears in
# the hit's code. A hit no pin names is an offence, and so is a pin that more
# than one hit names — a second hand-off in a file that already has one fails
# like a hand-off anywhere else. A pin no hit names is reported (remove it).
M3_TREE_PINNED='Sources/ResectaApp/Views/SettingsView.swift|Link(|Links.sendFeedback|the Send Feedback row opens a mailto: link, a hand-off to Mail that the threat model names
Sources/ResectaApp/Views/SettingsView.swift|Link(|Links.rateOnTheAppStore|the Rate row opens the App Store page of the app, a hand-off to the App Store app that the threat model names'
# Prints `line:symbol<TAB>code` for every whole-tree hit in one file (plain
# lines on stdin, no git access): string literals blanked, the comment part
# dropped; `code` is that blanked line, which the pins' anchors are read in.
m3_tree_scan() {
    PATTERN="$M3_TREE_RE" perl -e '
        my $re = qr/$ENV{PATTERN}/;
        while (<>) {
            chomp;
            my $code = $_;
            $code =~ s/"(?:[^"\\]|\\.)*"/""/g;
            my $at = index($code, "//");
            $code = substr($code, 0, $at) if $at >= 0;
            while ($code =~ /$re/g) { print "$.:$&\t$code\n"; }
        }'
}

# Judges the whole-tree hits ($1: `path:line:symbol<TAB>code`, one per line)
# against the pins ($2: `path|symbol|anchor|reason`, one per line). Prints
# `OFFENCE <message>` for a hit no pin names, `OFFENCE <message>` for a pin
# more than one hit names, and `STALE <path> <anchor>` for a pin no hit names.
m3_tree_judge() {
    HITS="$1" PINS="$2" perl -e '
        my @pins = map { [split /\|/, $_, 4] } grep { length } split /\n/, $ENV{PINS};
        my @count = (0) x @pins;
        for my $h (grep { length } split /\n/, $ENV{HITS}) {
            my ($loc, $code) = split /\t/, $h, 2;
            my ($path, $line, $sym) = $loc =~ /^([^:]*):(\d+):(.*)$/ or next;
            my @m = grep { $pins[$_][0] eq $path && $pins[$_][1] eq $sym && index($code // "", $pins[$_][2]) >= 0 } 0 .. $#pins;
            if (@m) { $count[$_]++ for @m } else { print "OFFENCE $path:$line: $sym — not a pinned site\n" }
        }
        for my $i (0 .. $#pins) {
            my ($p, $s, $a) = @{$pins[$i]};
            print "OFFENCE $p: $s with $a — pinned once, found $count[$i] times\n" if $count[$i] > 1;
            print "STALE $p $a\n" if $count[$i] == 0;
        }'
}

# AL-6's pattern (used by the self-test below and the AL-6 section at the end):
# the register-identifier shape of the private planning notes — a short
# upper-case prefix, a hyphen, digits. Case-sensitive on purpose: `p3-1` is
# arithmetic, `P3-1` is a citation. The hyphen is required: without it a
# prefix running straight into digits (a licence number such as `S4482911`)
# would read as a citation.
AL6_RE='\b(D12|C12|F12|M12|Q12|RB12|SR12|SR|AL|PB|UXC|DC|R111|S4|P3)-[0-9]+\b'
# The five further shorthand shapes, each its own pattern so that the
# message can name the shape and so that none widens into a generic
# upper-case-plus-digits rule (which would refuse `UTF-8` and `SE-0466`):
# (section reference) a `§` on a line that names no public standard and no
#   document this repository tracks — `ISO 32000 §8.3.2`, `C11 §K.3.7.4.1`,
#   `21 CFR §1301.11` and `ENGINEERING.md §8` pass; `plan §6` does not.
#   The document names come from `git ls-files` (the Markdown basenames and,
#   for the root documents, their bare stems).
# (markdown name) a `name.md` token that is no tracked Markdown file. The
#   token is the whole name: it starts after no letter, digit, dot or
#   hyphen, and takes in dotted parts that start with a digit, so
#   `RELEASES/1.3.1-identity.md` and `THREAT-MODEL.md` are read whole and
#   pass as tracked names, never as `identity.md` or `MODEL.md`. A member
#   access (`ResectaTokens.Spacing.md`), a path into a sibling
#   `resecta-*` repository and a file the line itself writes
#   (`appendingPathComponent("SUMMARY.md")`) pass.
# (process word) the planning vocabulary — ruling, ruled, rules of record,
#   adjudicate…, reserved to, ratified, approved by, -approved,
#   hand-review…, re-review… — in the comment part of the line only.
# (step token) a whole-token step name — W1..W99, S1..S99, B01..B09,
#   T1..T99, C1..C99 — in the comment part only; the C standards (C89, C90,
#   C99, C11, C17, C23) pass, and generic parameters such as `T1` in code do
#   not reach the check.
# (author name) the maintainer's first name in the comment part only; the
#   developer-credit string in the Settings view is code and passes.
AL6_SECTION_RE='§'
AL6_MDREF_EXEMPT='resecta-[a-z-]+/|appendingPathComponent\('
AL6_PROCESS_RE='\b(?:ruling|ruled|rules of record|adjudicat\w*|reserved to|ratified|approved by|hand-review\w*|re-review\w*)\b|-approved\b'
AL6_STEP_RE='(?<![\w-])(?!C(?:89|90|99|11|17|23)\b)(?:W[1-9][0-9]?|S[1-9][0-9]?|B0[1-9]|T[1-9][0-9]?|C[1-9][0-9]?)(?![\w-])'
AL6_NAME_RE='\bJesse\b'
# Three shapes of the session planning, and the files AL-6 reads:
# (package key) a work package's or a decision's key: U-, a capital,
#   digits and an optional letter; G-, H-, J-, K-, L-, M- or N- and two
#   digits, an optional small letter and an optional digit; C- and three
#   digits and an optional small letter. `UTF-8`, `SE-0466`, `U-235`,
#   `SHA-256`, `P-256`, `M-1`, a plate such as `IA-4`, a known-issue id
#   (`KI-26`) and a table's row ids (`T-12`, `PS-1`, `R-20`) have none of
#   these shapes.
# (working name) a planning working name, lane-<up to four letters><up to
#   two digits> or leader-<digits>, alone or as a path segment; a word
#   that runs on (`plane-`, `swim-lane-`, or lane, a hyphen and a longer
#   word) passes.
# (planning word) the planning papers' `orders UPDATE` and `revision N`,
#   in the text resources only: in code, PDF and Vision name their own
#   revisions (a two-revision document, a request's revision).
# The files (al6_kind): .swift and .xcstrings anywhere, read as code; the
#   text resources (AL6_RESOURCE_RE) under any Tests/ or Sources/ folder,
#   read as data. A data file has no comment part, so the three comment
#   shapes are not read there (a `//` in a URL is no comment); nor is the
#   section sign, which gazetteers and fixtures quote as content
#   (`Fla. Stat. § 322.14`); the planning word is. A PDF fixture is its
#   bytes and is not read, nor is Mutants/ (its patches plant offences on
#   purpose). A marker on a data line exempts the whole line (a minified
#   JSON is one line), so each such use is printed as a note.
# In range mode each commit's message is read too, for the data shapes.
AL6_KEY_RE='\b(?:U-[A-Z][0-9]+[A-Za-z]?|[GHJKLMN]-[0-9]{2}[a-z]?[0-9]?|C-[0-9]{3}[a-z]?)\b'
AL6_SEAT_RE='(?<![\w-])(?:lane-[a-z]{1,4}[0-9]{0,2}|leader-[0-9]+)(?![\w-])'
AL6_DATA_WORD_RE='\borders UPDATE\b|\b[Rr]evision [0-9]+\b'
AL6_RESOURCE_RE='(^|/)(Tests|Sources)/.*\.(json|txt|md|plist|entitlements|strings|stringsdict|ya?ml|csv|tsv|xml|html)$'
# Prints `code`, `data` or nothing for a path: how AL-6 reads it.
al6_kind() {
    case "$1" in *.swift|*.xcstrings) echo code; return ;; esac
    if [[ "$1" =~ $AL6_RESOURCE_RE ]]; then echo data; fi
}
# One AL-6 offence ($1 message, $2 path, $3 `line: body`, $4 where): reported
# once per message, path and line body, so a commit's hit on a line the
# range still holds at its end (reported by the whole diff) is not repeated.
AL6_SEEN=""
al6_report() {
    local key="$1|$2|${3#*: }"
    if printf '%s\n' "$AL6_SEEN" | /usr/bin/grep -Fxq -- "$key"; then return 0; fi
    AL6_SEEN="$AL6_SEEN"$'\n'"$key"
    violate "$1: $2:$3$4"
}
# The lines of one AL-6 scan ($1 message, $2 path, $3 where, $4 the scan's
# lines, $5 its exit status), each reported (al6_report), or printed when
# $1 is a note. Each scan runs to its end into a variable before this reads
# it, and a scan that failed is an offence, never "no offences": a loop fed
# by `< <(...)` reads nothing from a producer that died, and under bash 3.2
# (the gate runner's) such loops inside a loop each leave a descriptor open,
# until past about 256 the shell dies.
al6_lines() {
    local off
    [ "$5" -eq 0 ] || violate "AL-6 could not read $2$3 ($1; exit $5): it was not checked"
    while IFS= read -r off; do
        [ -n "$off" ] || continue
        case "$1" in
            "AL-6 note:"*) printf '%s: %s:%s%s\n' "$1" "$2" "$off" "$3" >&2 ;;
            *) al6_report "$1" "$2" "$off" "$3" ;;
        esac
    done <<< "$4"
    return 0
}
# Every AL-6 shape on the added lines of one file ($1 path, $2 its kind from
# al6_kind, $3 where, appended to each message): from the staged diff, the
# range's whole diff, or, with AL6_COMMIT set, that commit's own diff.
al6_file() {
    local path="$1" kind="$2" at="$3" out rc
    out=$(CASE_SENSITIVE=1 scan_added "$path" "$AL6_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand" "$path" "$at" "$out" "$rc"
    if [ "$kind" = code ]; then
        out=$(CASE_SENSITIVE=1 EXEMPT="$AL6_SECTION_EXEMPT" scan_added "$path" "$AL6_SECTION_RE" "Shorthand:ok") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (section reference)" "$path" "$at" "$out" "$rc"
    fi
    out=$(CASE_SENSITIVE=1 EXEMPT="$AL6_MDREF_EXEMPT" scan_added "$path" "$AL6_MDREF_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (markdown name)" "$path" "$at" "$out" "$rc"
    out=$(CASE_SENSITIVE=1 scan_added "$path" "$AL6_KEY_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (package key)" "$path" "$at" "$out" "$rc"
    out=$(CASE_SENSITIVE=1 scan_added "$path" "$AL6_SEAT_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (working name)" "$path" "$at" "$out" "$rc"
    if [ "$kind" = data ]; then
        out=$(CASE_SENSITIVE=1 scan_added "$path" "$AL6_DATA_WORD_RE" "Shorthand:ok") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (planning word)" "$path" "$at" "$out" "$rc"
        out=$(CASE_SENSITIVE=1 scan_added "$path" 'Shorthand:ok' "") && rc=0 || rc=$?
        al6_lines "AL-6 note: Shorthand:ok exempts this whole data line" "$path" "$at" "$out" "$rc"
        return 0
    fi
    out=$(COMMENT_ONLY=1 scan_added "$path" "$AL6_PROCESS_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (process word)" "$path" "$at" "$out" "$rc"
    out=$(CASE_SENSITIVE=1 COMMENT_ONLY=1 scan_added "$path" "$AL6_STEP_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (step token)" "$path" "$at" "$out" "$rc"
    out=$(CASE_SENSITIVE=1 COMMENT_ONLY=1 scan_added "$path" "$AL6_NAME_RE" "Shorthand:ok") && rc=0 || rc=$?
    al6_lines "AL-6 planning shorthand (author name)" "$path" "$at" "$out" "$rc"
    return 0
}
# AL-6's commit pass over $RANGE: each commit that is not a merge, oldest
# first, its own added and changed paths and its own added lines (a merge
# has no diff of its own here; what it settles is in the range's whole
# diff). A path one commit adds and a later commit deletes is read too.
al6_range_commits() {
    local c path kind commits paths rc
    commits=$(git rev-list --no-merges --reverse "$RANGE") && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || violate "AL-6 could not list the commits of $RANGE (exit $rc): none was checked"
    for c in $commits; do
        paths=$(git diff-tree --no-commit-id --name-only -r --diff-filter=AM --root "$c") && rc=0 || rc=$?
        [ "$rc" -eq 0 ] || violate "AL-6 could not list the paths of commit ${c:0:12} (exit $rc): none was checked"
        while IFS= read -r path; do
            [ -n "$path" ] || continue
            kind=$(al6_kind "$path")
            [ -n "$kind" ] || continue
            AL6_COMMIT="$c"
            al6_file "$path" "$kind" " (in commit ${c:0:12})"
            AL6_COMMIT=""
        done <<< "$paths"
    done
    return 0
}
# AL-6 over the message of each commit of $RANGE, merges included, for the
# data shapes (register id, Markdown name, package key, working name, planning
# word); a marker on a message line is printed as a note, as in data.
al6_range_messages() {
    local c where commits message out rc
    commits=$(git rev-list "$RANGE") && rc=0 || rc=$?
    [ "$rc" -eq 0 ] || violate "AL-6 could not list the commits of $RANGE (exit $rc): no message was checked"
    for c in $commits; do
        where="commit message ${c:0:12}"
        message=$(git log -1 --format=%B "$c") && rc=0 || rc=$?
        [ "$rc" -eq 0 ] || violate "AL-6 could not read the $where (exit $rc): it was not checked"
        out=$(printf '%s\n' "$message" | PATTERN="$AL6_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand" "$where" "" "$out" "$rc"
        out=$(printf '%s\n' "$message" | PATTERN="$AL6_MDREF_RE" EXEMPT="$AL6_MDREF_EXEMPT" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (markdown name)" "$where" "" "$out" "$rc"
        out=$(printf '%s\n' "$message" | PATTERN="$AL6_KEY_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (package key)" "$where" "" "$out" "$rc"
        out=$(printf '%s\n' "$message" | PATTERN="$AL6_SEAT_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (working name)" "$where" "" "$out" "$rc"
        out=$(printf '%s\n' "$message" | PATTERN="$AL6_DATA_WORD_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 planning shorthand (planning word)" "$where" "" "$out" "$rc"
        out=$(printf '%s\n' "$message" | PATTERN='Shorthand:ok' OVERRIDE="" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL") && rc=0 || rc=$?
        al6_lines "AL-6 note: Shorthand:ok exempts this whole message line" "$where" "" "$out" "$rc"
    done
    return 0
}
# The tracked Markdown names, as one alternation for the two patterns that
# read them (built once; the root documents' stems join it for `§` lines).
al6_tracked_md() { git ls-files -- '*.md' | sed 's#.*/##' | sort -u | sed 's/\./\\./g' | paste -sd '|' -; }
AL6_TRACKED_MD="$(al6_tracked_md)"
AL6_TRACKED_STEMS="$(git ls-files -- '*.md' | /usr/bin/grep -v '/' | sed 's/\.md$//' | sort -u | paste -sd '|' -)"
AL6_SECTION_EXEMPT="\\b(?:ISO|IEC|RFC|ECMA|IEEE|NIST|FIPS|POSIX|ICAO|CFR|USC|U\\.S\\.C\\.|UAX|UTS|Unicode|PDF ?[0-9]|PDF/A|C(?:89|90|99|11|17|23))\\b|\\b(?:${AL6_TRACKED_MD}|${AL6_TRACKED_STEMS})\\b"
AL6_MDREF_RE="(?<![.\\w-])(?!(?:${AL6_TRACKED_MD})\\b)[A-Za-z0-9_-]+(?:\\.[0-9][A-Za-z0-9_-]*)*\\.md\\b"

# AL-5's scanner call (used by the self-test below and the AL-5 section at
# the end). Prints the scanner's offence lines for one file and returns 0,
# or returns 1 when the scanner is missing or failed: a crash (a traceback,
# a usage error) exits non-zero with no `path:line:` offence line, and is
# never read as "no offences".
al5_scan() {
    local scanner="$1" path="$2" out rc
    { [ -f "$scanner" ] && command -v python3 >/dev/null 2>&1; } || return 1
    out="$(python3 "$scanner" --lint "$path" 2>/dev/null)"
    rc=$?
    case "$rc" in
        0) return 0 ;;
        1) printf '%s\n' "$out" | awk -v p="$path:" 'index($0, p) == 1 { f = 1 } END { exit !f }' || return 1
           printf '%s\n' "$out" ;;
        *) return 1 ;;
    esac
}

# --self-test: the keyword rule against five synthetic Swift lines. The
# two comment lines (3 and 5) must be the only hits; anything else means
# the rule drifted. Exit 0/1, no git access.
if [ -n "$SELF_TEST" ]; then
    expected=$'3\n5'
    actual=$(printf '%s\n' \
        '        } catch {' \
        '        do {' \
        '        // we catch every error' \
        '        let x = a.find(1)' \
        '        /// finds every match' \
        | PATTERN="$M1_RE" OVERRIDE="LegalPhrases:safe" KEYWORD_EXEMPT=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: M-1 keyword rule OK (hits on lines 3 and 5 of 5; the two comment lines)"
    else
        echo "audit-lint --self-test: M-1 keyword rule DRIFTED — expected hits on lines 3 and 5, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # M-3 (whole tree) against twelve synthetic lines: the call-shaped hits
    # are lines 1, 3, 5, 7, 9 and 11; a `NavigationLink(` (2), a comment
    # naming a symbol (4), a PDF name in a string (6), a member `.connect(`
    # (8), a comment-only `import Network` (10) and a plain identifier (12)
    # pass.
    expected=$'1\n3\n5\n7\n9\n11'
    actual=$(printf '%s\n' \
        '            Link(destination: Links.sendFeedback) {' \
        '            NavigationLink(value: row) {' \
        '        let l = NWListener(using: .tcp)' \
        '        // URLSession is never used here' \
        '        let fd = socket(AF_INET, SOCK_STREAM, 0)' \
        '        let kind = "/Subtype /Link"' \
        '        UIApplication.shared.open(url)' \
        '        cancellable = publisher.connect()' \
        'import Network' \
        '        // import Network would add a dependency' \
        '        @Environment(\.openURL) private var openURL' \
        '        let links = document.linkCount' \
        | m3_tree_scan | cut -d: -f1 | sort -n | uniq)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: M-3 whole-tree scanner OK (hits on lines 1, 3, 5, 7, 9 and 11 of 12)"
    else
        echo "audit-lint --self-test: M-3 whole-tree scanner DRIFTED — expected hits on lines 1 3 5 7 9 11, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # M-3 (whole tree) pins, one per site: the two Settings hand-offs pass;
    # a third Link( in the same file, a second link to a pinned destination
    # and a Link( in another file are offences; a pin with no hit is stale.
    pins=$'S.swift|Link(|Links.sendFeedback|mail\nS.swift|Link(|Links.rateOnTheAppStore|store'
    ok_hits=$'S.swift:1:Link(\t    Link(destination: Links.sendFeedback) {\nS.swift:5:Link(\t    Link(destination: Links.rateOnTheAppStore) {'
    j_ok=$(m3_tree_judge "$ok_hits" "$pins")
    j_third=$(m3_tree_judge "$ok_hits"$'\nS.swift:9:Link(\t    Link(destination: Links.website) {' "$pins")
    j_twice=$(m3_tree_judge "$ok_hits"$'\nS.swift:9:Link(\t    Link(destination: Links.sendFeedback) {' "$pins")
    j_other=$(m3_tree_judge "$ok_hits"$'\nT.swift:3:Link(\t    Link(destination: Links.sendFeedback) {' "$pins")
    j_stale=$(m3_tree_judge $'S.swift:1:Link(\t    Link(destination: Links.sendFeedback) {' "$pins")
    if [ -z "$j_ok" ] \
       && [ "$j_third" = "OFFENCE S.swift:9: Link( — not a pinned site" ] \
       && [ "$j_twice" = "OFFENCE S.swift: Link( with Links.sendFeedback — pinned once, found 2 times" ] \
       && [ "$j_other" = "OFFENCE T.swift:3: Link( — not a pinned site" ] \
       && [ "$j_stale" = "STALE S.swift Links.rateOnTheAppStore" ]; then
        echo "audit-lint --self-test: M-3 per-site pins OK (two pinned sites pass; a third site, a second hit on a pin and another file fail; a pin with no hit is stale)"
    else
        echo "audit-lint --self-test: M-3 per-site pins DRIFTED — ok='$j_ok' third='$j_third' twice='$j_twice' other='$j_other' stale='$j_stale'" >&2
        exit 1
    fi
    # AL-6 against six synthetic lines: a comment citing a register id (1)
    # and a string citing one (4) are the only hits; an arithmetic `p3-1`
    # (2), a marked line (3), a lower-case token (5) and a licence-number
    # literal with no hyphen (6) pass.
    expected=$'1\n4'
    actual=$(printf '%s\n' \
        '        // D12-155 fence: the OCR body stays one' \
        '        let y = p3-1' \
        '        // Shorthand:ok C12-118 cited on purpose' \
        '        let note = "see C12-118 for the split"' \
        '        // the al-6 rule is case-sensitive' \
        '        let id = "DL S4482911"' \
        | PATTERN="$AL6_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 shorthand rule OK (hits on lines 1 and 4 of 6; the comment and the string)"
    else
        echo "audit-lint --self-test: AL-6 shorthand rule DRIFTED — expected hits on lines 1 and 4, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (section reference) against seven lines: a planning `§` (1) and a
    # register `§` (7) are the hits; a public standard (2, 4, 6), a tracked
    # document (3) and a marked line (5) pass.
    expected=$'1\n7'
    actual=$(printf '%s\n' \
        '        // the plan §6 names this seam' \
        '        /// ISO 32000 §8.3.2' \
        '        // ENGINEERING.md §8' \
        '        // C11 §K.3.7.4.1' \
        '        // (§5.2) Shorthand:ok cited on purpose' \
        '        // 21 CFR §1301.11' \
        '        // registers/31- §B row 2' \
        | PATTERN="$AL6_SECTION_RE" EXEMPT="$AL6_SECTION_EXEMPT" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 section-reference rule OK (hits on lines 1 and 7 of 7)"
    else
        echo "audit-lint --self-test: AL-6 section-reference rule DRIFTED — expected hits on lines 1 and 7, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (markdown name) against nine lines: an untracked name (1), a
    # planning path (6) and an untracked versioned name (9) are the hits; a
    # design-token member (2), a tracked document (3), a file the line
    # writes (4), a sibling repository's path (5), a tracked release record
    # named in a commit message (7) and a tracked hyphenated document (8)
    # pass.
    expected=$'1\n6\n9'
    actual=$(printf '%s\n' \
        '        // see KEY-MANAGEMENT.md for the key' \
        '        .padding(.horizontal, ResectaTokens.Spacing.md)' \
        '        // ENGINEERING.md names the closure' \
        '        try text.write(to: dir.appendingPathComponent("SUMMARY.md"), atomically: true, encoding: .utf8)' \
        '        // logged in resecta-datapipeline/SOURCES.md' \
        '        // the plan is in sessions/notes-2026-10-06.md' \
        'RELEASES/1.3.1-identity.md is made by Scripts/release-identity.sh from' \
        '        // the attacker model is in THREAT-MODEL.md' \
        '        // the plan is in sessions/1.4.1-plan.md' \
        | PATTERN="$AL6_MDREF_RE" EXEMPT="$AL6_MDREF_EXEMPT" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 markdown-name rule OK (hits on lines 1, 6 and 9 of 9)"
    else
        echo "audit-lint --self-test: AL-6 markdown-name rule DRIFTED — expected hits on lines 1, 6 and 9, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (process word) against five lines: two comments with planning
    # words (1, 3) are the hits; the same word in code (2), a byte comment
    # (4) and ordinary prose (5) pass.
    expected=$'1\n3'
    actual=$(printf '%s\n' \
        '        // the ruled order; the error is nilled after' \
        '        let ruled = true // the flag the view reads' \
        '        // approved by the reviewer before the merge' \
        '        // UTF-8 bytes' \
        '        // the order the user chose' \
        | PATTERN="$AL6_PROCESS_RE" COMMENT_ONLY=1 OVERRIDE="Shorthand:ok" PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 process-word rule OK (hits on lines 1 and 3 of 5; the comment part only)"
    else
        echo "audit-lint --self-test: AL-6 process-word rule DRIFTED — expected hits on lines 1 and 3, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (step token) against seven lines: a step name in a comment (1, 6)
    # is the hit; generic parameters in code (2), a C standard (3), a Swift
    # Evolution id (4), an encoding (5) and a version (7) pass.
    expected=$'1\n6'
    actual=$(printf '%s\n' \
        '        // W4 lands this seam' \
        '        func f<T1, T2>() {}' \
        '        // C11 K.3.7.4.1' \
        '        // SE-0466' \
        '        // UTF-8 bytes' \
        '        // the T2 rung of the ladder' \
        '        // iOS 26 beta 3' \
        | PATTERN="$AL6_STEP_RE" COMMENT_ONLY=1 OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 step-token rule OK (hits on lines 1 and 6 of 7; the comment part only)"
    else
        echo "audit-lint --self-test: AL-6 step-token rule DRIFTED — expected hits on lines 1 and 6, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (author name) against two lines: the name in a comment (1) is the
    # hit; the developer-credit string (2) is code and passes.
    expected='1'
    actual=$(printf '%s\n' \
        '        // Jesse chose the order' \
        '                Text("Jesse Brookins")' \
        | PATTERN="$AL6_NAME_RE" COMMENT_ONLY=1 OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 author-name rule OK (a hit on line 1 of 2; the comment part only)"
    else
        echo "audit-lint --self-test: AL-6 author-name rule DRIFTED — expected a hit on line 1, got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (package key) against thirteen lines: a key in a comment (1), in
    # a data file's note (2), in a string (6) and in each further prefix,
    # G- H- J- L- M- with their tails (8 to 12), are the hits; `UTF-8` (3), a
    # plate (4), a marked line (5), `U-235` beside `SE-0466` (7) and the
    # clean ids of line 13 pass.
    expected=$'1\n2\n6\n8\n9\n10\n11\n12'
    actual=$(printf '%s\n' \
        '        // the U-Z9 paper sets the order' \
        '  "notes": "K-99x moved the cut",' \
        '        let charset = "UTF-8"' \
        '      "text": "Reg # IA-4",' \
        '        // Shorthand:ok C-999 cited on purpose' \
        '        let why = "as C-999 has it"' \
        '        // U-235 and SE-0466 are not keys' \
        '        // the G-99x reading' \
        '  "why": "as H-98 set it",' \
        '        let note = "J-97 moved it"' \
        '        // L-96 and U-Z9Q, kept' \
        '  "notes": "M-95a2 asked for it",' \
        '        // SHA-256, P-256, M-1, KI-26, T-12, PS-1 and [R-20] are no keys' \
        | PATTERN="$AL6_KEY_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 package-key rule OK (hits on lines 1, 2, 6 and 8 to 12 of 13)"
    else
        echo "audit-lint --self-test: AL-6 package-key rule DRIFTED — expected hits on lines 1, 2, 6 and 8 to 12 — got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (working name) against seven lines: a name in a note (1), a name
    # as a path segment (2) and a leader's name in a comment (3) are the
    # hits; words that run on (4, 5, 6) and a marked line (7) pass. The
    # lines with lane and a hyphen are joined when the test runs, so this
    # file holds none of them as written.
    expected=$'1\n2\n3'
    al6_lane=lane
    actual=$(printf '%s\n' \
        "  \"notes\": \"$al6_lane-q7 read the draft\"," \
        "  \"why\": \"kept at work/$al6_lane-q7/count/stream.json\"," \
        '        // leader-9 asked for the split' \
        '        let name = "plane-geometry"' \
        "        // the swim-$al6_lane-ab layout" \
        "        // $al6_lane-keeping is a word for cars" \
        "  \"notes\": \"$al6_lane-q7 Shorthand:ok cited on purpose\"," \
        | PATTERN="$AL6_SEAT_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 working-name rule OK (hits on lines 1, 2 and 3 of 7)"
    else
        echo "audit-lint --self-test: AL-6 working-name rule DRIFTED — expected hits on lines 1, 2 and 3 — got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6 (planning word) against four lines: `revision N` (1) and `orders
    # UPDATE` (2) are the hits; the same words otherwise (3, 4) pass.
    expected=$'1\n2'
    actual=$(printf '%s\n' \
        '  "notes": "Draft 4 (revision 5 of the paper)",' \
        '  "why": "orders UPDATE 17 A",' \
        '  "text": "the update orders",' \
        '  "rule": "revisions kept"' \
        | PATTERN="$AL6_DATA_WORD_RE" OVERRIDE="Shorthand:ok" CASE_SENSITIVE=1 PLAIN=1 perl -e "$SCAN_PERL" \
        | cut -d: -f1)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 planning-word rule OK (hits on lines 1 and 2 of 4)"
    else
        echo "audit-lint --self-test: AL-6 planning-word rule DRIFTED — expected hits on lines 1 and 2 — got: $(printf '%s' "$actual" | tr '\n' ' ')" >&2
        exit 1
    fi
    # AL-6's files (al6_kind) against eight paths: a Swift file and a string
    # catalogue are code; a test JSON, an engine fixture JSON and a source
    # text are data; a PDF fixture, a script and a JSON outside Tests/ and
    # Sources/ are not read.
    expected='code,code,data,data,data,-,-,-'
    actual=$(for p in A/B.swift L.xcstrings Tests/ResectaAppTests/Cases/x.json \
        Packages/RedactionEngine/Tests/RedactionEngineTests/Fixtures/vectors/v.json \
        Sources/ResectaApp/Resources/n.txt Tests/ResectaAppTests/Resources/f.pdf \
        Scripts/x.sh Mutants/x.json; do k=$(al6_kind "$p"); printf '%s\n' "${k:--}"; done | paste -sd, -)
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 files OK (Swift and string catalogues as code; test and source resources as data; PDF, script and other JSON not read)"
    else
        echo "audit-lint --self-test: AL-6 files DRIFTED — expected $expected, got: $actual" >&2
        exit 1
    fi
    # AL-6's commit pass, in a scratch repository built with plumbing (no
    # hook runs): a commit adds a working name to a test JSON and the next one
    # removes it. The range's whole diff is empty; the commit pass reports
    # the first commit's line once, with its commit.
    al6_tmp=$(mktemp -d "${TMPDIR:-/tmp}/al6-commits.XXXXXX")
    actual=$( (
        cd "$al6_tmp" && git init -q . && mkdir -p Tests/A || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        al6_tc() { printf "$3" > Tests/A/x.json && git add Tests/A/x.json && if [ -n "$1" ]; then git commit-tree "$(git write-tree)" -p "$1" -m "$2"; else git commit-tree "$(git write-tree)" -m "$2"; fi; }
        c0=$(al6_tc "" base '{\n  "rule": "x"\n}\n') && c1=$(al6_tc "$c0" plant '{\n  "rule": "x",\n  "notes": "leader-9 read it",\n  "why": "as U-Z9 set it",\n  "draft": "revision 7"\n}\n') \
            && c2=$(al6_tc "$c1" unplant '{\n  "rule": "x"\n}\n') || exit 1
        [ -z "$(git diff "$c0" "$c2")" ] || { echo "the scratch range is not empty"; exit 1; }
        RANGE="$c0..$c2"; al6_range_commits 2>&1 | sed "s/${c1:0:12}/C1/"
    ) )
    rm -rf "$al6_tmp"
    expected='AL-6 planning shorthand (package key): Tests/A/x.json:4:   "why": "as U-Z9 set it", (in commit C1)
AL-6 planning shorthand (working name): Tests/A/x.json:3:   "notes": "leader-9 read it", (in commit C1)
AL-6 planning shorthand (planning word): Tests/A/x.json:5:   "draft": "revision 7" (in commit C1)'
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 commit pass OK (a working name, a package key and a planning word one commit adds and the next removes are each reported once, with its commit)"
    else
        echo "audit-lint --self-test: AL-6 commit pass DRIFTED — expected the package-key, working-name and planning-word lines in commit C1, got: $actual" >&2
        exit 1
    fi
    # AL-6's message pass, in a scratch repository: a commit whose message
    # names a package key is reported on that message line; a marked line
    # passes and is printed as a note.
    al6_tmp=$(mktemp -d "${TMPDIR:-/tmp}/al6-messages.XXXXXX")
    actual=$( (
        cd "$al6_tmp" && git init -q . || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        tr0=$(git write-tree) && c0=$(git commit-tree "$tr0" -m base) \
            && c1=$(printf 'Follow the order as U-Z9 set it\n\nShorthand:ok U-Z8 cited on purpose\n' | git commit-tree "$tr0" -p "$c0") || exit 1
        RANGE="$c0..$c1"; al6_range_messages 2>&1 | sed "s/${c1:0:12}/C1/"
    ) )
    rm -rf "$al6_tmp"
    expected='AL-6 planning shorthand (package key): commit message C1:1: Follow the order as U-Z9 set it
AL-6 note: Shorthand:ok exempts this whole message line: commit message C1:3: Shorthand:ok U-Z8 cited on purpose'
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: AL-6 message pass OK (a key in a commit message is reported on its line; a marked line is a note)"
    else
        echo "audit-lint --self-test: AL-6 message pass DRIFTED — expected one package-key line and one note for commit C1, got: $actual" >&2
        exit 1
    fi
    # AL-6's commit pass on one commit of 45 clean test resources: every file
    # is read, none is reported, and the shell's open descriptors are as many
    # at the last file as at the first (bash 3.2 kept one open for each scan
    # that found nothing in each file, until it died past about 256).
    al6_tmp=$(mktemp -d "${TMPDIR:-/tmp}/al6-many.XXXXXX")
    actual=$( (
        cd "$al6_tmp" && git init -q . && mkdir -p Tests/A || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        c0=$(git commit-tree "$(git write-tree)" -m base) || exit 1
        for i in $(seq 1 45); do printf '{\n  "case": %s\n}\n' "$i" > "Tests/A/x$i.json"; done
        git add Tests/A && c1=$(git commit-tree "$(git write-tree)" -p "$c0" -m many) || exit 1
        eval "al6_file_read() $(declare -f al6_file | sed 1d)"
        al6_fds=""
        al6_file() { al6_fds="$al6_fds $(ls /dev/fd | wc -l)"; al6_file_read "$@"; }
        RANGE="$c0..$c1"; FAIL=0; al6_range_commits 2>/dev/null
        set -- $al6_fds; first="$1"; eval "last=\${$#}"
        echo "files=$# offences=$FAIL fds=$([ "$first" = "$last" ] && echo flat || echo "$first to $last")"
    ) )
    rm -rf "$al6_tmp"
    if [ "$actual" = "files=45 offences=0 fds=flat" ]; then
        echo "audit-lint --self-test: AL-6 many files OK (45 clean files in one commit, each read; open descriptors flat from the first to the last)"
    else
        echo "audit-lint --self-test: AL-6 many files DRIFTED — expected files=45 offences=0 fds=flat, got: $actual" >&2
        exit 1
    fi
    # AL-6 fails closed: with `git` made to fail on a commit's own diff, and
    # then on its message, the commit pass and the message pass each report
    # what they could not read, never "no offences".
    al6_tmp=$(mktemp -d "${TMPDIR:-/tmp}/al6-closed.XXXXXX")
    actual=$( (
        cd "$al6_tmp" && git init -q . && mkdir -p Tests/A || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        c0=$(git commit-tree "$(git write-tree)" -m base) || exit 1
        printf '{\n  "rule": "x"\n}\n' > Tests/A/x.json
        git add Tests/A && c1=$(git commit-tree "$(git write-tree)" -p "$c0" -m clean) || exit 1
        RANGE="$c0..$c1"
        git() { if [ "$1 ${2:-}" = "diff-tree -p" ]; then return 3; fi; command git "$@"; }
        FAIL=0; al6_range_commits 2>/dev/null; diff=$FAIL
        git() { if [ "$1" = log ]; then return 4; fi; command git "$@"; }
        FAIL=0; al6_range_messages 2>/dev/null; message=$FAIL
        unset -f git
        FAIL=0; al6_range_commits 2>/dev/null; al6_range_messages 2>/dev/null; clean=$FAIL
        echo "diff=$([ "$diff" -gt 0 ] && echo red || echo green) message=$([ "$message" -gt 0 ] && echo red || echo green) clean=$([ "$clean" -eq 0 ] && echo green || echo red)"
    ) )
    rm -rf "$al6_tmp"
    if [ "$actual" = "diff=red message=red clean=green" ]; then
        echo "audit-lint --self-test: AL-6 fails closed OK (a commit's diff and a message that cannot be read each fail; the same range read whole passes)"
    else
        echo "audit-lint --self-test: AL-6 fails closed DRIFTED — expected diff=red message=red clean=green, got: $actual" >&2
        exit 1
    fi
    # Every check that reads a producer fails closed, AL-6's too. The lint runs
    # whole on a scratch repository (two Swift files added under Sources/ and
    # Packages/, project.yml changed), once for each producer, with a shim for
    # git, perl and awk first on PATH that fails the producer's call (the Nth
    # call whose words match): each run fails and names what it could not
    # read; AL-2, which only warns, warns and names it. Unshimmed, the same
    # range passes; a range that only deletes reads the commit list, and one
    # that adds project.yml reads it as new, with nothing unread.
    lp_tmp=$(mktemp -d "${TMPDIR:-/tmp}/lint-producers.XXXXXX")
    actual=$( (
        cd "$lp_tmp" && mkdir repo shim && cd repo && git init -q . || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        printf '# x\n' > README.md && mkdir -p Sources/A Packages/RedactionEngine/Sources && printf 'let a = 1\n' > Sources/A/a.swift
        printf '%s\n' 'name: X' 'targets:' '  ResectaApp:' '    resources:' '      - path: R/known.json' > project.yml
        git add -A && c0=$(git commit-tree "$(git write-tree)" -m base) || exit 1
        r0=$(git commit-tree "$(git mktree < /dev/null)" -m empty) || exit 1
        printf 'let b = 2\n' > Sources/A/b.swift && printf 'let c = 3\n' > Packages/RedactionEngine/Sources/c.swift
        printf '%s\n' 'name: X' 'targets:' '  ResectaApp:' '    platform: iOS' '    resources:' '      - path: R/known.json' > project.yml
        git add -A && c1=$(git commit-tree "$(git write-tree)" -p "$c0" -m "Add two files") || exit 1
        git rm -q --cached Sources/A/a.swift && c2=$(git commit-tree "$(git write-tree)" -p "$c1" -m "Remove a file") || exit 1
        printf '%s\n' '#!/bin/sh' 'me=${0##*/}' 'real=$(PATH=$SHIM_REAL_PATH command -v "$me")' \
            'if [ -n "${SHIM_FAIL:-}" ] && printf "%s\n" "$me $* PATTERN=${PATTERN:-} PLAIN=${PLAIN:-} PINS=${PINS:+set}" | /usr/bin/grep -Eq -- "$SHIM_FAIL"; then' \
            '    n=$(( $(cat "$SHIM_COUNT" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$SHIM_COUNT"' \
            '    [ "$n" -ne "${SHIM_NTH:-1}" ] || exit 7' 'fi' 'exec "$real" "$@"' > ../shim/git || exit 1
        cp ../shim/git ../shim/perl && cp ../shim/git ../shim/awk && chmod +x ../shim/git ../shim/perl ../shim/awk || exit 1
        lp_run() { # name, range, the call's words (ERE), N, the start of the line the lint prints
            local real_path="$PATH"
            rm -f "$lp_tmp/count"
            PATH="$lp_tmp/shim:$real_path" SHIM_REAL_PATH="$real_path" SHIM_FAIL="$3" SHIM_NTH="$4" SHIM_COUNT="$lp_tmp/count" \
                "$BASH" "$SELF" --range "$2" >/dev/null 2>"$lp_tmp/err" && rc=0 || rc=$?
            if [ -z "$3" ]; then [ "$rc" -eq 0 ] && printf '%s=green ' "$1" || printf '%s=red(%s) ' "$1" "$rc"
            elif [ "$rc" -eq 1 ] && /usr/bin/grep -q "^$5" "$lp_tmp/err"; then printf '%s=red ' "$1"
            elif [ "$rc" -eq 0 ] && /usr/bin/grep -q "^$5" "$lp_tmp/err"; then printf '%s=warned ' "$1"
            else printf '%s=missed(%s) ' "$1" "$rc"; fi
        }
        lp_run clean "$c0..$c1" "" 1 ""
        lp_run staged "$c0..$c1" '^git diff --name-only --diff-filter=AM ' 1 "audit-lint could not read the paths the change adds or changes"
        lp_run commits "$c1..$c2" '^git rev-list --no-merges -n 1 ' 1 "audit-lint could not read the commits of"
        lp_run M-1 "$c0..$c1" 'PATTERN=.*flawlessly' 1 "audit-lint could not read M-1's added lines of"
        lp_run M-3 "$c0..$c1" 'PATTERN=\\b\(URLSession' 1 "audit-lint could not read M-3's added lines of"
        lp_run M-3-files "$c0..$c1" '^git ls-files -- Sources/' 1 "audit-lint could not read M-3's list of the shipping Swift files"
        lp_run M-3-scan "$c0..$c1" 'PATTERN=.*CFSocketCreate' 1 "audit-lint could not read M-3's whole-tree scan of"
        lp_run M-3-pins "$c0..$c1" 'PINS=set' 1 "audit-lint could not read M-3's pins judged"
        lp_run M-4 "$c0..$c1" 'waiting = 1' 1 "audit-lint could not read M-4's scan of"
        lp_run M-5 "$c0..$c1" 'PATTERN=.*PKCanvasView' 1 "audit-lint could not read M-5's added lines of"
        lp_run M-6 "$c0..$c1" '^git diff --name-only --diff-filter=A ' 1 "audit-lint could not read M-6's list of the files the change adds"
        lp_run AL-7-files "$c0..$c1" '^git ls-files -- Sources/' 2 "audit-lint could not read AL-7's list of the shipping Swift files"
        lp_run AL-7-scan "$c0..$c1" '^awk .*characterBounds' 1 "audit-lint could not read AL-7's scan of"
        lp_run AL-2-before "$c0..$c1" 'intargets' 1 "AL-2 warning: could not read the ResectaApp resources: block of project.yml before the change"
        lp_run AL-2-after "$c0..$c1" 'intargets' 2 "AL-2 warning: could not read the ResectaApp resources: block of project.yml after the change"
        lp_run AL-2-new "$r0..$c1" "" 1 ""
        /usr/bin/grep -q 'AL-2 warning: could not read' "$lp_tmp/err" && printf 'AL-2-new-read=missed '
        lp_run AL-6-scan "$c0..$c1" 'PATTERN=.*\(D12\|C12' 1 "AL-6 could not read [^ ]*\.swift (AL-6 planning shorthand"
        lp_run AL-6-commits "$c0..$c1" '^git rev-list --no-merges --reverse ' 1 "AL-6 could not list the commits of .*: none was checked"
        lp_run AL-6-paths "$c0..$c1" '^git diff-tree --no-commit-id --name-only ' 1 "AL-6 could not list the paths of commit"
        lp_run AL-6-diff "$c0..$c1" '^git diff-tree -p ' 1 "AL-6 could not read [^ ]*\.swift (in commit"
        lp_run AL-6-messages "$c0..$c1" '^git rev-list [0-9a-f]{40}\.\.' 1 "AL-6 could not list the commits of .*: no message was checked"
        lp_run AL-6-message "$c0..$c1" '^git log -1 --format=%B ' 1 "AL-6 could not read the commit message"
        lp_run AL-6-message-scan "$c0..$c1" 'PLAIN=1 ' 1 "AL-6 could not read commit message"
    ) )
    rm -rf "$lp_tmp"
    expected='clean=green staged=red commits=red M-1=red M-3=red M-3-files=red M-3-scan=red M-3-pins=red M-4=red M-5=red M-6=red AL-7-files=red AL-7-scan=red AL-2-before=warned AL-2-after=warned AL-2-new=green AL-6-scan=red AL-6-commits=red AL-6-paths=red AL-6-diff=red AL-6-messages=red AL-6-message=red AL-6-message-scan=red '
    if [ "$actual" = "$expected" ]; then
        echo "audit-lint --self-test: producers fail closed OK (21 producers, 12 outside AL-6 and 7 in it, each made to fail, fail the lint and are named; AL-2's 2 warn and are named; the range passes unshimmed, and a project.yml the range adds reads as new)"
    else
        echo "audit-lint --self-test: producers fail closed DRIFTED — expected $expected, got: $actual" >&2
        exit 1
    fi
    # The whole lint on one commit of 180 clean files (60 Swift files under
    # Sources/, 60 under Packages/, 60 test resources), run with the shell
    # allowed 24 open descriptors: every loop over files or lines must give
    # back what it opens, or bash 3.2 runs out partway and the scans after
    # that read nothing ("Too many open files").
    lf_tmp=$(mktemp -d "${TMPDIR:-/tmp}/lint-many.XXXXXX")
    actual=$( (
        cd "$lf_tmp" && git init -q . || exit 1
        export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid
        printf '# x\n' > README.md && mkdir -p Sources/A Packages/RedactionEngine/Sources Tests/A || exit 1
        git add -A && c0=$(git commit-tree "$(git write-tree)" -m base) || exit 1
        for i in $(seq 1 60); do
            printf 'let a%s = %s\n' "$i" "$i" > "Sources/A/a$i.swift"
            printf 'let c%s = %s\n' "$i" "$i" > "Packages/RedactionEngine/Sources/c$i.swift"
            printf '{\n  "case": %s\n}\n' "$i" > "Tests/A/x$i.json"
        done
        git add -A && c1=$(git commit-tree "$(git write-tree)" -p "$c0" -m "Add many files") || exit 1
        ( ulimit -n 24 && "$BASH" "$SELF" --range "$c0..$c1" ) >/dev/null 2>"$lf_tmp/err" && rc=0 || rc=$?
        echo "rc=$rc out-of-descriptors=$(/usr/bin/grep -c 'Too many open files' "$lf_tmp/err")"
    ) )
    rm -rf "$lf_tmp"
    if [ "$actual" = "rc=0 out-of-descriptors=0" ]; then
        echo "audit-lint --self-test: many files OK (the whole lint over 180 clean files with 24 descriptors allowed: green, none ran out)"
    else
        echo "audit-lint --self-test: many files DRIFTED — expected rc=0 out-of-descriptors=0, got: $actual" >&2
        exit 1
    fi
    # AL-5's scanner call fails closed: a missing scanner and a crashing
    # one both return 1; a scanner that reports an offence returns 0 with
    # the offence line.
    st="$(mktemp -d)"
    printf 'import Testing\n' > "$st/T.swift"
    printf 'raise RuntimeError("scanner crash")\n' > "$st/crash.py"
    printf 'import sys\nprint(sys.argv[2] + ":3: silent guard")\nsys.exit(1)\n' > "$st/report.py"
    al5_ok=1
    al5_scan "$st/missing.py" "$st/T.swift" >/dev/null && al5_ok=0
    al5_scan "$st/crash.py" "$st/T.swift" >/dev/null && al5_ok=0
    [ "$(al5_scan "$st/report.py" "$st/T.swift")" = "$st/T.swift:3: silent guard" ] || al5_ok=0
    rm -rf "$st"
    if [ "$al5_ok" = 1 ]; then
        echo "audit-lint --self-test: AL-5 scanner call OK (missing and crashing scanners fail closed; an offence is reported)"
        exit 0
    fi
    echo "audit-lint --self-test: AL-5 scanner call DRIFTED — a missing or crashing scanner was read as clean, or an offence was lost" >&2
    exit 1
fi

for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in *.swift|*.xcstrings|*.md) ;; *) continue ;; esac
    keyword=""
    case "$path" in *.swift) keyword=1 ;; esac
    read_all "M-1's added lines of $path" scan_added "$path" "$M1_RE" "LegalPhrases:safe" "$keyword"
    while IFS= read -r off; do
        [ -z "$off" ] || violate "M-1 forbidden phrase: $path:$off"
    done <<< "$READ_OUT"
done

# ── M-3 banned networking symbols (Sources/ + Packages/RedactionEngine/) ─
M3_RE='\b(URLSession|URLRequest|NWConnection|NWPathMonitor|WKWebView)\b'
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in *.swift) ;; *) continue ;; esac
    case "$path" in Sources/*|Packages/RedactionEngine/*) ;; *) continue ;; esac
    read_all "M-3's added lines of $path" scan_added "$path" "$M3_RE" "Networking:exempt SafariView"
    while IFS= read -r off; do
        [ -z "$off" ] || violate "M-3 banned networking symbol: $path:$off"
    done <<< "$READ_OUT"
done

# ── M-3 (whole tree): the call-shaped networking surface of the shipping source ─
# Every tracked Swift file under Sources/ and Packages/RedactionEngine/, the
# engine's test tree excluded by name (the app and UI test trees live under
# Tests/, outside both roots), is scanned with M3_TREE_RE above, in both
# modes, so the gate holds for the whole tree on every run and not only for
# the lines a change adds. Each hit must be a pinned site (M3_TREE_PINNED:
# path, symbol, anchor, reason — one pin per site); a hit at any other site
# or a second hit on one pin is an offence, and a pinned site that no longer
# matches is reported so the pin is removed.
m3_tree_hits=""
read_all "M-3's list of the shipping Swift files" git ls-files -- 'Sources/*.swift' 'Packages/RedactionEngine/*.swift' ':(exclude)Packages/RedactionEngine/Tests/*'
while IFS= read -r path; do
    [ -f "$path" ] || continue
    read_all "M-3's whole-tree scan of $path" m3_tree_scan < "$path"
    while IFS= read -r hit; do
        [ -z "$hit" ] || m3_tree_hits="$m3_tree_hits$path:$hit"$'\n'
    done <<< "$READ_OUT"
done <<< "$READ_OUT"
read_all "M-3's pins judged against the whole-tree hits" m3_tree_judge "$m3_tree_hits" "$M3_TREE_PINNED"
while IFS= read -r verdict; do
    case "$verdict" in
        "OFFENCE "*) violate "M-3 networking symbol in the shipping source (whole tree): ${verdict#OFFENCE }" ;;
        "STALE "*) echo "audit-lint: M-3 pinned site no longer matches (${verdict#STALE }) — remove its pin" >&2 ;;
    esac
done <<< "$READ_OUT"

# ── M-4 @AppStorage inside @Observable (whole-file state machine) ──────
# Walks each staged .swift file. Tracks @Observable class bodies via brace
# depth; flags any @AppStorage declaration inside one. Note: synthesized
# attributes on App/View structs are fine — only @Observable class bodies
# are banned (that is the M-4 rule).
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in *.swift) ;; *) continue ;; esac
    [ -f "$path" ] || continue
    read_all "M-4's scan of $path" perl -e '
        my $waiting = 0; my $in_obs = 0; my $depth = 0;
        while (<>) {
            chomp;
            my $body = $_;
            if ($body =~ /^\s*\@Observable\b/) { $waiting = 1; next; }
            if ($waiting) {
                if ($body =~ /\bclass\b/) {
                    $waiting = 0; $in_obs = 1;
                    my $o = ($body =~ tr/{//);
                    my $c = ($body =~ tr/}//);
                    $depth = $o - $c;
                    if ($body =~ /\@AppStorage\b/) { print "$.: $body\n"; }
                    $in_obs = 0 if $depth <= 0;
                    next;
                }
                if ($body =~ /\S/ && $body !~ /^\s*\/\//) { $waiting = 0; }
            }
            if ($in_obs) {
                if ($body =~ /\@AppStorage\b/) { print "$.: $body\n"; }
                my $o = ($body =~ tr/{//);
                my $c = ($body =~ tr/}//);
                $depth += $o - $c;
                $in_obs = 0 if $depth <= 0;
            }
        }
    ' "$path"
    while IFS= read -r off; do
        [ -z "$off" ] || violate "M-4 @AppStorage inside @Observable class: $path:$off"
    done <<< "$READ_OUT"
done

# ── M-5 banned APIs (Sources/ + Packages/) ─────────────────────────────
M5_RE='\b(PKCanvasView)\b|\bPDFPage\.draw\b'
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in *.swift) ;; *) continue ;; esac
    case "$path" in Sources/*|Packages/*) ;; *) continue ;; esac
    read_all "M-5's added lines of $path" scan_added "$path" "$M5_RE" ""
    while IFS= read -r off; do
        [ -z "$off" ] || violate "M-5 banned API: $path:$off"
    done <<< "$READ_OUT"
done

# ── M-6 LOC ceilings ────────────────────────────────────────────────────
# 1500 strict cap on the search-sheet hub; 700 cap on newly-added .swift
# files anywhere. Modified non-hub files are warnings-only (per stale-file
# policy) and not enforced.
HUB="Sources/ResectaApp/Views/SearchAndRedactSheet.swift"
HUB_CAP=1500
NEW_CAP=700

ADDED=()
read_all "M-6's list of the files the change adds" diff_names A
while IFS= read -r path; do
    [ -z "$path" ] || ADDED+=("$path")
done <<< "$READ_OUT"

for path in ${STAGED[@]+"${STAGED[@]}"}; do
    [ "$path" = "$HUB" ] || continue
    [ -f "$path" ] || continue
    loc=$(wc -l < "$path" | tr -d ' ')
    [ "$loc" -gt "$HUB_CAP" ] && violate "M-6 hub LOC cap exceeded: $path is $loc LOC (cap $HUB_CAP)"
done

# ${ADDED[@]+...}: expanding an empty array under `set -u` is fatal on
# bash 3.2 (the runner's /bin/bash); the parameter-expansion guard makes
# the loop a no-op instead when no files were added.
for path in ${ADDED[@]+"${ADDED[@]}"}; do
    case "$path" in *.swift) ;; *) continue ;; esac
    [ -f "$path" ] || continue
    loc=$(wc -l < "$path" | tr -d ' ')
    [ "$loc" -gt "$NEW_CAP" ] && violate "M-6 new-file LOC cap exceeded: $path is $loc LOC (cap $NEW_CAP)"
done

# ── AL-1 XcodeGen sync ─────────────────────────────────
# project.pbxproj is GENERATED from project.yml; landing a project.yml
# change without a regenerate means every local build/test ran against a
# stale project. AL-* are this script's own checks; M-* belong to
# CONTRIBUTING "What every change passes" (M-1, M-3..M-6 are the
# mechanical rules this script enforces above; that page lists them with
# their override markers and is never referenced here beyond its name).
PBXPROJ="ResectaApp.xcodeproj/project.pbxproj"
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    [ "$path" = "project.yml" ] || continue
    if [ -n "$RANGE" ]; then
        echo "AL-1 skipped in range mode: the pbxproj is gitignored and regenerated from project.yml before the lint runs"
        break
    fi
    if git ls-files --error-unmatch "$PBXPROJ" >/dev/null 2>&1; then
        # Tracked pbxproj: the regenerated file must land in the same commit.
        pbx_staged=0
        for staged_path in ${STAGED[@]+"${STAGED[@]}"}; do
            [ "$staged_path" = "$PBXPROJ" ] && pbx_staged=1
        done
        [ "$pbx_staged" -eq 1 ] \
            || violate "AL-1 project.yml staged but $PBXPROJ not staged — run ./regenerate.sh and stage it"
    else
        # Gitignored-generated pbxproj (current policy): demand a
        # regenerate after the last project.yml edit. mtime tripwire —
        # xcodegen always writes the pbxproj after reading project.yml.
        if [ ! -f "$PBXPROJ" ] || [ "$PBXPROJ" -ot "project.yml" ]; then
            violate "AL-1 project.yml staged but $PBXPROJ is missing or older than project.yml — run ./regenerate.sh"
        fi
    fi
done

# ── AL-2 app-target resources: block is a silent no-op (warn-only) ─────
# The ResectaApp target's resources: block
# silently enumerates nothing; a new `- path:` entry there never reaches
# the bundle. Route shipped resources through sources: instead (the
# SampleDocument.pdf precedent; BundleContentsTests guards the critical
# set). Warning only — does not block the commit.
warn() { printf '%s\n' "$1" >&2; }

list_app_target_resources() {
    perl -e '
        my $intargets = 0; my $target = ""; my $inres = 0;
        while (<>) {
            chomp;
            if (/^targets:\s*$/) { $intargets = 1; next; }
            if ($intargets && /^\S/) { $intargets = 0; }
            if ($intargets && /^  ([A-Za-z0-9_-]+):\s*$/) { $target = $1; $inres = 0; next; }
            if ($intargets && $target eq "ResectaApp" && /^    resources:\s*$/) { $inres = 1; next; }
            if ($inres) {
                if (/^      - path:\s*(\S+)/) { print "$1\n"; next; }
                if (/^ {0,4}\S/) { $inres = 0; }
            }
        }
    '
}

resource_entry_known() {
    local entry="$1" known="$2" line
    while IFS= read -r line; do
        [ "$line" = "$entry" ] && return 0
    done <<< "$known"
    return 1
}

for path in ${STAGED[@]+"${STAGED[@]}"}; do
    [ "$path" = "project.yml" ] || continue
    # A project.yml the change adds had no resources before it; any other
    # copy that cannot be read is named, and its entries are not compared.
    before_rev=HEAD; [ -z "$RANGE" ] || before_rev="$RANGE_BASE"
    head_resources=""
    if git cat-file -e "$before_rev:project.yml" 2>/dev/null; then
        head_resources=$(show_before project.yml | list_app_target_resources) && rc=0 || rc=$?
        if [ "$rc" -ne 0 ]; then
            warn "AL-2 warning: could not read the ResectaApp resources: block of project.yml before the change (exit $rc): it was not checked"
            continue
        fi
    fi
    staged_resources=$(show_after project.yml | list_app_target_resources) && rc=0 || rc=$?
    if [ "$rc" -ne 0 ]; then
        warn "AL-2 warning: could not read the ResectaApp resources: block of project.yml after the change (exit $rc): it was not checked"
        continue
    fi
    while IFS= read -r entry; do
        [ -n "$entry" ] || continue
        resource_entry_known "$entry" "$head_resources" \
            || warn "AL-2 warning: '$entry' added to the ResectaApp resources: block — that block silently fails to enumerate; route it through sources: (see project.yml comment / BundleContentsTests)"
    done <<< "$staged_resources"
done

# ── AL-3 sample-statement dual-copy byte identity ─
# The shipped first-run statement lives in TWO repo locations that must stay
# byte-identical (three names, ONE SHA): the app-bundle copy and the engine
# test fixture. The SHA is pinned on both sides (BundleContentsTests app-side,
# SampleStatementSnapshotTests engine-side, both against
# 992ca054…ce18fa20); this is the commit-time cmp backstop. Triggers whenever
# either copy is staged.
SAMPLE_APP="Resources/SampleDocument.pdf"
SAMPLE_ENGINE="Packages/RedactionEngine/Tests/RedactionEngineTests/Fixtures/TestResources/sample-bank-statement.pdf"
sample_touched=0
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in "$SAMPLE_APP"|"$SAMPLE_ENGINE") sample_touched=1 ;; esac
done
if [ "$sample_touched" -eq 1 ]; then
    if [ ! -f "$SAMPLE_APP" ] || [ ! -f "$SAMPLE_ENGINE" ]; then
        violate "AL-3 sample-statement dual-copy: a copy is missing ($SAMPLE_APP / $SAMPLE_ENGINE) — both must exist and match"
    elif ! cmp -s "$SAMPLE_APP" "$SAMPLE_ENGINE"; then
        violate "AL-3 sample-statement dual-copy DIFFERS: $SAMPLE_APP vs $SAMPLE_ENGINE — the statement is FROZEN (three names, one SHA); re-sync the copies"
    fi
fi

# ── AL-5 silent test guard (added lines of test files) ──────────────────
# A test that returns before its first assertion reports PASS with zero
# assertions. `Scripts/lint-silent-guards.py` walks every test body in a
# file (comments and strings blanked; closures, nested funcs and computed
# properties skipped) and names each guard whose early return precedes the
# first assertion-like token. This check keeps the offences whose guard
# line this change ADDED, so a pre-existing guard elsewhere in the file is
# not re-reported. The two accepted shapes: `try #require(...)` for a
# resource the repository tracks; `TestGate.skip(...)` before the `return`
# for an environmental gate. Same-line marker: `SilentGuard:ok <reason>`.
# The scanner beside this script comes first — in CI that is the base
# branch's copy, so a change cannot edit the scanner it is gated by — then
# the checkout's own. A missing or failing scanner is an offence, never a
# skip.
AL5_SCANNER="$(cd "$(dirname "$0")" && pwd)/lint-silent-guards.py"
[ -f "$AL5_SCANNER" ] || AL5_SCANNER="$REPO_ROOT/Scripts/lint-silent-guards.py"
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    case "$path" in *Tests/*.swift) ;; *) continue ;; esac
    [ -f "$path" ] || continue
    added="$(diff_added_hunks "$path" | perl -ne 'if (/^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/) { my ($s, $n) = ($1, defined $2 ? $2 : 1); print "$_\n" for ($s .. $s + $n - 1); }')"
    [ -n "$added" ] || continue
    if ! offences="$(al5_scan "$AL5_SCANNER" "$path")"; then
        violate "AL-5 silent-guard scanner missing or failed on $path ($AL5_SCANNER)"
        continue
    fi
    while IFS= read -r off; do
        [ -n "$off" ] || continue
        line="${off#"$path":}"; line="${line%%:*}"
        if printf '%s\n' "$added" | /usr/bin/grep -qx "$line"; then
            violate "AL-5 silent test guard: $off"
        fi
    done <<< "$offences"
done

# ── AL-6 planning shorthand on added lines ──────────────────────────────
# Shipped source, tests, string tables and the test and source resources
# describe mechanisms; they never cite the private planning that scheduled
# the work, and a reader of the repository has no way to resolve such a
# citation. This check reports, on each added line of a .swift or
# .xcstrings file and of a text resource under a Tests/ or Sources/ folder
# (al6_kind, defined with M-1 above), a token in the register-identifier
# shape (AL6_RE) as an offence, and likewise the shapes defined beside it:
# a Markdown name the repository does not track, a package key and a
# working name; in code, a section sign with no standard or repository document
# named on the line, and a planning-process word, a step token and the
# maintainer's first name (in the comment part of the line only); in a
# resource, a planning word. The pre-commit hook blocks the commit and the
# pull-request gate fails; each message names the shape. Same-line marker:
# `Shorthand:ok <reason>`. In range mode each commit of the range is read
# on its own as well (al6_range_commits; its messages end `(in commit
# <id>)`; a merge is read only through the range's whole diff), and so is
# each commit's message (al6_range_messages). The mechanical twin of the datapipeline's
# hygiene gate (scripts/hygiene_gate.py there scans the whole tree; this
# one scans the lines a change adds).
for path in ${STAGED[@]+"${STAGED[@]}"}; do
    kind=$(al6_kind "$path")
    [ -n "$kind" ] || continue
    al6_file "$path" "$kind" ""
done
if [ -n "$RANGE" ]; then al6_range_commits; al6_range_messages; fi

# ── AL-7 (whole tree): no per-character bounds from PDFPage ─────────────
# PDFPage.characterBounds(at:) runs one index late for each line break before
# the character (FB14843671), so the shipping source reads a character's box
# from its own PDFSelection instead (TextLayerExtractor.extractCharacters).
# Every tracked Swift file under Sources/ and Packages/RedactionEngine/, the
# engine's test tree excluded (its probe of the fault calls it on purpose),
# is scanned in both modes; a call outside a `//` comment is an offence.
read_all "AL-7's list of the shipping Swift files" git ls-files -- 'Sources/*.swift' 'Packages/RedactionEngine/*.swift' ':(exclude)Packages/RedactionEngine/Tests/*'
while IFS= read -r path; do
    [ -f "$path" ] || continue
    read_all "AL-7's scan of $path" awk '{ code = $0; sub(/\/\/.*/, "", code); if (code ~ /characterBounds\(at:/) print NR }' "$path"
    while IFS= read -r off; do
        [ -z "$off" ] || violate "AL-7 PDFPage.characterBounds(at:) in the shipping source (read the box from a PDFSelection): $path:$off"
    done <<< "$READ_OUT"
done <<< "$READ_OUT"

# ── Summary ─────────────────────────────────────────────────────────────
if [ "$FAIL" -gt 0 ]; then
    printf '\naudit-lint: %d offence(s); commit blocked.\n' "$FAIL" >&2
    printf 'Reference: CONTRIBUTING.md "What every change passes" (M-1, M-3..M-6 mechanical) and this script'"'"'s AL-1..AL-7\n' >&2
    exit 1
fi
exit 0
