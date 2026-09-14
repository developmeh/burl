# Design: how a mutation run is shaped, and what it costs

Status: draft — 2026-09-13

The decision is [ADR 0043](../adr/0043-a-mutation-run-covers-both-suites-whole-and-is-budgeted-by-when.md):
both suites in full, budgeted by *when* rather than by *what*. This
document is the mechanism underneath it and the measurements that
constrain it. Nothing here is built.

Ticket: #532. Sibling epic: #518 (code shape, where this is test meaning).

---

## 1. What one mutant is

A mutant is **one line, one edit, one suite run, one verdict**. Not a
batch: two mutations in one run cannot be attributed, and the first kill
hides the second.

The verdict is three-valued, and the third is the one this project keeps
learning about:

| verdict | meaning |
|---|---|
| **killed** | an example failed that did not fail in the baseline |
| **survived** | no new example failed — nothing asserts this line |
| **not applied** | the edit did not land; **no result at all** |
| **did not finish** | the run was killed or timed out; **also no result** |

**A mutation that did not land and a guard that did not fire produce
identical output.** That was measured three separate times on
2026-09-12, each followed by a green run that read for a moment as *"the
guard is blind"*. So *not applied* is not an error case bolted on; it is
a verdict the tool must be able to reach and must never collapse into
*killed*.

**And *did not finish* must never collapse into *survived*.** It was met
twice while measuring §3 — a `notes.cr` mutant SIGKILLed at 19.5 minutes
and a retry still running past 22 — and the cause turned out to be
neither the mutant nor memory. `top` during it: **81.5% idle, 13.2%
iowait**, with a second Crystal spec run and somebody's
`burl-coverage-spec` alongside. The suite was starved of disk, not stuck.

That is the whole reason it needs its own verdict rather than a default:
on a contended box a timeout says something about the box, and scoring
it as *survived* would report the machine as a finding about the tests.

The evidence is the diff. Every mutant's record carries the applied
hunk, and a run whose diff is empty is discarded rather than scored.

## 2. What the oracle compares

**Failing example identities against a baseline, never a count.**

    baseline  := { example ids that fail with no mutation applied }
    killed    := ∃ id ∈ (failures under mutation) \ baseline

A count-based oracle is wrong here for a reason that is already true in
this tree rather than hypothetical. The local `ui` suite is **red by
construction**: `help_text_spec.cr:23` asserts a generated file that only
the nix buildPhase produces, and the spec's own comment says so —

> every derivation that actually runs `crystal spec` also ran the real
> `nix build .#burl-ui` buildPhase to produce the source tree it specs
> against

Measured: `1195 examples, 1 failures` locally with nothing mutated. Under
a count oracle every mutant in that suite is *killed*, including one that
kills nothing. Under `--fail-fast` the run can abort on the baseline
failure and call that a kill — in the run measured here it aborted on a
real kill instead, by spec file ordering, which is nobody's design.

**The known instance is fixable and the rule still stands.** One command
makes the local `ui` baseline green:

    nix shell nixpkgs#scdoc nixpkgs#mandoc -c bash -c '
      mkdir -p generated
      bs=$(printf "\010")
      scdoc < ../docs/man/burl-ui.1.scd | mandoc -T utf8 \
        | sed "s/.$bs//g" | expand -t8 > generated/burl-ui-help.txt'

Measured: 2767 bytes, and `help_text_spec.cr` goes to `2 examples, 0
failures`. Fix it **and** diff the baseline, because the next
environment-dependent example will not announce itself either.

The baseline is taken **immediately before each run**, not cached. A
baseline from an hour ago is a statement about a tree that has since
moved.

## 3. Cost, measured

One machine, `burl-lane-532-design` off `e10dc0ea`, private warm
`CRYSTAL_CACHE_DIR` per suite, one mutation at a time with its diff
recorded before each run.

**Read the caveat before the tables.** This box ran other work
throughout — a second measurement, and later somebody's `nix` build of
`burl-coverage-spec` at load average 6.4. Absolute seconds are upper
bounds. A **ratio survives contention when it is larger than the noise
floor**, and the noise here is roughly 2x; so the 45x below is a
finding and the 1.2x is not.

### backend — 1603 examples, 8 pending

| run | total | suite's own run | result |
|---|---|---|---|
| cold: build + run, empty cache | 519.8 s | 8:07 | 1603, 0 failures |
| build only | 26.9 s | — | — |
| run only, cached binary | 496.9 s | 8:16 | 1603, 0 failures |
| **M-leaf, full suite** (`task_dates.cr`) | **488.6 s** | 7:47 | 5 failures — killed |
| M-core, full suite (`notes.cr`) | 1167.5 s | — | **SIGKILLed at 19.5 min** |
| **M-leaf, affine spec file only** | **10.8 s** | 7.2 ms | 16 examples, 2 failures — killed |
| M-leaf, `--fail-fast` | 593.8 s | 9:34 | aborted at 766 of 1603 |

### ui — 1195 examples

| run | total | suite's own run | result |
|---|---|---|---|
| cold: build + run | 39.1 s | 30.3 s | 1195, **1 failure** (environment, §2) |
| **mutant, full suite** (`regions.cr`) | **50.5 s** | 41.7 s | 7 failures — 6 kills + the env one |
| mutant, `--fail-fast` | 10.3 s | 5.3 ms | aborted at 4 examples |
| **mutant, affine spec file only** | **4.4 s** | 0.9 ms | 23 examples, 6 kills |

### Seconds per mutant, which is what the design owed

**backend ≈ 490 s (8.2 min) full, ≈ 11 s affine-first.
ui ≈ 50 s full, ≈ 4.4 s affine-first.**

The two suites are shaped **oppositely** and a single intuition does not
serve both:

- **ui is compile-bound.** ~9 s of every mutant is Crystal rebuilding the
  aggregate, against a 30–42 s run.
- **backend is run-bound, overwhelmingly.** Compile is 21–33 s against a
  **~8 minute** run — about 95% of the cost — and run-to-run variance
  (7:47 against 8:16 for identical work) is larger than the entire
  compile.

### The lever that paid, and the one that did not

**Affine-first paid, and by more than expected: 45x on the backend**
(10.8 s against 488.6 s) and 11x on ui. That ratio is far outside the
noise floor, and it is the whole economics of a whole-tree run.

It is an **ordering**, not a filter, which is what makes it available
under a ruling that forbids narrowing: run the name-affine spec file
first; if it goes red the mutant is killed; if it survives, the full
suite still runs and the denominator is untouched. Only killed mutants
get cheaper. Crystal has no line coverage, so as a *filter* this was
always a guess and a wrong guess silently shrinks the population — as an
*ordering* it can only be wrong about speed.

**`--fail-fast` is unresolved and the measurement cannot settle it.** On
ui it looked like a 5x saving (10.3 s against 50.5 s). On backend it came
back **slower** than the full run — 593.8 s stopping at 766 examples
against 488.6 s running all 1603 — but that run overlapped somebody
else's `nix` build at load 6.4, and a 1.2x difference does not survive a
2x noise floor. What the backend run does show, independently of load, is
that **example cost is not uniform**: stopping at 48% of the examples did
not stop at 48% of the time. Whatever `--fail-fast` is worth, it is not
the fraction of examples skipped.

### A mutant that does not finish is a third cost, with two causes

Two runs against `notes.cr` did not complete, and **they did not fail for
the same reason** — which is the point, because the exit status cannot
tell them apart.

**The mutation itself.** Inverting a cycle guard at `notes.cr:1345`
(`!= 0` → `== 0`) made the suite reach 444 examples, stop progressing 93
seconds in, and never recover. Not starvation: the worker was **spinning
at 91.5% CPU**. A mutant can put the program into a state no example
terminates from, and that is a property of the mutation rather than of
the machine.

**The machine.** Separately, while a second `notes.cr` mutant ran, `top`
read **81.5% idle, 13.2% iowait** with another lane's Crystal spec run
and a `burl-coverage-spec` on the same ext4 journal — #379's signature,
1603 examples each building their own `.burl` and fsyncing every commit.
A contended box stretches a run without anything being wrong with the
mutant at all.

**So *did not finish* needs its own verdict and a per-mutant timeout, and
the verdict must never collapse into *survived*.** One of these two
causes is a finding about the code and the other is a finding about the
afternoon, and a runner that scores either as *survived* reports the
wrong one.

Two diagnostic traps met while establishing this, both worth inheriting:

- **Diagnose the worker, not the wrapper.** Reading `wchan` on
  `.crystal-wrapper` shows it futex-waiting — on its own child. That
  reads as a deadlock and is not one; the child was spinning. The first
  diagnosis was wrong for exactly this reason and was corrected by
  looking one process down.
- **`kill -9` on the wrapper orphans the spec binary.** The killed run
  kept going for **29 minutes**, reparented, underneath a subsequent
  measurement — which came back about 4× slow and had to be discarded and
  re-run. Kill the **process group**, and check for survivors by exe path
  afterwards rather than assuming the kill took.

(The OOM question was raised and cannot be answered from this account:
`journalctl -k` returns `-- No entries --` with exit 0, which is also
what it returns when it cannot read the kernel log. The CPU and iowait
readings are what settle each case, not the absence in that log.)

### Fan-out is bounded by I/O, and on this suite it is worse than that

Paul's standing instruction is to fan out over subagents for long
operations. For `ui` that is straightforwardly good. **For `backend` on
this box it is counterproductive**, and the reason is the section above:
fanning out multiplies concurrent spec runs, and concurrent spec runs
are what starve each other while the CPUs sit idle.

**Measured by accident, which is the cleanest evidence in this
document.** One orphaned spec binary — a `kill -9` that took the wrapper
and left the worker — ran unnoticed underneath a later timing for 29
minutes. That measurement came back **about 4× slow** and had to be
discarded and re-run. Nobody chose to run two; one extra was enough.

#379 measured the lever that changes this — `TMPDIR` on tmpfs took a
backend check from **19:17 to 4:05** with memory untouched. That figure
was taken at **361** examples; the suite is **1603** now, so
`CLAUDE.md`'s number for the fsync argument is stale by a factor of four
and a budget computed from it would be wrong in the optimistic direction.

**The tmpfs lever is what makes fan-out worth anything here**, and it has
never been tested against a mutation run. Paul declined to gate the
design on measuring it, so it is an option rather than a precondition —
and it is the only one that could move the ~8 minute figure at all.

**This does not overrule the standing instruction.** It is the one
operation measured to backfire under it, with the reason on the record,
so the next person fanning out over specs here knows to fix `TMPDIR`
first rather than discovering the contention as a slow afternoon.
### What a delegated mutant must return

If mutants are farmed out, the boundary is where *not applied* and *did
not finish* become invisible: a subagent reporting "no survivors" and a
subagent whose mutation never applied produce identical text. So a
delegated mutant's report is not a verdict, it is an artefact:

- the **diff** of the applied hunk, non-empty
- the baseline failing-id set and the mutated failing-id set
- the wall clock and whether the run completed
- the verdict **derived** from those, not asserted alongside them

A report missing the diff is discarded. This is the same rule ADR-0023's
framework property (b) states for architecture matchers, and the same one
#518 phase 0 shipped its checks under.

### The population, counted

Non-blank non-comment lines, which is a rough upper bound on mutable
lines rather than a mutant count:

| region | lines | in scope? |
|---|---|---|
| `backend/src` | 14,498 | yes |
| `ui/src` excluding `app*.cr` | 5,657 | yes |
| `ui/src/app*.cr` | **14,030** | **no** — nothing links it |

**The excluded region is 41% of the combined source and is larger than
the whole in-scope `ui` population.** That is the concrete form of ADR
0043's requirement to label the denominator: the standing number
describes about 59% of this code, and the 41% it omits is the interface
the person reporting bugs actually touches.

Multiply the per-mutant seconds by whatever mutant density is chosen and
the whole-tree run is an overnight job at best. That is not an argument
against it; it is what *"be judicious about when we run them"* means in
seconds.

## 4. The two run shapes

### Per-diff, and its population is `last-tag..HEAD`

**Amended 2026-09-14.** This section read *"mutates the lines a branch
changed"* and *"blocks a merge"*. Both are superseded by Paul's ruling of
2026-09-13, recorded on #532:

> *"if we are talking about the mutation gate this should be a pre
> release check not a per lane check"*

So it is **not** in `just check`, **not** a merge precondition, and
**not** run by a lane on its own worktree. Those readings are all
available from the word *gate* and none survives the ruling.

**A branch diff is a per-lane population by construction**, which is
exactly what the ruling removes — so the diff is `last-tag..HEAD`: what
has accumulated since the last release, measured at the moment somebody
is about to make the next one. That is the same population the release
notes describe, which is the point: it is the set a person is already
deciding about.

Three things that population needs, none of which a plain `git diff`
gives:

- **Moves must be excluded.** A release diff here is dominated by them —
  `v1.50.0..v1.50.1` is 5,732 added against 5,226 deleted source lines,
  which is one file split into eight. (Re-measured on this tree on
  2026-09-14 rather than carried across: `git diff --numstat` over the
  source globs, 5,732/5,226; 97 spec lines added; 145 `app*.cr` lines
  added. All three as reported.) A line whose content is present in
  the pre-image is not new code and mutating it re-asks a question the
  previous release already answered.
- **It must be filtered to the population**, and the filter is the same
  require closure §3 uses: source only, and nothing `app*.cr`. The same
  `v1.50.0..v1.50.1` diff carries 97 spec lines and 145 `app*.cr` lines
  that no spec binary links.
- **It must print what it excluded.** A denominator arrived at by three
  silent subtractions is a number whose name nobody can check.

**Measured over three real release ranges, 2026-09-14.** Added lines in
the population, classified, then run through operator set v1:

| range | added | comment | code | moved out | mutable lines | **mutants** | mutants with **no** move-exclusion |
|---|---|---|---|---|---|---|---|
| `v1.48.0..v1.49.0` | 934 | 603 | 297 | 19 | 278 | **92** | 95 |
| `v1.49.1..v1.50.0` | 737 | 386 | 322 | 53 | 269 | **68** | 74 |
| `v1.50.0..v1.50.1` | 5,587 | 3,328 | 2,023 | 1,466 | 557 | **17** | **416** |

**So an ordinary release is 68–92 mutants — twelve to seventeen minutes
of affine pass, and under an hour even if a tenth of them reach the full
suite.** The per-diff half of this epic is cheap. It is the whole-tree
half that is days.

**And move-exclusion is not a refinement, it is the difference between a
three-minute gate and a ninety-minute one.** On the two ordinary releases
it changes the count by 4–8% and looks like a nicety. On the refactor
release it is **24x** — 416 mutants against 17 — because `tools.cr`
splitting into eight files presents every moved line as new. It matters
exactly when the release is a refactor, which is exactly when the gate
would otherwise be most expensive and least informative: 399 of those 416
mutants re-ask a question the previous release already answered.

**Two things the table says that the epic's framing does not.**

- **About 60% of every release's added lines are comments** (603 of 934,
  386 of 737, 3,328 of 5,587). *Lines changed* overstates the mutable
  population by roughly two and a half times before any move-exclusion at
  all, so it is the wrong denominator to quote and the wrong one to
  budget from.
- **The move filter needs a triviality floor or it eats the diff.** Every
  added line whose trimmed text appears anywhere in the pre-image is
  "moved" — which is true of `end`, `else` and every closing brace. On
  `v1.50.0..v1.50.1` the unfiltered rule matched 2,012 of 2,023 code
  lines. The floor used here is *content of twelve characters or more*,
  which keeps structural lines in the population and costs nothing,
  because a bare `end` has no mutable site anyway.

**And a zero population is a third outcome, not a pass and not a
refusal.** A release touching only `app*.cr` or only the UI has no
in-scope changed lines, and that is the ordinary case rather than an
error — refusing there blocks a release for a reason that is not about
the tests, and passing silently claims a gate ran. It reports *no
in-scope lines changed*, names the release range, and says which
exclusion emptied it.
### Whole-tree ratchet

Produces the standing number. Its artefact is a file of **named
survivors** — file, line, mutation applied — which ratchets: a survivor
that disappears is progress, a new one is a finding, and the file is the
record of both. Counts are reported as *attempted* and *survived*, never
as a percentage.

**Its absence must be loud.** Paul's own stated risk is that the slow one
stops being run and nobody notices, and this project's failure mode is a
number that keeps being quoted after it stopped updating. Staleness fails
toward noise.

## 5. What this cannot see, stated where it will be read

**Mutation testing cannot see an example that asserts nothing about a
line another example already asserts.**

Measured on #531: an example named *"keeps a carried line's position
relative to the clauses around it"* never exercised interleaving, because
its third fixture clause was refused by `MAX_CONTEXT_LINES`. Two runs of
one mutation — corrected fixture, 2 failures; original weak fixture, 1
failure — and **the mutant was killed either way**.

So the gate reports that line covered and says nothing about the example
claiming to test it. A per-diff gate scoped as *"no surviving mutants in
the diff"* would have passed that file throughout.

The unit is the line. A survivor is a line nobody asserts. There is no
signal here for *this example asserts less than its name*, and a run that
reports full marks is not making that claim.

## 6. Out of scope, with the reason

- **`app_*.cr`.** `ui/spec/spec_helper.cr` never requires `app.cr`, and
  zero `ui/spec` files reach `App`. Every mutant there survives trivially
  because no spec binary links it. Measured twice independently, for
  unrelated reasons. The render corpus is the instrument that reaches
  that surface and is a later phase with its own ticket.
- **A score.** See ADR 0043.
- **Any carve-out or mutant cap.** Ruled out; the budget is *when*.

## 7. The verdict set and the restoration assertion are one decision

**Added 2026-09-14.** Two findings arrived separately — *a mutant that
does not compile is a fifth verdict* and *there is no restoration step* —
and they are the same decision, because **what a mutant leaves behind is
what the next mutant's verdict is computed from.**

### The states a mutant can leave the tree in

Not four verdicts but seven states, and the discriminator that matters is
not which verdict was reached:

| # | state | is a process still holding this tree? | safe to continue from? |
|---|---|---|---|
| 1 | not yet applied | no | yes |
| 2 | applied, verified present | no | yes |
| 3 | applied, **build failed** (stillborn) | no — the compiler exited and said why | **yes** |
| 4 | applied, ran, finished | no | yes |
| 5 | applied, ran, timed out, worker reaped | no | yes |
| 6 | applied, ran, timed out, **worker survived** | **yes** | **no** |
| 7 | runner itself died mid-mutant | unknown | **no, and unrecoverable from the tree alone** |

**Stillborn is the safest state on the list, not a dangerous one.** The
compiler exited by itself, nothing was spawned, and the tree holds
exactly one hunk. The dangerous state is the surviving worker: the tree
still holds the mutation *and* a live process is reading it, so restoring
races a reader. Crystal delivers signals through its event loop and a
tight loop never yields — `timeout 20` returns 124 with the worker alive,
reparented to pid 1, still at 100% CPU — so state 6 is reachable and is
not hypothetical.

### The decision

**Restore unconditionally, assert the tree afterwards, and refuse rather
than continue when a process is still alive against it.**

    assert_clean(population)                  # before anything at all
    baseline = run()                          # failing example identities
    assert_clean(population)                  # the baseline changed nothing

    for each mutant:
      assert_clean(population)                # (a) nothing carried over
      apply(mutant)
      assert_diff_is_exactly(mutant.hunk)     # (b) it landed, and ONLY it
      built  = build()                        # separate step, on purpose
      ran    = built ? run_with_deadline() : nil
      reap_or_refuse()                        # (c) nothing alive on this tree
      restore(mutant)
      assert_clean(population)                # (d) it came back

- **(b) subsumes the existing rule and strengthens it.** ADR-0043 already
  requires evidence the edit landed; *diff equals exactly this hunk* also
  says nothing **else** landed, which is what catches a tree that a
  previous mutant left dirty.
  It is also **the only step in the loop that compares two independent
  readings of the same line** -- the site the counter found against the
  edit the mutator placed -- which is how the heredoc over-count above
  was caught. That is the reason it is a hard assertion and not a log
  line, and the reason not to delete it later as defensive tidiness.
- **(c) is the timeout finding promoted from tidy-up to a precondition.**
  `timeout -k` escalation, then a sweep by executable path, then **assert
  zero survivors**. A sweep whose result nobody reads is state 6 with
  extra steps.

  **And "by executable path" means the CACHE, not the worktree — the
  first implementation swept the wrong one and could never match.**
  Measured on a real `crystal spec`: the worker's `exe` is
  `$CRYSTAL_CACHE_DIR/crystal-run-<basename>.tmp` and the compiler's is
  in the nix store. Everything the loop runs is `nix develop … crystal
  …`, so **the worktree holds source and never an executable**, and a
  sweep of it returns zero on every run — the same answer as *nothing
  alive*, immediately in front of the restore. The cache is the right
  population and a precise one, because `require_private_cache` has
  already refused unless it belongs to this run alone.
- **Restore is not conditional on the verdict**, because the verdict is
  exactly what you cannot trust when the loop has gone wrong.

### Why the interaction is not symmetric: an unrestored tree FLATTERS

This is the reason the two findings had to be decided together.

If a mutation is left on disk, every later mutant is a **double** mutant,
and two simultaneous mutations are *more* likely to break something than
one. So an unrestored tree biases the run toward **fewer survivors** —
and the survivors file is the artefact. The failure is not noise around a
number, it is a systematically optimistic number **plus the silent
erasure of the original survivor**, which was the finding.

It is also self-concealing: the next run's baseline is taken on the
mutated tree, absorbs that mutant's kills, and from then on the mutation
is invisible rather than wrong. Hence **assert_clean before the
baseline**, not only inside the loop.

### Stillborn is detected by a positive test, not by an absence

The obvious discriminator is *no JUnit file was written*. That is
absence-shaped, and it cannot separate *the compiler refused* from *the
binary crashed before writing anything* — two facts about different
systems.

**Splitting build from run makes both a positive test.** `build()`
exiting non-zero **is** stillborn, reported with the compiler's message.
A binary that exists and produced no JUnit is a *did-not-finish*, and
which kind is then recorded at kill time rather than diagnosed
afterwards: utime against wall clock, process state, and `wchan`. A
spinning mutant reads `R` with utime ≈ wall; a starved one reads `S` in
`do_epoll_wait` or a journal wait with utime ≈ 0. A row carrying those is
attributable when somebody reads it; a row without them is "the
afternoon" forever.

### The chain, and where each verdict leaves the denominator

    generated
      − stillborn         the type checker caught it -- a fact about the
      = attempted         COMPILER, and not about the tests
          − did-not-finish  no verdict -- a fact about the machine, or
          = judged          about this mutant's semantics
              killed / survived

**Stillborn leaves both the survivors file and the denominator**, and
prints as its own count. A stillborn mutant filed as a survivor is a
named finding about the tests that is really a fact about the type
checker — the direction that matters, because a survivors file is read as
a to-do list.

**`judged` is the denominator any ratio is taken over**, and all five
counts print beside it. *Attempted / survived* alone hides three of them.

### The killing-example set is bought, not discarded

The second decision, and it is smaller than it looks once the numbers are
put beside it.

`--fail-fast` stops at the first example that fails, so a mutant's
**killing set** collapses to one name. Running on gives the whole set,
which is a second artefact for free: **examples that kill nothing in the
file they are named for** — a partial detector for exactly the ceiling §5
says this instrument cannot see.

| | cost | buys | fails |
|---|---|---|---|
| **`--fail-fast`** | a 1.2x saving that **sits under this box's ~2x noise floor and has never been confirmed** | one killer name per mutant | the weak-example signal, and §8 already lists the quiet-box re-run this would need to justify itself |
| **run on** | ≤1.2x, un-re-measured | the full killing set, per mutant, per suite | nothing measured |

**Buy the set.** The saving being discarded is real; the saving being
*kept* has never been shown to exist above noise, and it is paid for with
the only free signal available for a limit this design otherwise just
declares. The acceptance criterion — *the gate says which example killed
which mutant* — already requires at least one name, so this is a step
further along a road already taken rather than a new cost.

**One condition, or the set credits the wrong examples.** JUnit
distinguishes `<failure>` (an assertion) from `<error>` (an exception),
and a mutant killed **only** by `<error>` died of a crash, not of an
assertion — every example downstream of a raising `before_each` then
appears in its killing set having asserted nothing. Label each kill
by-assertion or by-exception. A killing set that does not separate them
reads as evidence about the suite and is partly evidence about one
`before_each`.

### This instrument's errors are not symmetric, and all three known ones flatter

**Added 2026-09-14, after building phase 1 and finding two of the three
in the runner itself within an hour.**

| mechanism | what it does | direction |
|---|---|---|
| a mutation left on disk | every later mutant is a **double** mutant, and two break more than one | **fewer survivors** |
| a baseline whose run never happened | every mutant compares against an empty failure set, so all read KILLED | **fewer survivors** |
| a baseline missing a failure it should hold | that failure looks **new** under every mutant, so all read KILLED | **fewer survivors** |

**Three independent mechanisms, one direction.** The artefact is a
survivors file, a survivors file is read as a to-do list, and a to-do
list that is too short has no natural discovery path — nobody goes
looking for the item that is not on it. Compare the unrestored tree's
own self-concealment: the next baseline absorbs the mutation and it stops
being wrong, it becomes invisible.

**So there is no known failure mode that INVENTS a survivor**, and that
has an operational consequence worth more than the three cautions
separately: **a short survivors file is never self-evidently good news.**
Nothing in the output distinguishes *few survivors because the tests are
strong* from *few survivors because the harness broke*, and the second is
the tool's best-looking output.

**A run that comes back with suspiciously few survivors is a suspect
run.** Re-read its `assert_ran` counts and its baseline before quoting
it, the same way a red check gets its enumeration checked. The reverse —
a run with **more** survivors than expected — needs no such suspicion,
because nothing here is known to produce one.

**So the design owes a positive test at every step where an absence could
be read as a clean result**, which is the same rule as *a stillborn is
the compiler's own non-zero exit and not a missing JUnit file*, applied
to the run rather than to the build.

**And the thing nobody reaches for is the right one. Every single one of
these had exit status 0:**

- the fabricated baseline: `crystal spec` exited 0 and printed its
  examples; `--junit_output` had been handed a directory that already
  existed, which is a **silent no-op** — measured three ways, same
  command, only the state of the target directory differing: absent
  writes `<dir>/output.xml`, **existing writes nothing**, explicit
  `<dir>/file.xml` always writes. The flag looks as though it takes a
  directory because it *creates* one when absent.
- the missing baseline failure: the XML was present and correct and held
  exactly one `<failure>`; the parser was line-oriented and Crystal
  writes `<testcase …>` and its `<failure …/>` on **separate lines**, so
  it found every testcase and never a failure.

The guard that catches both is a **floor on testcases recorded** —
`mut_assert_ran` — not a check on exit status and not a check that a file
exists. *A green suite and a suite that did not run produce the same
artefact*, and only counting what the run actually recorded separates
them.

**Both were caught by assertions written for a different reason**, which
is the argument for those assertions being hard rather than logged: the
landed-assertion caught the heredoc over-count, and `assert_ran` caught
the fabricated baseline and then exposed the parser defect underneath it
— the ui baseline could only *look* wrong once its XML was finally there
to be counted.

### Where the run happens, which dissolves most of this

Run every mutant in **one dedicated scratch worktree** rather than in
anybody's working tree.

- restoration becomes `git checkout -- .`: unconditional, idempotent, and
  correct after a crash as well as after a success — where a
  hunk-by-hunk revert is only correct if the loop is still sane
- state 7, the runner dying mid-mutant, stops being unrecoverable: the
  next run starts by resetting a tree nobody else is using
- it cannot collide with a lane, so the standing rule about not editing a
  worktree under verification is satisfied structurally

`git checkout -- .` and not `git clean -fdx`: `lib/` is a gitignored
symlink farm that `-x` would delete, and every mutation is to a tracked
file, so restoring tracked files is sufficient. `CRYSTAL_CACHE_DIR` must
point outside the worktree and stay fixed across mutants — a per-mutant
worktree with a cold cache would pay a full compile 4,639 times, which is
the one arrangement worse than everything above.

## 8. What is still owed, and what it would settle

Everything in §3 was taken on a box doing other work. None of it is
wrong; the absolutes are upper bounds and one comparison is unusable.

### The density is measured, and it makes the run days rather than hours

**Added 2026-09-14**, answering this section's own last bullet, which
asked for a mutant density and said the whole-tree budget is that number
times §3's seconds.

**Operator set v1**, seven operators at one mutant per site, counted over
the require closure of §3's population:

| operator | mutation | sites |
|---|---|---|
| `COND_INVERT` | `if` ↔ `unless` | 1,567 |
| `EARLY_EXIT` | delete a `return`/`next`/`break` line | 857 |
| `BOOL_CONNECTOR` | `&&` ↔ `\|\|` | 680 |
| `CMP_BOUNDARY` | `<` `<=` `>` `>=` shifted | 452 |
| `CMP_NEGATE` | `==` ↔ `!=` | 460 |
| `BOOL_LITERAL` | `true` ↔ `false` | 367 |
| `NUM_LITERAL` | `CONST = n` → `n + 1` | 140 |
| | **total** | **4,523** |

The chain, whole, because each drop is a population statement and
*attempted / survived* alone hides five of them:

    source .cr files on disk               198
      - app*.cr, nothing links it          -53
      - non-app, on disk, NOT linked       -10
    files the spec binary links            135
    non-comment lines in them           20,646
      of which mutable under v1          2,630   (12.7%)
    mutants generated                    4,523   (1.72 per mutable line)
      applied / stillborn / did-not-finish / killed / survived -- unrun

Backend 2,898, ui 1,625.

#### The count is 4,523 and its first version was 4,639, which two instruments disagreeing is how anybody found out

The counter blanks string literals and lifts `#{...}` interiors out
first, the way `layering_rule3_violations` does. **It did not know about
heredocs**, and this tree has 205 of them holding SQL and HTML. So it
read `WHERE s.id <> :id` as Crystal and scored two `CMP_BOUNDARY` sites
on it — SQL's not-equals, counted as a `<` and a `>`.

**Nothing in the counter could have told anybody.** It was found because
the *mutator* refused: its adjacency guard will not place an edit where
the neighbouring character is `<>=!`, so it reported *token not found
outside literals* and the loop's landed-assertion recorded a
`NOT-APPLIED` rather than a mutant. Two instruments built for different
jobs, disagreeing about one line.

116 sites went, 2.5% of the total, and what they were is the argument for
stripping heredocs rather than special-casing `<>`:

| operator | removed | what it really was |
|---|---|---|
| `CMP_BOUNDARY` | 41 | `<>` in SQL, and `<` in HTML tags |
| `BOOL_CONNECTOR` | 40 | `\|\|` — **SQL string concatenation**, not a boolean |
| `BOOL_LITERAL` | 17 | `true`/`false` in SQL and HTML attributes |
| `COND_INVERT` | 13 | `if` inside embedded text |
| `CMP_NEGATE` | 5 | `=` comparisons in SQL |

**Every one of them is a language that is not Crystal, inside a Crystal
file.** A mutation placed there would have been an edit to a string —
which always compiles and can only be killed by an example that asserts
the string's text, so it would have inflated the denominator and, where
the SQL is untested, added named survivors that are not code at all.

The correction is in the number above. The reusable part is that the
scan's stated limit — *it blanks string literals* — was true and
incomplete, and **a heredoc is a string literal that does not look like
one to a line-at-a-time scanner.**

**Two exclusions that are decisions rather than omissions.** Integer
literals count only in screaming-snake constant assignments — array
indices, bit widths and version numbers yield mutants that crash
everything or change nothing, and both are noise. And an integer on the
right of a comparison is *not* a `NUM_LITERAL` site, because `x < 2` is
already a `CMP_BOUNDARY` site: mutating the bound and mutating the
operator are the same defect class, and counting both would double the
population for one question.

#### The stillborn rate is 20%, and it is concentrated in exactly the operators that move control flow

**Measured 2026-09-14.** Sixty mutants, sampled **proportionally across
all seven operators** (the strata are the operator counts above), applied
one at a time in a dedicated scratch worktree with a private
`CRYSTAL_CACHE_DIR`, each one's edit **asserted present before the build
ran** rather than inferred from the outcome, and `crystal build
--no-codegen` over the spec aggregate as a separate step from any run.

| operator | sampled | applied | stillborn | of applied |
|---|---|---|---|---|
| `BOOL_CONNECTOR` | 9 | 9 | 5 | **56%** |
| `COND_INVERT` | 21 | 21 | 5 | **24%** |
| `EARLY_EXIT` | 11 | 11 | 2 | **18%** |
| `CMP_BOUNDARY` | 6 | 5 | 0 | 0% |
| `CMP_NEGATE` | 6 | 6 | 0 | 0% |
| `BOOL_LITERAL` | 5 | 5 | 0 | 0% |
| `NUM_LITERAL` | 2 | 2 | 0 | 0% |
| **total** | **60** | **59** | **12** | **20%** |

**One mechanism explains all twelve and none of the zeroes: Crystal
narrows nilable types along control flow.** `return nil unless spec`
inverted makes `spec` `Nil` on the next line — *undefined method
'partition' for Nil*, from the type checker, before any example runs.
`a && b` swapped to `a || b` loses the narrowing `a` was providing.
Deleting an early-exit guard leaves the nil path live. The four operators
that score zero all change a **value** and leave the control-flow shape
alone, so no narrowing they depend on is invalidated.

**So the rate is a property of the operator, not of the codebase**, and
that is the useful form: an operator set weighted toward control flow
will be stillborn-heavy in any Crystal project with nilable types.

**What it does to the budget, stated without a term nobody has
measured:** **20% of mutants never reach a spec run at all.** Whatever
the per-mutant suite cost turns out to be, it is paid about **3,600**
times rather than 4,523. Converting that to hours needs the build/run
split, which §3's own figures do not give consistently — 21–33 s of
compile per mutant against an 11 s affine-first pass cannot both be right
— so the cut is quoted as a population and not as a duration.

**Confidence, because 60 is 60.** The overall 20% carries roughly a
±10-point 95% interval. The per-operator rows are **indicative and not
precise**: `BOOL_CONNECTOR`'s 5 of 9 spans about 24–88%, `COND_INVERT`'s
5 of 21 about 6–42%. The ordering — control-flow operators stillborn,
value operators not — is the finding; the individual percentages are not.

**Dropping a stillborn-heavy operator would cost the wrong half, and
that is worth stating because it is the obvious lever and it is
backwards.** A stillborn pays a build and no suite run, so **the
stillborn members of an operator are its cheap ones.** Removing
`BOOL_CONNECTOR` entirely takes out about 680 mutants — roughly 378
stillborn and 302 that compile — and the wall clock saved is dominated by
the 302, because those were the ones about to run a suite. The trade is
a couple of hours of builds against 302 genuine tests of whether those
lines are asserted.

If anything is done here at all, **narrow rather than drop**: skip a
`&&`/`||` site where either operand is a nil-check, keeping the swaps
that cannot invalidate a narrowing. That is its own measurement, and it
moves the budget by a few percent where the affine-survivor rate moves it
fourfold, so it is not the next thing to spend a box on.

**And `BOOL_CONNECTOR` is kept despite the 56%.** A stillborn is cheap
(it pays a build and no run) and it is not nothing: **the type checker
killed that mutant**, which is a real statement that the line is
constrained, just not by a test. What it must not do is enter the
survivors file or the denominator — a stillborn filed as a survivor is a
finding about the tests that is really a fact about the compiler.

**The single `NOT-APPLIED` was the heredoc defect above**, caught by the
landed-assertion rather than by any verdict: `notes.cr:1368`,
`WHERE s.id <> :id`. Under the corrected count that site does not exist,
so the sample would now be 59 of 59 applied.

**Durations here are flattered and the rate is not.** The box had just
re-rendered 431 scenarios, so the page cache was warm; mean build 6.2 s,
max 14 s, 363 s for 59 builds. A mutant compiles or it does not, which is
load-independent; the seconds beside it are not, and are quoted only to
show the loop's own cost.

**The budget, and it is deliberately not a single number.** With the
backend full suite re-measured at 292 s (§3's 490 s was stale by 1.68x)
and affine-first carried un-re-measured from §3:

- a **floor of 10.8 h** that every mutant pays — backend 2,898 × 11 s =
  8.85 h, ui 1,625 × 4.4 s = 1.99 h
- plus **2.58 h for every percentage point** of mutants the affine file
  fails to kill — backend 28.98 × 292 s = 2.35 h, ui 16.25 × 50 s = 0.23 h

which is **23.7 h at 5%, 36.6 h at 10%, 75.2 h at 25%.** The
affine-survivor rate is the one term nobody has measured and it moves the
answer fourfold, so the honest form is the floor and the slope rather
than a row off that table.

#### The floor is 16.8 h, not 10.8, because a fifth of the population had no affine file

**Measured 2026-09-14 with a `find` over the population — no box time at
all — and it is the largest correction in this document.**

Affine-first's saving is conditional on **a mapping existing**, and
nobody had counted how often it does. **A mutant with no name-affine spec
file pays the full suite every time**, whatever the affine-survivor rate
turns out to be, so that population is a term in the **floor** rather
than in the slope.

| rule | files unmatched | mutants | floor |
|---|---|---|---|
| basename only (`notes.cr` → `notes_spec.cr`) | 39 | **870 (19.2%)** | **73.3 h** |
| + ancestor-directory fallback | 19 | **105 (2.3%)** | **16.8 h** |

So the floor published above as 10.8 h assumed every mutant pays only an
affine pass. **It is 16.8 h**, 6.2 h of that being the 105 alone, and 10%
affine-survivors is **42.6 h** rather than 37.8. The slope is unchanged.

**Most of the 870 were an artefact of one refactor.**
`mcp/tools/shared.cr` is the biggest affine-less file at 134 mutants
because **#518 split `tools.cr` into eight section files whose specs all
still live in `mcp_spec.cr`** — a basename rule stopped finding them the
day that landed, and nothing anywhere reported it. `serve/` (223 mutants)
and `discovery/` (151) are the same shape and were never per-file. The
fallback — try each ancestor directory name, outermost-last — takes
`serve/client.cr` to `serve_spec.cr` and `mcp/tools/shared.cr` to
`mcp_spec.cr`.

**Two things generalise past the rule.**

- **A refactor that moves files out from under the one spec file testing
  them breaks a basename mapping the day it lands**, silently, and the
  only symptom is wall clock. That is #518 and #532 interacting as a live
  dependency rather than as the analogy their tickets describe.
- **"An ordering that can only be wrong about speed" was silently wrong
  about speed for a fifth of the population**, because its precondition
  was treated as a constant and never counted. It also makes the **45x
  itself suspect as a population figure**: it was measured on a mutant
  that *had* an affine file, which is 97.7% of them under the new rule
  and was 80.8% under the old one.

### The crossover, which decides what is worth optimising

**Below about 4% affine-survivors the affine pass is the larger half of
the bill, not the full suite.** At 10% the full suite is 70% of it; at
2% it is under a third.

That matters here because **the only lever this section asks for —
`TMPDIR` on tmpfs — moves the full suite**, and whether that is the half
worth moving depends on a number we do not have. Both bullets below are
worth taking; neither is worth taking *first* on the assumption that the
full suite dominates, because at low survivor rates it does not.

- **A quiet-box re-run of both suites.** The only conclusion that needs
  it is `--fail-fast`, where a 1.2x difference sits under a 2x noise
  floor. Affine-first's 45x does not need it.
- **Why the `notes.cr` mutant was SIGKILLed.** `journalctl -k` cannot
  distinguish *no OOM* from *cannot read the kernel log* on this account,
  so the question needs a different instrument — `/proc/<pid>/status`
  sampling, or `strace -I 3` signal-only, which is what settled an
  earlier SIGTERM question here.
- **`TMPDIR` on tmpfs, against a mutation run.** #379 measured 19:17 →
  4:05 on a single backend check with memory untouched, at **361**
  examples; the suite is **1603** now. The backend is run-bound and
  I/O-bound, so this is the only lever that could move the ~8 minute
  figure, and it is also what decides whether fanning out over subagents
  buys anything or merely contends. Read it against the crossover above:
  it moves the full suite, which is the smaller half of the bill below
  about 4% affine-survivors.
- **A mutant density.** **Answered above on 2026-09-14** -- operator set
  v1, 4,523 mutants, 1.72 per mutable line, and a **20% stillborn rate**
  concentrated in the three control-flow operators. What is owed off the
  back of it is the **affine-survivor rate**, which is now the only
  unmeasured term in the budget and the one that moves it fourfold.

**One thing does not need measuring again, and it has since been wrong
twice more.** This paragraph said the suite was **1603** where the figure
in circulation was 1575 and `CLAUDE.md`'s fsync argument said 361. On
2026-09-14 it is **1704**, measured twice -- so the number written here
specifically to stop people quoting a stale count was itself stale within
a day, and so was the 490 s beside it. A budget is per-mutant
seconds times a population, and both halves of that have been quoted
stale tonight — so whichever number a schedule is built from, it should
be re-counted at the moment it is used rather than cited.
