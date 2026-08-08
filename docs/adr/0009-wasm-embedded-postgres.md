# 0009. WASM-hosted PGlite for genuinely embedded Postgres

## Status

Accepted — 2026-08-08. Superseded [0005](0005-embedding-postgres.md)
(app-managed server) and [0008](0008-ship-on-postgresql-18.md) (ship on
PG18), and superseded [0004](0004-postgres-as-the-storage-engine.md)'s
framing that Postgres "cannot be embedded in-process." Storage of the
resulting database as one portable file was [0010](0010-single-portable-file.md).

**Superseded — 2026-08-08 (end of session) by
[0011](0011-sqlite-lean-tail-polyglot.md).** Accepted on the strength of
what it made possible, explicitly not yet on what had been proven — see
below. Execution work continued the same day (this ADR's own
[Progress](#progress) log) and finished proving the unproven part in both
directions: B4a (the dynamic linker) got done, and the thing it unblocked
was a genuine, structural performance wall in the wasmer host-call boundary
(`initdb`'s setup SQL ran 10+ minutes instead of seconds, confirmed not to
be a Crystal-codegen artifact by an `-O2` build). That result, not a change
of mind, is what moved burl to SQLite. This ADR is kept as the record of
what got built and what was actually verified before the wall was found —
the dynamic linker, the leak fixes, and the memory-layout work are real and
outlive this decision even though the decision itself didn't stand.

Accepted on the strength of what it makes possible — genuinely in-process
Postgres and therefore a single portable file, which is the myBase property
burl exists to reproduce — **not** on the strength of what has been proven.
Be clear-eyed about that: at acceptance, only instantiation was verified.
Execution had never been attempted, the relocation globals were wrong, ~60
syscalls were zero-returning stubs, and the 56 `invoke_*` trampolines were
unwritten. This is simultaneously the critical path and the highest-risk item
in the project.

See **[Progress](#progress)** at the bottom for what has since been verified;
that section is the current state, and where it disagrees with the text above
it wins.

[0005](0005-embedding-postgres.md) is kept as the documented fallback. If the
execution work in "next steps" stalls, reinstating the server model is a
known-good retreat that costs the single-file property and nothing else.
(As it turned out, the retreat 0011 actually took was to SQLite, not back to
0005 — 0005 is retained only as a historical record of the server-model
option, not as a live fallback.)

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

- Compute and set real relocation globals (**done — see Progress**; note the
  guess recorded here originally, `__memory_base = 0`, was wrong).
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

## Progress

### 2026-08-08 — memory layout is real, and the module's own C code runs

`nix run .#pglite-embed-spike` now instantiates *and* completes Emscripten's
startup sequence up to (not including) `main`, checking itself as it goes and
exiting non-zero if any check fails.

The four relocation globals hold real values. `pglite-embed/src/dylink.cr`
parses the `dylink.0` section rather than hard-coding anything derivable from
it — `mem_size = 2984084`, `mem_p2align = 12`, `table_size = 7366` — and
derives the layout from that:

| Global | Value | Where it comes from |
|--------|-------|---------------------|
| `env.__memory_base` | 1024 | Emscripten's `GLOBAL_BASE`. **Not 0**, as this ADR originally guessed. |
| `env.__table_base` | 1 | Slot 0 stays null so a call through a null function pointer traps. |
| `env.__stack_pointer` | 11373728 | `align16(memory_base + mem_size) + STACK_SIZE`; the stack grows *down* from here. |
| `GOT.mem.__heap_base` | 11373728 | Same address — the heap starts where the stack tops out. |

Only `STACK_SIZE` (8 MiB — Emscripten's default is 64 KiB, nowhere near
enough for Postgres) is not recoverable from the module, so it is taken from
PGlite's own loader, and the derived total is asserted against that loader's
constant at startup. A `pglite.wasm` bump that moves the static data then
fails loudly instead of quietly putting the stack on top of the heap.

Two things this turned up that the import list alone did not say:

- **The indirect function table must be 7367 entries, not the 7366 the module
  declares.** Its Elem segment is emitted at `__table_base`, so it needs
  `table_base + table_size` slots. Allocating the declared size traps at
  instantiation. It did *not* trap while `__table_base` was stubbed at zero —
  a wrong relocation global papering over a wrong table size.
- **`dist/index.js`, ElectricSQL's Emscripten loader, is the missing
  documentation.** It has the values above, the startup call order, and a JS
  implementation of every one of the ~60 syscalls. Pinned by content hash as
  `packages.pglite-js`; read it before guessing at syscall semantics.

Verified, not assumed — each of these is a check the spike makes on every run:

- Static data lands at `__memory_base`: the bytes below 1024 are still zero
  and the region above is not.
- Postgres' own exported globals (`TopMemoryContext` and friends), which the
  module's Start section computes as `__memory_base + constant`, all resolve
  inside the static data region.
- `__wasm_apply_data_relocs()` runs — the whole relocation table applied.
- `__wasm_call_ctors()` runs — **the module's C constructors execute**, which
  is the first real C code to run in this host and the first thing that would
  fail on a wrong `__stack_pointer` (its first instruction subtracts 16 from
  it; the old zero stub would wrap to `0xfffffff0`).
- `__stack_pointer` comes back exactly where it started, so nothing was left
  on the stack.

Startup touched only two stubbed imports, `environ_sizes_get` and
`environ_get`. The spike prints that call log every run; it is the work list
for the syscall tranche, and it grows as each implemented syscall lets
startup reach further. Next is `__main_argc_argv` (`initdb`), which needs a
real filesystem behind the file syscalls — which is also the `.burl` file
format ([0010](0010-single-portable-file.md)).

**Consequence for the schema, settled the same day:** contrib is out of
reach. PGlite's base image ships one extension, plpgsql; everything else,
`lo` included, is a separate bundle whose `.so` is a WASM *side module*.
Loading one means implementing Emscripten's dynamic linker, which this ADR
scoped out on the premise of "a single main module never loading a side
module". Core large objects are unaffected. `backend/db/schema.sql` no longer
uses `CREATE EXTENSION`; see [design 0002](../design/0002-schema.md).

### 2026-08-08 (later) — Postgres runs; a core premise of this ADR is wrong

`nix run .#pglite-embed-spike` now drives real Postgres. In order, all of it
reproducible and all of it verified by running rather than by reading:

- `initdb.wasm` — a *separate* module, not `main()` in `pglite.wasm` — starts
  and runs its `main`.
- It asks for `postgres -V`, and gets an answer.
- `postgres --check` runs twice and **succeeds**, having read
  `postgresql.conf`, sized shared buffers, and logged like Postgres.
- **`postgres --boot` succeeds** — the catalog bootstrap, 973 KB of BKI fed
  through a file the two modules share.
- `postgres --single` starts on `template1` and runs the setup SQL, until it
  stops at the point described below.

That is Postgres executing in-process, in a Crystal program, on a filesystem
Crystal owns.

**What is now known to be wrong.** This ADR argued that `dylink.0` "sounds
like it demands a real dynamic linker; in practice, for a single main module
never loading a side module, it only means providing a handful of
relocation-base globals, not implementing one." The premise does not hold:

```
FATAL: could not load library "/pglite/lib/postgresql/dict_snowball.so"
STATEMENT: CREATE FUNCTION dsnowball_init(INTERNAL) ...
```

`dict_snowball` is part of the standard catalog — `snowball_create.sql` runs
during every `initdb`, not as an optional extra — and PGlite ships it as a
WASM **side module**. So a dynamic linker is not an optional extra needed
only by pgvector; it is on the path to a database existing at all.

This is the same wall the schema hit from the other side: contrib is
side-module-shaped too, which is why `backend/db/schema.sql` no longer uses
`CREATE EXTENSION` (see [design 0002](../design/0002-schema.md)). One
mechanism, two symptoms.

It is a bounded piece of work rather than a new unknown — parse the side
module's own `dylink.0`, place it in spare memory and table space, resolve
its `GOT.mem`/`GOT.func` imports against the main module's exports, run its
relocations — and Emscripten's `library_dylink.js` in the pinned
`packages.pglite-js` is a working implementation to read. But it is
*required*, and this ADR said it would not be. Anyone re-costing 0009 against
[0005](0005-embedding-postgres.md)'s server model should re-cost it with a
dynamic linker included.

**Other things worth knowing before touching this code:**

- **Emscripten's musl uses WASI errno numbering, not Linux's.** `ENOENT` is
  44; 2 is `EACCES`. Returning Linux numbers would make every missing file
  report "permission denied". Taken from `ERRNO_CODES` in the pinned
  `dist/index.js`.
- **wasmer cannot put a host function in a table**: "dynamic functions cannot
  be used in tables or as funcrefs". Every host function its C API can build
  is dynamic, and `pgl_set_popen_fn` takes a table index. Worked around by
  emitting a tiny WASM module whose exports forward to host imports
  (`src/trampoline.cr`) — the export is a static WASM function, which is
  allowed.
- **`invoke_*` is not optional and stubbing it is silent.** Postgres'
  `PG_TRY`/`PG_CATCH` is setjmp/longjmp, which Emscripten compiles into these
  trampolines. A stub returns zero *without making the call*, which presents
  as a command that produced no output rather than as an error. Implemented
  now — an indirect call through the table, with the stack pointer restored
  and `setThrew` called if it unwinds.
- **Two lifetime traps in wasmer-crystal, both of which surface far from
  their cause.** Host `Function` objects must be held for the instance's
  lifetime (wasmer keeps only raw pointers; a collected one gives "Host
  function '32767' does not exist" at an unrelated later call). Functions
  fetched from `instance.exports` must be memoised, because the wrapper's
  finalizer deletes a pointer the instance owns ("free(): double free
  detected in tcache 2").
- **The two modules share one filesystem *and* one descriptor table**, which
  is what makes the initdb↔postgres handoff work at all — and also means
  `postgres` closing its stdio on `exit` invalidates it for the next run. The
  redirection has to be redone per run, not once.
- **`postgres` shells out too**, not just `initdb`: `pg_import_system_collations`
  runs `locale -a`. PGlite ships the answer as `/pglite/locale-a`, so `popen`
  hands back a handle onto that file.

### 2026-08-08 (end of session) — a side-module loader exists

`pglite-embed/src/side_module.cr` implements Emscripten's `dlopen` for WASM
side modules, and **`dict_snowball.so` loads**: 268,708 bytes of static data
allocated out of the main module's own `malloc`, 159 slots grown onto the
shared table, `env.*` resolved against the main module's exports,
`GOT.mem.CurrentMemoryContext` to the address of an exported global, and
`GOT.func.str_tolower` to a table slot the loader puts that function in.

So the gap this ADR left is no longer an unknown quantity — it is written,
and it works against a real module. It is still work this ADR costed at zero.

`initdb` does not complete yet. The next module it loads, `plpgsql.so`, wants
`env.invoke_vi`, and the main module *imports* the `invoke_*` trampolines
rather than exporting them, so resolving against its exports finds nothing.
The fix is a resolution order, not new machinery: main-module export, then
burl's own `invoke_*` implementation, then the syscall handlers, then fail.

**Cost note for anyone re-weighing this against
[0005](0005-embedding-postgres.md).** The runtime holds ~320 MiB before
wasmer's compiled code: 128 MiB of linear memory for `pglite.wasm`, 64 MiB
for `initdb.wasm`, and a full 128 MiB snapshot of the former, because
Postgres' process-global state does not reset between the `postgres` runs
`initdb` drives. That is on the same axis as
[0010](0010-single-portable-file.md)'s already-open questions about
attachment size and save/load cost, and it should be counted there rather
than discovered later.
