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

### Per-diff gate

Mutates the lines a branch changed. Blocks a merge. Small population, so
it is affordable on every branch, and it catches *"you added code nothing
asserts"* at the moment it is cheapest to fix.

It must be shown **red on a deliberately unasserted line before it is
wired** — the standing rule that a guard nobody has watched fail is a
guard nobody has tested.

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

## 7. What is still owed, and what it would settle

Everything in §3 was taken on a box doing other work. None of it is
wrong; the absolutes are upper bounds and one comparison is unusable.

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
  buys anything or merely contends.
- **A mutant density.** Everything here is per-mutant seconds. Nobody has
  chosen how many mutants a line yields or which operators apply, and the
  whole-tree budget is that number times these.

**One thing does not need measuring again.** The backend suite here is
**1603** examples, where the figure in circulation was 1575 and
`CLAUDE.md`'s fsync argument still says 361. A budget is per-mutant
seconds times a population, and both halves of that have been quoted
stale tonight — so whichever number a schedule is built from, it should
be re-counted at the moment it is used rather than cited.
