# 0043. A mutation run covers both suites whole, and is budgeted by *when* rather than by *what*

## Status

Proposed — 2026-09-13.

Paul's ruling on #532, which arrived shorter than either option set put
to him and discarded the axis both were built on. Design pass only:
nothing here is built, and the numbers below are measurements taken on
one machine rather than a budget anybody has committed to.

## Context

Paul asked for *"some kind of reverse coverage tool. While normal
coverage shows that code is covered by a test we need something that
proves a test covers a line of code."* That distinction is mutation
testing: **coverage says a line was executed, mutation says it was
asserted.** Change the line; if nothing goes red, nothing was checking
it.

The evidence for doing it at all is not theoretical. Every mutation this
fleet ran by hand on 2026-09-12 and 2026-09-13 found something, and none
was findable by reading:

- three examples that **could not fail** — a fixture satisfied by a
  neighbour, an alternation arm caught by another arm, an ordering
  assertion over a table with a free fall-through
- one spec that **asserted the defect**, holding correct behaviour shut
  through a release (`filter_picker_spec.cr`)
- a negative guard covering three of four tools, missing the newest
- a check branch that had never executed with a value in it (#528)
- a regression introduced an hour earlier, invisible to 1603 passing
  backend examples, surfaced by a mutation aimed at something else (#531)

The design problem was never whether to do it. It was cost: a single
`burl-backend-spec` run is ~12 minutes, and a naive whole-tree run is
mutants × that.

Two option sets were put to Paul — carve-outs by directory, and caps on
mutants per run. He took neither.

## Decision

> *"this was a waste of energy just do both checks full we will be
> judicious about when we run them"*

**Both suites, in full. No carve-out, no mutant cap.** The cost is
controlled by choosing *when* a run happens, not by narrowing what it
covers.

That is a decision about where the honesty lives. A narrowed run
produces a number that needs a footnote every time it is quoted; a whole
run produces a number that means what it says, and a person decides when
to spend it. This project has a standing problem with numbers that
quietly stop describing what their name claims, and the ruling removes
the largest available source of one.

### The population is lines the spec binary links

Ruled separately by Paul on 2026-09-13, and it is a constraint rather
than a preference, because it was measured twice independently:

- `ui/spec/spec_helper.cr` requires burl-backend and specific source
  files and **never `app.cr`**
- **zero** `ui/spec` files reach `App` — every one requires an extracted
  module, which is why `press_route_spec.cr` exists at all

So `app_*.cr` has a **known empty region**: every mutant there survives
trivially, because no spec binary links it. Out of scope, with that
reason recorded. The render corpus is the instrument that reaches it and
is a later phase with its own ticket.

**The denominator must be printed and it must be labelled.** *Lines the
spec binary links*, never *lines*. Otherwise the standing figure reads
as a statement about burl and is a statement about the half of burl that
is linkable — this project's own rule that a tool reporting only its
findings hands you the numerator and lets you call it the population.

**And the excluded region is the larger half of the interface.**
Non-blank non-comment lines, counted:

| region | lines | in scope? |
|---|---|---|
| `backend/src` | 14,498 | yes |
| `ui/src` excluding `app*.cr` | 5,657 | yes |
| `ui/src/app*.cr` | **14,030** | **no** — nothing links it |

So the standing number describes about **59%** of this source, and the
41% it omits is **larger than the whole in-scope `ui` population** and is
the surface a person reporting a bug is looking at. That is why the label
is not a formality: unlabelled, this number would be read as a statement
about burl.

### Named survivors, never a score

A percentage is a count in prose. The artefact is a file of **named
surviving mutants** — file, line, the mutation applied — that ratchets,
with attempted and survived both reported.

### A mutant that did not apply is not a result

Measured three times in one day: **a mutation that did not land and a
guard that did not fire produce identical output.** Every mutant must
carry the evidence that its edit is visibly present before its run is
read. A failed substitution is not a weak negative; it is no result
wearing the face of a finding.

## The ceiling, measured rather than assumed

**Mutation testing cannot see an example that asserts nothing about a
line another example already asserts.**

Established on #531 with two runs of one mutation. An example named
*"keeps a carried line's position relative to the clauses around it"*
had a fixture in which the third clause was refused by
`MAX_CONTEXT_LINES`, so there was no clause after the carried line and
interleaving was never exercised. It passed, and was strictly weaker
than its name, from the minute it was written.

The mutation in the interleaving logic was **killed either way** — with
the example corrected (2 failures) and with it in its original weak form
(1 failure, a different example). So the gate reports that line as
covered and says nothing about the example claiming to test it.

This is not a misconfiguration to fix. **The gate's unit is the line**,
a survivor is a line nobody asserts, and there is no signal for *this
example asserts less than its name* when a neighbour covers the same
line. A per-diff gate scoped as *"no surviving mutants in the diff"*
would have passed that file at every point, including while it contained
an example testing nothing it was named for.

Stated here so the standing number is read correctly: it measures
**whether lines are asserted**. It does not measure whether the suite
means what its example names say.

## Consequences

### The oracle compares failure identities, never counts

A mutant is killed when an example fails that **did not fail in the
baseline**, identified by name. Not "the run had failures".

This is not defensive spelling. The local `ui` suite is **red by
construction**: `help_text_spec.cr:23` asserts a generated file that
only the nix buildPhase produces, and its own comment says so. So a
count-based oracle over the local loop reports **every mutant killed**,
including one that killed nothing, and a `--fail-fast` run can abort on
the baseline failure and call it a kill. In the run measured here it
aborted on a real kill instead — by spec file ordering, which is not a
property anybody designed.

The known instance is fixable in one command and the general rule still
stands, because the next environment-dependent example will not announce
itself either.

### Its budget is wall clock, so the shape of a run is the design

Measured on this box, private warm Crystal cache, one mutation at a time
with its diff recorded. Full figures and their caveats are in the design
note; the headline is:

| | full suite | affine spec file first |
|---|---|---|
| **backend** (1603 examples) | **≈ 490 s** — 8.2 min | **≈ 11 s** |
| **ui** (1195 examples) | **≈ 50 s** | **≈ 4.4 s** |

**The two suites are shaped oppositely.** `ui` is compile-bound — ~9 s
of every mutant is Crystal rebuilding the aggregate. `backend` is
run-bound overwhelmingly: 21–33 s of compile against a **~8 minute**
run, where run-to-run variance on identical work (7:47 against 8:16) is
larger than the whole compile. A single intuition does not serve both,
and the `ui` one is the misleading half because it is the one a person
iterates on.

**Ordering is available where narrowing is not.** Running the
name-affine spec file before the whole aggregate is **45x cheaper on the
backend** for a mutant that dies there, and the full suite still runs for
every survivor — so the denominator is untouched and only killed mutants
get cheaper. That ratio is far outside the ~2x noise this contended box
produces, which is why it is reported as a finding where `--fail-fast`'s
1.2x is not.

**A mutant can also fail to finish, and *did not finish* is a fourth
verdict rather than a default.** Two `notes.cr` mutants did not complete
and they did not fail for the same reason, which is the point because
the exit status cannot tell them apart. One was **the mutation**: an
inverted cycle guard put the suite in a state no example terminated
from, the worker spinning at 91.5% CPU. One was **the machine**: 81.5%
idle and 13.2% iowait with two spec runs and a `burl-coverage-spec`
sharing an ext4 journal. A runner that scores either as *survived*
reports one of them as a finding about the tests.

### Fan-out is bounded by I/O, and here it can make things worse

Paul's standing instruction is to fan out over subagents for long
operations. On `ui` that is straightforwardly good. **On `backend` it is
counterproductive on this box**, measured in situ rather than inferred:
while two Crystal spec runs and a `burl-coverage-spec` shared the
machine, `top` read **81.5% idle, 13.2% iowait**, and a mutant that costs
~8 minutes alone ran past 22 without finishing.

The CPUs were never the constraint. #379 already measured what is:
`TMPDIR` on tmpfs took a backend check from **19:17 to 4:05** with memory
untouched, because every example builds its own `.burl` and SQLite
fsyncs each commit onto one ext4 journal. Fanning out multiplies exactly
the contention that is already the bottleneck.

That measurement was taken at **361** examples. The suite is **1603**
now, so `CLAUDE.md`'s figure for the fsync argument is stale by a factor
of four and a budget built on it would be wrong in the optimistic
direction.

**The tmpfs lever is what would make fan-out worth anything here.** It
has never been tested against a mutation run. Paul declined to gate the
design on measuring it first, so it is an option rather than a
precondition — and it is the only known one that moves the ~8 minute
figure at all.

### The slow run must be loud in its absence

Paul's own stated risk, recorded so it is designed against rather than
discovered: **the slow one stops being run and nobody notices.** A
number that silently stops updating is worse than no number, because it
keeps being quoted. Whatever schedules the whole-tree run owes a
staleness signal that fails toward noise.

### #518 is a sibling, not a parent

#518 measures code **shape** — layering, dead code, seams. This measures
whether the **tests** mean anything. They share one requirement, which
is ADR-0023's framework property (b): every matcher carries a witness
edit that must go red. The same *prove the edit landed* rule governs
both, for the same reason.
