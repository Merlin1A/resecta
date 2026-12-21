# Mutants

Each file here is a deliberate bug, kept as a patch, that the tests named in its header must fail on.
The patch headers are the index: each gives the property, the area, the test command and the tests
that must go red, and any note. `grep -h '^Property:' Mutants/*.patch` lists them.
A mutant shows that a check's tests can fail: if a patch applies and every named
test still passes, the tests do not pin the property the patch breaks.

## Which ones are kept

`KEPT.tsv` names the patches kept for good and gives each one of these words for what it guards against:

- `leak`: content a person marked, or the original's hidden data, survives in the file.
- `false-clear`: a check, a warning, a confirmation or a stop that should speak stays quiet.
- `loss`: a crash, a hang, lost work or the wrong file.
- `miss`: Search or Scan leaves something out and does not say so.
- `privacy`: content or a search term reaches a place it should not, or a file's protection is weakened.
- `instrument`: a reading the rest rely on (what was painted, what a release build holds) passes although it read nothing.
- `searchable`: the Searchable export's own code, and nothing else.

Every patch in this folder is on the list, and a test holds the two to each other. A new patch is stored only if one
of these words is true of it, and the change that adds it adds its line; a change that deletes a patch takes its line
out. Any other bug planted to see a new test fail is run at review and not stored.

## How to run one

1. Make a scratch worktree at the commit under review: `git worktree add --detach ../mutant-check <commit>`.
2. In it, `git apply Mutants/<name>.patch`.
3. Run the test command in the patch's header (it names the Xcode, the scheme and the tests; some patches have two commands, and one gives its own steps).
4. Every test listed under "Must go red" must fail. Record the result, then remove the worktree.

The person who reviews a change runs its mutants; its author does not. A patch is named `<area>-<property>.patch`.
A mutant that no test can expose because another guard already makes it harmless has no patch. A `Note:`
line marked EQUIVALENT in the header of the mutant caught in its place gives it, with its reason.
A patch whose code is gone is deleted; its history stays in git.
