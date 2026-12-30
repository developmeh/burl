# muta-cr

Mutation and reverse-coverage tooling for Crystal projects: which specs
reach a line, and, as later slices land, whether any of them notices
when the line is broken. This page is for someone pointing muta-cr at a
project, and for someone changing muta-cr.

muta-cr lives inside burl, its first user, and moves to its own
repository once the mutation runner it replaces is retired. It never
requires burl's code or names burl's namespace (`checks.muta-cr-no-burl`
refuses both). Everything it knows about a project comes from one YAML
file.

## Asking which specs reach a line

In burl's checkout:

    nix run .#muta-cr -- coverage backend/src/burl/notes.cr:120

prints one of three answers. A line some spec runs lists those spec
files:

    backend/src/burl/notes.cr:120 is covered by 3 spec files:
      backend/spec/notes_spec.cr
      ...

A line no spec runs is uncovered. Crystal compiles only the methods
something calls, so a method no spec reaches has no code for kcov to
see:

    backend/src/burl/notes.cr:120 is uncovered: no backend spec runs it.

A line inside a `macro` definition is UNKNOWN. Crystal credits the code a
macro generates to the line that calls the macro, so the definition shows
no coverage even when its expansions ran. A mutant there runs the root's
whole suite:

    backend/src/burl/notes.cr:120 is UNKNOWN: it is inside a macro definition, ...

The answer comes from a coverage map, one file per root, and the config
says how to get it. burl's config runs `nix build .#muta-cr-coverage-map`,
which builds both roots' maps from the files git tracks. A map records
the SHA-256 of every source file it was built from, and a question about
a file that has changed since is refused with exit 3 rather than answered
from old line numbers.

## Listing where a mutant can go

    nix run .#muta-cr -- sites backend/src/burl/notes.cr ui/src/ui.cr > sites.txt

writes every mutation site in those files, one per line, under a
`#rev <sha>` line naming the commit the line numbers describe:

    #rev 51ea6ca671ff195ec44b4696f29d9e3b3330c58d
    backend/src/burl/notes.cr:103:BOOL_LITERAL:false
    backend/src/burl/notes.cr:3640:CMP_NEGATE:!=

A site is `path:line:OPERATOR:token`. When a token appears on a line more
than once, the second is `tok#2`, the third `tok#3`, counted left to
right. This format is the bash runner's, and survivors and decisions
files key on it, so it does not change. `--files LIST` reads more paths
from a file, one per line, and `--rev SHA` stamps a tree that is not a
git checkout.

Which text is code comes from the Crystal compiler's own parser, not a
second tokenizer, so nothing inside a string, char, regex, heredoc or
comment is ever a site. A macro branch the config's `macro_flags` rule
out is not code either: on Linux, the darwin side of
`{% if flag?(:darwin) %}` is never compiled, and a mutant there could
only survive. A condition the flags do not decide, such as `env("X")`,
leaves both branches as code. The body of a `macro` definition is not
listed, since it is compiled only where the macro is called.

    nix run .#muta-cr -- apply 'backend/src/burl/notes.cr:3640:CMP_NEGATE:!='

prints that file with the site applied. `sites --check-landed` applies
every site it lists and refuses one whose edit does not land on its own
line: a mutant applied to the wrong line and scored under the right one
would be a silent error. The operators are operator set v1, the bash
runner's (`mutation/OPERATOR_SET` in burl):

| Operator | Edit |
|---|---|
| `CMP_BOUNDARY` | `<` `<=` `>` `>=` shifted one step |
| `CMP_NEGATE` | `==` and `!=` swapped |
| `BOOL_CONNECTOR` | `&&` and `||` swapped |
| `COND_INVERT` | `if` and `unless` swapped |
| `BOOL_LITERAL` | `true` and `false` swapped |
| `NUM_LITERAL` | `CONST = n` becomes `n + 1` |
| `EARLY_EXIT` | a line opening `return`, `next` or `break` deleted |

A file the parser refuses stops the listing (exit 5) rather than giving
no sites, which would read as a smaller tree.

## How a map is built

    muta-cr map --root backend --out maps/

compiles every spec file of the root into one binary, lists its examples
with a dry run, and then runs the binary once per spec file under kcov,
with `--location` selecting only that file's examples. Each line kcov saw
run is credited to that spec file. One compile serves every run, and a
root of several hundred spec files is still one compile.

The build refuses, with exit 4, when an example ran in no per-file run,
or when kcov saw no line run at all. The second is kcov losing its
breakpoints rather than a root no spec reaches; the binary is linked with
`-no-pie` so that kcov places them correctly.

`--binary PATH` uses a spec binary built elsewhere, which must have been
compiled in the root's directory. `--root-dir DIR` reads the root from
somewhere other than the project, as a nix build does. `--bare` takes
`crystal` and `kcov` from PATH instead of the root's toolchain prefix.
`--jobs N` runs N kcov runs at once.

## Running mutants

`muta-cr run` takes a sites file and scores each site: it applies the
mutant, compiles it, runs the specs and restores the tree.

```
muta-cr sites --files list.txt > sites.txt
CRYSTAL_CACHE_DIR=/tmp/mut-cache muta-cr run --sites sites.txt --out /tmp/mut-out
```

It needs a clean git tree at the commit the sites file names, `git`,
`setsid`, `sh` and `df` on PATH, and a compiler cache no other process
uses.
`--out` gets `results.tsv` and one directory per spec run. Each row names
the baseline it was compared against (`baseline`, for example
`backend-20261228T034000Z`, the time it was started) and how many seconds
old that baseline was when the mutant was started (`baseline_age`).

For each mutant it runs the affine spec first: the spec file named after
the source file, or failing that after a directory above it. A mutant the
affine spec does not kill gets the root's whole suite, for as many
mutants as `--full-budget` allows (all of them when it is not given).

A root with `affine: false` skips the affine spec: every mutant that
compiles gets the whole suite, whatever `--full-budget` says, and its row
names the affine spec `none`. For a root whose suite is quick, or whose
spec files are named after what they test and not after a source file.

| Verdict | Meaning |
|---|---|
| `NOT-APPLIED` | The site was not on its line. Nothing was built. |
| `STILLBORN` | The compiler refused the mutant, by its own `Error:` line. |
| `NO-AFFINE` | No spec file is named after the source or a directory above it. |
| `AFFINE-UNUSABLE` | The affine spec file does not compile by itself. |
| `KILLED-BY-AFFINE` | An example of the affine spec fails that passes unmutated. |
| `AFFINE-SURVIVOR` | The affine spec passed, and the full-suite budget was spent. |
| `KILLED-BY-SUITE` | An example of the whole suite fails that passes unmutated, or a reporter of the suite's own adds a failure (below). |
| `SURVIVED` | The whole suite passed. |
| `CRASHED` | The spec run died before it recorded its testcases. The row names `crash.txt`. |
| `DID-NOT-FINISH` | The deadline or the memory cap ended the run. The row names `readings.tsv`. |

A kill lists each example that failed with its kind: `failure` for an
assertion, `error` for an exception.

A whole-suite run must record the baseline's testcases. It may record
more only when every testcase the baseline recorded is still there,
each extra is a failure under a name the baseline never used, and the
run exited non-zero. A suite adds such a row when a reporter of its own
finds something wrong. burl has two: the ui leak guard
(`spec/support/leak_guard.cr`) reports under a file of its own, and the
backend busy guard (`spec/support/busy.cr`) reports a second result
for an example, under that example's file and line with ` [busy guard]`
after its name. Each extra is a killer, named as the JUnit names it,
for example
`spec.support.leak_guard.the ui suite leaves nothing open or behind`.
Anything else refuses with 5: a missing baseline testcase, a passing
extra, an extra under a name the baseline used, extras in a run that
exited 0, or fewer testcases with exit 0.

A kill whose only killers are such extras is as trustworthy as the
reporter. The busy guard can fire under load with nothing wrong in the
mutant, so treat a row like that as a candidate for a recheck, not a
settled kill.

The same reporters can fail in a baseline. A baseline that holds one
would count it, and every clean whole-suite run after it would refuse
as short. So a baseline in which the leak guard or a busy guard failed
is taken once more, and the first is kept beside it as
`baseline-<root>-first`. If the second fails one too, the run refuses
with 19. Nothing is dropped from a baseline's count, because a row left
out could hide a failure the tree really has.

Every spec run is held to two limits.

- **The deadline** (`--deadline`, 1800 seconds) is counted on the clock.
  What each process of the run was doing is written to `readings.tsv`
  before the run is killed.
- **The memory cap** (`--mem-max-mb`, 8192) is held one of two ways, and
  the first line `run` prints says which. `--mem-arm scope` starts the
  run in a `systemd-run --user --scope` with `MemoryMax` and no swap, so
  the kernel holds the cap. `--mem-arm sampled` reads the run's memory
  every two seconds and kills it over the cap; a run can pass the cap by
  what it allocates between two samples. `auto`, the default, takes the
  scope where a user systemd answers one.

Each run also starts at `oom_score_adj` 1000, so a kernel short of memory
ends the mutant before anything else on the machine.

`run` refuses, and stops, when a result could not be trusted. Each
refusal has its own exit status.

| Status | Refused because |
|---|---|
| 2 | `CRYSTAL_CACHE_DIR` is unset, is the compiler's default, or is one of `refuse_cache_dirs`. Two runs sharing a cache run each other's spec binary. |
| 3 | The tree is not clean: before the baseline, after it, or after a mutant was restored. |
| 4 | A process started out of the tree or the cache is still alive after `TERM` and `KILL`. |
| 5 | A baseline recorded fewer testcases than `--floor` (100), or a full run's count is one neither a finished run, the failures its own reporters added, nor a crash explains. |
| 7 | The sites file has no `#rev` line, or names another commit. |
| 8 | A root has no spec files. |
| 9 | A build failed without a compiler `Error:` line. |
| 10 | Three `CRASHED` rows in a row left no signal, no crash signature and no testcase. |
| 11 | Five `STILLBORN` rows in a row, and the unmutated tree does not build either. |
| 12 | The sites file names a site twice. |
| 13 | A root's `toolchain` could not be entered. |
| 14 | Another run holds the tree's run lock. |
| 15 | A root's `prepare` command failed. |
| 16 | `--out` already holds results and `--resume` was not given, or the results it holds are another sites file's. |
| 17 | The tree's, the output's or the cache's filesystem has less than `--min-free-mb` free, or its free space cannot be read. |
| 19 | A baseline's own reporter (the leak guard, a busy guard) failed, and failed again when the baseline was taken once more. |

A root's `toolchain` is entered once per run. `run` keeps the environment
it gives and starts `crystal` in that environment for every mutant, so a
prefix such as `nix develop` is paid for once and not per mutant.

### A run that takes days

A run over a whole tree outlasts the shell that started it, and is
killed at least once before it ends. Four flags are for that run.

```
until muta-cr run --sites sites.txt --out /var/mut-out --resume --chunk 50; do
  [ $? -eq 18 ] || break
done
```

- **`--resume`** goes on from the rows `--out` already holds. Each row is
  checked against the site at its place in the sites file. The resumed
  run first ends the spec workers the killed run left. A run killed with
  a mutant on disk also left `in-flight.tsv` in `--out`; the resumed run
  restores the one file the marker names and runs that mutant again.
  Any other change in the tree refuses
  with 3. The whole-suite budget goes on from what the recorded rows spent.
  A root's baseline is run again when the first of its remaining mutants
  comes, unless `--baseline-key` finds one, and a spec file is compiled
  alone when its first one comes. So a start costs what the mutants it
  reaches need, however long the sites file is.
- **`--chunk N`** stops after N mutants. The status is 18 while sites
  remain and 0 when the last one is recorded, so a supervisor that
  restarts on 18 and stops on anything else runs the file to its end.
- **`--min-free-mb N`** (2048) is asked of the tree's, the output's and
  the cache's filesystems before each mutant. A write to a full disk
  leaves the file cut short, and the file a run writes most is the
  mutated source.
- **`--baseline-key KEY`** uses the baseline an earlier start in the same
  `--out` took under the same `KEY`, instead of running the unmutated
  suite again. The key is how long a baseline may be trusted: a new key
  takes a new one, and starts that share a key share it. A baseline
  is kept only when it is all green. It is used again only when the
  commit, the compiler, the environment, the link flags, the deadline and
  the memory cap are unchanged. The log names whatever differs.

The machine can change between two starts in a way no such list shows. So
a kill on a baseline an earlier start took is checked once more: the
examples that failed are run on the unchanged tree. If they pass, the row
stands and its `recheck` column reads `passed`. If one fails, or none of
them can be run by itself, the row is void. It goes to `void.tsv` with the
reason, a new baseline replaces the old one, and the mutant runs again
(`recheck` reads `retaken`). The recheck runs only those examples, so it
does not find an example that fails only in the company of the others.

One run holds a tree at a time. The lock is a `flock` on
`muta-cr-run.lock` in the tree's git directory, taken before anything is
written. The processes a run starts do not inherit it, so a spec worker
that outlives a killed run does not keep `--resume` out.

## Writing the survivors file and gating a release

A finished run leaves a results file, one row per mutant. In burl:

    muta-cr survivors results.tsv . <the commit the run measured> whole > mutation/survivors.tsv

writes the survivors file: a header naming the commit, the operator set
and the population, the chain of stage counts, then one row per mutant
nothing killed. The worktree must be clean and checked out at that
commit, because a spec added since the run can kill a survivor. The
population is `whole` or `sample <what was drawn>`. `muta-cr chain
results.tsv` prints the chain alone.

A survivor's key is `file|operator|token|def|line-hash`, not a line
number, so an edit above a survivor leaves its key alone. When the same
line appears more than once in one def, the second and later copies have
`#2`, `#3` added to the hash, so each keeps its own key. The bash writer
gave them one key between them.

`muta-cr ratchet` reads the file:

| Verb | Answers | Refuses when |
|---|---|---|
| `fresh FILE WORKTREE` | Is the file about this tree? | The tree is not the measured commit plus `gate.release_files`; the commit is not one full sha; the population or operator set is not the one expected; the file has no rows. |
| `tag FILE NOTES WORKTREE` | May this tree be tagged? | Neither `fresh` passes nor the committed notes carry exactly one `gate.unmeasured_marker` line naming a commit this tree matches, apart from the release's files. |
| `audit FILE DECISIONS` | Is every survivor ruled? | A survivor's key has no row in the decisions file. |
| `compare OLD NEW` | Which keys were killed and which are new? | Either file is not a whole-tree run. |

It reads the results files the bash runner writes, whose killers column
holds tabs, as well as its own format, where no field holds a tab or a
`;`. `Muta::Gate::Results` writes that format.

`muta-cr parity OLD NEW EXPLAINED` compares two results files for one
sample of sites, row against row: the verdict, the `landed`, `affine`
and `build` columns, the killers and their order, and the sites only one
file has. Every difference must have a `site<TAB>column<TAB>why` row in
EXPLAINED, and every row there must name a difference the files have, or
it refuses with status 6. It is how one tool's results are checked
against another's before the second replaces the first.
`spec/fixtures/gate/bracket/` holds one such comparison: muta-cr's rows
for the 27 backend sites of burl's 40-mutant bracket against the bash
runner's 40 (2026-12-12, tree at aadaf651). The 27 verdicts are equal,
two rows differ outside the verdict, and the 13 ui sites were not run.

## The config

`muta-cr.yml`, found at or above the current directory, or named with
`--config`. Every key is checked, so a misspelled one is an error rather
than a setting left at its default. burl's, at the top of its checkout:

    version: 1
    roots:
      - name: backend
        dir: backend
        toolchain: [nix, develop, "{project}", -c]
      - name: ui
        dir: ui
        toolchain: [nix, develop, "{project}#ui", -c]
        link_flags: [-lraygui]
        population:
          from: linked
          exclude: ["src/burl_ui/app*.cr"]
    macro_flags:
      set: [linux]
      unset: [darwin]
    coverage:
      map_command: [nix, build, "{project}#muta-cr-coverage-map", --no-link, --print-out-paths]

A root is a directory with its own sources and specs. A source file
belongs to the root whose `dir` holds it, the deepest one when roots
nest, and a file under no root's `src` is refused rather than given to a
default.

| Key | Meaning |
|---|---|
| `roots[].name`, `dir` | The root's name, and its directory relative to the project. Both required. |
| `roots[].src`, `spec` | Its source and spec directories, relative to `dir`. Default `src` and `spec`. |
| `roots[].spec_pattern` | Which files under `spec` are spec files. Default `*_spec.cr`. |
| `roots[].toolchain` | A command prefix every `crystal` and `kcov` call goes through: a dev shell, a container, or nothing. |
| `roots[].link_flags` | Extra flags for the linker when muta-cr compiles the root. |
| `roots[].prepare` | A command `muta-cr run` runs once in the root, inside the toolchain, before the first build. For files a build generates and the checkout lacks; they must be ignored by git. |
| `roots[].affine` | `false` skips the spec file named after a source and judges every mutant by the whole suite. Default `true`. |
| `roots[].population` | Which files a mutation run mutates: `from: linked` (the files the spec binary links) or `from: globs` with `globs`, minus `exclude`. Not read yet: `muta-cr sites` takes its files on the command line. |
| `macro_flags.set`, `unset` | Compile-time flags a build has set and unset, so that a branch the build never compiles is not mutated. |
| `runner_paths` | Paths a runner writes into the tree, which a clean-tree check ignores. |
| `refuse_cache_dirs` | Compiler caches a run must not share. `~` is expanded. |
| `survivors_header` | The first line of the survivors file a release gate reads. |
| `notify` | A command run when a long run stops. |
| `coverage.map_command` | A command printing the directory that holds `<root>.tsv` for each root. |
| `gate.release_files` | The paths a release may change after its measurement, each a regex over the whole path. Read by `ratchet fresh` and `tag`. |
| `gate.unmeasured_marker` | The line a release's notes carry when it ships unmeasured, with `{box}` and `{sha}` where the run's box and the measured commit go. |

`{project}` in any command becomes the project's absolute directory.

## The library

The command is a thin layer over `Muta`, which a caller can use directly:

- `Muta::Project` and `Muta::Root` hold the config.
- `Muta::Coverage` builds and reads the maps (`Builder`, `Map`) and
  answers for a line (`Coverage.answer`).
- `Muta::Sites` lists sites (`Finder`), applies one (`Apply`) and checks
  that it landed (`Apply.not_landed`), all through one `CodeMask`.
- `Muta::Schemata` puts every mutant behind an environment switch, so one
  compile serves them all, and drops a mutant that does not type-check
  on its own as STILLBORN, a category of its own.
- `Muta::Oracle` scores a mutant killed or survived by which examples
  failed against a baseline, split into assertion failures and exceptions.
- `Muta::Aspect` is required into a target's spec suite, not linked: it
  reports which assertions use a loose matcher, and never judges them.

- `Muta::Gate` writes the survivors file (`Survivors`), counts the chain
  (`Chain`), reads and writes results (`Results`), and answers the
  ratchet's four questions (`Ratchet`).

`examples/pipeline_demo.cr` runs Schemata and Oracle end to end on the
calc fixture.

## Running the checks

    just spec muta-cr

builds `checks.muta-cr-spec`: the suite with the real `crystal` and
`kcov`, failing on any pending example. `checks.muta-cr-spec-floor` runs
it on the Crystal nixpkgs ships, the oldest one `shard.yml` claims. The
fixtures under `spec/fixtures/` are tiny Crystal projects; the suite never
runs against burl itself.

Two checks run `muta-cr sites` against burl. `checks.muta-cr-sites-parity`
compares each fixture under `spec/fixtures/sites/` with the bash runner's
site finder, and passes only when every row they disagree on is listed in
`awk-parity.tsv` with the awk defect it shows. It also names every
site in burl's tree that the bash runner lists inside a `macro`
definition, which muta-cr does not list, and counts them in its verdict. `checks.muta-cr-sites-landed`
lists every site under `backend/src` and `ui/src` and applies each one.
`packages.muta-cr-sites-tree` is the whole-tree comparison as a report.

`checks.muta-cr-gate-mutants` runs `guard-mutants.sh`: it removes each
guard of the gate in turn and requires exactly the examples
`spec/gate/mutants.tsv` names to go red. A gate made of refusals has no
output to watch go wrong, so this is how a guard is shown to be watched.
`checks.muta-cr-runner-mutants` does the same for `muta-cr run`:
`spec/runner/mutants.tsv` removes each guard, and `spec/run/mutants.tsv`
each call the run loop makes to one.

The kernel's memory cap cannot be shown inside a nix build, which has no
user systemd. The suite shows the scope arm against a stand-in for
`systemd-run`. `crystal spec outside/scope_check.cr`, run from `muta-cr/`
on a machine that has a user systemd, shows it against the real one.

`proto/` holds the three prototypes the library grew from, each with the
commands it was run with and their output in its `RESULT.md`.

## References

- **The mutation runner it replaces.** `mutation/` in burl, the bash and
  awk runner; burl.burl plan 310.
- **burl's config.** `muta-cr.yml` at the top of burl's checkout.
- **The flake module.** `muta-cr/flake-module.nix`: `packages.muta-cr`,
  `packages.muta-cr-coverage-map`, `checks.muta-cr-spec`,
  `checks.muta-cr-spec-floor`, `checks.muta-cr-no-burl`,
  `checks.muta-cr-sites-parity`, `checks.muta-cr-sites-landed`,
  `packages.muta-cr-sites-tree`, `checks.muta-cr-gate-mutants`,
  `checks.muta-cr-runner-mutants`.
- **Design and slices.** burl.burl note 142 (design); plan 310, slice 5
  (note 721), slice 5-1 (note 1049), slice 5-2 (note 1050) and slice 5-4
  (note 1052);
  `PROMOTION.md` for how the prototypes became the library.
