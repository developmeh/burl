# PGlite → PostgreSQL 19 Beta 2: rebase result

Run against `electric-sql/postgres-pglite` @ `REL_18_3-pglite` (7b4ee50860)
onto upstream `REL_19_BETA2` (7873db5369).

## Result: the rebase is mechanical. 7 conflicts, none semantic except one.

PGlite is already on **Postgres 18.3**, so this is a one-major-version jump.
The patch against Postgres itself is only **27 files / ~1,200 lines**; the rest
of the fork is an additive `pglite/` directory and build scripts that cannot
conflict.

| # | File | What upstream actually changed |
|---|------|--------------------------------|
| 1 | `src/backend/tcop/backend_startup.c` | `ProcessStartupPacket()` lost its `ssl_done` / `gss_done` parameters — **the only real API change** |
| 2 | `src/backend/tcop/backend_startup.c` | same function, definition site |
| 3 | `src/backend/Makefile` | upstream kept `ifneq ($(PORTNAME), aix)`, PGlite had dropped it — one missing `endif` |
| 4 | `src/backend/tcop/postgres.c` | `SIG_IGN` → `PG_SIG_IGN` (new cast macro in `port.h`) |
| 5 | `src/backend/tcop/postgres.c` | `SIG_DFL` → `PG_SIG_DFL` |
| 6 | `src/backend/tcop/postgres.c` | **a comment typo fix** ("for ever single" → "for every single"). Presented as a 297-line conflict; 100% spurious |
| 7 | `src/backend/tcop/postgres.c` | `/* FALLTHROUGH */` → `pg_fallthrough;` |

`src/backend/storage/file/fd.c`, `src/bin/pg_dump/*`, `src/interfaces/libpq/fe-exec.c`,
`miscinit.c`, `postinit.c`, `xlog.c`, `checkpointer.c`, `guc.c` and all the new
Emscripten port files (`src/template/emscripten`, `src/makefiles/Makefile.emscripten`,
`src/include/port/emscripten.h`) applied **cleanly**.

## Verification

`src/backend/tcop/postgres.c` — the file carrying PGlite's entire re-entrant
main-loop rewrite (`pgl_startPGlite`, `PostgresMainLoopOnce`,
`PostgresMainLongJmp`, `initDummyPort`, `pgl_pq_flush`, `pgl_sendConnData`) —
**compiles clean against PG19 headers** with `-D__PGLITE__`: 0 errors, 1 warning.

A full PG19 beta2 build from the merged tree runs, and reports:

    PostgreSQL 19beta2 (PGlite ) on x86_64-pc-linux-gnu

…the "(PGlite )" coming from PGlite's own `version()` patch, surviving the rebase.

## Native libpglite on 19: builds and boots, does not serve

Beyond the rebase, the full patchset was built natively — `-D__PGLITE__`
across the ten guarded core files, plus `pglite/src/pglitec/pglitec.c`
(PGlite's glue layer) linked into the backend via `LOCALOBJS`. Results:

* `make` succeeds; the backend links, with `pglitec.o` supplying the four
  symbols PGlite's `postgres.c` expects: `postgresmain_sigjmp_buf`,
  `is_pglite_active`, `send_ready_for_query`, `ignore_till_sync`.
* `initdb` succeeds, the postmaster starts, and it listens on its socket:

      LOG:  starting PostgreSQL 19beta2 (PGlite ) on x86_64-pc-linux-gnu
      LOG:  listening on Unix socket "/tmp/.s.PGSQL.5434"
      LOG:  database system is ready to accept connections

* **Client connections then hang** — zero completed handshakes. PGlite's
  `PostgresMain` is a re-entrant loop (`PostgresMainLoopOnce`, `initDummyPort`,
  `pgl_sendConnData`) meant to be driven message-by-message from JS; it never
  finishes a normal wire-protocol startup.

So the main-loop rewrite is not inherently WASM-bound — it compiles and boots
against real libc. What is missing for a native `libpglite` is a driver that
calls `PostgresMainLoopOnce()` and feeds it messages, plus a decision about
which of `build-pglite.sh`'s libc overrides (`system` → `pgl_system`,
`poll` → `pgl_poll`, `shmget` → `pgl_shmget`, `longjmp` → `pgl_longjmp`, …) a
native build should keep. That is the real work, and it is design work rather
than porting work.

## Two bugs worth reporting upstream

1. **Latent, pre-existing in PGlite** — `pgl_sendConnData()` does
   `pq_sendint32(&buf, (int32) MyCancelKey)`. Since PG18, `MyCancelKey` is
   `uint8 MyCancelKey[]`, so this sends the *address* of the array rather than
   the key bytes, and truncates a 32-byte protocol-3.2 cancel key to 4 bytes.
   Present on `REL_18_3-pglite` too; not introduced by this rebase.

2. **PGlite's `postgres.c` has no non-`__PGLITE__` build path.** `PostgresMain()`
   references `postgresmain_sigjmp_buf`, which is declared only inside
   `#ifdef __PGLITE__`. The fork therefore cannot build a stock server. Fine
   today (the flag comes from `build-pglite.sh`), but it will complicate the
   announced native `libpglite` target, which presumably wants both.

3. **`pglitec.c` uses `bool` without including `<stdbool.h>`** (and `free`
   without `<stdlib.h>`). It compiles only because the Emscripten toolchain
   pulls those in implicitly; a native build needs `-include stdbool.h`.

## Bottom line

Nothing here is hard. The work is an afternoon, not weeks — plus beta churn
until 19 GA. The permanent maintenance cost stays what it always was:
`postgres.c`, which PGlite restructures rather than guards, and which upstream
churned 558 lines in this cycle (mostly outside the rewritten regions).
