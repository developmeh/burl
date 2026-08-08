# 0012. Backend/UI process boundary: one process, data layer as a library

## Status

Accepted — 2026-08-08.

## Context

[0002](0002-crystal-for-backend-and-ui.md) put `backend/` and `ui/` in the
same language but left their process relationship unsettled — its own
"Consequences" section still lists "backend web framework (Kemal vs Lucky
vs Amber vs raw `HTTP::Server`)" as unpicked, i.e. it assumed `backend/`
would be *some* kind of service with an API. `docs/adr/README.md`'s
"Decisions still unrecorded" has carried this forward through every storage
ADR since: "separate service with an API, or the data layer linked into
the UI as a Crystal library," noting each time that the storage engine's
own embeddedness weighs the answer.

That weighing is now total. [0005](0005-embedding-postgres.md) considered
an app-managed Postgres *server* — a real process, a postmaster, a Unix
socket — specifically because Postgres has no in-process mode.
[0009](0009-wasm-embedded-postgres.md) got Postgres in-process via WASM,
which made a server unnecessary but still left a WASM runtime instance to
own and a host-call boundary to cross for every query.
[0011](0011-sqlite-lean-tail-polyglot.md) removed even that: SQLite is a
linked C library. There is no postmaster, no WASM instance, no wire
protocol, no IPC of any kind between "the part that talks to storage" and
"the part that draws the UI" — both are just Crystal code in one address
space, calling a C library through cgo-style bindings
(`crystal-sqlite3`/`crystal-db`).

Under that reality, "separate service with an API" has nothing left
recommending it. A service boundary only earns its cost when something on
the other side of it needs independent lifecycle, independent scaling, a
different security principal, or a different implementation language later.
Burl is a single-user desktop app: one process, one user, one `.burl` file
open at a time, no multi-client story, no plan to ever swap the UI for a
web client that would need a real API. Splitting into two processes here
would mean inventing a wire protocol and a serialization boundary purely to
re-cross them a moment later, for a program that has no other reason to
have two processes at all.

## Decision

**Burl is one process.** The data layer — `.burl` open/create/save, the
schema, and the traversal interface [0006](0006-graph-traversal.md) calls
for (`Notes.reachable`, `Notes.backlinks`, etc.) — is a **Crystal library**,
not a service. `ui/` depends on it directly via a local `path:` shard
dependency (Crystal shards support this for monorepo-internal deps, no
registry or git remote needed) and calls it as ordinary Crystal method
calls, in the same address space, on the same thread the UI event loop runs
on (SQLite calls are synchronous and fast enough locally that this needs no
justification beyond "try it and measure" — revisit only if a real
attachment-heavy `.burl` makes a query block the frame budget).

`backend/` stops being "the service" and becomes **the data-layer library**.
Concretely:

- The reusable code — `.burl` open/create, `schema.sql` application, the
  pragma setup [0011](0011-sqlite-lean-tail-polyglot.md) requires per
  connection, and the traversal/search methods — lives in `backend/src/`
  as library modules (not tied to a `main` entrypoint).
- `backend/shard.yml` keeps a `targets:` entry producing a small binary
  (currently `src/backend.cr`'s stub) for anything that wants headless
  access without the UI — a future import/export CLI, scripting, tests run
  from the command line. That binary is a *convenience*, not the
  application's real entrypoint, and never listens on a socket.
- `ui/shard.yml` adds a `path:` dependency on `backend/`, and `ui/src/ui.cr`
  `require`s the data-layer modules directly. The packaged desktop app
  (`packages.burl-ui`, not yet defined) is the one binary end users run.
- Both `backend/`'s own binary and `ui/`'s binary link the exact same
  library code — no duplication, no drift between "what the CLI does" and
  "what the UI does" to a `.burl` file.

## Consequences

- No wire protocol, no serialization format, no versioning story between
  "backend" and "UI" — removes an entire category of bugs a service split
  would have introduced for zero benefit at this scale.
- `backend/`'s web-framework question from [0002](0002-crystal-for-backend-and-ui.md)
  is moot; delete it from that ADR's open-questions framing mentally (the
  ADR itself is left as the historical record, per convention).
- Packaging changes shape: `packages.burl-ui` needs to vendor *two* local
  shard dependencies at build time (its own, plus `backend/`'s, via the
  `path:` reference) rather than one. `pglite-embed/flake-module.nix`'s
  `fetchFromGitHub`-vendoring pattern only covers git-remote shards; a
  `path:` dependency is a plain relative copy and needs no fetching, but
  the nix derivation for `packages.burl-ui` will need `backend/`'s source
  tree in its build sandbox alongside `ui/`'s — worth getting right when
  that package is written, not before.
- If burl ever grows a second UI (a web client, a mobile companion), *that*
  is the point to revisit this ADR and reintroduce a service boundary —
  explicitly not designed for speculatively today, per the project's
  "don't build for hypothetical future requirements" default.
- Testing the data layer no longer needs a running server to talk to —
  `backend/`'s own spec suite (once it has one) exercises the library
  directly, the same way `pglite-embed/spec/` already tests its VFS/tar
  code without instantiating WASM.
