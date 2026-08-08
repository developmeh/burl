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

* **Client connections then hang** — zero completed handshakes. Confirmed
  with a real client, not just inferred: `strace -f` on the postmaster during
  a `psql` connection attempt shows it working exactly as designed up to a
  point — `accept()` succeeds, `clone()` forks a backend, the backend does
  its normal per-connection setup, then:

      recvfrom(8, ..., 8192, 0, NULL, NULL) = -1 EAGAIN
      epoll_ctl(6, EPOLL_CTL_MOD, 8, {events=EPOLLIN|EPOLLERR|EPOLLHUP, ...}) = 0
      epoll_wait(6, <unfinished ...>
      # ...5 seconds pass, nothing...
      <... epoll_wait resumed>[{events=EPOLLIN|EPOLLHUP, ...}], 1, -1) = 1
      recvfrom(8, "", 8192, 0, NULL, NULL) = 0        # only wakes on client EOF
      exit_group(0)

  So: the backend's first non-blocking read of the client socket legitimately
  finds nothing yet (a completely normal race — the client's first write
  hasn't landed at that exact microsecond), it correctly re-arms epoll for
  `EPOLLIN` and waits — and then **never wakes up for the data that arrives**,
  only for the client eventually closing the connection. That's the actual
  mechanism behind "PostgresMain expects to be driven message-by-message from
  JS": whatever epoll-wakeup path stock Postgres relies on for "client socket
  became readable" isn't firing here.

  **Ruled out: this isn't a patched-libpq artifact.** Reproduced the identical
  hang using a completely independent, unpatched `psql` — nixpkgs'
  `postgresql` (18.4) — against this native server, with `sslmode=disable`
  to also rule out SSL-negotiation weirdness. Same result. Control test to
  validate the methodology: that same stock `psql` against a same-version
  stock `postgres` instance connects and returns instantly. So this is a
  genuine server-side bug in the native pglite build, not a client-side one.

  **Ruled out: this isn't a `strace` timing artifact either.** Reproduced
  the identical hang (stock 18.4 `psql`, `sslmode=disable`, full timeout
  hit) with no tracer attached at all — same behavior, same result. Root
  cause of the epoll-never-wakes behavior is still unfound, but it is now
  fully isolated to the server, independent of any tooling used to observe
  it. See `HANDOFF.md`.

So the main-loop rewrite is not inherently WASM-bound — it compiles, boots,
and forks a backend against real libc. What is missing for a native
`libpglite` is: first, root-causing why the epoll wakeup for incoming client
data doesn't fire (above); then a driver that calls `PostgresMainLoopOnce()`
and feeds it messages; then a decision about which of `build-pglite.sh`'s
libc overrides (`system` → `pgl_system`, `poll` → `pgl_poll`, `shmget` →
`pgl_shmget`, `longjmp` → `pgl_longjmp`, …) a native build should keep. That
is the real work, and it is design work rather than porting work.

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

3. **`pglitec.c` uses `bool` without including `<stdbool.h>`** (and `exit`/
   `malloc`/`free` without `<stdlib.h>`). It compiles only because the
   Emscripten toolchain pulls those in implicitly; a native build needs
   `-include stdbool.h -include stdlib.h` — but scoped to just that one
   compile unit (see #4).

4. **Not a patch bug, a `setup.sh` one — but worth recording since it broke
   `initdb` outright.** Passing those same `-include` flags through
   `EXTRA_CFLAGS` into `./configure`'s own `CFLAGS` poisons configure's own
   test programs. Its `-Wl,--export-dynamic` probe declares its own
   `extern void exit();` stub; `-include stdlib.h` makes that conflict with
   the real prototype and turns into a hard error under gcc 15's stricter
   defaults. Configure then silently records "no", the built `postgres`
   binary never exports its own symbols, and every extension `.so` that
   needs to resolve a backend symbol fails to load — including
   `dict_snowball.so`, which `initdb` loads unconditionally. `-D__PGLITE__`
   needs to reach the whole tree; the `-include` flags must not.

## Bottom line

Nothing here is hard. The work is an afternoon, not weeks — plus beta churn
until 19 GA. The permanent maintenance cost stays what it always was:
`postgres.c`, which PGlite restructures rather than guards, and which upstream
churned 558 lines in this cycle (mostly outside the rewritten regions).
