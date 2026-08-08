# 0005. Embedding Postgres: an app-managed server

## Status

Accepted — 2026-08-08. Was Proposed pending confirmation that the PGlite
fork could be demoted to research (see "Where the PGlite work fits") — since
resolved: `db/REBASE-NOTES.md` narrowed the native-mode hang to an exact
syscall and ruled out client/tooling artifacts, closing that question.
The version pin below ("stock PostgreSQL 19 server") was superseded by
[0008](0008-ship-on-postgresql-18.md).

**Superseded — 2026-08-08 by [0009](0009-wasm-embedded-postgres.md) and
[0010](0010-single-portable-file.md).** Burl embeds PGlite's WASM build
in-process and stores a database as one portable file; there is no bundled
server, no postmaster, and no Unix socket. This ADR is kept as the record of
why the server model was chosen, and it remains the fallback if 0009's
execution work fails. Its analysis of *why native PGlite was rejected* is
still correct and is exactly what 0009 routes around — a different build, not
a different conclusion about the same one.

## Context

[0004](0004-postgres-as-the-storage-engine.md) chose PostgreSQL, which has no
in-process embedded mode. The user must never see a database to install,
configure, or administer — myBase was a single file you could carry on a
flash drive, and burl is explicitly framed as its successor. So burl has to
own a Postgres instance completely: create it, start it, stop it, upgrade it,
and never leak its existence into the UI.

Three ways to do that were considered.

**PGlite** — Postgres compiled to WASM, genuinely in-process, ~3 MB,
single-connection. The closest thing to embedded Postgres that exists. Its
Postgres fork was rebased onto 19 Beta 2 this session and the rebase turned
out to be mechanical (7 conflicts, 6 of them cosmetic — see
[`db/REBASE-NOTES.md`](../../db/REBASE-NOTES.md)). A native, non-WASM build
of the full patchset was also attempted: it compiles, links, `initdb`s, and
boots, but **client connections hang**, because PGlite's `PostgresMain` is a
re-entrant loop meant to be driven message-by-message from JavaScript and
never completes a wire-protocol handshake.

**Bundled stock server** — ship ordinary PostgreSQL 19 binaries, run a
private postmaster on a Unix socket in the application's own data directory.
Roughly 40–60 MB of binaries per platform. This is what zonky's
embedded-postgres (Java), pg-embed (Rust), and similar libraries do.

**Require a system Postgres** — the user installs and runs their own.

## Decision

Bundle a stock PostgreSQL server and manage its lifecycle from burl. (Which
major version: see [0008](0008-ship-on-postgresql-18.md) — 18, not 19.)

Requiring a system Postgres is rejected outright: it contradicts the entire
premise of a portable personal knowledge base.

PGlite is rejected *for this target*. It is the right answer for a browser
build and the wrong one for a native desktop app: it is single-connection, it
lags major Postgres releases, and — as measured — its main-loop rewrite
cannot serve a normal client without a driver that does not yet exist. Using
it natively would mean writing and maintaining that driver, which is strictly
more work than starting a normal postmaster.

The shape of the implementation:

- Binaries and a data directory live under the application directory, so the
  whole installation stays relocatable.
- On first launch burl runs `initdb` into that data directory; on subsequent
  launches it starts the existing cluster.
- The postmaster listens on a **Unix socket inside the data directory only**,
  never on TCP. No port to collide with, no network exposure, no
  authentication problem to get wrong.
- The backend connects with [`crystal-pg`](https://github.com/will/crystal-pg)
  over that socket. `crystal-pg` speaks the wire protocol, so it does not care
  that the server is app-managed.
- Burl stops the postmaster on clean exit, and on startup detects an unclean
  previous shutdown (stale postmaster.pid, or a running process from a crashed
  session) and recovers rather than refusing to start. Postgres's own crash
  recovery does the real work here; burl's job is not to panic.

## Where the PGlite work fits

`db/` keeps the rebased patchset, the notes, and `setup.sh` as **research and
an option, not the shipping path**. Its value now is threefold: it proved the
PG19 rebase is cheap to maintain, it produced the SQL/PGQ findings that shape
[0006](0006-graph-traversal.md), and it keeps a browser/WASM target open if
burl ever wants one.

This is the part to confirm: it demotes the most heavily researched artifact
in the repo to optional. The alternative reading — that burl should ship
PGlite and burl becomes the driver PGlite is missing — is defensible if a
browser build is a near-term goal. It is not currently on the roadmap, which
is why the recommendation is to keep it as an option.

## Consequences

- **Install size grows by 40–60 MB per platform.** Acceptable for a desktop
  app; worth stating because it was not a cost SQLite would have imposed.
- **Packaging becomes the hard part of shipping.** Moot for the version
  actually shipping ([0008](0008-ship-on-postgresql-18.md): 18 is in
  nixpkgs already), but each target platform still needs its own binaries.
- **Process lifecycle is now application logic**, with real failure modes:
  a crash leaving a running postmaster, a data directory on a filesystem that
  does not support the required locking, a version mismatch between bundled
  binaries and an existing data directory after an upgrade. Each needs
  handling; none is exotic.
- **Major-version upgrades need a migration path** (`pg_dump`/restore or
  `pg_upgrade`) that burl performs invisibly. This is the sharpest edge of the
  whole decision and should be designed before 1.0, not after.
- The `.nyf` analogue — one portable file — is **not** what this produces. A
  Postgres data directory is a directory. If single-file portability turns out
  to matter as much as it did for myBase, that argues for revisiting SQLite
  in [0004](0004-postgres-as-the-storage-engine.md), or for an
  export/import-to-single-file feature layered on top.
