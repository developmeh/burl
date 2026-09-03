# Upstream report: crystal-sqlite3's `perform_exec` does not reset a statement that raised

Status: **drafted, not filed.** Ticket
[#318](https://todo.sr.ht/~ninjapanzer/burl/318). Filing is the repo
owner's decision; this document exists so it can be reviewed first.

## One-paragraph summary

`SQLite3::Statement#perform_exec` (crystal-sqlite3) raises when a step
does not return `SQLITE_DONE`, but never calls `sqlite3_reset` on that
failure path. The statement stays cached on the connection (crystal-db's
per-connection prepared-statement cache) and is left **active** — and
SQLite refuses to run `COMMIT` while any statement on the connection is
active. One refused write then poisons every later write **and every
later read** on that connection, silently, on a connection that
otherwise looks healthy and that a pool keeps handing out. This is the
defect behind burl's own [#316](https://todo.sr.ht/~ninjapanzer/burl/316)
and [#319](https://todo.sr.ht/~ninjapanzer/burl/319); burl's workaround
lives in
[`backend/src/burl/write_transaction.cr`](../../backend/src/burl/write_transaction.cr).

## Every claim in the ticket, checked against the vendored source

Verified against the shard versions this repo actually pins
(`backend/shard.lock`): **crystal-sqlite3 v0.23.0** (commit
`271a1314a6c64e6c3d98942a39bf1b3e8326b190`), **crystal-db v0.14.0**
(commit `9fff44dd1f61446f9aaffafbb50c4118fe92a3dc`). Fetched into
`backend/lib/` with `shards install` (network reaches GitHub from this
box; only `cmark`'s `cmake` postinstall step fails here, and this
investigation never touches it).

### Claim: `perform_exec` raises without resetting

True, and it is the whole mechanism. `backend/lib/sqlite3/src/sqlite3/statement.cr`:

```crystal
protected def perform_exec(args : Enumerable) : DB::ExecResult
  clear_arg_refs
  LibSQLite3.reset(self.to_unsafe)
  args.each_with_index(1) do |arg, index|
    bind_arg(index, arg)
  end

  # exec
  step = uninitialized LibSQLite3::Code
  loop do
    step = LibSQLite3::Code.new LibSQLite3.step(self)
    break unless step == LibSQLite3::Code::ROW
  end
  raise Exception.new(sqlite3_connection) unless step == LibSQLite3::Code::DONE
  ...
```

The reset is at the **top**, before binding — every call resets its own
statement before it runs, which is why the defect "heals only by
accident, when something happens to re-run the same SQL" (verified
below: it is not an accident, it is this line). There is **no reset
after** the `raise` on line "`raise Exception.new(...) unless step ==
...::DONE`". Confirmed by reading; also confirmed live in
`docs/upstream/repro/t318-crystal-sqlite3-reset.cr` Part 1.

### Correction 1: the statement is not unfinalised — checked, and it needed a caveat

The ticket's claim (statement is destroyed regardless; what `finalize`
*returns* is the last evaluation's code) is correct **in the pinned
v0.23.0**:

```crystal
protected def do_close
  super
  clear_arg_refs
  check LibSQLite3.finalize(self)
end
```

`check` raises unless the return code is 0. `sqlite3_finalize`'s own
documentation is explicit that this return value is "the appropriate
error code" of the *last evaluation*, not a finalize-specific failure —
so `check` here converts a stale report into a raise for reasons
unrelated to finalize itself.

**What the ticket did not have**: this exact issue was independently
found and fixed upstream, four days before this ticket was opened.
[crystal-sqlite3#52](https://github.com/crystal-lang/crystal-sqlite3/issues/52)
(opened by a user confused by an "unhandled exception" at `close` that
their own `rescue` appeared to have already handled) was closed by
[PR #114](https://github.com/crystal-lang/crystal-sqlite3/pull/114)
("Do not check error code of `LibSQLite3.finalize`", merged 2026-08-09,
reviewed and approved by a Crystal core member). The PR's own
description makes the identical argument the ticket makes, citing the
same SQLite documentation, and surveys five other language bindings that
already ignore `finalize`'s return value for the same reason. **This fix
is merged to `master` but not in any tagged release** — `v0.23.0` is
still the newest tag, so the pinned shard still has the bug and still
raises at close. Confirmed live in the repro's Part 6, against the
pinned version.

This means half of correction 1 is already handled upstream (unreleased)
and should **not** be re-reported as open. The other half — that this
was a symptom, not the disease — still needs saying, because PR #114
does nothing about `perform_exec` itself; see the next section.

### Correction 2: the damage is permanent through crystal-db's own `transaction` — checked, confirmed, and narrower than it reads

`backend/lib/db/src/db/connection.cr`:

```crystal
def begin_transaction : Transaction
  raise DB::Error.new("There is an existing transaction in this connection") if @transaction
  @transaction = true
  create_transaction
end

def release_from_transaction
  @transaction = false
end
```

`backend/lib/db/src/db/transaction.cr`:

```crystal
class TopLevelTransaction < Transaction
  def commit
    @connection.perform_commit_transaction
    super
  end
  protected def do_close
    connection.release_from_transaction
  end
```

`Transaction#commit` is `Transaction#close! -> close -> do_close`. If
`perform_commit_transaction` raises, `super` never runs, so `do_close`
never runs, so `@transaction` never goes back to `false`. Confirmed live
in the repro's Part 2: `DB::Error: There is an existing transaction in
this connection`, permanently, on that connection object.

**The caveat the ticket doesn't have**: this only bites a caller that
uses `Connection#begin_transaction`/`Transaction#commit` directly (or
calls `tx.commit` inside a `Database#transaction` block and then stops
without also calling `tx.rollback`). `Database#transaction`'s own block
form has a safety net — its `ensure` calls `tx.rollback` whenever
`!tx.closed?` — and (see Correction 3 below) a bare `ROLLBACK` was
measured to succeed here even with an active statement present, which
clears `@transaction` via the same `do_close` path. **burl's own
`WriteTransaction` never goes through this API at all** — it drives
`"BEGIN IMMEDIATE"` / `"COMMIT"` / `"ROLLBACK"` as raw `conn.exec`
strings (see `write_transaction.cr`), sidestepping `@transaction`
entirely, which is presumably *why* this half of the defect never showed
up in burl's own measurements even though it's real. Confirmed live in
the repro's Part 5: after the `sqlite3_next_stmt`/`sqlite3_reset` walk
fixes SQLite's own state (raw `exec` transactions work again), the
*separate* `@transaction` flag is still stuck, because nothing in the
reset walk touches it.

### Claim 3: the read side (#319) — not independently re-derived from source, but reproduced standalone

This one is a SQLite-locking consequence rather than a specific line of
crystal-sqlite3/crystal-db to point at: an active (unreset) statement
holds the connection's implicit read transaction open, so the next read
opens a snapshot that never advances. Reproduced standalone in the
repro's Part 3: after a refused write, `PRAGMA data_version` and
`SELECT COUNT(*)` on the poisoned connection stay frozen through three
subsequent peer commits, and nothing raises. This matches burl's own
`write_transaction.cr` narrative and #319's live-measured numbers; this
report does not re-derive those, only confirms the mechanism in
isolation.

## A correction the ticket doesn't mention: not every raise poisons the connection

Worth carrying into any upstream report, because it changes how a
maintainer should reproduce this: **`perform_exec` raising is necessary
but not sufficient.** A statement that fails with a definite, terminal
SQLite error — `SQLITE_CONSTRAINT` (a `UNIQUE` violation, tried first
while building the repro) — does **not** poison a later `COMMIT` on the
same connection. Only a statement that returns `SQLITE_BUSY` /
`SQLITE_BUSY_SNAPSHOT` — a genuinely *paused, expecting-a-retry* state,
as opposed to one that has already halted — does. This lines up with
SQLite's own model: `sqlite3_stmt_busy()`/the "in progress" accounting
`COMMIT` checks tracks statements that are actually mid-execution, not
every statement that last returned non-`DONE`. The first draft of the
repro used a `UNIQUE` violation for simplicity and it silently failed to
reproduce anything — worth stating plainly since it cost real time here
and would cost a maintainer the same.

A second trap in the same vein: because `perform_exec` resets its own
statement at the top of every call, **re-running the exact same SQL
text** on the poisoned connection silently "fixes" that one statement —
crystal-db caches prepared statements per query string, so the second
`conn.exec "BEGIN IMMEDIATE"` is the *same* `Statement` object resetting
itself before it runs. A reproduction has to use a *different* statement
that never runs again (an `INSERT` with a one-off value, in the repro)
to actually witness the connection staying poisoned, or it will look
fixed by accident.

## Upstream version status

| Shard | Pinned | Latest tag | Fixes this ticket needs |
|---|---|---|---|
| crystal-sqlite3 | v0.23.0 | v0.23.0 (no newer tag) | Not fixed. `perform_exec` on `master` is byte-identical to v0.23.0 — checked with `git log v0.23.0..origin/master -- src/sqlite3/statement.cr`, one commit, and it is PR #114 (the `do_close`/`check` removal), which does not touch `perform_exec`. |
| crystal-db | v0.14.0 | v0.14.0 (no newer tag) | Not fixed. Zero commits to `transaction.cr`/`connection.cr`/`statement.cr` since v0.14.0. |

So this is **not** "bump, don't report." The one related fix that has
landed (PR #114) only silences the close-time symptom the pinned version
raises, and even that is unreleased. The core defect — the reset that
never happens after a failed `perform_exec`, which is what actually
poisons `COMMIT` and pins reads — is present on both shards' current
`master` and would still be present after bumping to whatever the next
tagged release is, unless a further fix lands first.

No existing upstream issue covers it: searched both repos' issues for
"reset", "commit", "active statement", "SQL statements in progress",
"database is locked" — the only related hit is #52/PR #114 above, which
is the finalize-time symptom, not the reset-on-failure root cause. The
maintainers are active and responsive on this shard: `bcardiff`
(Crystal's co-creator) triaged #52 and left it open "until fixed" rather
than closing it as unimportant, and PR #114 — reviewed and approved by
`straight-shoota`, another Crystal core team member — closed it four
days later.

## Practical impact, seen live in this session

Reported by the task's coordinator, from a different session running
today against `burl.burl` in this repo: a `burl-mcp` server on burl
1.23.0 refused a `burl_note_set_body` write with `database disk image is
malformed`, then refused every later write, and only a process restart
recovered it. `database disk image is malformed` is SQLite's genuine
corruption message and is **not** one of the error strings this
investigation reproduced (`database is locked`, `cannot commit
transaction - SQL statements in progress`, `There is an existing
transaction in this connection`) — so this report does not claim it is
the same failure by the same mechanism, only that it is consistent with
"a connection that looked healthy stopped accepting writes until
restarted," which is the class of symptom #316/#319/#318 are about. It
is included here as evidence of practical impact worth a line in any
filed report, not as a fourth verified mechanism.

## Reproduction

[`docs/upstream/repro/t318-crystal-sqlite3-reset.cr`](repro/t318-crystal-sqlite3-reset.cr)
— a single Crystal program depending only on crystal-sqlite3 (and the
crystal-db it requires), nothing from burl. Six parts:

1. A second writer's stale-snapshot write gets `SQLITE_BUSY_SNAPSHOT`,
   left active; `COMMIT` on the same connection (a different cached
   statement) is refused with `cannot commit transaction - SQL
   statements in progress`.
2. crystal-db's own `@transaction` flag is now stuck `true` on that
   connection permanently (`begin_transaction` keeps raising).
3. The poisoned connection's reads freeze at the old snapshot through
   three more peer commits — `PRAGMA data_version` never moves, nothing
   raises.
4. The `sqlite3_next_stmt` + `sqlite3_reset` walk (burl's workaround)
   repairs SQLite's own state; an ordinary write transaction on the same
   connection succeeds again afterward.
5. That same walk does **not** repair crystal-db's `@transaction` flag —
   a separate, Crystal-level stuck flag the reset walk cannot reach.
6. Isolated demonstration of Correction 1: `Database#close` on a
   connection holding a statement whose last step errored raises the
   stale result code (`check LibSQLite3.finalize(...)`), even though the
   statement is destroyed regardless.

Run it:

```console
$ cd backend
$ shards install   # or: ignore the cmark postinstall failure, db/sqlite3 still land
$ CRYSTAL_PATH="lib:$(crystal env CRYSTAL_PATH)" crystal run \
    ../docs/upstream/repro/t318-crystal-sqlite3-reset.cr
```

Verified on this host: Crystal 1.19.1, SQLite 3.53.3, crystal-sqlite3
v0.23.0, crystal-db v0.14.0 (2026-09-02). Output is deterministic —
no timing, retries, or `sleep`s; `busy_timeout=0` on the contending
connection makes `SQLITE_BUSY`/`SQLITE_BUSY_SNAPSHOT` immediate rather
than racy.

## Recommendation

**File it**, against `crystal-lang/crystal-sqlite3`. It is a real,
reproducible, currently-unfixed defect with a clean minimal repro,
distinct from the already-fixed #52/PR #114 (worth citing as related and
as evidence the maintainers engage with this class of bug quickly), and
undiscovered by any existing search of both repos' issue trackers. A
concrete, minimal fix to suggest: wrap `perform_exec`'s step loop so
`LibSQLite3.reset(self.to_unsafe)` runs before the `raise`, not only
before binding — the same shape `perform_query`/`ResultSet` presumably
needs on its own failure paths, unverified here since burl's defect and
workaround are both write-side. Whether the `@transaction`-permanence
half (Correction 2) belongs in the same report or a separate one against
crystal-db is the owner's call; it is a distinct repo and a distinct (if
related) fix.

This ticket needs nothing further from burl either way — the workaround
in `write_transaction.cr` is unaffected by any of the above and is
already asserted by three examples in `concurrency_spec.cr`.
