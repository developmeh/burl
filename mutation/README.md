# `mutation/` — phase 1 of #532's runner

**What this is:** enough of the mutation loop to produce the
**affine-survivor rate** honestly, and nothing else. It is not the whole
tool. `docs/design/0005-mutation-testing-mechanism.md` is the design;
ADR-0043 is the decision. Read §7 of the design before changing anything
here — every guard in `lib.sh` exists because of a paragraph in it.

    mutation/run.sh <worktree> <sites-file> <out-dir> [full-run-budget]

`<sites-file>` is `path:line:OPERATOR:token`, as `sites.awk` emits it,
where a token's second and later occurrences on one line are `token#k`
(so every site is a different mutant, and `run.sh` refuses a file that
repeats one), **under a first line naming the commit its line numbers
describe**:

    { echo "#rev $(git -C <worktree> rev-parse HEAD)"
      grep -Hn '' <files...> | awk -f mutation/mask.awk -f mutation/sites.awk
    } > sites.txt

**Feed it a sample.** A rate does not need the population, and the whole
population is days.

The stamp is not bookkeeping. A sites file is a list of line numbers and
a line number is a fact about a tree; the runner takes the two as
independent arguments, so a commit landing in between moves every site
below its edits. `run.sh` refuses an unstamped or stale file outright,
and `lib.sh`'s `mut_assert_landed` checks that each edit reached the line
its site named — see both for the run that made this necessary.

## The pieces

| file | what it does |
|---|---|
| `mask.awk` | **the one definition of code**: a length-preserving mask (strings, chars, percent and regex literals, heredocs, comments, and macro branches a Linux build never compiles; interpolation is code) and the qualifying-occurrence finder, loaded by both awks below, so a site exists exactly when it can be applied. Plain POSIX awk, because lenovo-server's `awk` is mawk |
| `population.sh` | the population: which source files the specs link, from the runner's own entry through `crystal tool dependencies`, with `app*.cr` split out |
| `sites.awk` | operator set v1 → one line per mutable site (`-f mask.awk -f sites.awk`) |
| `strip-heredocs.awk` | blanked heredoc bodies before `sites.awk` saw them; redundant since `mask.awk` masks them, and harmless in the pipeline |
| `mutate.awk` | applies one mutation at the occurrence `mask.awk` finds (`-f mask.awk -f mutate.awk`) |
| `affine.sh` | the name-affine spec file for a source file (then `affine-map.tsv`), or nothing |
| `affine-map.tsv` | source file, then the spec file for it, where no name finds one |
| `selftest-affine.sh` | the map's paths exist and no entry is shadowed |
| `junit.awk` | failing example **identities** out of `--junit_output` XML |
| `lib.sh` | the guards — every one refuses rather than warning |
| `run.sh` | the loop |
| `run-watch.sh` | probes an unattended run on another box, and asks one burl question when it stops |
| `systemd` | the user timer and service that run `run-watch.sh`, and an example settings file |
| `selftest-runner.sh` | a positive control for every branch of those guards |
| `selftest-sampler.sh` | the sampler's properties: the same seed draws the same sites, a different seed different ones, and backend and ui each get their share |
| `sample.sh` | the sample a run measures: a seeded, reproducible draw of changed and calibration sites from the whole population |
| `survivors.sh` | the results of a run → the survivors file |
| `ratchet.sh` | freshness, audit and delta over that file |
| `selftest-gate.sh` | every gate refusal, watched failing |
| `selftest-mutations.sh` | each gate guard neutered, exactly one case red |
| `chain.awk` | the stage counts, computed two ways so a wrong denominator shows |
| `OPERATOR_SET` | the operator-set version the freshness gate reads |
| `decisions.tsv` | hand-written verdicts on survivors, one of four verbs |
| `fixtures` | the 40-mutant bracket's results and survivors, as recorded |

**The table is every file in `mutation/` except this one**, which is the
point of it: an enumeration that lists *some* of a directory is the
shape this project keeps finding underneath a wrong count. Check it with

    for f in mutation/*; do grep -q "\`$(basename "$f")\`" mutation/README.md \
      || echo "missing: $f"; done

`bash mutation/selftest-runner.sh` builds a throwaway git repo and
asserts each guard **fires**, not merely that it exists: fourteen cases,
one per outcome plus the ones that must come back green. It was written
because the 40-mutant bracket exercised **one of `mut_assert_landed`'s
four** outcomes — four as it stood then, six now — and a verdict path
that has never run is a verdict nobody should trust.

Each guard is also **neutered** and the suite re-run, not only deleted:
a guard can be present and compare a thing to itself, and a removal test
passes that. And because every such mutation *weakens* a guard, none of
them can produce a false refusal — so there are cases that must answer
**yes**, including a file of `@@x = 1` lines, since `@@` begins a
Crystal class variable as well as a `git diff` hunk header.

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
- `mut_lock_worktree_or_refuse` — one run per worktree. It takes a
  `flock` on `mut-run.lock` in the worktree's git dir, before the run
  writes anything, and holds it until the run exits. A second run on a
  busy worktree refuses with exit 14. Without it, the second run would
  mutate the tree the first is testing and delete the first's saved dev
  shells, and the clean-tree guards cannot see it, because the tree is
  clean all through a run's baselines.
- `mut_assert_clean` — before the baseline as well as in the loop.
- `mut_assert_landed` — the only step that compares **two independent
  readings of the same line**, which is how the heredoc over-count was
  caught.
- `mut_assert_ran` — a floor on **testcases recorded** by the two
  baselines, because a green suite and a suite that did not run produce
  the same artefact.
- `mut_run_outcome` — a mutant's run, before any failure is compared:
  `DID-NOT-FINISH` on the deadline, **`CRASHED`** when the spec binary
  died (no JUnit, whatever its exit status: an exit of 0 with no
  testcase recorded is a crash too; or a full run that exited non-zero
  short of the **baseline's** testcase count), a refusal for anything
  else, such as a full run that exits 0 short of that count. A crash
  is a row, never the end of the run, and neither a kill nor a survivor.
  Three in a row with no signal, no signature and no testcase do end it,
  and a `crash.txt` that is empty or missing counts as one of those.
- `mut_write_entry` — the per-mutant build compiles exactly the files
  `crystal spec` does (`spec/**/*_spec.cr`). A `require "./**"` entry
  compiled every non-spec file under `spec/` too, and two of them broke
  it on master, which scored every ui mutant `STILLBORN` with exit 0.
- `mut_reap_or_refuse` — by executable path, never by pattern; `pgrep -f`
  matches the shell running it and the neighbours too. **The path is the
  cache**: the worker runs out of `$CRYSTAL_CACHE_DIR`, never out of the
  worktree, so sweeping the worktree matched nothing on every run.
- `mut_run_with_deadline` — a per-mutant deadline producing
  `DID-NOT-FINISH` rather than stalling, with `utime`/state/`wchan`
  sampled **before** the kill, because *did not finish* has two causes
  and the exit status cannot separate the mutation from the machine.
  The deadline is **wall clock** (`MUT_DEADLINE`, default 1800 s), and
  the group's memory is **capped** (`MUT_MEM_MAX_MB`, default 8192, `0`
  for no cap; sampled every `MUT_MEM_EVERY` s, default 2, into
  `memory.tsv`). Going over the cap is `DID-NOT-FINISH` too, and the
  readings' first line says which limit fired. Over the cap the group
  is SIGKILLed **at once**. At the deadline the readings come first, but
  from the process group with builtins, never a walk of `/proc`, which
  let a contended box run on for 20 s (note 382). The spec run sits at
  `oom_score_adj` 1000, so if the kernel's OOM killer does fire, it
  takes the mutant before the box: uncapped on lenovo-server, three
  diff3 mutants each cost 25-30 of the box's other processes first.
- `mut_crash_readings` — a `CRASHED` row says why: the signal from the
  status, from the log, or from `crystal spec`'s driver, whose
  `Process terminated abnormally` with exit 1 is all a SIGKILLed child
  leaves; plus the memory sampled while it ran, and the kernel's OOM
  line when `journalctl -k` is readable. That line is matched inside
  the run's own time window, and counts as this run's by a sampled pid
  or by `crystal-run-*` at oom_score_adj 1000. A pid number alone is not
  enough, because pids are reused.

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
`git checkout -- .`. One worktree takes one run at a time; a second
refuses with exit 14 and names the lock it found held.

## Hearing when an unattended run stops

A whole-tree run takes days on lenovo-server, and when it stops, the
only record is a log on that box. `run-watch.sh` probes the run from
this box every 10 minutes and asks a burl question on plan 310 when the
run has stopped: what to do next, with the supervisor's last line in
the question. It asks once per stopped run. A run that cannot be read
for 3 probes in a row gets a question of its own.

It reads the supervisor's process group (the pgid in the watchdog's
`watching pgid` line) and the last line of `supervisor.log`, so it also
sees a run that was killed or whose box rebooted, which write nothing.
It does not see anything while this box is asleep: a tick missed then
runs when the box wakes.

To install it, run these from the repo root. They write to your user
systemd config, and nothing else:

    mkdir -p ~/.config/systemd/user
    cp mutation/systemd/burl-mutation-watch.service mutation/systemd/burl-mutation-watch.timer ~/.config/systemd/user/
    cp mutation/systemd/burl-mutation-watch.env.example ~/.config/burl-mutation-watch.env
    systemctl --user daemon-reload
    systemctl --user enable --now burl-mutation-watch.timer

The service runs `~/repos/burl/mutation/run-watch.sh`, so it follows
master. The settings file names the box, the notebook, the note and
the burl-mcp to write with, which must be 1.65.1 or later; the header
of `run-watch.sh` lists every setting and its default. With no
`MUTWATCH_RUN` it watches the run whose `supervisor.log` was written
last, which is the live one.

To check it, `systemctl --user list-timers burl-mutation-watch.timer`
shows the next tick, and `journalctl --user -u burl-mutation-watch`
shows each probe's one line. A refused write (an old burl-mcp, or the
notebook refusing) shows there and is tried again on the next tick.
User timers stop when you log out, because lingering is off on this box.

## What has and has not been exercised

**This section described the runner before the 40-mutant bracket ran,
and the bracket has since run.** It is corrected rather than deleted,
because what it was right about — which paths are exercised and which
are not — is still the question, and the answer moved rather than
disappearing.

**40 mutants have completed end to end**, at `122a8889`, and the results
are in `fixtures/results-40-at-122a8889.tsv`. The affine-survivor rate
is **40.6%** — 13 of 32 that reached an affine run — with a ~24–58%
interval on a sample of that size.

What that leaves genuinely unexercised is narrower and is listed below.
What *is* exercised, live:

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
- **and `assert_landed` again, in the bracket, for a different reason:**
  a **stale sites file**. Row 16 named `smart_view.cr:748`; #519 had
  moved that site to 767, line 748 was by then a comment, and nothing
  changed. It was caught because the drifted-to line carried no `if` —
  had it carried one, the mutant would have been applied to the wrong
  line, scored, and recorded under the right one. That is what the line
  check and the `#rev` stamp are for, and it is the one occurrence
  where the guard reported a refusal it did not itself establish

**Three verdict paths have still never fired**, measured over the
bracket's own rows rather than remembered:

- **`NO-AFFINE`** — no mutant in the sample lacked a mapping.
- **`AFFINE-UNUSABLE`** — and it *could not have* fired. Six mutants
  targeted `serve_spec.cr`, the file this runner was written to treat as
  unusable; `lane-532-specfix` moved `with_file_size_limit` into
  `spec_helper.cr` and merged **before** the run's own commit, so
  nothing was unusable. Any surviving prose here quoting *"22 compile
  standalone, 1 does not… 25.4 h"* describes the tree before that fix.
- **`KILLED-BY-SUITE`** — all three full-suite fallbacks returned
  `SURVIVED`.

And within `mut_assert_landed`, **one branch of four fired** — the
sites-file drift below. The rest are covered by `selftest-runner.sh`
rather than by a live occurrence, which is a weaker claim and is why
that file exists.

## The gate: the survivors file, the ratchet, and the tag

    mutation/survivors.sh <results.tsv> <worktree> <commit> whole|"sample ..."  > mutation/survivors.tsv
    mutation/ratchet.sh   fresh   <survivors> <worktree>     # the tag recipe calls this
    mutation/ratchet.sh   audit   <survivors> <decisions>    # every survivor ruled?
    mutation/ratchet.sh   compare <old> <new>                # what moved
    mutation/selftest-gate.sh                                     # every refusal, watched failing

**`just release` refuses without a survivors file recorded against the
commit being tagged** (or measured just before it; see below), and there is deliberately **no `just` recipe to
start a run**. Those are one decision with two halves and each is why the
other is safe: no lane-facing entry point, so it never creeps into the
loop Paul ruled it out of; a refusal at the tag, so its absence is not
silence. Paul's stated risk is that *the slow one stops being run and
nobody notices*, and a number that silently stops updating is worse than
no number because it keeps being quoted.

Not in `just check`: that reds every lane for a run no lane is allowed to
do, and the fix everybody reaches for is bumping the threshold.

### The tag is the measured commit plus the release's own files

The survivors file's `commit` names the tree that was **measured**, and
that can never be the commit the file is in: committing it makes a new
HEAD, and a commit cannot hold its own hash. Until 2026-11-18 `fresh`
required the two to be equal, so a committed file could never pass, and
every release from the gate's commit (`a6d5c8b1`) to v1.73.0 was tagged
by hand past it with *UNMEASURED* in its notes.

So `fresh` accepts HEAD when it descends from the measured commit and
the only files changed since are `mutation/survivors.tsv`, `VERSION` and
`docs/release/v*.md`. Anything else is refused and named. That makes
the order of a measured release:

1. Freeze a commit M and run against it.
2. Write `mutation/survivors.tsv` at M and commit it on a branch cut
   from M, never from master, which has moved on.
3. Commit the notes and `VERSION` on that same branch, tag its head,
   then merge it into master.

A tag on a merge into master brings in everything that landed during the
run, and `fresh` refuses it, correctly.

### A release may say it is unmeasured

`just release` asks `mutation/ratchet.sh tag`, which asks `fresh`
first. When `fresh` refuses, the tag is still allowed if the release
notes declare the release unmeasured, on one line that reads exactly:

    Mutation: unmeasured -- #532 run follows on <box> against <full sha>

`<box>` is one word naming the machine the run will use, and
`<full sha>` is the commit the release branch was cut from, which is the
commit that run measures. v1.75.0 is the example. Its notes carry

    Mutation: unmeasured -- #532 run follows on aws-m7a.8xlarge against c77432f91e20283eb61479c44d79a1d11b5759b1

and its tag is one commit after `c77432f9`, changing only
`docs/release/v1.75.0.md`.

The notes are the tag's message, so a reader of the tag sees that it
was not measured and which run will measure it. `tag` refuses
everything short of that:

- no `Mutation:` line in the notes, which is the silent skip;
- more than one `Mutation:` line;
- a `Mutation:` line that is not the exact marker;
- a sha that is abbreviated, or names no commit in the repository;
- notes that are not committed as they stand;
- a HEAD that is not the declared commit plus the release's own files,
  the same three `fresh` allows.

There is no flag on `just release` for this. The notes make the
decision, or nothing does.

### A sample says so, and `compare` refuses it

`survivors.sh` takes the population as a required fourth argument,
`whole` or `sample <what was drawn>`, and writes it as `# population`.
A sample's file lacks every key that was not drawn, and `compare`
reads a missing key as killed. So `compare` accepts only files carrying
exactly one population line that says exactly `whole`. It refuses
everything else, including a file with no line. Compare a sample per
key, over the sites it drew. The 04361a34 baseline predates the header
and was a whole-tree run, so its line was added by hand.

`fresh` needs exactly one population line too, `whole` or
`sample ...`, and prints which one. A sample may gate a release: Paul
ruled v1.74.0 measured by one. The release notes have to say so,
because the tag's output is the only other place it shows. `fresh`
also needs exactly one `commit` line, holding the full sha that the
commit resolves to. A name such as `HEAD` or a tag resolves to whatever
is being tagged, and before this check it matched any tree. The diff
runs with `--no-renames`, so a file renamed into the allowlist shows
its deleted source. These four came out of burl-support's break pass of
0e308b2d.

### What the chain prints, and why the labels are the hard part

Every stage is a population statement, and **`attempted / survived` alone
hides five of them.** Two labels earn their wording:

- **`affine only` is NOT a survivor.** It is a mutant the cheap pass did
  not kill and the expensive pass was never asked about. In the first
  real run that was **10 of 13** so-called survivors, and calling them
  survivors overstates what was measured. The rows carry which in a
  `stage` column.
- **`by exception ONLY`.** 2 of 19 kills in that run died of a crash
  rather than an assertion. **Never quote a kill count without the
  split**: a criterion observing only *"an exception was raised"* cannot
  kill a mutant where both versions raise, and `merkle.cr:606` is the
  worked instance sitting in `decisions.tsv`.

**`judged` is computed twice and compared** — once by subtracting the
drops from `applied`, once by adding the verdicts that constitute it. A
verdict the writer does not enumerate appears in exactly one, and the
writer refuses. *Every stage summing correctly is what a wrong
denominator looks like*, so the check has to be between two derivations
rather than within one.

### The key is not a line number, and the file is not the decisions

`survivors.tsv` is machine-written: `file|operator|token|def|line-hash`.
No line number, because a survivor keyed by line vanishes when a line is
inserted above it (reads as progress) and reappears one line down (reads
as a finding).

`decisions.tsv` is hand-written and carries **four verbs** —
`equivalent`, `accepted`, `owed`, and `killable-only-by-message`. The
fourth is not one of the other three: both programs accept and reject
identically and raise the same class, only the message differs. It is a
fact about the **oracle** rather than about the code, which is why it
needed its own word.

A survivor absent from `decisions.tsv` is `?` — undecided — and `audit`
stays red. **`audit` does not gate the tag today**; whether it should is
a decision nobody has made, and making it one would block the first
release after any run that finds something.

### Three levels, and only one of them gates the tag

The next person will reach for *"refuse if there are survivors"*. It is
the wrong shape, and these are three different questions:

| level | question | gates |
|---|---|---|
| **freshness** | does a file exist, name **this** tree, and carry the operator-set version? | **the tag** |
| **presence** | are there survivors at all? | **nothing, ever** |
| **delta** | are there **more** than the recorded baseline? | the ratchet, once a baseline exists |

**Survivors are the expected output.** A tool whose artefact is a list of
findings cannot treat having findings as a failure, or it gets deleted
within a month. The ratchet gates on the **delta**, never the level.

**Until a first whole-tree run exists there is no baseline, so there is
no ratchet — only the freshness gate.** The tag refusing today is that
gate working, not the gate being unfinished.

`audit` — is every survivor ruled in `decisions.tsv`? — is a person's
tool and gates nothing.

### And freshness is about the ROWS, not only the run

A survivors file whose sites drifted is internally consistent, sums
correctly, and sends every reader to the wrong line. **Drift corrupts
identity, not membership**: a rate over strata survives it, because a
mutant on a different line of the same file with the same operator is
still a member of that stratum. A survivors file does not survive it,
because every row is an **address**.

So the file names the two guarantees it rests on in its own header — the
runner's identity assertion, and this writer's token check at record
time — and says which is the backstop.

### And the guards are mutation-tested, because the gate is all refusals

    mutation/selftest-mutations.sh

`selftest-gate.sh` shows every guard refusing. **That is not enough for a tool
made entirely of refusals**: a case that would pass with its guard deleted
is indistinguishable from a case that works, and this project's rule is
that an assertion which cannot fail should not be written.

So each guard is neutered in turn and **exactly one named case must go
red** — not zero (the case is vacuous) and not several (a neighbour is
covering it). Ten guards, ten for ten.

It is the tool's own thesis pointed at the tool: *coverage says a line
ran, mutation says it was asserted.* It runs in a throwaway worktree of
HEAD, because editing guards in place would clobber uncommitted work and
be invisible if the script died between the edit and the restore — the
unrestored-tree failure §7 is built around.
