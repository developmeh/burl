# `mutation/` — phase 1 of #532's runner

**What this is:** enough of the mutation loop to produce the
**affine-survivor rate** honestly, and nothing else. It is not the whole
tool. `docs/design/0005-mutation-testing-mechanism.md` is the design;
ADR-0043 is the decision. Read §7 of the design before changing anything
here — every guard in `lib.sh` exists because of a paragraph in it.

    mutation/run.sh <worktree> <sites-file> <out-dir> [full-run-budget]

`<sites-file>` is `path:line:OPERATOR:token`, as `sites.awk` emits it.
**Feed it a sample.** A rate does not need the population, and the whole
population is days.

## The pieces

| file | what it does |
|---|---|
| `sites.awk` | operator set v1 → one line per mutable site |
| `strip-heredocs.awk` | blanks heredoc bodies before `sites.awk` sees them |
| `mutate.awk` | applies one mutation, through a length-preserving string mask |
| `affine.sh` | the name-affine spec file for a source file, or nothing |
| `junit.awk` | failing example **identities** out of `--junit_output` XML |
| `lib.sh` | the guards — every one refuses rather than warning |
| `run.sh` | the loop |

## Which way it fails, which is the thing to know before trusting it

**Every known failure mode of this instrument produces FEWER survivors.**
An unrestored tree, a baseline whose run never happened, a baseline
missing a failure it should hold — three independent mechanisms, one
direction, and **exit status 0 in all three**. The artefact is a
survivors file and a survivors file is read as a to-do list, so a list
that is too short has no natural discovery path.

**A run that comes back with suspiciously few survivors is a suspect
run**, not a good result. Nothing here is known to invent a survivor, so
the reverse needs no such suspicion.

That is why the guards refuse instead of warning, and why they test for a
**presence** rather than checking an exit status:

- `mut_require_private_cache` — the run binary is
  `$CRYSTAL_CACHE_DIR/crystal-run-<basename>.tmp`, **one per cache dir**
  (`crystal/compiler/crystal/util.cr:29`), so a shared cache means
  compiling your tree and running somebody else's binary. #541 measured
  that going wrong three times in eight, one of them silently.
- `mut_assert_clean` — before the baseline as well as in the loop.
- `mut_assert_landed` — the only step that compares **two independent
  readings of the same line**, which is how the heredoc over-count was
  caught.
- `mut_assert_ran` — a floor on **testcases recorded**, because a green
  suite and a suite that did not run produce the same artefact.
- `mut_reap_or_refuse` — by executable path, never by pattern; `pgrep -f`
  matches the shell running it and the neighbours too.

## Two traps that cost an afternoon

- **`crystal spec --junit_output <dir>` writes NOTHING when `<dir>`
  already exists.** It creates the directory when absent, which is why it
  looks like it takes one — so the natural `mkdir -p` first is exactly
  the silent case. Pass an explicit `<dir>/output.xml`.
- **Crystal writes `<testcase …>` and its `<failure …/>` on separate
  lines.** A line-oriented parser finds every testcase and never a
  failure. `junit.awk` reads the whole file as one record.

## Running it

`CRYSTAL_CACHE_DIR` must be set to a directory nothing else uses, or the
runner refuses. Use a dedicated scratch worktree, never a lane's — the
loop mutates tracked files in place and restores with
`git checkout -- .`.

## What has and has not been exercised

**No mutant has completed end to end.** Not one has gone
apply → build → affine → restore and come out the other side with a
verdict. What *is* exercised, live:

- **both baselines**, verified in both directions — `backend 1709
  testcases / 0 non-passing identities`, `ui 1291 / 1`, that one being
  ADR-0043's red-by-construction `help_text_spec.cr:23`, found by
  identity and excluded from the oracle
- **the affine precheck**, which is how the standalone-compile problem
  was found at all
- **six guards firing on real occurrences**, none of them contrived:
  `assert_landed` on a heredoc over-count, `assert_ran` on a baseline
  that never executed and again on an affine file that could not
  compile, `assert_clean` on a ceiling-killed run and on its own author
  editing the worktree mid-run, and `require_private_cache` on every
  start

The loop past the affine step — full-suite fallback, killing sets,
`AFFINE-SURVIVOR` and `SURVIVED` — has **never run**. The
affine-survivor rate this phase exists to produce does not exist yet.
