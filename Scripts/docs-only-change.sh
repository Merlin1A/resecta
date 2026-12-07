#!/usr/bin/env bash
# Decides whether a pull request changes only documents, for the hosted
# gates' short path (.github/workflows/ci.yml, sim-suite.yml).
#
#   Scripts/docs-only-change.sh <base-sha> <head-sha>
#   Scripts/docs-only-change.sh --self-test
#
# A change is documents-only when every path it adds, changes or deletes,
# against the merge base of <base-sha> and <head-sha>, is a Markdown file
# at the repository root other than EULA.md and PRIVACY.md (the app bundles
# those two; project.yml), or a Markdown file directly in RELEASES/ (the
# release identity records, which no build, test or lint reads). Renames are listed as a delete and an add
# (--no-renames), so a file moved into or out of that set is seen on both
# sides. A path in any other folder, any other extension (README.MD included), a
# name with a control character, an empty list, or any failure to compute
# the list means the full path.
#
# Exit 0: documents-only. Exit 1: not documents-only. Any other exit (bad
# arguments, no merge base, a git failure): the caller takes the full path,
# since it treats every exit but 0 the same way.
set -euo pipefail

is_doc() { # one path → 0 when it is a root Markdown document the app does not bundle
    local f="$1" lower
    [ -n "$f" ] || return 1
    case "$f" in *[![:print:]]*) return 1 ;; esac
    case "$f" in
        RELEASES/*/*) return 1 ;;
        RELEASES/*) ;;
        */*) return 1 ;;
    esac
    case "$f" in *.md) ;; *) return 1 ;; esac
    lower="$(printf '%s' "$f" | tr '[:upper:]' '[:lower:]')"
    case "$lower" in eula.md|privacy.md) return 1 ;; esac
    return 0
}

classify() { # NUL-separated paths on stdin → 0 documents-only, 1 not
    local n=0 f
    while IFS= read -r -d '' f; do
        n=$((n + 1))
        if ! is_doc "$f"; then
            printf 'not a root document: %q\n' "$f"
            return 1
        fi
        printf 'document: %s\n' "$f"
    done
    if [ "$n" -eq 0 ]; then
        echo "no changed files"
        return 1
    fi
    return 0
}

decide() { # base head → 0 documents-only, 1 not, 2 could not tell
    local mb list rc=0
    mb="$(git merge-base "$1" "$2")" || { echo "no merge base for $1 and $2" >&2; return 2; }
    list="$(mktemp)"
    git diff --name-only --no-renames -z "$mb" "$2" > "$list" || { rm -f "$list"; echo "git diff failed" >&2; return 2; }
    classify < "$list" || rc=$?
    rm -f "$list"
    return "$rc"
}

self_test() {
    local fails=0 want got name
    # Lists: expected exit, a name, then the paths.
    one() {
        want="$1"; name="$2"; shift 2
        got=0
        printf '%s\0' "$@" | classify > /dev/null || got=$?
        if [ "$got" -eq "$want" ]; then echo "ok    $name"; else echo "FAIL  $name (exit $got, want $want)"; fails=1; fi
    }
    one 0 "one root document"                   README.md
    one 0 "several root documents"              CHANGELOG.md KNOWN_ISSUES.md SECURITY.md
    one 1 "a Swift file beside a document"      README.md Sources/ResectaApp/App.swift
    one 1 "a document in a folder"              Sources/README.md
    one 1 "a document in .github"               .github/ISSUE_TEMPLATE/bug_report.md
    one 0 "a release identity record"           RELEASES/1.4.0-identity.md
    one 0 "a record beside a root document"     RELEASES/1.4.0-identity.md CHANGELOG.md
    one 1 "a document deeper in RELEASES"       RELEASES/old/1.0.0-identity.md
    one 1 "another file in RELEASES"            RELEASES/1.4.0-identity.json
    one 1 "releases/ in lower case"             releases/1.4.0-identity.md
    one 1 "EULA.md alone"                       EULA.md
    one 1 "PRIVACY.md beside a document"        README.md PRIVACY.md
    one 1 "eula.md in lower case"               eula.md
    one 1 "README.MD in capitals"               README.MD
    one 1 "a workflow beside a document"        README.md .github/workflows/ci.yml
    one 1 "this script"                         Scripts/docs-only-change.sh
    one 1 "project.yml"                         project.yml
    one 1 "a name with a newline"               "$(printf 'README.md\nSources/a.swift')"
    # An empty list: classify reads nothing.
    got=0; printf '' | classify > /dev/null || got=$?
    if [ "$got" -eq 1 ]; then echo "ok    an empty list"; else echo "FAIL  an empty list (exit $got)"; fails=1; fi

    # Real git: renames and deletes through decide().
    local repo; repo="$(mktemp -d)"
    (
        cd "$repo"
        git init -q -b main .
        git -c user.name=t -c user.email=t@t commit -q --allow-empty -m root
        mkdir -p Sources
        printf 'let a = 1\n' > Sources/a.swift
        printf '# readme\n' > README.md
        printf '# eula\n' > EULA.md
        git add -A && git -c user.name=t -c user.email=t@t commit -q -m base
    )
    t() { # want name commands…
        want="$1"; name="$2"; shift 2
        ( cd "$repo" && git checkout -q -B case main && eval "$*" && git add -A && git -c user.name=t -c user.email=t@t commit -q -m case )
        got=0; ( cd "$repo" && decide main case > /dev/null 2>&1 ) || got=$?
        if [ "$got" -eq "$want" ]; then echo "ok    git: $name"; else echo "FAIL  git: $name (exit $got, want $want)"; fails=1; fi
    }
    t 0 "a README edit"                         "printf 'more\n' >> README.md"
    t 1 "a Swift file renamed to a root document" "git mv Sources/a.swift NOTES.md"
    t 1 "a root document renamed into Sources" "git mv README.md Sources/README.md"
    t 1 "a Swift file deleted"                  "git rm -q Sources/a.swift"
    t 1 "EULA.md edited"                        "printf 'more\n' >> EULA.md"
    t 1 "a README edit and a Swift edit"        "printf 'more\n' >> README.md; printf 'let b = 2\n' >> Sources/a.swift"
    # Main moves on (a Swift change) after the branch is cut; the branch only
    # edits the README. Against the merge base that is documents-only; a
    # diff against main's tip would wrongly list the Swift file.
    ( cd "$repo" && git checkout -q -B behind main && printf 'x\n' >> README.md && git add -A \
        && git -c user.name=t -c user.email=t@t commit -q -m docs && git checkout -q main \
        && printf 'let c = 3\n' >> Sources/a.swift && git add -A && git -c user.name=t -c user.email=t@t commit -q -m moved )
    got=0; ( cd "$repo" && decide main behind > /dev/null 2>&1 ) || got=$?
    if [ "$got" -eq 0 ]; then echo "ok    git: judged against the merge base, not main's tip"; else echo "FAIL  git: judged against the merge base, not main's tip (exit $got, want 0)"; fails=1; fi
    got=0; ( cd "$repo" && decide main 0000000000000000000000000000000000000000 > /dev/null 2>&1 ) || got=$?
    if [ "$got" -ne 0 ]; then echo "ok    git: an unknown head is not documents-only (exit $got)"; else echo "FAIL  git: an unknown head passed"; fails=1; fi
    rm -rf "${repo:?}"

    if [ "$fails" -eq 0 ]; then echo "docs-only-change --self-test: OK"; return 0; fi
    echo "docs-only-change --self-test: FAILED"; return 1
}

case "${1:-}" in
    --self-test) self_test ;;
    -*|"") echo "usage: $0 <base-sha> <head-sha> | --self-test" >&2; exit 64 ;;
    *) [ $# -eq 2 ] || { echo "usage: $0 <base-sha> <head-sha> | --self-test" >&2; exit 64; }
       decide "$1" "$2" ;;
esac
