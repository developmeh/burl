# Contributing to burl

This is the one document for people changing burl: how the repository is
laid out, where work is tracked, how a change is verified, how the merge
engine works, and how to send a patch. Using burl is covered by the
[README](README.md).

burl lives on [sourcehut](https://sr.ht/~ninjapanzer/burl), not GitHub.
There is no mirror and no pull-request button; contribution here is
email and a mailing list, the way git itself is developed. If that flow
is new to you, [git-send-email.io](https://git-send-email.io) is a
fifteen-minute interactive tutorial and covers everything this document
assumes.

The three addresses that matter:

| What | Where |
|------|-------|
| Source | <https://git.sr.ht/~ninjapanzer/burl> |
| Patches & discussion | [~ninjapanzer/burl-devel@lists.sr.ht](https://lists.sr.ht/~ninjapanzer/burl-devel) |
| Existing tickets (none are filed now) | <https://todo.sr.ht/~ninjapanzer/burl> |

## How the repo is laid out

The repository is a monorepo with one nix flake. `ui/` is the program a
person installs; everything else is a library it stands on, a tool, or
research.

| Path | What it is | Stack |
|------|-----------|-------|
| `ui/` | Native desktop UI, `burl-ui` | Crystal + [raylib](https://www.raylib.com/) |
| `backend/` | Storage library over SQLite, plus the `burl-backend` CLI and the `burl-mcp` server | Crystal |
| `todotxt/` | [todo.txt](https://github.com/todotxt/todo.txt) parser and writer; no dependencies, specs run outside nix, [conformance table](todotxt/CONFORMANCE.md) | Crystal |
| `plantuml/` | [PlantUML](https://plantuml.com/sequence-diagram) sequence-diagram parser, under construction; specs run outside nix, [conformance table](plantuml/CONFORMANCE.md) | Crystal |
| `burl-md/` | burl's own markdown extensions, as grammar and model, never drawing | Crystal |
| `raylib-widgets/` | Widget toolkit the UI is built from; no dependencies, specs run outside nix | Crystal |
| `raylib-compose/` | UI-composition kit (surfaces, panels, actions) with a renderer adapter; specs run outside nix | Crystal |
| `burl-otel/` | OpenTelemetry exporter sized for a desktop application | Crystal |
| `hermes-memory-plugin/` | Memory provider that lets the Hermes assistant keep its cross-session memory in a notebook, through `burl-mcp` | Python |
| [`claude-mod/`](claude-mod/README.md) | The burl mod for Claude Code: binds a session to a todo note, with a status line, a work pane and a fleet board; `nix run .#publish_mod` | TypeScript + shell |
| [`claude-skill/`](claude-skill/README.md) | The burl-fleet skill for Claude Code: running several sessions on one project the way burl is built; packaged with `claude-mod/` and a starter notebook, `nix run .#publish_skill` | Markdown + shell |
| [`db/`](db/README.md) | PostgreSQL 19 / SQL-PGQ / native-`libpglite` research; not the shipping path | C (Postgres fork) |
| `pglite-embed/` | Research: embedded Postgres through PGlite's WASM build; superseded on performance | Crystal + [wasmer](https://wasmer.io/) |

Beside the shards, `nix/` holds the flake modules and gates, `docs/`
holds the ADRs, how-tos and design notes, `mutation/` holds the
mutation-testing runner, and `.builds/` holds the sourcehut build
manifests.

The storage engine is SQLite, embedded in-process through
`crystal-sqlite3`. A `.burl` file is a SQLite database with a derived ZIP
"lean tail" appended ([the SQLite storage decision][adr-0011]).
`pglite-embed/` and `db/` are Postgres research tracks, kept as options
and not wired into the shipping build ([the WASM Postgres
decision][adr-0009]).

## Where work is tracked

Open work is planned in the project's own notebook, `burl.burl`, as
plans and notes. The notebook is gitignored, so a clone does not contain
it, and its plans are the maintainers' worklist rather than something to
claim from outside.

Public reports go to GitHub issues, at
<https://github.com/developmeh/burl/issues>, or to the
[burl-devel](https://lists.sr.ht/~ninjapanzer/burl-devel) mailing list.
The maintainer reads each report and picks which ones become work; that
work is then planned in the notebook, not on the issue or the thread. To
see whether a problem has already been reported, search the issues and
the list archive.

The [sr.ht tracker](https://todo.sr.ht/~ninjapanzer/burl) holds only the
tickets opened before tracking moved into the notebook, and takes no new
ones. Its open tickets stay open until their work lands:

    hut todo ticket list -t burl              # the tickets still open
    hut todo ticket show -t burl 3            # one ticket

Four documents divide the rest, so nothing is recorded twice:

| Where | What belongs there |
|-------|--------------------|
| [`HANDOFF.md`](HANDOFF.md) | standing facts: what was measured once, verified facts, gotchas that keep biting |
| [`docs/handoff/`](docs/handoff/) | the archived session log: what happened and why, entry by entry |
| [`docs/adr/`](docs/adr/) | decisions with consequences future work has to live with |
| [`docs/design/`](docs/design/) | the shape of a subsystem, such as the [schema](docs/design/0002-schema.md) and the [bounded contexts](docs/design/0004-bounded-contexts.md), with PlantUML sources under `c4/` and `sequences/` |

## Why decisions were made the way they were

[`docs/adr/`](docs/adr/) holds the architecture decision records. Start
there when a piece of the design looks odd. The ones a new contributor
meets first cover:

- the monorepo and flake-parts layout, and why backend and UI are both
  Crystal;
- why the UI is raylib rather than web-based or Rust-native;
- the storage engine, from Postgres to SQLite: start at [the SQLite
  decision][adr-0011] and follow its "supersedes" links backward;
- why graph traversal uses recursive CTEs rather than SQL/PGQ or a
  graph-native engine;
- [the MCP server and the two-writer `.burl`][adr-0015];
- [the network surface and relatedness][adr-0034].

If your change contradicts an ADR, the ADR is the thing to argue with, on
the list; do not route around it silently.

## Quick start

Nix with flakes is the only supported development environment.

    git clone https://git.sr.ht/~ninjapanzer/burl
    cd burl
    nix develop                 # everything: crystal, shards, raylib, wasmer, db build deps, just
    nix develop .#backend       # one shard's toolchain
    nix develop .#ui            # crystal + shards + raylib
    nix develop .#pglite-embed  # crystal + shards + wasmer + wabt

The per-shard shells are `backend`, `ui`, `todotxt`, `plantuml`, `burl-md`,
`burl-otel`, `raylib-widgets`, `raylib-compose`, `db` and `pglite-embed`.
To build and run:

    nix build .#burl-ui            # the desktop app
    nix build .#burl-backend       # the storage CLI
    nix build .#burl-mcp           # the MCP server
    nix run .#pglite-embed-spike   # instantiates the real pglite.wasm
    cd db && ./setup.sh --demo     # PG19 + SQL/PGQ demo, see db/README.md

Before you write code, read [`HANDOFF.md`](HANDOFF.md). It is short, and
it lists the things that have already cost somebody an afternoon. For
anything larger than a bugfix, say what you intend on
[burl-devel](https://lists.sr.ht/~ninjapanzer/burl-devel) first, or search
GitHub issues and the list archive for an existing report. Design
discussion up front is cheap; a finished patch built on a rejected
premise is not.

## Verifying a change

Run `just check` before sending a patch. `just` is in the default dev
shell, and every recipe also works without taking that shell:

    nix develop -c just --list           # what there is
    nix shell nixpkgs#just -c just check # or skip the shell entirely

    just check      # refuse on untracked files, build what changed, print the counts
    just check ui   # only one component's checks (several may be named)
    just check-commit  # the same check on a commit (HEAD unless named), not your working tree
    just spec       # the local Crystal loop: one shard or all of them
    just format     # crystal tool format to a fixed point
    just lint       # ameba, seconds; `just spec` does not lint at all
    just format-check  # ask whether it is formatted; `just format` fixes
    just ui         # nix build .#burl-ui --out-link result-ui
    just render     # verify the render goldens here; never writes them
    just goldens    # re-record them (destructive), then say what moved
    just play       # seed the playground pair, diverged and not yet drained
    just scenarios  # the named reintegration scenarios, files left behind
    just diagrams   # re-export docs/diagrams/*.svg from their .drawio sources
    just shots      # regenerate docs/how-to/img/

`just check` verifies your working tree as it is, uncommitted edits to
tracked files included, and every verdict line names what it verified:

    nix flake check: exit 0 -- HEAD 1a2b3c4d, clean
    nix flake check: exit 0 -- HEAD 1a2b3c4d, dirty (2 tracked files modified): this verdict describes the working tree, not HEAD; `just check-commit` checks HEAD itself

Each row of the counts is marked `[built in this run]` or
`[from the store]`. To verify a commit and not your working tree, run
`just check-commit`. With no argument it checks HEAD. It takes a ref
and then components, as in `just check-commit lane-x ui`. It checks
that commit in a temporary worktree and removes the worktree on every
exit, Ctrl-C included.

Underneath, `nix flake check` runs every suite, the golden renders and
the macOS bundle check, and `nix build .#burl-ui` links against raylib
and raygui. The recipes exist because the traps below are the kind a
paragraph cannot enforce; trust them over habit.

`just check` builds only what your change touched. Nix keeps every
check's result in the store, keyed by its inputs, so a check whose
sources did not change is not run again: a change to `claude-mod/` alone
rebuilds six checks (the mod's three, and the skill's three, because the
skill ships the mod) and one to `claude-skill/` rebuilds three, while one
to `backend/src` also rebuilds every `ui/` check that links the backend. Before building, it prints how many
derivations each component would build, 0 for an untouched one. The
components are ui, backend, mod, mutation, coverage, dist, repo, shards
and plantuml, and
[`nix/check-components.tsv`](nix/check-components.tsv) lists which checks
belong to each; `just check ui backend` runs only those.
[Checks and what they guard](docs/checks.md) says what each check
protects, what its failure means and how to build it alone. PlantUML's checks
are outside `nix flake check`, because nothing burl ships uses PlantUML
yet: `just check` builds them only when their count is above 0, and
`just check plantuml` builds them on their own.

How long a component takes when none of its checks are in the store yet,
measured on 2026-10-31. Each component ran alone, with
`just check <component>`, after a one-line edit in every component's
sources so that all of its checks had to rebuild. The host had 14 cores
and 30 GB of memory, and nothing else was building. "Peak memory" is the
whole machine's used memory at its highest during the run; about 7 GB of
it was in use before the run started.

| component | derivations built | wall time | peak memory |
|---|---|---|---|
| ui | 16 | 17 min | 14.7 GB |
| backend | 4 | 9 min | 13.7 GB |
| coverage | 5 | 9 min | 12.3 GB |
| plantuml | 17 | 7 min | 11.8 GB |

A change that touches one component usually costs much less than this,
because only the checks whose inputs changed rebuild.

The maintainers send heavy builds to a rented machine, the build box.
You do not need one. With no build box configured, `just check` builds
everything on your machine, and so does `just box-spec`. Every other
`just box-*` recipe refuses and prints the command that does the same
work on your machine.

You can skip from here to the paragraph on goldens if you have no build
box. The commands in it use two names. `burl-buildslot.sh` is a one-line
wrapper around `burl-route run`, which queues builds so that several do
not exhaust memory at once. `BURL_BUILD_KIND` tells `burl-route` what
the run is: `check` for `just check` on this machine, `boxcheck` for
`just check` on the build box, and `boxbuild` for a `nix build` of one
check on the build box. `boxstore` is a `nix build` that goes to the build
box alone: it takes a box slot, wakes the box if it is stopped, never asks
the desktop builder, and builds in the box's own store
(`BURL_BUILD_KIND=boxstore burl-buildslot.sh nix build .#NAME`). Use it
when a `boxbuild` is refused because the desktop did not answer. It takes
`nix build` only, and sets `--store` and `--eval-store` itself.

If your nix sends builds to the burl build box (`just box`, set up by
[`nix/buildbox`](nix/buildbox)), the heavy hand runs have forms that run
there. Each builds on the box only, and when there is no box it refuses
with the command that runs it on your machine instead:

    just box-goldens [NAME...]   # re-record goldens (destructive); copy back the frames that changed
    just box-mutant [--control] CHECK... -- SITE   # one mutant, or `-- --patch FILE`; KILLED, with the red examples, or SURVIVED
    just box-judge SRC OLD NEW [LIST]              # svg-judge's page verdicts, OLD shard against NEW
    just box-control OLD NEW LIST                  # control.sh's verdicts and tally, OLD shard against NEW; LIST by absolute path
    just box-txt-diff CONSTRUCT [SEED] [COUNT]     # the shard's text art against the oracle's
    just box-corpus-oracle                         # re-record the corpus manifest's oracle verdicts
    just box-pixel-diff A_DIR B_DIR [FUZZ]         # pixel counts for every same-named PNG pair
    just box-perf synth N | notebook FILE N ...    # the performance harness; median and spread per measure
    just perf-ab [--parts P] REV_A REV_B [N]       # the gate's harness, two revisions taking turns

`just box-perf synth N` and `just box-perf notebook FILE N ...` time
burl: MCP start and tool calls, how soon the app shows an agent's write,
startup, and frame times while scrolling, typing and opening notes
([`perf/`](perf), plan 1509). It has no laptop form, because its numbers
are only comparable taken on one machine. A notebook FILE is snapshotted
and staged on the box outside the store, then deleted. `nix run
.#burl-perf` runs the same harness here, for trying it out.

`just perf-ab REV_A REV_B [N]` asks whether a change made burl slower.
It runs the gate's own harness on each revision in turn, A then B, N
times (3 by default), on whichever builder takes it, and prints each
run's load beside its numbers. On a shared builder, load moves the
numbers more than most changes do, so compare runs at similar loads. Add
`--parts mcp` to time only the agent's tool calls, about 3 minutes a run
instead of 9. [`perf/ab.sh`](perf/ab.sh) says more.

The gate is `checks.burl-perf-gate`, part of `just check`: the harness at
n=5 on the synthetic notebook, judged by [`perf/gate.sh`](perf/gate.sh)
against [`perf/budgets.tsv`](perf/budgets.tsv). Its log prints one line per
measure: PASS, FAIL, FLAKY, WARN or NOT JUDGED. When a measure is over
its budget, the harness runs once more. A measure over in both runs is a
FAIL. A measure over in the first run only is FLAKY, which is printed
and passes.

The gate times things, so it runs alone. `just check` builds the perf
checks before everything else, with the build machine to themselves
(`burl-route quiet`), and waits up to 30 minutes for other runs there to
end (`BURL_PERF_QUIET_WAIT`). Its log prints the gate's verdict with the
machine's load when the timing started. A FAIL in that window is the
verdict: the rest of the check builds the gate again without the window,
and a pass there does not clear it. If the window cannot be had in time,
the gate runs beside other builds, says so, and the load column in
`perf/budgets.tsv` decides which measures are judged.

Each row of `perf/budgets.tsv` has a kind, and the kind decides what
being over the limit means. A `budget` row fails the check. A `pending`
row holds a budget the code does not meet yet, and a `warn` row holds a
target with no budget behind it; either prints WARN and never fails the
check. A `record` row prints NOT JUDGED with its measurement.

Budgets are per machine, keyed by CPU count and model, and
`perf/budgets.tsv` has rows only for the maintainers' builders. On any
other machine, yours included, the gate judges nothing and does not
fail. Every measure prints NOT JUDGED, and `just check` prints one more
line above its counts, with your machine's CPUs in the quotes and, in
place of `...`, the builders config it looked for:

    perf gate: NOT JUDGED on "8 cpus, Example CPU" -- this machine has no budgets in perf/budgets.tsv, so its numbers were measured and not judged. Not red, because there is no builders config at ... (~/.config/burl/builders.toml or $BURL_BUILDERS); a maintainer's check is red here.

Quote that line in your patch. The maintainers' check runs on a builder
that has budgets. On a maintainer's machine, one that has
`~/.config/burl/builders.toml` or sets `$BURL_BUILDERS`, the same gate
is red: there, a missing budget means a builder changed and nobody
measured it. A bare `nix flake check` skips this step, so run
`just check`.

The agent writes are judged only under a load line, because a busy builder slows
them with no regression; the log counts what load skipped. Two parsers
are judged by their growth exponent from 100 KB to 800 KB (about 1 when
linear, 2 when quadratic), rather than a ceiling (`perf/complexity.cr`):
across 8x a cache step shrinks, where a 2x ratio read it whole. It is a
quadratic tripwire: an n log n regression reads like linear. The markdown
parser is timed on three bodies (many short paragraphs, one long
paragraph, one long fenced block), so a cost quadratic in a single
paragraph's or line's length is caught too. A run stops
before its 800 KB calls when the 100-400 KB exponent, or one call's time,
already says regression.
`just box-mutant` never touches your worktree: it applies the mutant to a
temporary copy of your tracked changes, and with `--control` it also
builds the unmutated check, so a kill is shown to be the mutant's.
`SITE` is `path:line:OPERATOR:token`, as
[`mutation/README.md`](mutation/README.md) describes.

**Holding a builder for one run.** Nix spreads a build over every machine
in `/etc/nix/machines`, whatever machine a run was routed to. That
spill-over is normally wanted, but it ruins a run that needs a machine to
itself, such as a mutation sweep or a timing calibration, and no client
flag can stop it. So a builder is reserved by name, for a stated time,
through burl-route ([`nix/builders`](nix/builders)):

    burl-route reserve desktop burl-mutation 8h "#532 mutation run"
    burl-route reservations          # who holds what, since when, and for how long
    burl-route release desktop       # end it; nothing ends a reservation but this

While a builder is reserved:

- A box run (`BURL_BUILD_KIND=boxbuild` or `boxcheck`) never routes to the
  reserved builder. It builds in its routed builder's own store
  (`NIX_CONFIG` gains `store = ssh-ng://...`), so nothing passes through
  this machine's daemon and nothing can spill.
- `nix develop -c just check` cannot use a remote store, so it runs as the
  dev shell's own `just` instead. The run refuses if that `just` is not
  already on this machine, because getting it would mean building here.
- A local run refuses and names the reservation, because a local build
  can spill too.
- A reservation past its max age, or one that starts in the future,
  refuses every run until someone releases it and reserves it again. A
  session that died holding one leaves a question only a person can
  answer, which is whether its run finished.
- A run that was already waiting when the reservation was taken reads it
  again just before its command starts, and pins or refuses then.
  `reserve` refuses while runs already hold a lock, because they started
  unpinned and stay that way, and it lists them. `reserve --force` takes
  the builder anyway.

**The guarantee covers only runs that go through burl-route** (the build
wrapper, `burl-buildslot.sh`). Any other `nix build`, `nix develop` or
`nix flake check` on this machine still uses its daemon, which can hand
derivations to the reserved builder. Taking the builder out of
`/etc/nix/machines` for the reservation's length closes that gap. It is a
system change, so whether to do it is Paul's call.

**A pinned run is slow, so pin only while a reservation demands it.**
Under a remote store, every derivation that evaluation instantiates is
written to the box over ssh, one round trip each. The flake source is
copied once. Measured on 2026-11-19, evaluating one check's `.drvPath`
took 3 s against the local store and 301 s pinned to the AWS box: about
2,085 store writes, about 0.14 s each. A full check evaluates once for
each component's dry run and again for `nix flake check`, so pinned, its
dry-run table alone took 64 minutes. With nothing reserved, a run is not
pinned and pays none of this.

The reservation is a file, `reserved-<builder>`, in the slot directory.
Every message about one names that file.

**A run whose logs stop is killed, and its slot freed.** burl-route
watches a run's logs and kills it when none has been written for 20
minutes. The logs are the run's stdout and stderr, when they are files,
and every file a `logs -> PATH` line in them names. That inner file is
where `just check` sends all of `nix flake check`, and it writes its own
output only at the start and the end. On a stall it prints

    burl-buildslot: STALLED: no log write since 15:04 (20 min), last line: ...

then kills the run's whole process group, frees the slot and exits 124.
A run whose stdout and stderr are not files, such as one in a terminal,
has nothing to watch. It runs unwatched and says so in one line. A run
that is watched says so too, as its command starts:

    burl-buildslot: stall watchdog on: 1200 s, watching 1 file(s)

So a log that has gone quiet shows whether the watchdog was running.
With `0` as the timeout the line reads `stall watchdog off: stall_timeout is 0`.

**The timeout is the longest silent phase you would accept from a
healthy run**, such as one large `copying path` that prints nothing
while it copies. To allow a longer one for a single run, give the
seconds in `BURL_STALL_TIMEOUT`; 0 turns the watchdog off for that run:

    BURL_STALL_TIMEOUT=3600 BURL_BUILD_KIND=boxcheck ~/.claude/burl-buildslot.sh nix develop -c just check > LOG 2>&1

`stall_timeout` in `builders.toml` sets it for every run.

The goldens compare exactly only on a machine whose renderer
`ui/spec/render/golden.renderer` lists. That file holds one block per
renderer shown to draw every golden byte for byte: today a laptop, a
desktop and the build box (which launches as one of two instance types, each
listed). A recording refuses a renderer that is not listed, so an
unmeasured machine cannot add itself by recording; measure it against every
golden at FUZZ=0 and add its block by hand, or set `ADD_RENDERER=1` on a
local recording to let it add itself. Any other machine compares at a 1%
tolerance and says so in its `GATE` line.

`crystal spec` runs outside nix, in milliseconds, for the shards with no
C dependencies (`todotxt/`, `plantuml/`, `raylib-widgets/`,
`raylib-compose/`). `backend/` and `ui/` need `just spec`, which runs them
under nix: both depend on the `cmark` shard, whose `postinstall` clones and
cmake-builds cmark-gfm, so a plain checkout is missing the static archives
their specs link against. `just spec` also runs `burl-otel/` (it links
OpenSSL) and `burl-md/` (it needs the same `cmark` build) under nix.

Two checks fail on the source rather than on behavior. `burl-format` is
`crystal tool format --check`. `crystal tool format` is not idempotent on
the pinned Crystal (a multi-paragraph comment above a def-level `rescue`
needs two passes), so a tree you just formatted can still fail; `just
format` runs to the fixed point. `burl-lint` is `ameba` and fails on a
single finding. Every rule turned off carries its argument in
[`.ameba.yml`](.ameba.yml), and that file is where a new exemption's
reasoning goes.

`burl-coverage` (Linux only) runs the display-free suites under `kcov` and
fails below a per-suite floor. `ui/` is not in it, because its specs need
the Xvfb-and-GL path and it is covered by render scenarios that kcov
cannot see. A percentage says which lines ran, not that anything asserted
about them; `nix/coverage/flake-module.nix` explains how much a Crystal
percentage can hide.

`burl-discovery-netns` (Linux only) tests LAN discovery: two real
`burl-backend serve` processes in private network namespaces inside the
build sandbox, finding each other over a virtual link. **So `just check`
needs unprivileged user namespaces on your machine, and a kernel with
netfilter's nf_tables and conntrack available.** If
`unshare --user --map-root-user --net true` fails, the check fails too,
with a line that says why; it never skips. A firewall test inside it
needs the nf_tables, nft_compat, xt_conntrack and nf_conntrack modules:
the host must have them loaded, or allow them to autoload (`lsmod`
lists the loaded ones). Nothing reaches your real
network. `just discovery397` runs the same tests without the rest of the
check.

Four traps are worth knowing before you spend an afternoon on one:

- **`git add` before `nix flake check`.** Nix builds this flake from
  git's tracked set. Edits to a tracked file are picked up, but a brand
  new spec compiles nowhere and a brand new golden is never compared, and
  the check passes anyway. `just check` refuses and lists them.
- **Read the exit code directly, not through a pipe.** `nix flake check |
  tail; echo $?` reports the status of `tail`, so a failing suite reads
  green. Redirect to a file and check `$?`.
- **Update the `.rules` files before re-recording a golden.** The harness
  refuses to record a golden for a frame whose rules already fail.
- **Run the render harness through `just`.** The recipes unset `DISPLAY`,
  `LD_LIBRARY_PATH`, `LIBGL_DRIVERS_PATH` and `XAUTHORITY` before they
  start Xvfb, so the result does not depend on the shell you came from.
  An inherited display together with a host Mesa has produced the error
  "Xvfb came up without the GLX extension"; if you call `nix run
  .#verify-render` yourself, strip those variables first.

Input-facing changes need more than specs. `BURL_UI_SCRIPT` dispatches
straight into `App#build_actions` and never touches raylib's keyboard and
mouse pipeline, so scripted scenarios cannot see bugs that live there.
Drive the real binary on a real display (`xdotool`).

Set `BURL_UI_SETTINGS` when running the UI from a test or script;
otherwise it reads and writes the real `settings.json`. It covers that
file alone, so full isolation needs `XDG_CONFIG_HOME` as well. Every
preference and the other environment overrides are in
[Configure burl](docs/how-to/configure-burl.md).

## How a change is proven

A green `just check` says the tree passes its tests. It does not say the
tests would have caught the bug your patch fixes. The steps below show
that they would, and a patch is reviewed for them. The maintainers' own
changes go through the same steps.

**Red first.** Write the spec example before the fix and run it. It has
to fail, and for the reason the bug report gives, not for a typo in the
example. Then make the change and watch the same example pass. An example
written after the fix has only ever been seen green, and a green example
proves nothing about what it would catch.

**A mutant for every fix.** Once the example passes, break the fixed line
again on purpose: restore the old condition, flip the comparison, or
delete the new branch. That broken copy is a mutant. Run the spec. The
failure it prints has to name the example you wrote. If it names another
example, or nothing fails, your example does not test the fix and needs
rewriting. Undo the mutant, and say in the commit message what you
mutated and which example it turned red. Do this by hand with
`just spec`. With a build box, `just box-mutant` does it without touching
your worktree.

**A new check proves it can fail.** A check that greps the source or
compares two lists can pass for the wrong reason: its pattern matches
nothing, or its input is empty. So a new check comes with a broken
fixture it must refuse and a clean one it must pass. A check of a script
goes further, as `burl-buildbox-types` and `burl-fleetwatch` do: it
breaks one rule at a time in a copy of the script, and requires a red
result for each. [Checks and what they guard](docs/checks.md) describes
every check, and says which two rows a new one needs.

**A golden is recorded, looked at, and verified in a second run.** A
golden is the recorded frame a render scenario is compared to, and a
change to what the app draws changes some of them. Update the scenario's
`.rules` file first, then record with `just goldens`. Open the new frame
and look at it: a golden that was never looked at asserts only that the
renderer agrees with itself. Then run `just render` as its own run.
Recording and verifying in one pass cannot fail. Only the second run
shows a frame that draws something different each time, such as a wall
clock. The [render harness's README](ui/spec/render/README.md) has the
full procedure.

**The source checks.** Each of these takes seconds, so run all three
before the full check:

    just format-check   # burl-format
    just lint           # burl-lint: ameba, red on one finding
    just shape          # burl-shape: files over 500 non-comment lines, branching methods over 60

Each runs only its own check: `just shape` does not lint, and
`just spec` runs none of the three.

**The full check, once, at the end.** `git add` any new files, then run
`just check` to a file and read its exit code:

    just check > check.log 2>&1; echo $?

A green run prints a line that starts `nix flake check: exit 0` above
its counts; quote that line in your patch. On a machine with no performance budgets, a
line between it and the counts starts `perf gate: NOT JUDGED`; quote
that one too. A red run lists every check that failed, says whether that
list is complete, and ends `nix flake check FAILED`.

## Releases, versions and MCP servers

The version lives in one place, the root [`VERSION`](VERSION) file. The
flake reads it and threads it into every derivation, so `burl-ui
--version` reports the derivation that produced it. A release is an
annotated `v*` tag on the commit carrying that `VERSION`, cut with `just
release <version> <notes-file>`, which refuses on a dirty tree and
verifies that the tag message survived git's `#`-stripping. Pushing the
tag is the maintainer's call.

The release notes carry a block that names the models that built the
release, one line per model with the number of changes it wrote:

    MODELS THAT BUILT THIS RELEASE

    - Claude Opus 5.5 -- 14 changes

`just release-models` prints the block, ready to paste into the notes.
Its lines come from the rows added to
[`docs/release/models.tsv`](docs/release/models.tsv) since the previous
tag. `just release` refuses to tag in three cases: the notes' block is
missing or differs from what `just release-models` prints; the file
gained no rows since the previous tag; or the file names a model that
[Models that built burl](#models-that-built-burl) has no row for. A row
whose model is `none`, for a change no model wrote, needs no table row.

`just release` also refuses to tag a tree that no mutation run was
recorded against. It passes when [`mutation/survivors.tsv`](mutation/survivors.tsv)
records a run against the commit the release was cut from. It also
passes when the release notes say, on one line that reads exactly

    Mutation: unmeasured -- #532 run follows on <box> against <full sha>

that the release goes out unmeasured, and which commit the run that
follows will measure. v1.75.0 was tagged that way. A release with
neither is refused. [`mutation/README.md`](mutation/README.md)
has the rules, under "The gate".

Pushing a `v*` tag starts the sourcehut build in
[`.builds/release.yml`](.builds/release.yml). It builds
`packages.x86_64-linux.burl-dist-linux` with nix, signs the tarball with
minisign, and attaches `burl-<VERSION>-linux-x86_64.tar.gz`, its
`.sha256` and its `.minisig` to the tag. [`install.sh`](install.sh)
installs that tarball on a machine without nix; it checks the glibc
floor and the checksum, and the signature when `minisign` is present.
macOS is built on a Mac from the flake, and the tag build does not make
the Mac zip. A maintainer whose machine has a Mac set up as a nix remote
builder runs `just mac-dist all v<version>`. It builds the tag through
that Mac twice, arm64 and then Intel, reads both zips back, checks them,
and prints one `hut git artifact upload` line that attaches all four
files (the two zips and their `.sha256` files) to the tag. If either
build or check fails it says which and prints no line, so a release
never gets half its zips. `just mac-dist arm64 v<version>` or
`just mac-dist x86_64 v<version>` builds one alone. The zips go up with
their `.sha256` only; they are not signed. On a Mac,
`nix run .#package-macos-app` builds the bundle into a zip, and
`nix run .#install-macos-app` installs it. The `burl-macos-bundle` check
validates the bundle's `Info.plist` and `.icns` header from Linux,
because macOS reads both and fails silently on a bad one.

The Android app installs over the copy on the phone only when it is
signed by the same key every time, since Android refuses an update from
a different key and uninstalling deletes the phone's notebook. `just
droid-sign --init` makes that key once, in `~/.config/burl/android`
(back the directory up). After that, `just droid-sign` builds the APK
and signs it into `~/.local/share/burl/android/burl.apk`, ready for `adb
install -r`. The key never goes into the nix store or the repository,
and the signer refuses either place. `packages.burl-android`'s own
`burl.apk` carries a throwaway key, for test installs only.

This repo checks in no MCP configuration. To work against the repo's own
notebook, register a local-scope server from the repo root:

    claude mcp add burl-burl -s local -- burl-mcp "$PWD/burl.burl"

To try a `burl-mcp` change before it is released, build it and point a
local-scope server at the build:

    nix build .#burl-mcp
    claude mcp add burl-dev -s local -- "$PWD/result/bin/burl-mcp" /path/to/scratch.burl

`result` moves with the next `nix build`, so rebuild and reconnect after
changing the server. Do not point a server at `nix run .#burl-mcp` from a
changing checkout: `nix run` builds from whatever the checkout holds, and
the first connect spends minutes compiling until the client gives up.

## How reintegration works

A `.burl` leaves the machine it was made on, as a published copy or a
plain `cp`, and comes back changed. Draining those changes back in is the
merge engine's job. The four diagrams in [`docs/diagrams/`](docs/diagrams/)
map it; each is exported from a `.drawio` source beside it, so edit the
source and run `just diagrams`. The user-facing commands are in
[Export and sync](docs/guide/export-and-sync.md) and
[Reintegrate a copy](docs/how-to/reintegrate-a-copy.md). Every rule a
drain follows, with the spec that checks it, is in
[How an import combines two copies](docs/design/0006-how-an-import-combines-two-copies.md).

Two files with the same notes hash to the same root. Notes and their
one-line blocks form a content-addressed merkle forest with rowids and
timestamps excluded ([stable ids and content blocks][adr-0016]), so equal root hashes mean
equal files after one comparison, and everything below a root is keyed by
stable ids rather than position.

![The content-addressed tree](docs/diagrams/tree.svg)

A drain diffs two such trees and descends only where hashes differ; a
subtree whose hash appears on both sides is skipped whole. What the
descent finds is merged in three tiers, and a conflict never blocks the
drain: where neither side can win, the local row stays, the other is
queued, and the drain completes.

![The merge reduction](docs/diagrams/merge-reduction.svg)

Queued conflicts land in `merge_conflicts` with all three sides still
reachable ([named roots][adr-0026]). The resolver is an editable
three-way diff ([the resolver decision][adr-0027]). Neither ready-made answer is bound to
Enter, because both discard something somebody wrote. Over MCP
reintegration is read-only (`burl_merge_report`, `burl_conflict_list`); an
assistant with a shell can still run `burl-backend merge` and
`burl-backend resolve`, as a person can.

![Conflict resolution](docs/diagrams/conflict-resolution.svg)

The drain never guesses which snapshot to diff against. Two `.burl` files
are reintegrable exactly when their `merkle_roots` sets intersect, and the
newest tree both name is the merge base. A stamped copy's first drain
starts from the fork point and later drains from where the last stopped.
A stamp is a claim about trees, checked against the file presenting it,
and bytes that fail the check (a `cp` beside the copy, a copy of a copy)
fall back to the newest shared tree rather than being refused.

![Base selection](docs/diagrams/base-selection.svg)

The network side lives in `backend/src/burl/serve/` and is driven by
`burl-backend` verbs that `backend/src/burl/cli.cr` dispatches:

- `serve` is burl's only network surface ([the network decision][adr-0034]).
  Nothing listens until someone starts it, with this verb or with F10 >
  **Serve** in the desktop app (the "Serve or pull" panel, which links the
  same `Burl::Serve::Host`). The verb binds `127.0.0.1` until `--bind` says
  otherwise; the panel does the same until its LAN checkbox is ticked.
- `serve` publishes a snapshot to a fresh inode and serves that, never
  the live file, because a reader taking thousands of reads of a file
  being written assembles a torn copy out of untorn writes
  ([atomic publication][adr-0017]).
- `roots`, `fetch`, `related` and `pull` only read the served database.
  `pull` fetches a copy and reports what a merge would do; applying it
  takes a separate `merge` on a local file, so none of these verbs
  applies a drain.
- `serve --receive=true` opts in to `POST /receive`, which drains an
  uploaded `.burl` through the same `Database#import_from!` that `merge`
  uses. Without the flag the route answers 403
  ([the upload opt-in][adr-0034-13]).
- The host keys, the statements that vouch for the newer one, and the
  client's pins live outside the database, as `serve_host_key`,
  `serve_host_key_ed25519`, `serve_host_statement_...`, `known_hosts`
  and `known_host_keys` in the config directory, because anything
  written into a `.burl` is inherited by every copy of it
  ([the host key pair][adr-0075]).

`snapshot --without-attachments=true` writes a copy that keeps each
attachment's handle (filename, mime type, size, SHA-256) and drops its
bytes ([the stripped export][adr-0037]). Attachments sit outside the merkle tree, so
a light copy stays reintegrable. `absent` lists what a light copy lacks
without touching the network, and `rehydrate` fetches the bytes by hash
and verifies each against its handle before writing
([re-hydration][adr-0038]). `rehydrate` is the one network verb that writes
into an existing `.burl`, and it can because bytes either hash to the handle or they do not; there
is nothing for a person to choose between.

## Adding a shard

A new directory with a `shard.yml` in it is not yet part of this repo
as far as the gates are concerned. **Every instrument keeps its own
hand-written list of which shards it looks at**, and a list you miss
does not fail by itself — it goes quiet, which reads exactly like a
directory with nothing to report.

**`checks.burl-paired-lists` compares every one of those lists to the
shards on disk**, so a new shard fails `nix flake check` until it is in
each list or excluded from it with a reason. Its passing output is the
grid of which shard is in which list, and that grid is the record. Read it with:

    nix build .#checks.x86_64-linux.burl-paired-lists -L

A deliberate absence is one line in `nix/paired-lists/exclusions.tsv`,
citing where the decision is recorded. The decisions recorded here:

- **pglite-embed** — research ([the WASM Postgres decision][adr-0009]), outside every gate but its own
  spec check and coverage. HANDOFF.md: *only relevant if pglite-embed/
  research resumes*.
- **burl-otel** and **raylib-compose** — not on the aggregate docs site, on
  purpose (no reason was recorded beyond that); their specs run in their
  own checks (`checks.burl-otel-spec`, `checks.raylib-compose-spec`).
  Their **coverage is pending, not decided out**: nothing measures it yet,
  and the rows say to revisit when a floor is first measured. raylib-compose's fmt and ameba
  registrations were proved by planting a defect ([ticket][t571]).
- **plantuml** — no coverage floor and no docs (dated under References): the
  shard is in active construction under the PlantUML plan, so a floor or
  an API doc set now would be measured against code about to be
  rewritten. **Revisit when the PlantUML plan's renderer slice lands.**
- **burl-md** — no coverage floor and no docs yet (dated under References),
  on plantuml's reasoning: the burl-md plan builds it slice by slice, and
  its API is settled only once the UI and the MCP pair consume it.
  **Revisit when the plan's MCP-pair slice lands.** Out of gl-prim for
  good: the plan rules that it owns grammar and model, not drawing. Its
  specs run only in `checks.burl-md-spec`, because cr-cmark-gfm's
  postinstall needs cmake; `just spec burl-md` builds that check.
- **burl-mount** — no coverage floor and no docs yet (dated under References):
  the burl-mount plan builds it slice by slice. **Revisit when the plan's
  saving slice lands.** Out of gl-prim for good: it serves files and draws
  nothing. It depends on backend, so its specs run only in
  `checks.burl-mount-spec`; `just spec burl-mount` builds that check.
- **burl-recipe** — no coverage floor and no docs yet, on burl-md's
  reasoning: the recipe language refactor (ADR-0064) builds it slice by
  slice, and its API settles once the interpreter runs on it. **Revisit
  when the refactor's interpreter slice (RL3) lands.** Out of gl-prim
  for good: it reads, checks and runs recipe text and draws nothing. It
  depends on burl-md, so its specs run only in `checks.burl-recipe-spec`;
  `just spec burl-recipe` builds that check.
- **muta-cr** — no coverage floor and no docs: it is built inside burl
  and moves to its own repository once plan 310's slice 5-6 lands (Paul,
  2026-12-10). **Revisit then.** Out of gl-prim for good: it reads and
  runs Crystal projects and draws nothing. Its specs need kcov and
  libyaml, so they run only in `checks.muta-cr-spec`; `just spec muta-cr`
  builds that check.
- **codeql-cr** — no coverage floor and no docs: it is built inside burl
  and moves to its own repository once plan 2459 promotes it (Paul,
  2026-12-10). **Revisit then, or when plan 2459's slice 3 lands.** Out of
  gl-prim for good: it reads Crystal source and writes TRAP. Its TRAP
  goldens are what burl's Crystal parses, so its specs run only in
  `checks.codeql-cr-spec`; `just spec codeql-cr` builds that check. Its
  fixtures and `demo/broken` are kept out of the formatter, because the
  extractor is tested on code that does not parse. Its demo, its
  read-back of the AST tables, its security queries, the commands of
  its README for others and its SARIF run for code scanning need the
  CodeQL CLI, which is unfree, so they are `just codeql-demo`,
  `just codeql-ast-query`, `just codeql-security`, `just codeql-dist-try`
  and `just codeql-sarif` and no check. A GitHub Actions workflow,
  `.github/workflows/codeql-cr.yml`, runs what `codeql-sarif` runs, with
  the CLI release zip checked by sha256, and uploads the SARIF to code
  scanning, except from a pull request. `just codeql-cr-no-codeql` fails
  if a check or package ever needs the CLI. A second workflow,
  `.github/workflows/codeql.yml`, runs GitHub's standard CodeQL queries
  over the repository's GitHub Actions, C, Go, Kotlin, JavaScript,
  TypeScript and Python, and also uploads only from outside a pull
  request.
  `just codeql-resolved` builds the measuring tool of `codeql-cr/resolved`
  and runs its control; it links LLVM, so it is no check either.

The lists the check reads, in the names its grid uses, and why each is
separate:

1. **flake** — the `flake-module.nix` import in `flake.nix`.
2. **fmt** — `formatPaths` in `nix/format/flake-module.nix`, which renders
   both the fileset and the `--check` arguments (they were two lists: a
   fileset without an argument ships the source and never looks at it).
3. **just-format** — `paths=(…)` in the `format` recipe. This is the
   *fixer* to fmt's *detector*, and a fixer that skips a directory
   reports "clean after one pass", a reassuring message rather than an
   absent one.
4. **ameba** — `Globs` in `.ameba.yml`.
5. **lint-set** — the fileset in `nix/lint/flake-module.nix`. Ameba
   without it is a **silent no-op**: a glob over a directory the sandbox
   was never given matches nothing and reports success.
6. **just-lint** — `just lint`'s refusal to run over untracked source.
7–8. **arch-set, arch-find** — the fileset in `nix/arch/flake-module.nix`
   *and* the `find` in `nix/arch/shape-check.sh`. A shard in one and not
   the other is silent both ways. Plus rows in the baselines under
   `nix/arch/store/`, when the shard has violations to record.
9. **gl-prim** — the roots `ui/gl-primitive-check.sh` is given: the
   shards that can put a pixel on the screen.
10. **just-spec** — `all_shards` in the `spec` recipe (shards with a
    `spec/`).
11. **spec-check** — a `<shard>-spec` check derivation (shards with a
    `spec/`).
12. **coverage** — `suites` in `nix/coverage/flake-module.nix`, which
    renders the fileset and the `measure` lines; `floors` is asserted at
    evaluation to name the same suites.
13. **docs** — `siteShards` in `nix/docs/flake-module.nix`, which renders
    the `cp` lines and the landing page. This is the *aggregate site*; a
    shard may also define its own `packages.<shard>-docs`, and `burl-otel`
    does while being absent from the site.

If anything `require`s the new shard, there are up to four more places,
and which of them apply depends on who requires it rather than on the
shard itself. A leaf shard nobody requires needs none of them:

- the requirer's `shard.yml` (a `path:` dependency);
- `backend/shards.nix` — the vendoring `root`, fileset, `mkdir` and
  `cp`, four lines that travel together;
- `ui/flake-module.nix` — the same four again for a shard `ui/` reaches
  **transitively**, which is how `burl-otel` is reached today;
- `shard.lock`, if the requirer has one.

**Prove each gate saw the shard; do not read the list back.** Plant a
violation the gate exists to catch — an unused variable for ameba, a
misindented line for the formatter — and require the gate to *name your
file*. A gate that stays green over a planted defect has not been
extended, and re-reading the configuration cannot tell you that:
`burl-otel` was added to `.ameba.yml` alone once ([ticket][t563]) and the lint
check reported 232 files inspected before and 232 after, 0 failures
both times, with a deliberate `unused = 42` sitting in the tree.

## Patches written with AI tools

burl is built with Claude, Anthropic's model. A maintainer directs Claude
Code sessions, and those sessions write the code, the tests and these
documents; the table under [Models that built burl](#models-that-built-burl)
names each model. That credit is kept here and in the README rather than
in each commit, so a commit carries no attribution trailer.

A patch written with an AI assistant is welcome, on the same terms as
any other patch.

- **A person answers for the patch.** That person has read every line,
  can explain any of it in review, and has the right to license it
  under MIT. "The model wrote that part" does not answer a review
  question.
- **The proof is the same.** The patch shows an example that failed
  first, a mutant for each fix, and the full check, as
  [How a change is proven](#how-a-change-is-proven) describes. A
  generated patch without them gets the reply a hand-written one would.
- **Claims are things that were run.** "The check passes" in a commit
  message means the check was run on that commit and its exit code
  read. A model's statement that it would pass is not a result.
- **Answer the template's questions.** Two templates ask the same three
  questions: which models and tools wrote the change, what the AI did
  and what you did, and how you verified it. An emailed patch uses
  [`docs/patch-cover-letter.txt`](docs/patch-cover-letter.txt). A GitHub
  pull request opens with the questions already in its description.
  "None" is a fine answer to the first two. Leave attribution trailers
  such as `Co-Authored-By:` out of the commit message. A patch that
  leaves the questions unanswered is still reviewed, and the review will
  ask them.
- **An agent may send the patch, when the email names its person.** If
  an agent mails the patch to the list, the email says who answers for
  it, by name and address. Review questions go to that person.

### Models that built burl

Each row is one model, with the number of burl commits that named it
and the dates of the first and last of them.

| Model | Commits naming it | First | Last |
|-------|------------------:|-------|------|
| Claude Opus 5.5 | 2,240 | 2026-10-15 | 2026-12-07 |
| Claude Opus 5 (1M context) | 886 | 2026-08-08 | 2026-09-26 |
| Claude Opus 5.5 (1M context) | 814 | 2026-09-23 | 2026-10-18 |
| Claude Sonnet 5.5 | 411 | 2026-11-08 | 2026-12-05 |
| Claude Sonnet 5 | 100 | 2026-08-08 | 2026-09-07 |
| Claude Fable 5.1 | 83 | 2026-08-30 | 2026-11-30 |
| Claude Fable 5.2 | 28 | 2026-11-20 | 2026-12-02 |
| Claude Fable 5 | 15 | 2026-08-08 | 2026-08-31 |
| Claude Opus 4.8 | 1 | 2026-09-14 | 2026-09-14 |
| Claude Opus 5.6 | -- | 2026-12-21 | -- |
| Claude Sonnet 5.6 | -- | 2026-12-23 | -- |
| Claude Mythos 5.2 | -- | 2026-12-09 | -- |
| Claude, via Claude Duet (model not recorded) | -- | 2026-12-12 | -- |

Until 2026-12-07, each commit named its model in a `Co-Authored-By:`
trailer, and the counts are those trailers, counted on that day across
every branch. Dates are author dates. 28 commits named two models
and count in both rows, so the rows add up to more than the 4,550
commits that named a model. Of all 5,285 commits, 735
named none: 361 merges and 374 commits that left the trailer out. So the
counts are a floor. A model that only reviewed a change, measured it or
ran a check made no commit, and it has a row only if it also wrote one.

Commits no longer name their model, so the counts and Last dates above
stay as they were on 2026-12-07. Each change merged since then adds a row
to [`docs/release/models.tsv`](docs/release/models.tsv) for every model
that wrote it, with the change's name and the merge date; an outside
change's rows come from its cover letter or pull request. When a model this
table does not list is first used, the maintainer adds its row, with that
date in First and "--" in Commits and Last; a contributor only names the
model in the template. `just release` refuses to tag
while that file names a model this table lacks; see
[Releases, versions and MCP servers](#releases-versions-and-mcp-servers).

## Sending a patch

A patch reaches burl as an email to the burl-devel mailing list. You need
no sourcehut account and no subscription: the list is public and accepts
mail from anyone. It accepts plain text only, which `git send-email`
produces.

Clone over https, and configure once inside the clone:

    git clone https://git.sr.ht/~ninjapanzer/burl
    cd burl
    git config sendemail.to "~ninjapanzer/burl-devel@lists.sr.ht"
    git config format.subjectPrefix "PATCH burl"

`git send-email` also needs your mail server's SMTP settings, which
[git-send-email.io](https://git-send-email.io) walks through per
provider. Then a change is:

    git checkout -b my-fix master
    # write the change and commit it; see "How a change is proven"
    git send-email master

That sends every commit on `my-fix` that `master` lacks, one email each.
The subject reads `[PATCH burl] <your commit subject>`, and the prefix is
how the list recognizes a patch.

**Say which models wrote it.** Each patch, or each series, answers the
questions in [`docs/patch-cover-letter.txt`](docs/patch-cover-letter.txt)
once. For a series, `git send-email --cover-letter --annotate master`
opens a cover letter in your editor: write the series' subject on its
`*** SUBJECT HERE ***` line, and replace `*** BLURB HERE ***` with the
file's text and your answers. For a single patch, `--annotate` alone
opens the email; write the answers under the `---` line, where they stay
out of the commit message.

**What happens next.** The patch appears in the
[list's archive](https://lists.sr.ht/~ninjapanzer/burl-devel), as a
thread and as a patchset with a status. No CI runs on it: the
repository's one build manifest is for releases and ends at once on
anything else. A maintainer applies the patch, runs the full check on a
builder that has performance budgets, and replies on the thread with
the result or with review comments.

**Sending a revision.** Reply to review comments inline, on the list.
When the patch changes, amend or rebase your commits and send them again
as version 2, threaded under the first version:

    git send-email -v2 --annotate --in-reply-to='<message-id-of-v1>' master

`-v2` makes the subject `[PATCH burl v2]`. `--annotate` opens each email
in your editor: write what changed since v1 under the `---` line, where
it is kept out of the commit message. The archive shows the message id
of each email in a thread.

Notes on form:

- One logical change per patch. A series is fine, and `git send-email`
  numbers it.
- Commit messages carry the why in prose, and the codebase's comment
  style is discursive; match it. A comment that says what the next line
  does gets dropped in review; a comment that records a constraint the
  code cannot express is the house style.
- Expect review as replies on the list. This is a small project;
  response times are human-scale.

**Pull requests on GitHub.** Email is the main way in, and pull requests
to [developmeh/burl](https://github.com/developmeh/burl) are accepted
too. GitHub fills a new pull request with a template that asks the same
questions as the cover letter. sr.ht stays the code's home and keeps the
releases, so an accepted pull request is merged there.

**Reporting a bug.** Send a plain-text email to
`~ninjapanzer/burl-devel@lists.sr.ht`, or open an issue at
<https://github.com/developmeh/burl/issues>. Say what you did, what you
expected, what happened, and the output of `burl-ui --version`. New bugs go
to the list or to GitHub, not to the sr.ht tracker. The maintainers
track work in a notebook of their own, and a bug they confirm is
recorded in that notebook.

**Tickets and trailers.** The
[tracker](https://todo.sr.ht/~ninjapanzer/burl) holds only the tickets
that were open before tracking moved, and each stays open until its work
lands. If your patch addresses one, name the ticket by its full URL in
your commit message's prose and leave the trailer out: the maintainer
writes the closing trailer when merging.

For the maintainer: sourcehut closes a ticket when a commit reaching
`master` carries a trailer like

    Fixes: https://todo.sr.ht/~ninjapanzer/burl/123

The key is `Fixes`, `Closes`, `Implements` or `References`, and all four
close the ticket. The value is the full ticket URL, because a bare
`#123` is ignored without a warning. The trailer has to sit in the
message's last paragraph, with no blank line between it and any other
trailer, and `git log -1 --format='%(trailers)'` prints what git reads as
trailers. The ticket closes when the commit is pushed, not when it is
written.

## What needs doing

The maintainers' worklist is the plans in the notebook, `burl.burl`. A
clone does not carry the notebook, so the quickest way to find work is to
ask on [burl-devel](https://lists.sr.ht/~ninjapanzer/burl-devel) and say
what you would like to work on. One area has standing room:

- **Platform reach.** macOS builds as an application bundle, opens
  attachments with `open` (`xdg-open` elsewhere), and keeps its config,
  cache and state under `~/Library` unless an `XDG_*` variable is set
  (`ui/src/burl_ui/platform.cr`, `backend/src/burl/paths.cr`). The macOS
  file-open path (`ui/src/burl_ui/mac_open.cr`) was written and
  cross-compiled on Linux. A `burl://` click has been checked on a Mac;
  Finder double-click and Dock drop have not. Windows is unexplored, and
  `HANDOFF.md` ("Platform reach") lists the measured state of macOS and
  Android.

## Licensing

burl is [MIT licensed](LICENSE). By sending a patch to the list you
agree to license your contribution under the same terms. Work
transcribed from elsewhere needs an entry in
[`THIRD-PARTY-LICENSES.md`](THIRD-PARTY-LICENSES.md) naming where the
license was read and when.

## References

Dated decisions: plantuml, 2026-09-26; burl-md, 2026-10-05, in plan 308; burl-mount, 2026-12-27, in the
burl-mount plan (3097).

Component timings under "Verifying a change": measured 2026-10-31 at
commit `2233524d`, one cold `just check <component>` each, in plan 281.

[t571]: https://todo.sr.ht/~ninjapanzer/burl/571
[t563]: https://todo.sr.ht/~ninjapanzer/burl/563
[adr-0009]: docs/adr/0009-wasm-embedded-postgres.md
[adr-0011]: docs/adr/0011-sqlite-lean-tail-polyglot.md
[adr-0015]: docs/adr/0015-mcp-server-and-two-writer-burl.md
[adr-0016]: docs/adr/0016-sync-stable-ids-and-content-blocks.md
[adr-0017]: docs/adr/0017-atomic-publication-not-an-atomic-save.md
[adr-0026]: docs/adr/0026-merkle-roots-are-named-roots-with-lifecycles.md
[adr-0027]: docs/adr/0027-the-resolver-becomes-an-editable-three-way-diff.md
[adr-0034]: docs/adr/0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md
[adr-0034-13]: docs/adr/0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md#13-a-device-sends-a-burl-back-behind-its-own-opt-in
[adr-0037]: docs/adr/0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md
[adr-0038]: docs/adr/0038-re-hydration-is-a-fetch-by-content-hash.md
[adr-0075]: docs/adr/0075-the-host-key-is-a-key-pair-vouched-for-by-homes-root.md
