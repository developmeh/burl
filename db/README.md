# PGlite on PostgreSQL 19

Rebases [PGlite](https://github.com/electric-sql/pglite)'s Postgres fork from
**18.3** onto **PostgreSQL 19 Beta 2**, and demonstrates what SQL/PGQ (property
graph queries) can and cannot do in the 19 release.

Verified in a clean container: the patch applies to a stock `REL_19_BETA2`
checkout with zero conflicts, the tree builds, and the resulting server reports

    PostgreSQL 19beta2 (PGlite ) on x86_64-pc-linux-gnu

## Quick start

    chmod +x setup.sh
    ./setup.sh --demo       # fetch PG19 beta2 via nix, patch, build, and run the demo
    ./setup.sh --native     # build the full PGlite patchset instead
    ./setup.sh --help

The script is idempotent — re-running will not re-fetch or re-apply. Everything
lives under `build/`; nothing touches your system directories.

PostgreSQL itself is fetched via `nix build .#pg19-src`
([`flake-module.nix`](flake-module.nix)), pinned to the exact commit
`REL_19_BETA2` resolves to rather than the movable tag — see
[`docs/adr/0007`](../docs/adr/0007-pin-pg19-source-via-nix.md).

### Two build modes

`server` (the default) applies the whole patchset and then takes upstream's
`postgres.c` and `backend_startup.c` back. You get a **fully working PG19
server** with every other part of PGlite's patchset in place — this is the one
to use for exploring SQL/PGQ.

`--native` keeps PGlite's rewritten main loop, builds with `-D__PGLITE__`, and
links the `pglitec.c` glue layer into the backend. **This builds, installs,
initdbs, and boots** — the postmaster starts and listens on its socket. But
client connections hang: PGlite's `PostgresMain` is a re-entrant loop meant to
be driven message-by-message from JS, and it never completes a normal
wire-protocol handshake. That is the expected result, and it is exactly the gap
a real `libpglite` has to close.

Requires: `nix`, `git`, `gcc`, `make`, `bison`, `flex`, `perl`, and ~2 GB of disk.
On Debian/Ubuntu:

    sudo apt install build-essential bison flex libreadline-dev zlib1g-dev libicu-dev pkg-config

## What's here

| Path | What it is |
|------|-----------|
| `pglite-on-pg19.patch` | The full merged patchset, applies to stock `REL_19_BETA2` |
| `REBASE-NOTES.md` | Every conflict, what caused it, and two bugs found in PGlite |
| `sql/kb_demo.sql` | myBase-style notes/links schema + SQL/PGQ traversal queries |
| `sql/kb_supported.sql` | Side-by-side of which graph patterns work in PG19 and which error |
| `setup.sh` | Clone → patch → build → initdb → demo |

## The headline finding

**SQL/PGQ in PostgreSQL 19 does not support variable-length paths.** No
quantifier form works, though they fail in two different places:

    -- parses, then fails at analysis:
    ERROR:  element pattern quantifier is not supported     -- {1,2} and {3}

    -- not accepted by the grammar at all:
    ERROR:  syntax error at or near "+"                     -- ->+ and ->*

The first is a hard `ereport` in `src/backend/parser/parse_graphtable.c:243`,
and Postgres's own regression tests assert that error — so it is deliberately
unimplemented in this release rather than a beta gap. Also unsupported:
multiple path patterns in one `GRAPH_TABLE`, adjacent vertex patterns, and
non-local element variable references.

What *does* work: single-hop patterns, explicitly chained fixed-length paths
(`(a)->(m)->(b)`), any-direction edges, typed edges via edge properties, and
mixing `GRAPH_TABLE` with ordinary SQL (joins, FTS, aggregates).

Practical consequence for a knowledge-base app: "everything within N hops of
this note" still needs a recursive CTE in PG19, exactly as it did in PG18.
`sql/kb_supported.sql` shows both spellings against the same data.

## The rebase itself

PGlite is already on Postgres 18.3, so this is a one-major-version jump, and
the patch against Postgres proper is only 27 files / ~1,200 lines. The rebase
produced 7 conflicts; six were mechanical (`SIG_IGN` → `PG_SIG_IGN`,
`/* FALLTHROUGH */` → `pg_fallthrough;`, a missing `endif` where upstream kept
the AIX branch, and one 297-line conflict whose only real content was a comment
typo fix). The single genuine API change is `ProcessStartupPacket()` dropping
its `ssl_done` / `gss_done` parameters.

Full detail, including two bugs worth reporting upstream to PGlite, is in
`REBASE-NOTES.md`.

## On the native libpglite question

PGlite's fork drives its WASM port two ways: `#ifdef __PGLITE__` blocks in ten
core files, and a wall of `-D` libc overrides in `build-pglite.sh`
(`system` → `pgl_system`, `poll` → `pgl_poll`, `shmget` → `pgl_shmget`,
`longjmp` → `pgl_longjmp`, and so on) implemented in `pglite/src/pglitec/pglitec.c`.

`--native` applies the first without the second: real libc, real syscalls, but
PGlite's re-entrant main loop and glue symbols linked in. It compiles and boots,
which is the interesting half of the answer — the main-loop rewrite is not
inherently WASM-bound. What is missing is a driver: something to call
`PostgresMainLoopOnce()` and feed it protocol messages the way the JS side does.
That, plus deciding which of the libc overrides a native build should keep, is
the actual shape of the `libpglite` work.

Two portability nits found on the way: `pglitec.c` uses `bool` without including
`stdbool.h` (it relies on the Emscripten toolchain's implicit includes, so the
native build needs `-include stdbool.h`), and PGlite's `postgres.c` has no
non-`__PGLITE__` path at all, so the fork cannot build a stock server.

## What this is not

This does not produce a WASM build — that needs `emsdk`, PGlite's Docker
builder, and the binary ICU assets under `pglite/static/` which are excluded
from the patch to keep it readable. The native builds here are what validate
the rebase; WASM is the next step.
