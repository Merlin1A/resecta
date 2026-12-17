# Mutants

Each file here is a deliberate bug, kept as a patch, that the tests named in its header must fail on.
The patch headers are the index: each gives the property, the area, the test command and the tests
that must go red, and any note. `grep -h '^Property:' Mutants/*.patch` lists them; no other list is kept.
A mutant shows that a check's tests can fail: if a patch applies and every named
test still passes, the tests do not pin the property the patch breaks.

## How to run one

1. Make a scratch worktree at the commit under review: `git worktree add --detach ../mutant-check <commit>`.
2. In it, `git apply Mutants/<name>.patch`.
3. Run the test command in the patch's header (it names the Xcode, the scheme and the tests; some patches have two commands, and one gives its own steps).
4. Every test listed under "Must go red" must fail. Record the result, then remove the worktree.

The person who reviews a change runs its mutants; its author does not. A patch is named `<area>-<property>.patch`.
A mutant that no test can expose because another guard already makes it harmless has no patch. A `Note:`
line marked EQUIVALENT in the header of the mutant caught in its place gives it, with its reason.
A patch whose code is gone is deleted; its history stays in git.
