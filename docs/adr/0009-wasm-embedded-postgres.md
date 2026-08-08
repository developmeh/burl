# 0009. WASM-hosted PGlite for genuinely embedded Postgres

## Status

**Accepted** — 2026-08-08. Supersedes [0005](0005-embedding-postgres.md)
(app-managed server) and [0008](0008-ship-on-postgresql-18.md) (ship on
PG18), and supersedes [0004](0004-postgres-as-the-storage-engine.md)'s
framing that Postgres "cannot be embedded in-process." Storage of the
resulting database as one portable file is [0010](0010-single-portable-file.md).

Accepted on the strength of what it makes possible — genuinely in-process
Postgres and therefore a single portable file, which is the myBase property
burl exists to reproduce — **not** on the strength of what has been proven.
Be clear-eyed about that: only instantiation is verified. Execution has never
been attempted, the relocation globals are wrong, ~60 syscalls are
zero-returning stubs, and the 56 `invoke_*` trampolines are unwritten. This
is now simultaneously the critical path and the highest-risk item in the
project.

[0005](0005-embedding-postgres.md) is kept as the documented fallback. If the
execution work in "next steps" stalls, reinstating the server model is a
known-good retreat that costs the single-file property and nothing else.

## Context

ADR-0005 chose an app-managed *server* (bundle stock Postgres, run a private
postmaster) over embedding, specifically rejecting PGlite for the native
desktop target: its native (non-WASM) build hangs on real client
connections, root-caused this session to an unfixed epoll-wakeup bug
(`db/REBASE-NOTES.md`). That reasoning holds for a *native* PGlite build.

Revisited because "genuinely embedded, in-process, no separate server" was
worth one more real look before accepting the server model — specifically:
what if, instead of trying to make a *native* (non-WASM) PGlite build work
(the thing that hangs), the actual working artifact — ElectricSQL's real,
shipped **WASM** build, the one millions of people already run — is hosted
directly, via a WASM runtime embedded in the Crystal process? That sidesteps
the epoll bug entirely: it's a different I/O model (function calls into a
WASM module, not real sockets) on a build that isn't the one we found broken.

Two other options were named and set aside before landing here:

- **SQLite** — genuinely embedded, zero engineering risk, mature Crystal
  bindings. Rejected because Postgres-specific features were the explicit
  ask, not "embedded, whatever engine."
- **`haileys/pglite`** (a second, unrelated project also named pglite) — a
  Rust rewrite patching Postgres to use thread-local storage instead of
  process-global state, for genuine multi-connection in-process embedding.
  Architecturally the most elegant answer, but 4 stars, 39 commits, no
  documented bindings — evaluating it would have been its own multi-day
  spike with an unknown payoff. Not pursued this session.

## What was actually verified

Two things needed de-risking before this was worth committing to: does
`wasmer-crystal` (the only Crystal↔WASM binding found) actually work in
this nix environment, and does ElectricSQL's real `pglite.wasm` artifact
even instantiate outside its own JS runtime?

**wasmer-crystal**, spiked from scratch: nixpkgs' `wasmer` (7.2.1) linked
successfully via the shard's `wasmer config --libs`/`--libdir` mechanism,
despite the shard targeting wasmer ~2.x — that CLI interface turned out
stable across the version gap. Verified both directions of the WASM↔host
boundary: a host-defined Crystal function called from inside a WASM module
(the shape `pgl_read`/`pgl_write` need), and a WASM export called from
Crystal.

**`pglite.wasm` itself**, fetched as the real 10.1 MB artifact ElectricSQL
publishes on npm (`@electric-sql/pglite@0.5.4/dist/pglite.wasm`) — no
`emsdk` build step, pinned by content hash via `pkgs.fetchurl`
(`pglite-embed/flake-module.nix`). Its import section was dumped with
`wasm-objdump` before writing any code, not assumed:

- A `dylink.0` custom section — Emscripten's marker for a dynamically-linked
  main module (`-sMAIN_MODULE`), consistent with PGlite shipping loadable
  extensions (pgvector etc.) as separate WASM side modules. Sounds like it
  demands a real dynamic linker; in practice, for a single main module never
  loading a side module, it only means providing a handful of relocation-base
  globals (`__memory_base`, `__table_base`, `__stack_pointer`,
  `GOT.mem.__heap_base`), not implementing one.
- 135 total imports: 56 `invoke_*` exception-trampolines (mechanical,
  identical shape per type signature — generatable, not hand-written), 13
  standard `wasi_snapshot_preview1.*` calls, ~60 real syscalls (file I/O,
  sockets, time, memory). The syscalls matter less than they sound: hosted
  natively on Linux rather than in a browser, most are direct passthroughs
  to real syscalls, not the filesystem/network emulation Emscripten's
  browser-JS runtime has to build from nothing.
- Exports confirmed present and callable by name for every function
  `README-PGLITE-DEV.md` (read into `db/pglite-on-pg19.patch` earlier this
  session) documents as the JS driver's actual protocol:
  `pgl_startPGlite`, `PostgresMainLoopOnce`, `pgl_set_rw_cbs`, plus
  `__main_argc_argv` (Emscripten's `main()` entry, for `initdb`-style
  invocation). The driving sequence is not a mystery to reverse-engineer —
  it's already fully documented from the source we already have.

**Instantiation, proven, not assumed**: `wasm_instance_new` only checks
that every import exists with a matching *type* — it never calls anything.
So all 135 imports were auto-generated as type-correct stubs (zero-valued
globals, a host-allocated `Memory`/`Table` sized directly from the module's
own declared import types, no-op functions) by enumerating `mod.imports`
programmatically rather than hand-transcribing 135 signatures. Result:
`pglite-embed/src/pglite_embed.cr` genuinely instantiates the real, pinned
`pglite.wasm` — reproducibly, via `nix build .#pglite-embed-spike`, not a
one-off local run.

## What this does not prove

Instantiation succeeding says the WASM module, wasmer-crystal, and the nix
packaging are all sound. It says nothing about whether execution would
work: the relocation globals are stubbed at zero (wrong — `__heap_base` and
`__stack_pointer` need real values derived from the module's own declared
sizes, or the first real memory access likely corrupts something), and the
~60 syscalls are stubs that return zero, not real implementations. Calling
`pgl_startPGlite` or `PostgresMainLoopOnce` against the current stub
environment was deliberately not attempted — wrong stack/heap pointers
make that a guess at what breaks, not a test.

## Consequences / next steps if continued

- Compute and set real relocation globals: `__memory_base = 0`,
  `__table_base = 1`, `GOT.mem.__heap_base` from the `dylink.0` section's
  declared `mem_size`/`mem_p2align`, `__stack_pointer` from Emscripten's own
  stack-placement convention (needs confirming against the real value, not
  guessed).
- Implement the real syscalls behind the ~60 stubs — mostly direct
  forwards to Linux syscalls per the "hosted natively, not in a browser"
  point above, plus `mmap_js`/`munmap_js` mapped onto WASM linear memory
  growth rather than real `mmap`.
- Generate the 56 `invoke_*` trampolines properly (indirect call through
  the WASM table at a given index, per Emscripten's own JS implementation
  of the same functions) rather than stubbing them — needed the moment any
  code path actually uses one.
- Then: call `pgl_set_rw_cbs` to register Crystal callbacks, drive
  `pgl_startPGlite` + `PostgresMainLoopOnce` per `README-PGLITE-DEV.md`'s
  documented sequence, and see how far a real `initdb` gets.
- If this proves out, it would supersede ADR-0005/0008's server model
  and change ADR-0004's "cannot be embedded in-process" framing — but that
  rewrite happens if and when execution, not just instantiation, works.
