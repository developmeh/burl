# burl

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html) — a
tree/outline-structured personal knowledge base with rich resources (images,
RTF, arbitrary files) attached to nodes, portable storage, and export of the
tree to formatted PDF/HTML. The goal this time is to get the DB design right.

Monorepo, one nix flake, four components:

| Path | What it is | Stack |
|------|-----------|-------|
| [`db/`](db/README.md) | PostgreSQL 19 / SQL-PGQ / native-`libpglite` research — demoted, not the shipping path | C (Postgres fork) |
| `backend/` | Service/library talking to SQLite | Crystal |
| `ui/` | Native desktop UI | Crystal + [raylib](https://www.raylib.com/) |
| `pglite-embed/` | Research: genuinely embedded Postgres via PGlite's WASM build — proved out, then superseded on performance | Crystal + [wasmer](https://wasmer.io/) |

`backend/` and `ui/` are currently stubs — see [`HANDOFF.md`](HANDOFF.md) for
where things stand and what's next. Burl's storage engine is **SQLite**,
embedded in-process via `crystal-sqlite3`, with a `.burl` file being a
SQLite database with a derived ZIP "lean tail" appended
([0011](docs/adr/0011-sqlite-lean-tail-polyglot.md)). That decision came
after `pglite-embed/` finished proving out genuinely in-process WASM-hosted
Postgres ([0009](docs/adr/0009-wasm-embedded-postgres.md)) and then hit a
structural performance wall in the wasmer host-call boundary — real,
valuable research, kept in the tree, just not the shipping path. `db/` is a
separate, further-along Postgres research track — a verified rebase of
PGlite's Postgres fork onto 19, its SQL/PGQ findings, and a native-
`libpglite` investigation — kept around as an option, not wired into the
shipping build.

## Where work is tracked

Open work — features, bugs, follow-ups — lives on the sr.ht todo tracker at
[todo.sr.ht/~ninjapanzer/burl](https://todo.sr.ht/~ninjapanzer/burl), driven
with the [`hut`](https://sr.ht/~emersion/hut/) CLI:

    hut todo ticket list -t burl              # what's open
    hut todo ticket show -t burl 3            # one ticket
    hut todo ticket create -t burl            # stdin: subject line, then Markdown body
    hut todo ticket update-status -t burl 3   # resolve / reopen

The split between the three docs, so nothing gets recorded twice:

| Where | What belongs there |
|-------|--------------------|
| the tracker | what is *left to do*, one ticket per landable unit |
| [`HANDOFF.md`](HANDOFF.md) | what *happened* and why — the state of the build, verified facts, gotchas |
| [`docs/adr/`](docs/adr/) | decisions with consequences future work has to live with |

Work that is deliberately out of scope stays in `HANDOFF.md` rather than
becoming a ticket — an open ticket claims something is pending. Close
tickets as part of the commit that lands them, and reference the ticket
number in the commit message.

## Why decisions were made the way they were

[`docs/adr/`](docs/adr/) holds the architecture decision records — the
monorepo/flake-parts layout, why both backend and UI ended up in Crystal, why
the UI is raylib rather than web-based or Rust-native, the Postgres →
WASM-embedded-Postgres → SQLite storage-engine journey (start at
[0011](docs/adr/0011-sqlite-lean-tail-polyglot.md), the current answer, and
follow its "supersedes" links backward for the full argument), and why graph
traversal uses recursive CTEs instead of SQL/PGQ or a graph-native engine.

[`docs/design/`](docs/design/) holds longer design documents that elaborate on
those decisions — [the UI overview](docs/design/0001-ui-overview.md), which
documents the original myBase interface and translates it into what burl
should build, [UI patterns](docs/design/0003-ui-patterns.md), grounding that
in IA/interaction-design literature with a companion
[HTML mockup](docs/design/mockups.html) drawn only in what raygui can
actually render, and [the schema](docs/design/0002-schema.md).

## Installing

The version lives in one place — the root [`VERSION`](VERSION) file, read
by `flake.nix` and threaded into every derivation, and baked into the
binary at compile time, so `burl-ui --version` reports the derivation that
produced it. Releases are tagged `vX.Y.Z` against the commit carrying that
`VERSION`.

    nix run git+https://git.sr.ht/~ninjapanzer/burl                  # try it
    nix profile install git+https://git.sr.ht/~ninjapanzer/burl      # install it

Pin a release rather than tracking `master` with
`?ref=refs/tags/v1.1.0`. **The full `refs/tags/` path is required** —
nix's git fetcher prepends `refs/heads/` to any `ref` that doesn't
already start with `refs/`, so the shorter `?ref=v1.1.0` fails with
`couldn't find remote ref refs/heads/v1.1.0`, having looked for a branch
by that name.

For home-manager, add the flake as an input and take `packages.default`
(it is `burl-ui`, and carries `meta.mainProgram`, so `lib.getExe` works):

    # flake.nix
    inputs.burl.url = "git+https://git.sr.ht/~ninjapanzer/burl?ref=refs/tags/v1.1.0";
    inputs.burl.inputs.nixpkgs.follows = "nixpkgs";

    # home.nix — `burl` passed through as a specialArg / module argument
    home.packages = [ burl.packages.${pkgs.system}.default ];

Linux only for now: `meta.platforms` is `linux` because the GL vendor-path
wrapper (ADR-0013) is Linux-only and nobody has built this on
aarch64-darwin. The build is expected to work there — expected, not
verified, which is why `meta` doesn't claim it.

## Quick start

    nix develop                 # everything: db build deps + crystal + shards + raylib + wasmer
    nix develop .#db            # just the PG19/PGlite build toolchain
    nix develop .#backend       # just crystal + shards + postgresql
    nix develop .#ui            # crystal + shards + raylib, linker pointed at nixpkgs raylib
    nix develop .#pglite-embed  # crystal + shards + wasmer + wabt

    nix build .#burl-backend         # builds the (currently stub) backend binary
    nix run .#pglite-embed-spike     # instantiates the real pglite.wasm — see ADR-0009

    cd db && ./setup.sh --demo   # PG19 + SQL/PGQ demo — see db/README.md
