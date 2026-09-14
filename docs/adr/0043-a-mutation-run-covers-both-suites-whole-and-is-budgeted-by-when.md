# 0043. A mutation run covers both suites whole, and is budgeted by *when* rather than by *what*

## Status

Proposed — 2026-09-13.

Paul's ruling on #532, which arrived shorter than either option set put
to him and discarded the axis both were built on. Design pass only:
nothing here is built, and the numbers below are measurements taken on
one machine rather than a budget anybody has committed to.

Amended on 2026-09-14, while still Proposed and by the lane doing the
design pass, on three counts: the population table now comes from the
compiler's require closure rather than a path glob and names ten more
files nothing links; the backend suite figure was stale by 1.68x and is
re-measured; and the figures beside it that were not re-measured say so.
No decision changed -- every correction is to a measurement this document
quotes, and Paul's ruling is untouched.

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

**And the excluded region is the larger half of the interface.** The
population is a **require closure**, not a directory: it was recomputed
on 2026-09-14 by asking the compiler
(`crystal tool dependencies -f flat`, fed a `require "./**"` entry
through `--stdin-filename` so nothing was written into the tree) which
files each spec binary actually links. Non-blank non-comment lines:

| region | files | lines | in scope? |
|---|---|---|---|
| `backend/src`, linked | 79 | 15,458 | yes |
| `backend/src`, **not linked** — `backend.cr`, `mcp.cr` | 2 | 26 | **no** |
| `ui/src` non-`app*`, linked | 56 | 5,188 | yes |
| `ui/src` non-`app*`, **not linked** | 8 | **802** | **no** |
| `ui/src/app*.cr` | 53 | **14,344** | **no** — nothing links it |

So the standing number describes about **58%** of this source, and the
42% it omits is **larger than the whole in-scope `ui` population** and is
the surface a person reporting a bug is looking at. That is why the label
is not a formality: unlabelled, this number would be read as a statement
about burl.

**Ten of those files are a correction to this table's first version,
which read the population off a path glob.** It had `backend/src` and
`ui/src` minus `app*.cr` wholly in scope. Two backend files
(`backend.cr`, `mcp.cr` — the entry points) and eight `ui/src` files
(`ui.cr`, and `burl_ui/{clipboard,composite,fonts,pacer,palette,shader_cache,texture_cache}.cr`)
are reached by **no** spec binary, so every mutant in them survives for
the same reason `app*.cr` does. That is 802 `ui` lines this table used to
count as in scope, and the labelled denominator the section above insists
on was itself carrying them.

**The closure is also the third independent measurement of the empty
region, by a third method.** `ui/spec/spec_helper.cr` never requiring
`app.cr`; zero `ui/spec` files reaching `App`; and now zero `app*.cr`
files anywhere in the compiler's own require closure for the ui spec
binary. Three methods, three answers, one conclusion.

**The row figures moved as well, and not only because of the closure.**
The first version's rows were `backend/src` 14,498, `ui/src` non-`app*`
5,657 and `app*.cr` 14,030, taken on 2026-09-13. Recounted the same way
on 2026-09-14, the *directory* totals are 15,484, 5,990 and 14,344 — all
larger, which is a day of merges rather than a disagreement about method.
Both effects are in the table above; neither alone explains it.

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
| **backend** (1704 examples) | **≈ 292 s** — 4.9 min | ≈ 11 s, **not re-measured** |
| **ui** (1195 examples) | ≈ 50 s, **not re-measured** | ≈ 4.4 s, **not re-measured** |

**The backend full-suite figure here was 490 s and it was stale by
1.68x, downward.** Measured twice on 2026-09-14 on a box doing other
work: `Finished in 4:51` and `4:54`, **1,704** examples, 0 failures. The
suite gained 101 examples and got faster, which #546 accounts for almost
exactly — it took the suite 34.9%, and 490 × 0.651 = 319 against the 292
measured. A budget built on 490 s is wrong in the **pessimistic**
direction, which is the safer half and is still wrong.

**The three other figures on this table have not been re-measured and
are probably stale in the same direction**, since #546's saving is
per-database and applies to one spec file as much as to the aggregate.
They are carried here as the best available number and labelled rather
than quietly inherited. Whoever needs them for a schedule should
re-take them at the moment of use — which is what this paragraph exists
to make unavoidable.

**The two suites are shaped oppositely.** `ui` is compile-bound — ~9 s
of every mutant is Crystal rebuilding the aggregate. `backend` is
run-bound overwhelmingly: 21–33 s of compile against a run of minutes,
where run-to-run variance on identical work is larger than the whole
compile. The pair behind that last clause, 7:47 against 8:16, was taken
before #546 alongside the 490 s above; the shape of the claim survives
the correction and the two numbers do not, so they are dated here rather
than quoted as current. A single intuition does not serve both, and the
`ui` one is the misleading half because it is the one a person iterates
on.

**Ordering is available where narrowing is not.** Running the
name-affine spec file before the whole aggregate is **45x cheaper on the
backend** for a mutant that dies there, and the full suite still runs for
every survivor — so the denominator is untouched and only killed mutants
get cheaper. That ratio is far outside the ~2x noise this contended box
produces, which is why it is reported as a finding where `--fail-fast`'s
1.2x is not.

**This was read as "an ordering that can only be wrong about speed", and
that reading is what needs correcting (2026-09-14).** The ordering's
*correctness* is not in question; its **cost** is conditional on
preconditions that were never enumerated, and building the thing found
three of them:

| precondition | when it fails | measured cost |
|---|---|---|
| **a mapping exists** | no `<name>_spec.cr` for the source file | under a basename-only rule, **870 mutants (19.2%)** paying the full suite — a **73.3 h** floor. An ancestor-directory fallback takes it to 105 (2.3%) and 16.8 h. |
| **the mapping is right** | it resolves to a spec that does not test that code | not separately quantified; the fallback makes it likelier, and nothing detects it |
| **the mapping is usable** | the spec file will not compile **alone** | **342 mutants (7.6%)**, 27.7 h — measured by compiling all 114 backend and ui spec files standalone: 111 pass, 3 fail, all on one non-private helper |

**Each is a term in the FLOOR rather than in the slope**, because a
mutant that cannot use the affine step pays the whole suite whatever the
survivor rate turns out to be. The published floor of 10.8 h assumed all
three held silently.

**All three were found by execution rather than by reading**, which is
the part that should govern how the sentence is read next. The first
surfaced from a `find` over the population; the second from reading the
mapping the first produced; the third from a run refusing on mutant 2.
None was visible in the ordering's own description, and none contradicted
it.

**And the enumeration is not closed.** Three preconditions is where
looking stopped, not where the list ends, and there is no argument here
that a fourth does not exist. The original sentence's damage was not that
it was wrong — it is true that the ordering cannot change a verdict — but
that *"can only be wrong about speed"* reads as a **bound**, and three
readers took it as one.

**Also: the 45x is itself a figure about a population.** It was measured
on a mutant that *had* a usable affine file, which is 97.7% of them under
the current rule and was 80.8% under the rule in force when it was taken.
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
