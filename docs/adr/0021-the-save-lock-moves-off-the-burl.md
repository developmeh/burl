# 0021. The save lock moves off the `.burl`

## Status

Accepted — 2026-08-18. Amends
[0015](0015-mcp-server-and-two-writer-burl.md), which chose the lock's
location; everything else 0015 decided stands.

## Context

[0015](0015-mcp-server-and-two-writer-burl.md) made a `.burl` a file two
processes may write, and put a `flock` around every sequence that
rewrites it out from under SQLite —
[0011](0011-sqlite-lean-tail-polyglot.md)'s checkpoint, truncate, append.
It took that lock **on the `.burl` itself**, and gave a reason worth
repeating because it is still correct as far as it goes:

> And the `.burl` itself rather than a sidecar `<path>.lock`: a lock file
> next to the database would be a second file to leave behind, to clean
> up, and to explain, against [0010](0010-single-portable-file.md)'s whole
> premise that a `.burl` is one portable file you can mail to somebody.

The safety argument beside it was scoped, in writing, to one kernel:

> It is advisory and, **on Linux**, an entirely separate mechanism from
> the `fcntl` record locks SQLite itself uses — so taking it cannot
> deadlock against or interfere with SQLite's own locking.

That scope turned out to be the whole decision. On macOS, every save
hangs forever — the app beachballs on the first one and never comes back.

A connection in WAL mode holds a **POSIX read lock on the database file**
for as long as it is open: SQLite's SHARED region, `PENDING_BYTE
0x40000000 + 2`, 510 bytes. Confirmed against a live, idle WAL
connection:

    31: POSIX  ADVISORY  READ 286380 103:02:10666966 1073741826 1073742335

So `flock(LOCK_EX)` on `@path` asks for an exclusive lock across a region
the asking process's own SQLite connection already holds. Linux keeps
`flock` and `fcntl` locks in separate namespaces and grants it instantly.
BSD kernels, macOS among them, keep **one** namespace, and the two lock
types have different owners — the process for `fcntl`, the open file
description for `flock` — so they conflict. The blocking `flock` then
waits on a lock that is released only when the database closes, which is
to say never, because the database is what the save is for.

Nothing about this is specific to two writers. It fires with one process,
one connection, and no `burl-mcp` anywhere near the file. It went
unnoticed because nobody had run burl on a Mac (README's `meta.platforms`
said as much) and because Linux cannot produce it.

## Decision

**The mutex moves to a lock file under `$XDG_CACHE_HOME/burl/locks/`,
named by a hash of the `.burl`'s `realpath`.** It stays a blocking
`flock`, and it stays around exactly the sequences 0015 put it around.

*Amended 2026-10-17 (plan 285, A2):* the lock file is now named by the
`.burl`'s device and inode, the inode the database opened, so two hard
links to one notebook take one lock. The realpath lock is still taken
first, for one release, so a burl from before the change and one from
after it exclude each other. See `Database#with_exclusive_file`.

*Amended 2026-11-20 (#416, plan 284):* `$XDG_CACHE_HOME` is per
process, so a burl and a burl-mcp of one person that disagreed about it
(a sandbox, a dev shell, a relative value) took two locks on one
`.burl` and never excluded each other. That was inside 0015's scenario,
one person on one machine, not the cross-account case this ADR gave
up. The save now also takes the inode's lock at **the account's own
site**: the cache directory under the home the system's user database
gives the account (`Paths.account_cache_dir`), which no environment
variable moves. It is taken last of the three. Where the environment
sets nothing, it is the same file as the second lock and is not taken
twice, since `flock` is per open file description and the process
would wait on itself. A site that cannot be made (a sandbox that sees
no home, or a user-database lookup that fails) is skipped, said once on
stderr, and that process excludes others as it did before. Nothing new
lands beside the `.burl`, and an unconfigured process locks exactly the
file it always did, so this is not a version boundary.

**Known limit: a mount namespace can still split the lock.** The account
site is a path, and every process of the account computes the same one,
but a process in another mount namespace can see a different directory
there: a flatpak or bwrap sandbox with a private `~/.cache`, systemd's
`ProtectHome=tmpfs`, a container sharing the uid. Its lock file is then a
different inode at the same path, the two do not exclude each other, and
nothing notices. Same path, different inode, no exclusion.

Three properties had to survive the move, and did:

- **Per open file description.** `flock` is held per descriptor, not per
  process, so two `Database` handles in one process still exclude each
  other. `backend/spec/concurrency_spec.cr` depends on that to test the
  cross-process case honestly rather than by simulation.
- **Two openers of one file agree on one lock.** Hence `realpath` rather
  than the path as given: two names for one file, or a symlink, must not
  produce two locks. *Amended 2026-10-17:* a hard link is a name with a
  realpath of its own, so `realpath` gave it a second lock; device and
  inode do not (plan 285, A2, above).
- **Nothing new lands beside the `.burl`.** 0010's premise is intact —
  this is the part of 0015's reasoning that the move preserves rather
  than discards.

`Database.lock_path_for` is public so a peer taking the lock can ask
where it is instead of re-deriving it. The spec that stands in for the
other writer uses it; a spec that hardcoded the derivation could keep
passing while excluding nothing.

### Rejected: an `fcntl` range lock on a byte SQLite reserves

SQLite never locks past `PENDING_BYTE + 510`, so a record lock above that
would sit on the `.burl` itself, in SQLite's own namespace, conflicting
with nothing — no cache directory, no key, no new file. It is the tidiest
answer on paper and it is unusable: POSIX record locks are dropped when
the process closes **any** descriptor to that file, and SQLite opens and
closes descriptors to a `.burl` on its own schedule. The lock could
vanish mid-save with nothing to observe it, which is worse than the bug
being fixed — a silent loss of exclusion rather than a loud hang.

### Rejected: a sidecar `<path>.lock`

0010's objection stands and this ADR does not reopen it.

### Rejected: platform-conditional locking

Keeping the `.burl` lock on Linux and using a lock file only on darwin
would leave two mechanisms, one of them exercised by nobody's CI, and no
way for a Linux `burl-mcp` to exclude a darwin burl over a shared
filesystem. One mechanism everywhere is worth more than the property it
gives up.

## Consequences

**Two different *users* with the same `.burl` open no longer serialise**,
because the lock is per-user where the file was shared. This is a real
narrowing. 0015's scenario is one person's burl and one person's
assistant on one machine, so it costs nothing that was working; it is
recorded here because it is the kind of thing that is obvious only while
you are writing it down.

**The lock directory is a compatibility surface.** Two burl versions that
disagree about where it lives would not exclude each other. HANDOFF.md
records that macOS wants `~/Library/…` rather than XDG and that burl does
not do that anywhere yet — when it does, this moves with the rest, and
that move is a version boundary, not a detail.

**The deadlock has a Linux-visible guard.** It cannot be tested by
observation, since Linux will not produce it. What is pinned instead is
the property that makes it impossible: an `flock` held on the `.burl`
itself must not block a save. Move the lock back and that spec fails
immediately, on Linux, rather than on somebody's Mac after a release.

**macOS remains under-verified generally.** This fixes the save path.
`xdg-open` is still hardcoded and the config directory is still XDG-only
(HANDOFF.md), and the render goldens cannot run on darwin at all.
