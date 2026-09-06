# 0036. A local socket announces a write; the database stays the truth

## Status

**Accepted — 2026-09-06.** Amends
[0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
by adding a local sibling to its network case, and supplies the
transport
[0035](0035-activities-are-broadcast-and-repaint-is-a-reaction.md)
needs to make API activity an event rather than a poll. Tracked as
[#367](https://todo.sr.ht/~ninjapanzer/burl/367).

## Context

burl-ui learns that anybody else changed the database exactly one way:
`App#update` polls `PRAGMA data_version` every frame, and on any change
calls `#reload_from_disk!`, which re-reads **every row** and diffs it
against the tree.

Three costs, and the third is the one that matters most.

It runs ~15 times a second while idle and 60 while not, which is ~30 to
~120 file-header reads a second. `Database#save`'s own comment names
that poll as an observer exposed to ADR-0011's
checkpoint-truncate-append window -- the read is not merely a cost, it
is a participant in the race that produces `database disk image is
malformed`.

It re-reads everything, because it has to: there is no delta.

And **it cannot say what happened.** `data_version` is a counter. A
note appended, a body merged, and a line left in conflict are one
undifferentiated bump, so the app cannot tell "something changed" from
"you have a decision to make" -- which is #338 exactly: a conflict
that needs a person is delivered as the same fact as a typo fix.

ADR-0034 already paid for the hard part of the network case: burl had
never opened a socket, and that argument was made and accepted. The
local case is its easy sibling and has not been written down.

## Decision

**A burl-ui listening on a local socket; a writer connects and
announces. The announcement is advisory. The database remains the only
source of truth.**

### Advisory, never authoritative

The event says *"something changed in this database, and here is
roughly what"*. It never carries content, and nothing is applied from
it. A listener's only reaction is to look at the database it already
has open.

This is the load-bearing rule. It makes the trust model trivial --
anything that can connect can at worst cause a redundant reload -- and
it keeps the socket from becoming a write path. ADR-0034 is already
wary of exactly that, warning that content arriving over a transport
"inverts a merge silently". A socket that only ever says *look again*
cannot do that.

### Discovery is derivation, not a protocol

No mDNS, no broadcast, no registry. The socket path is a pure function
of the database's absolute path, so both binaries compute the same
answer from the same input and discovery is `File.exists?`.

**The path must be a short hash in a short directory**, and that is a
portability constraint rather than taste: `sockaddr_un.sun_path` is 108
bytes on glibc and **104 on macOS**. Embedding a database path would
exceed it -- ordinary paths on this project's own machines already run
past 140 characters. A hash of the absolute path, in a per-user runtime
directory, stays comfortably inside both.

`$XDG_RUNTIME_DIR` exists on Linux and not on macOS, so the base
directory is a per-platform answer. Note the review of the v1.22-v1.35
week found **four** copies of XDG resolution already in the tree; this
wants the same one place they should have been, not a fifth.

### What a message carries, and why that is the whole protocol

Three fields: **the behaviour**, **the hash ids it produced**, and a
**timestamp**.

The behaviour is ADR-0035's vocabulary on the wire -- `note.appended`,
`note.merged`, `note.conflicted`. The hash ids are what burl already
mints: the note's `stable_id` and the content hash `burl_note_read`
returns and `burl_note_set_body` takes as `base`.

**A receiver decides whether it is already current by comparing the
hash to what it holds, and drops the message if it matches.** That one
rule is what makes the protocol require nothing of the transport:

- **duplicates are free** -- the second announcement of a hash you hold
  is a comparison and a discard;
- **order does not matter** -- a late message about a hash you have
  already moved past is discarded on the same test;
- **a burst collapses** -- several writers announcing one commit cause
  one reload, not several;
- **loss is survivable** -- a receiver that misses every message is
  still correct, because the poll below is still the thing that is
  always right.

So there are no sequence numbers, no acknowledgements, and no delivery
guarantee to build. The message is a hint whose *own* content says
whether it is worth acting on.

**The timestamp is a staleness heuristic, not an ordering primitive,
and it must be monotonic rather than wall-clock.** This is same-host by
construction, so `CLOCK_MONOTONIC` on Linux and `mach_absolute_time` on
macOS are comparable between processes and are the right source. A wall
clock steps backwards on an NTP correction or a resume, and the first
person to sort by it will not find out for months. The hash is the
correctness mechanism; the timestamp only lets a receiver cheaply
ignore something obviously old before doing the comparison.

### Every UI is a peer

Two burl-ui processes on one `.burl` is a real configuration --
`backend/spec/concurrency_spec.cr` exists for it -- so this is not only
burl-mcp talking to burl-ui. Every UI both listens and announces, and
burl-mcp is the one participant that only ever announces, because its
stdio transport gives it no lifetime to hold a listener open.

That is why the socket is a *directory* keyed by listener rather than
one path per database: a writer announces to every listener it finds,
and a socket whose peer is gone is a stale file cleaned by whoever next
fails to connect to it.


### The producer is a commit hook, and it must stay cheap

#322 landed `Burl::WriteAudit`, which installs `sqlite3_update_hook`
alongside `sqlite3_get_autocommit` to catch writes made outside a
declared window. That is the trigger this ADR needs, and it removes an
earlier mistake in this document's reasoning: SQLite's hooks are
same-connection, which makes them useless for *detecting somebody
else's* write -- `PRAGMA data_version` exists for that -- but exactly
right for the **producer**, where a writer announcing its own commit is
the entire job.

Two constraints on using it, both measured by somebody else first.

**Announce per commit, not per row.** `update_hook` fires once per row
written, so a 500-row import would emit 500 messages -- worse than the
poll this replaces. The shape is `update_hook` *accumulating* which
tables and rowids moved, and `sqlite3_commit_hook` firing one
announcement with the accumulated set.

**Never capture a stack inside the hook.** `WriteAudit` is env-gated
for a reason that is not tidiness: recording unconditionally called
`caller` per violation and took `concurrency_spec`'s torn-read poller
from **40 generations to 9**, failing #314 on *time* rather than
behaviour -- a load-sensitive spec failing in a way that looks like a
flake. The hook itself is cheap and may be installed always; anything
that walks a stack in it is not. The announcer therefore installs the
hook and records ids, never provenance.

`WriteAudit`'s own gating stays as it is: `.enabled=` installs,
`.watching{}` records, production installs nothing. The announcer
factors the installation, it does not switch the audit on.

Two of its gotchas carry over unchanged: `VACUUM` is not a false
positive, and FTS5's `notes_fts_data` flush arrives during `COMMIT`
with autocommit already reset -- which for an announcer means shadow
tables must not be mistaken for note writes.

### `db` means "the same file", and can never mean "a related file"

The `db` field is the identity the socket path derives from. A
listener uses it to reject a message about a file it does not have
open. That is all it may ever mean.

**Relatedness is a different question and this field cannot answer
it.** ADR-0034 settles it as *root intersection*: two `.burl` files are
reintegrable iff their `merkle_roots` intersect on a non-trivial tree,
which is what `Import.discover_base` computes. An identity hash gets
that wrong in both directions -- a copy forked last month has a
different identity and *is* related, while two databases built
independently from nothing share only the empty forest and are *not*,
which is why `discover_base` skips it explicitly.

Recorded here because the failure is a reader seeing a plausible field
and matching on it. On this local socket the distinction does not
arise: both ends have the same file open. It arises the moment anything
advertises across hosts, and the answer there is that a client asks for
roots and computes the intersection, rather than trusting a claim.

### The poll stays, and becomes rare

**This does not delete `detect_external_change!`, and any plan that
claims it does is wrong.** `sqlite3`, a text editor, `rsync`, a Drive
client and every tool not yet written change the file and speak no
protocol. The poll remains the thing that is always correct.

What changes is its rate: an announcement is a reason to look *now*, so
the unprompted poll can drop to something slow -- seconds rather than
frames. That is the ADR-0011 race narrowed as a side effect of a
feature built for latency, which is the strongest argument here and was
not the motivation.

## Consequences

#338 gets a channel: an MCP writer that produced a conflict can say so
at the moment it happens, rather than the UI discovering it on a later
poll and having no way to tell it from any other change.

ADR-0035 gets its cross-process half. That ADR is honest that "API
activity is an event" is true within a process and aspirational across
one; this is the thing that makes it true, and the announcement's shape
(`note.appended`, `note.merged`, `note.conflicted`) is that ADR's
vocabulary on the wire.

**What it costs.** A second discovery mechanism to keep working
alongside ADR-0034's, on two platforms, including the failure modes of
neither: a stale socket, a peer that dies mid-write, a listener that
never drains. None is hard; all are new. And an announcement is a
promise about *shape* -- if a writer says `note.appended` and the
change was a replacement, a listener that trusted it would be wrong.
The advisory rule contains that: a listener may use the shape to decide
what to look at, never what to believe.

## Alternatives considered

**A filesystem watch** (inotify, FSEvents) on the `.burl`. No protocol,
no discovery, and it notices every writer rather than only the polite
ones. Rejected as the primary mechanism because it carries no
information -- it is `data_version` again with a different trigger --
and because ADR-0011's save is checkpoint-truncate-append, so one
logical save fires it repeatedly. Worth revisiting as a *poll trigger*,
where it would be strictly better than a timer.

**SQLite's own hooks.** `sqlite3_update_hook`, `commit_hook`,
`wal_hook` and `preupdate_hook` are all exported by the library this
flake links -- and all are **same-connection**. They notify a writer
about its own writes and are structurally incapable of crossing a
process boundary; `PRAGMA data_version` is SQLite's answer for that and
burl already uses it. The hooks are useful only as a precise trigger
for a writer to announce, which is a convenience, not a mechanism.

**Reuse ADR-0034's network transport over loopback.** Pairing codes and
snapshot publication for two processes that already share a filesystem
and a uid. The security model is solving a problem that does not exist
locally, and snapshots are the wrong granularity for "a line changed".
