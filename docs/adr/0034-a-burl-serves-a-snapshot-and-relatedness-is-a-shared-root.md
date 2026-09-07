# 0034. A `.burl` serves a snapshot over the LAN, and relatedness is a shared root

## Status

Accepted — 2026-09-04. Phase 1 is built: a `serve` verb, a `fetch` verb,
RFC 6238 codes, and a snapshot that is published rather than read off the
live file. Phase 3 is described here and **not** built, which is the
point of writing this first — phase 1 should not have to be undone.

Amended 2026-09-05, three times, without reversing a decision:

- **Resumption is built** — §5's "the obvious place resumption goes
  later". `GET /burl` answers Range requests with a 206, advertises a
  strong `ETag` that is the snapshot's SHA-256, and honours `If-Range`;
  the client parks `.<name>.part` beside the destination and continues
  from it. That validator is strong **only because** the "byte-identical
  snapshots" consequence below is true, and a spec now asserts it rather
  than trusting this document. ADR-0016 §7's list of the transport's
  costs — "discovery, pairing, authentication, framing, resumption" —
  has one entry left, and it is discovery.
- **Host authentication is built**, closing the first bullet of
  § Security with one honest substitution: see §10. `ROUTES` is now
  three, `/host` joining `/roots` and `/burl` behind the same gate, and
  §5's route assertion is unchanged. **TLS did not arrive with it.** The
  security bullet saying the two "should arrive together" is still true
  and still unpaid, and it is exactly what bounds what §10 buys.
- **Phase 2 is built** — `related` and `pull`, over the engine that was
  already here. §5's "phase 2 is this endpoint pointed the other way, not
  a second endpoint" held: no route, no MCP tool, and no change to the
  merge engine beyond one method that answers `.discover_base`'s question
  from a wire. See §11, which also answers what a remote merge records
  locally — a question only §3's host half had ever been asked.

Amended again 2026-09-05 by
[0038](0038-re-hydration-is-a-fetch-by-content-hash.md) (#337), which
adds **the fourth route**, `GET /file/<sha256>`. §5's assertion is the
thing that made that an argument rather than an edit: a by-hash fetch is
a read, it moves bytes in the direction the other three move them, and it
discloses strictly less than `/burl` already does behind the same gate.
`ROUTES` is four and the pattern over it is unchanged. §3 also survives
intact and it took work to keep — a host answering by hash has to hash
its own `sqlar` archive, since tier 1 carries no content hash, and the
obvious cure is a write to the served database; 0038 §5 keeps that index
in the process instead. §1 is untouched for the reason 0038 §5 gives:
a blob is a *row*, read through SQLite's own read transaction, and §1's
rule is about whole-file reads.

Amended 2026-09-06 (#345): **the fourth route is resumable too**, and
through the same `#requested_range` rather than a second copy of it —
the method always took a size and an `ETag` and never knew which route
was asking, which is what made this a call site rather than a parser.
The 206/416/200 shape both routes answer in is one method as well
(`Host#serve_ranged`), because a `.burl` spliced out of two
representations is the expensive way to find out that two range rules
had drifted. `ROUTES` is still four, nothing was added to it, and
`/file` is still a read. 0038's Consequences carry what a
content-addressed resource makes easier: an `If-Range` whose dangerous
direction cannot be built, and a partial that needs no sidecar because
its own name is its validator.

One thing this did move, and §1 is why it had to be watched: a blob is
read a chunk per statement rather than under one long `ORDER BY seq`.
Writing a result set straight to a socket would hold a read statement
open for the length of a transfer, and #320's long-lived reader is
exactly what turns the owner's `#save` into `Database::CheckpointBusy`.
Serving mid-save is the failure this epic must not ship, and a slow
download must not be able to cause it either.

**Amended 2026-09-06 by #394's implementation, narrowing §6 rather than
reversing it.** #323's own comment thread had already accepted the cost
in words -- "the UI serve entry ships... the 'nothing listens by
default' guarantee becomes a setting rather than a structural fact, and
that tradeoff is accepted rather than solved another way" -- and #394 is
where that acceptance meets an actual mechanism. §6's own text below is
left as it was written and is no longer a complete description of
`packages.burl-ui`; the paragraph appended to the end of §6 says what
changed, on the same "state what is now true, why, and reference the
ticket" shape this project used today for
[0025](0025-a-migration-step-is-guarded-by-the-schema-not-by-the-version-number.md)'s
own amendment, when #108 found its write guard read a version number
"nothing here technically forbade" reaching by a caller the rule had not
named.

**Amended 2026-09-07 (#437), adding §12: a browser reaches the same
server.** `/` is a code-entry page and a browsable index (`Burl::HtmlExport`
unchanged, over a new `/notes/:filename`), because the six routes above
answer JSON and bytes to a client that can set `X-Burl-Code`, and a
browser navigating to an address cannot. `POST /session` trades a code
for a cookie, accepted everywhere the header already is; §12 states what
the cookie may prove and for how long, and flags one default as Paul's
rather than the implementer's, sitting beside the still-open #406 and
#421 on note 78. It does not touch §7 or §10, and is written to survive
either answer to #406 unchanged -- see §12's own note on that.

Amends [0017](0017-atomic-publication-not-an-atomic-save.md) by naming a
new observer rather than changing its rule, and amends
[0026](0026-merkle-roots-are-named-roots-with-lifecycles.md) in the
direction its own `.discover_base` was already going: **relatedness is
computed from shared roots, not claimed by a stored side.**

## Context

[#323](https://todo.sr.ht/~ninjapanzer/burl/323) asks for a host that
advertises itself, shows a code, and hands a `.burl` to a machine on the
same network — then, later, for the reverse direction, and then for a
phone. This is the **first network surface burl has ever had**. Before it,
nothing in `backend/src` or `ui/src` opened a socket of any kind: no
`HTTP::Server`, no `TCPServer`, no `UDPSocket`, no `require "socket"`, and
none of the three shard dependencies (`sqlite3`, `cmark`, `todotxt`) is a
network library. [0012](0012-single-process-data-library.md) constrained
the headless binary in one sentence — it "never listens on a socket" — and
[0015](0015-mcp-server-and-two-writer-burl.md) kept that true by choosing
MCP's stdio transport, where "the server exists only while a client is
holding its pipes."

So this decision has to be made carefully in three places at once, and the
project has been careful about each of them separately and never about all
three together:

- **the file format's central promise** — that a `.burl` at rest carries
  everything ([0011](0011-sqlite-lean-tail-polyglot.md), and #320's
  correction to it);
- **the reintegration model's central ambiguity** — which of two files is
  home ([0026](0026-merkle-roots-are-named-roots-with-lifecycles.md), and
  the four bugs #195/#218/#219/#224 that came out of answering it with a
  stored flag);
- **a listening socket**, which nothing here has ever had to reason about.

### The transfer unit already exists, and that is why phase 1 is small

[0011](0011-sqlite-lean-tail-polyglot.md) makes a `.burl` a single
self-contained polyglot: a SQLite database with a derived ZIP tail,
attachments included. There is nothing to package, no manifest to invent,
no directory to walk. Phase 1 is genuinely "serve one file" — which is why
almost everything below is about *which* file, and almost nothing is about
framing.

### Phase 2's engine exists too

`burl-backend` already exposes `report`, `merge`, `conflicts`, `resolve`,
`copies` and `forget` over `Import` and `Conflicts`;
[0016](0016-sync-stable-ids-and-content-blocks.md) gives content-addressed
blocks and a merkle forest; `play.cr` has driven `fork`/`merge` by hand for
months. Phase 2 adds transport over a merge engine that is already written,
which is a reason to be *more* careful about what phase 1 hands it, not
less.

### The thing that has to stop being asserted

`published_copies.is_copy` was meant to answer "which side is this": `0` is
"I published this copy", `1` is "I am this copy". It has been the root of
four reintegration bugs, and the last of them
([#224](https://todo.sr.ht/~ninjapanzer/burl/224)) is the one that decides
this ADR:

> Whatever home stamps into a file is copied along with the file. So the
> obvious repair, giving a copy an identity of its own, is not a repair:
> the identity would be inherited too. **Two byte-identical `.burl` files
> are the same file, and `cp` makes two of them.**

A network handoff makes that worse rather than better. Two machines can
each hold a file claiming to be home for a lineage, and the wrong answer
inverts a merge silently. Adding a pairing identity to the transport does
not help, for exactly the reason above: anything the transport writes into
the bytes is inherited by every copy of those bytes, and anything it keeps
outside the bytes is a second, unhashed truth about a file that may not be
the file that shows up later.

**But the engine already contains the answer, and has since #195.**
`Import.discover_base` takes "the newest tree this database and theirs
**both name**" — `merkle_roots` intersected with `theirs.merkle_roots`,
root hashes and nothing else — and 0026 says of it, in its own words, that
"since #195 that is the general mechanism and not a fallback of last
resort." Its comment argues the two subtleties that make it sound:

- **named, not merely present in `objects`.** A store holds a root object
  for every state it passed *through*, so presence-in-`objects` would let a
  file's own live root be chosen as the base — measured on a four-note
  fixture, where that would have read a deletion as "nothing to do" and
  dropped it silently.
- **the empty forest is skipped.** Every `.burl` passes through it and its
  hash is identical in every file that ever existed, so two strangers share
  it; taking it as a base would union two unrelated databases without a
  word.

That is a complete, already-implemented, already-argued definition of
"related", and it cannot disagree with itself the way a flag on each side
can.

## Decision

### 1. What is served is a **snapshot**, published to a fresh inode — never the live `.burl`

[0017](0017-atomic-publication-not-an-atomic-save.md) settled this for
every outside observer and the reasoning transfers without amendment; a LAN
client is simply the newest observer, and the worst-behaved one, because it
reads the whole file over a network while the owner is still typing into
it. 0017 measured a real `cp` against a live `.burl` under a save loop:
**roughly one copy in three was torn** (31/102, 30/99, 26/102), improving
only to about one in five after the save path was reordered. Its conclusion
is the one that matters here:

> Writer-side atomicity is not sufficient for a whole-file reader; what a
> whole-file reader needs is a file that **stops changing**, which on POSIX
> means an inode nobody will write to again.

So the server never reads `@path`. It asks the live connection for a
snapshot, streams that, and deletes it.

**This corrects the ticket's framing, and the correction is load-bearing.**
#323 says the constraint is that "serving the file while the WAL holds
committed pages ships a copy that silently lacks them", and that
`Burl::Database::CheckpointBusy` is "exactly the signal that says which".
That is true of *copying the bytes* and false of *publishing*. A
publication is `VACUUM INTO`, which — verified by copying without
checkpointing and reading the copy's rows back, and recorded in
`HANDOFF.md` — "writes a fresh copy of a live SQLite database from a read
transaction on the current connection, sees committed WAL content with no
checkpoint required first, and touches nothing about the connection, its
pool, or `@path`".

Publishing therefore never checkpoints, so it can never be busy, so
`CheckpointBusy` is not the server's signal at all — it is `#save`'s, and
the server does not save. "Serve a drained file or refuse" is answered by
something stronger than a check that might fail: **a snapshot is complete
by construction.** The failure #323 rightly says this epic must not ship is
reachable only from the design this section rejects.

`Database#publish_snapshot_to(path)` is the method: the temporary-plus-
`rename(2)` sequence `#publish_copy_to` already uses, factored out, without
the fork stamp. See §3 for why the stamp is gone.

### 2. Relatedness is a shared root, computed on both sides, claimed by neither

**Two `.burl` files are reintegrable if and only if their `merkle_roots`
sets intersect on a non-trivial tree, and the newest such tree is the merge
base.** That is it. No side, no flag, no "which one is home", nothing a
file asserts about itself.

This is not new machinery — it is `Import.discover_base`, promoted from the
path a network handoff *falls back to* into the path a network handoff
*takes*. Three properties come with it:

- **It cannot disagree with itself.** A flag is a claim each side stores
  independently, so two files can both be right in their own terms and
  wrong together; #224's `P → publish → C`, `cp C S` sequence is exactly
  that, and it ended with "S's work GONE. No refusal, no conflict queued,
  nothing in the UI to notice." An intersection is one predicate over two
  sets, evaluated where the answer is used.
- **It is symmetric,** which is what a network needs and a lineage never
  had. Either end can ask the question about the other, and get the same
  answer, without either of them having published anything.
- **It is derived, which is this repository's standing answer.** #291
  derives task nesting per scan and stores nothing;
  [0033](0033-a-view-is-a-rendering-and-ike-is-the-quadrant.md) makes the
  `ike:` pair the truth rather than an override of something derived, on
  the explicit grounds that "two encodings that can disagree is the failure
  #291 was careful to avoid"; [0031](0031-burl-retains-a-creation-date-on-every-task-it-writes.md)
  requires that what burl knows be materialisable from the text. This is
  the same decision arrived at from a fourth direction.

**What this does not do is delete a column.** `published_copies` and
`is_copy` stay exactly where they are, and `#publish_copy_to` keeps
stamping: a *local* copy-out is a moment somebody chose, with somebody
present to pay for the pin it leaves behind, and the stamped fast path
through `Import.read_source` is a real saving there. What changes is that
nothing over the network mints one, nothing over the network reads one,
and no future transport may reintroduce "which side am I" as a thing a
file asserts. The scope of this decision is the wire.

### 3. A fetch writes **nothing** to the served database

Follows directly from §2, and it is the largest practical consequence of
it. `#publish_copy_to` mints a lineage — a `published_copies` row and a
`fork:<copy_id>` pin in `merkle_roots` — and a pin is a **GC root**: it
keeps its whole tree reachable through every `compact!` until somebody runs
`forget_copy!`. Had serving gone through it, an authenticated request would
have been a durable write to somebody else's database, with unbounded
retention, driven from the network. A hundred fetches would be a hundred
pinned trees.

`#publish_snapshot_to` mints nothing. A fetch reads through a read
transaction, writes a file into a spool directory, streams it, and unlinks
it. **The served database is not modified by any request**, which is the
strongest thing a first network surface can say about itself, and §2 is
what made it affordable to say.

### 4. An empty intersection is refused, never downgraded

Root history is collectable. `Merkle#prune_checkpoints!` thins `kind =
'checkpoint'` into three tiers — everything inside `CHECKPOINT_DENSE_HOURS`
(48), then one per day for `CHECKPOINT_DAILY_KEEP_DAYS` (365), then one per
month for `CHECKPOINT_MONTHLY_KEEP_DAYS` (3650) — and `gc!` inside
`compact!` frees what no root names.

So **"no shared root" has at least two meanings**: never related, or
related and the tree you parted at has since been pruned. Nothing
distinguishes them, and guessing between them is how a merge picks a base
neither side stood at. `Import` already refuses in both, in three separate
sentences that say which situation the reader is in (`discover_base`'s two,
and `require_base!`'s "is not in this store"), and this ADR adopts that
without softening it. A refusal is a thing a person can act on — publish
again while both files are current, or hand the file over by another route.
A downgraded base is a silent wrong merge.

**The consequence worth naming, because nothing has ever had to say it:
the retention policy is now a networking parameter.** How long a machine
can be away and still drain back is `CHECKPOINT_DENSE_HOURS` and its two
successors. That was previously a question about local undo.

### 5. The transport is HTTP, pull-only, with two routes

Crystal's stdlib has `HTTP::Server`, `HTTP::Client` and `OpenSSL::HMAC`, so
all of this is **zero new dependencies** — the same bar `raylib-widgets`,
`todotxt` and the hand-written MCP server were held to, and for the same
reason 0015 gave when it declined the three abandoned Crystal MCP shards.
HTTP rather than a bespoke framing because phase 3 is a phone: every
platform has an HTTP client, `curl` is a debugging tool everyone already
has, and Range requests are the obvious place resumption goes later.

Three routes at phase 1, four since 0038, all `GET`, all authenticated:

| route | answer |
|---|---|
| `GET /roots` | the snapshot's `merkle_roots` set, as JSON |
| `GET /burl` | the snapshot's bytes, with its SHA-256 and length |
| `GET /file/<sha256>` | one attachment's bytes, named by their own hash (added 2026-09-05, [0038](0038-re-hydration-is-a-fetch-by-content-hash.md)) |

**Amended 2026-09-07 (#437): "all `GET`" above described every route
this document had, and does not any more.** This table is now the
machine-to-machine surface specifically — every route on it still
answers JSON or bytes to a client that sets `X-Burl-Code` itself, and
that half of the claim is unchanged. §12 adds three more routes for a
browser, which cannot set a header: `GET /`, `GET /notes/<file>` and
`POST /session`. The third is this document's **one route that is not
`GET`**, and it is not a quiet exception — it is authenticated exactly
like every route in the table above (`Gate#admit`, unchanged, including
the rate limit) and it writes nothing to `@database`, which is what
"all GET" was ever standing in for. §12 states the whole of it; this
paragraph exists so a reader who stops at the table above is not left
believing a sentence this ADR no longer means.

`/roots` exists because of §2: **the shared-root question must be askable
before tens of megabytes move.** A client that already holds a related file
can ask what the host names, intersect it locally, and decide whether the
transfer is worth making — and phase 2 needs exactly that answer to
choose a base. Deciding it now is what keeps phase 2 from having to widen
the surface it inherits.

**There is no route that writes anything, and no route that drains
anything.** [#149](https://todo.sr.ht/~ninjapanzer/burl/149) made
reintegration read-only over MCP because "both answers to a conflict
discard something somebody wrote", and `mcp_spec.cr` asserts no tool name
matches `resolve|import|drain` so that adding one has to be a decision
rather than a drift. The same assertion is made here over the route table,
in the same shape, for the same reason. A new transport is not a reason to
relax it; it is a reason the rule now has two places to hold.

**Phase 2 is this endpoint pointed the other way, not a second endpoint.**
The machine that wants to drain fetches a snapshot from the machine that
has the changes, and runs the local engine on it. That keeps "a remote
drain" a drain the *fetching* machine chose, at its own screen, with its
own resolver — and it means burl never needs a push surface, an upload
route, or a way for one machine to cause a write on another. Anyone
tempted to add one should read this paragraph as the argument against it.

### 6. Nothing listens by default, and that is established by construction

Not a setting whose default is off; not an environment variable. There is
no code path from `burl-ui` to a listening socket, because the server is
not in the library `ui/` links:

- `Burl::Serve` lives in `backend/src/burl/serve/` behind
  `backend/src/burl/serve.cr`, which **`backend/src/burl.cr` does not
  require** — the same shape, and the same comment, as
  `backend/src/burl/mcp.cr`, which is "deliberately not required from
  `burl.cr`";
- the only thing that constructs a server is the `serve` verb of
  `Burl::CLI`, which someone has to type;
- the bind address defaults to `127.0.0.1`, so even the typed verb does not
  reach the network until somebody names an address that does. Reaching the
  LAN is always a second, explicit decision.

That is stricter than [0023](0023-icons-are-shaders-the-burl-carries.md)'s
dormancy, which is one compile-time constant, and deliberately so: 0023's
`ShaderFeature::ENABLED = false` argues that a switch belongs at compile
time rather than in an environment variable because "an environment
variable that could raise a security prompt would be a security prompt
somebody can be made to see". A listening socket is the same argument with
more at stake, and here there is not even a switch to find — the code is
absent from the binary that would be the interesting target.

A spec asserts the half that a future edit could quietly undo: that
`src/burl.cr` requires nothing under `serve`.

**Amended 2026-09-06 (#394).** The paragraph above described a binary
that had no serve entry point; `burl-ui` now has one, deliberately built,
because #323's own comment thread decided it should ship. What changed,
and what this section's original claim still gets right about it:

- **`burl.cr` is unchanged, and the boundary it drew moved rather than
  disappeared.** `backend/src/burl.cr` still does not require `./serve`
  or `./totp` -- `serve_spec.cr`'s "does not require the serve tree
  through `burl.cr`" example is the same example, renamed rather than
  rewritten, because it still checks something true and still stops a
  socket entering `burl-ui` *by accident*, as a side effect of some
  unrelated file pulling in more of `burl.cr` than it meant to. What it
  no longer checks is the whole of "does `burl-ui` link a listening
  socket" -- that question now has a second file with an answer.
- **The second file is `ui/src/burl_ui/app_serve.cr`, and it requires
  `burl-backend/burl/serve` directly** -- the identical one-line shape
  `backend/src/burl/cli.cr` has always used, rather than a require
  smuggled into `burl.cr` where nobody reviewing a change to `Notes` or
  `Database` would think to look for it. `packages.burl-ui` links
  `Burl::Serve::Host` now. `serve_spec.cr`'s renamed example asserts both
  requires exist exactly where they should and nowhere else this file
  checks, so a third file quietly gaining one, or `app_serve.cr` losing
  its own, is a spec failure rather than a silent widening -- the same
  role the original example played for one file, now played for two.
- **Nothing constructs a `Burl::Serve::Host` except a person's own
  click.** `App#start_serving!` is the one call site in `burl-ui`, and
  nothing calls it except the "Serve" action a person reaches from the
  system menu (`app_file_menu.cr`) and, once the panel is open, the
  "Start" button inside it. No setting defaults it on and no environment
  variable reaches it -- the same "somebody has to type it" shape this
  section already required of the CLI's `serve` verb, translated
  intact into "somebody has to click it."
- **The bind address is still `127.0.0.1` by default, in both binaries,
  and reaching the LAN is still a second, explicit decision on top of
  the first click.** In the UI that decision is a checkbox in the Serve
  panel ("Allow connections from other devices on this network"),
  unchecked unless the person at the screen checks it *before* pressing
  Start -- `App#start_serving!` reads it once, at the moment the server
  is actually constructed, and changing it afterward requires stopping
  and starting again rather than silently rebinding a socket already
  open. This is the CLI's own `--bind=ADDRESS` opt-in, translated the
  same way the click was.
- **Every other bound left standing in this section still holds
  unchanged**: the RFC 6238 passcode and its rate limit (§7), the host
  key and TOFU pinning (§10), the fact that nothing served writes
  anything (§1, §3) and so `Burl::Database::CheckpointBusy` was never
  this feature's constraint to guard against -- serving publishes a
  snapshot per request and a snapshot never checkpoints, which is §1's
  own correction of #323's original framing and did not need restating
  for the UI to inherit it.

**What this is not.** It is not "an environment variable that could
raise a security prompt", the shape ADR-0023 and this section both
already rejected -- there is no flag anywhere that turns this on, only a
menu action that *is* the on switch, exactly the way typing
`burl-backend serve` already was. And it is not this section's guarantee
quietly abandoned while still being cited: the citation above is this
paragraph, written the moment the code changed rather than found later
by someone reading `packages.burl-ui`'s actual dependency graph against
a document that had stopped describing it.

### 7. Authentication: RFC 6238, and an honest account of what it is

`Burl::Totp` implements RFC 6238 over `OpenSSL::HMAC`: HMAC-SHA1, a 30
second step, six digits, a ±1 step acceptance window for clock skew, and a
constant-time comparison. The secret is minted per **serve session** with
`Random::Secure`, lives in memory, is never written to the `.burl` and
never to disk, and dies with the process. Starting the server *is* the
pairing; a new session is a new pairing.

**What this actually is, said plainly: a rotating six-digit passcode, not a
second factor.** #323 is right that a shared secret has to exist before the
first code means anything, and right that reading it off the screen is a
manual pairing — but the secret being read off the screen here is the
*code*, not the seed, so the client never holds the seed and cannot
generate the next code. TOTP's rotation is doing all of the work.

That has one consequence, and it is not optional: **a rate limit is
load-bearing.** Six digits is a 10^6 space with a 30–90 second validity
window; unlimited guessing on a LAN exhausts it in minutes. The server
allows `MAX_ATTEMPTS = 3` failures per time step and then burns that step,
which puts an exhaustive search past 10^6/3 steps — decades — and makes
the limit, rather than the digit count, the thing that must not be dropped.
It is asserted by a spec for the same reason `wal_autocheckpoint=0` is
(0015): with one honest client, removing it changes nothing observable.

### 8. Discovery: the manual address is the product; mDNS is reserved, not chosen against

**mDNS/DNS-SD was never replaced and is still the answer.** Bonjour is
Apple's *implementation* of it; Avahi is Linux's; Android has
`NsdManager`. The work is registering a service type and browsing, not
picking a successor. Three ways to get there, and v1 takes none of them:

- **A hand-rolled responder.** Real work, not a weekend: probing and
  conflict resolution for the instance name, defending it afterwards,
  PTR/SRV/TXT/A answers, cache-flush bits and TTL discipline, and
  coexisting with the Avahi daemon that already owns UDP 5353 on most Linux
  desktops. And it is **structurally untestable by this project's gate** —
  measured on this host, 2026-09-04: a `nix` build sandbox has only `lo`,
  `IP_ADD_MEMBERSHIP` on `224.0.0.251` fails `ENODEV`, and a datagram to
  the group fails `ENETUNREACH`. TCP loopback works fine in the same
  sandbox, which is why everything else here *is* tested. A component
  `just check` cannot see is a component that rots, which is
  [#205](https://todo.sr.ht/~ninjapanzer/burl/205)'s finding one directory
  over: every scenario that had no expectations file turned out to be
  unfinished rather than deliberate.

  **That "structurally untestable" claim was measured false on
  2026-09-06 (#397), and the measurement above is not what was wrong with
  it.** The sandbox numbers reproduce exactly -- uid 1000 `nixbld`, an
  empty capability set, only `lo`, `ENODEV` and `ENETUNREACH`. What was
  never tried is **nesting**: `unshare(CLONE_NEWUSER|CLONE_NEWNET)`
  succeeds *inside* the sandbox, and there the process is root with
  `CAP_NET_ADMIN` over a stack of its own. burl's own responder and
  browser, in two network namespaces joined by a veth pair, exchange a
  packet and round-trip an A record **inside a real `nix build`**, with
  `crystal`, `iproute2` and `util-linux` as its only inputs. The
  `ENODEV`/`ENETUNREACH` pair is a **routing** symptom, not a
  device-capability one: adding a `224.0.0.0/4` route over `lo` removes
  it.

  So the bullet above is retired on its own terms, and the two other
  objections to a hand-rolled responder are **not** -- probing, conflict
  defence and Avahi coexistence are all still real, and they are now
  ordinary work rather than unverifiable work. The prototype does not
  probe (RFC 6762 §8) and will answer for a name another machine owns,
  which is the largest gap between it and something shippable.

  Two limits, kept because they are the point. Namespaces prove the code
  and not the network: on this host's own wifi, responder and browser
  both on it, **zero packets were seen** -- same binary, so environment
  rather than code. And making that run a *check* would put unprivileged
  user namespaces, which are host policy rather than a flake input, into
  this project's gate; it is `just discovery397` until somebody decides
  otherwise.
- **A shard.** Not surveyed, and said plainly rather than dressed up as a
  finding: the measurement above rules a responder out of v1 whatever
  implements it, so a survey would have decided nothing. **That reason
  is gone as of #397 and a survey is now the first thing to do.** If discovery is
  picked up later this is the first thing to do, against 0015's bar for
  the MCP shards — a dependency this project takes has to be alive.
- **`avahi-publish`.** Not on `PATH` on this host; a `nix shell` provides
  it, which is itself the finding — it would be a runtime dependency
  across a process boundary, "the one dependency shape this project has
  never taken" (0015, declining a Node or Python MCP server for exactly
  this).

**And the manual path is not a consolation prize.** mDNS is frequently
blocked or rate-limited on guest and enterprise networks, and background
browsing on a phone is platform-restricted in ways Avahi never was. So
"type the host's address" is the only path that always works, which makes
it the one to build first regardless of what discovery eventually ships.

Reserved now so a later responder is additive rather than a renegotiation:
the service type is **`_burl._tcp`**, and the TXT keys are `v=1` and
`name=<label>`. Deliberately **not** in TXT: any root hash. A root is
behind authentication (§5) because it lets its holder test "did you ever
hold this exact tree", and a multicast announcement is the opposite of
behind anything.

Until then, a host that wants to be discoverable can say so with the tool
its own OS already ships, which the how-to documents rather than the tree
depends on:

    nix shell nixpkgs#avahi -c avahi-publish -s "$(hostname) burl" _burl._tcp 7373

### 9. The client verifies before it keeps

`GET /burl` answers with the snapshot's length and its SHA-256. The client
writes to a sibling temporary, checks both, and `rename(2)`s into place,
refusing to overwrite an existing destination — the same discipline
`#publish_copy_to` and `#save_copy_to` already hold on the other end.

This is not ceremony. A truncated `.burl` is a plausible-looking SQLite
file with its ZIP tail cut off: `sqlite3` may well open it, and the failure
surfaces later as missing pages or a tail no `unzip` can find. "The
transfer did not report an error" is not a check.

### 10. Host authentication: a fingerprint, with a symmetric key behind it

*Added 2026-09-05. Closes the first § Security bullet; does not close the
second.*

The gap was stated here as a bounded claim: "the code authenticates the
client to the host, and not the host to the client… the natural fix is
the SSH model — a host key whose fingerprint is shown beside the code,
pinned on first use." That is what is built, and one substitution inside
it has to be named rather than glossed.

**SSH's host key is asymmetric and burl's cannot be.** In SSH the client
holds only a public half, the server proves possession by signing, and a
client that has never connected can verify a fingerprint told to it out
of band while learning nothing secret. Measured on Crystal 1.19.1 rather
than assumed: the stdlib's `openssl/` directory is `algorithm, bio,
cipher, digest, error, hmac, lib_crypto, lib_ssl, md5, pkcs5, sha1, ssl,
x509` — there is **no `EVP_PKEY` binding anywhere in it**, no signing
primitive and no Ed25519. §5's "zero new dependencies" and 0015's bar for
taking one both apply, and hand-writing FFI to a signing API is not a
thing to do in passing.

So the mechanism is symmetric:

- The host holds 32 secret bytes in
  `${XDG_CONFIG_HOME:-~/.config}/burl/serve_host_key`, mode `0600`,
  minted on first `serve`. **Outside the `.burl`**, for `DeviceId`'s
  reason and #224's: a secret a file carries is a secret every copy of
  that file carries, so a host key inside the database would identify a
  lineage of files rather than a machine — the failure §2 exists to stop.
- The fingerprint is `SHA256:<unpadded base64>` over a domain-separated
  hash of that key: **OpenSSH's own spelling**, so it needs no
  explaining. `serve` prints it immediately above the first code.
- `GET /host` hands the key over **behind the gate**, and the client
  derives the fingerprint from the bytes it received. The host never
  states its own fingerprint — that would be a claim compared against
  itself.
- The client pins `<host> <fingerprint>` in
  `${XDG_CONFIG_HOME:-~/.config}/burl/known_hosts`, keyed on host and not
  on port, and a change is a refusal naming both fingerprints and the
  file. `--fingerprint=` compares against what is on the host's screen,
  which is the only check that covers a *first* use.
- Every admitted response carries `X-Burl-Host-Proof`, an HMAC over a
  nonce the client chose, checked before a byte of a fetch lands. That is
  what stops a splice — `/host` relayed to the real machine, `/burl`
  answered by somebody else.

**What it buys.** A machine that is not this one cannot produce bytes
hashing to this fingerprint, so a mistyped address, or a future
`_burl._tcp` name somebody squats, is caught before any database moves.
And it gives trust-on-first-use teeth *across sessions*, which the TOTP
seed could never do: that seed is minted per serve session (§7), so under
it every connection is a first connection and a pin would mean nothing.

**What it does not buy, and both are the same sentence.** It does not
survive an eavesdropper: anybody reading one honest exchange off the
cleartext LAN learns the key. It does not survive a live relay: an
attacker in the path forwards the code and echoes the key back. Neither
is a regression — that eavesdropper already has the whole `.burl` — and
both are answered by TLS, which § Security already said should arrive
with host authentication and has not. **Until it does, §10 defends
against an impostor that is not also in the path.**

**One ordering is deliberate and worth defending.** The code reaches the
host before the host is verified, because `/host` is gated and something
must speak first. It costs nothing that was not already spent: the
channel is cleartext, so the code is on the wire in either ordering. The
alternative — an ungated `/host` — would hand the key to every stranger
on the network and make the fingerprint prove nothing at all.

### 11. Phase 2 is two verbs, and neither of them applies

*Added 2026-09-05.*

§5 said "phase 2 is this endpoint pointed the other way, not a second
endpoint", and that held: no route was added, no MCP tool was added, and
the merge engine was not touched beyond one method that answers an
existing question from a wire instead of from an attached database.

    burl-backend related PATH URL --code=…            # downloads nothing
    burl-backend pull PATH URL DEST --code=…          # fetches, reports, applies nothing
    burl-backend merge PATH DEST                      # applies -- and predates all of this

**The ordering is the design.** `related` and `pull` both ask `/roots`
*first* and run `Import.shared_base` on the answer, so an unrelated host
costs two small requests instead of a snapshot — which is the whole
reason §5 made `/roots` a route. Then the host is verified (§10) and the
bytes are checked (§9). Then `Import.report` runs on the file that
landed, and **that is where `pull` stops.**

**There is no network verb that applies.** Applying is `merge`, which
takes a local path and cannot name a host if it wanted to, so a remote
drain requires a second command about a file on this disk. #149 kept
reintegration read-only over MCP; §5 held the same line over the route
table; this is the third place the rule holds, and it holds by there
being nothing here to relax. A conflict `pull` predicts is still not
queued — nothing has been applied — and a conflict `merge` queues is
still unanswered, because both answers discard something somebody wrote.

`Import.shared_base` is a second implementation of `.discover_base`'s
rule, and that is a thing to be nervous about: one intersects an attached
database in SQL, one intersects a JSON array off a wire, and neither can
be the other. They are kept honest by a spec that fetches a snapshot,
predicts the base from `/roots`, previews the real drain, and compares —
not by the comment saying they agree. Its refusal is deliberately
*wordier* than `.discover_base`'s, because §4's two meanings ("never
related" or "the tree you parted at was pruned") are what a person on a
network needs and `.discover_base`'s sentences are written to a length
budget for the file browser's hint line, which a render rule enforces.

### What a remote merge records locally

Nothing had to answer this before, because §3 only settled the *host*
side: a fetch writes nothing to the served database. The client side:

**A remote merge records exactly what a local merge of the same bytes
records, and not one row more.** An `imports` row, the retained
pre-import root, the merged root, the queued conflicts. No `source_kind`
of its own — the engine cannot tell whether the file in front of it
arrived by `cp`, a USB stick or a socket, and giving it a way to tell
would put transport knowledge in the merge engine, which is precisely
what phase 2 was supposed not to need.

**Nothing names the host.** Not the URL, not the fingerprint, nowhere in
the file — asserted over the bytes rather than over a column list. The
rejected alternatives below already argued why: anything written into a
`.burl` is inherited by every `cp` of it, so a note of which machine this
came from would be a claim every copy made about a machine most of them
never met. What the client legitimately keeps — the address, and now the
pin — lives in `known_hosts`, outside the database, where machine state
belongs.

**One correction, found by driving the real binary rather than the
specs.** "A remote merge mints no `published_copies` row" is true and is
not the whole truth: a `published_copies` row lives *inside* the `.burl`,
so a snapshot of a file this database once published **inherits** one —
#224's "whatever home stamps into a file is copied along with the file",
arriving by network instead of by `cp`. The drain then takes the stamped
fast path and advances that lineage's record, which is correct, because
it really is that copy's lineage and the transport had no say in it. The
rule that survives is the narrower one: **the network mints no lineage in
either direction; it can only carry one that already existed.**

### 12. A browser reaches the same server, through a cookie traded for a code

*Added 2026-09-07 (#437).*

Every route above answers a client that can set `X-Burl-Code` — `curl`,
`fetch`, `pull`, the panel's own future companions. A browser typing an
address into its bar cannot: it sends no custom header, so every route
answered a browser with a refusal, and there was nothing to look at even
if it had not. #437 asks for the LAN address to be openable in an
ordinary browser, on another machine, without putting the code in the
one place `CODE_HEADER`'s own comment already ruled out — the query
string, which lands in proxy logs, shell history and the address bar
itself.

**The shape: `GET /` is a code-entry form, `POST /session` trades a
correct code for a cookie, and the cookie is accepted anywhere the
header is.** Three routes, all still gated, none of them a second
authentication scheme:

- `GET /` answers the code-entry page to anyone, and the browsable index
  — every note, linked, over `Burl::HtmlExport` unchanged — to a client
  the existing gate has already admitted, by cookie or by header. It is
  the one route with something to say to nobody, which is why it is
  answered before authentication rather than behind it.
- `GET /notes/<file>` is one note's page, at the exact filename
  `HtmlExport.filename_for` already gives it. Reusing that module rather
  than writing a second HTML renderer is the whole of the reuse #437
  asked for: the index links to `notes/<file>` and a note's own nav links
  back to `../index.html`, so serving those two paths dynamically at `/`
  and `/notes/<file>` reproduces the static export's layout with no href
  rewritten anywhere. `Web` (`backend/src/burl/serve/web.cr`) is the
  small amount of chrome a static export never needed: the login form,
  and an attachments list wired to `/file/<hash>` — `Burl::HtmlExport`
  itself renders no attachments (a static export has no `/file/<hash>` to
  link one to), so this is new, not reused.
- `POST /session` is the one route in this table that is not `GET`, and
  §5's "all GET" is a claim about **routes that write**, not about the
  HTTP verb for its own sake — the same distinction §5 already draws
  between "GET" and "read". A code posted here is spent through
  `Gate#admit`, unchanged, exactly as it would be against any other
  route; what a success does differently is mint a cookie, entirely in
  memory (see below), rather than answer a request. Nothing here opens a
  transaction against `@database`, so §3's "the served database is not
  modified by any request" is unbroken by a verb that is not `GET`.

**The cookie is minted from the gate's own secret, not stored anywhere.**
`Gate#mint_session` returns `<nonce>.<HMAC-SHA256(secret, label:nonce)>`;
`Gate#valid_session?` recomputes the same HMAC and compares in constant
time. There is no session table, no store to bound or clean up on a
timer — the "session store" is the TOTP secret itself, which already
lives in memory only and already dies with the process (§7). A token
minted against one process's secret cannot verify against another's, so
a restart is a fresh secret and every outstanding cookie stops working
on its own, with no revocation list to consult. That is ADR-0034 §7's
"starting the server *is* the pairing; a new session is a new pairing"
applied to the cookie exactly as it already applies to the code.

Cookie attributes: `HttpOnly` (no script reads it), `SameSite=Strict`
(no cross-site request carries it), `Path=/`. Deliberately **no
`Secure`**: the channel is cleartext (§7, and the Security section
below), and a browser silently refuses to *send* a `Secure` cookie back
over plain HTTP — setting it would mint a cookie that never returns
rather than one that is any safer. Deliberately no `Max-Age`/`Expires`
either, which is the one default below that is a recommendation and not
a fact forced by the rest of the design.

**The decision that is Paul's, not the implementer's: how long the
cookie should survive.** A cookie is a longer-lived credential than the
30-second code it was traded for — every other request on this server
re-proves possession of a code that just rotated, and a cookie
deliberately does not. The default shipped here is the narrowest one
that still does the job: a browser-session cookie (no `Max-Age`, gone
when the tab or browser closes) whose *server-side* validity is bounded
by the TOTP secret's own lifetime, which is one serve session. Nothing
about the mechanism stops a longer `Max-Age` — the HMAC would still
verify — so the choice was made on the same "pairing again is starting
again" reasoning §7 already states rather than on a technical
constraint. **This sits beside the still-open #406 and #421** (note 78,
2026-09-07, both `needs:paul`): #406 asks whether the per-session secret
itself survives as a TOTP seed or becomes something else (a diceware
passphrase keying an encrypted channel), and #421 asks what a returning
guest's standing trust should mean at all. Neither changes what this
section builds — the cookie is bound to *whatever* per-session secret
`Gate` ends up holding, named abstractly rather than as "the TOTP
secret" everywhere it is discussed above for exactly this reason — but
both bear on whether "one serve session" is the right lifetime for a
*browser* credential specifically, as opposed to the six-digit code a
person retypes without thinking about it. Flagged here rather than
decided; overrule cheaply by changing `Max-Age` in
`Host#serve_session_exchange` and this paragraph together.

**What this does not do.** It does not add a second authentication
scheme — a cookie is exactly as strong as the code that minted it, never
stronger, and `Gate#valid_session?` proves nothing `Gate#admit` did not
already prove once. It does not touch §7's rate limit (a code spent at
`POST /session` counts exactly as one spent anywhere else) or §10's host
key (the cookie authenticates the *client* to the gate, the same
direction the code already did; §10's fingerprint is a separate,
unchanged claim about *the host*). And it does not write: the attachment
links `Web.attachments_fragment` builds read `Blobs`' existing
tier-1-hashing path (`Blobs#hash_for_sqlar_name?`, added alongside this)
and tier 2's stored `files.content_hash`, both already in-memory
lookups §3 already permits, never a new column and never a write to
`@database`.

## Security, as bounded claims

Stated as limits rather than left to be found. The premise — one trusted
LAN, a code visible on the host's screen — is a reasonable v1, and these
are the edges of it:

- **The code authenticates the client to the host, and not the host to the
  client.** Nothing stops another machine on the LAN answering on an
  address you typed, or (once discovery exists) advertising itself as your
  burl. The natural fix is the SSH model — a host key whose fingerprint is
  shown beside the code, pinned on first use — and the pairing display
  already has the place to put it. ~~Not built.~~ **Built 2026-09-05,
  with a symmetric key rather than a signature; §10 states what that
  substitution does and does not prove.** The residual claim is narrower
  and still real: it defends against an impostor that is not also
  eavesdropping or relaying, and both of those want the next bullet.
- **The channel is not encrypted.** The `.burl` crosses the network in the
  clear. TLS was considered and left out of v1 deliberately: with no way
  for a client to verify a certificate, TLS here would encrypt without
  authenticating — a real but partial gain that needs key management the
  trusted-LAN premise does not fund. It becomes worth having at the same
  moment host authentication does, and should arrive with it.
- **Anyone who can see the host's screen can fetch the database.** That is
  what "read the code off the screen" means, and it is the intended
  property, not a gap.
- **The code is a passcode, not a factor.** §7.
- **`/roots` discloses root hashes to an authenticated client.** They carry
  no content — a root is a SHA-256 over a serialisation — but they let a
  holder test whether a given tree was ever held here. Behind the same
  authentication as the file itself, which is the bound.
- **A snapshot is a whole database.** There is no partial or subtree serve,
  and a code that reaches the file reaches all of it, attachments included.
- **A session cookie is a longer-lived credential than the code it was
  traded for** (§12, #437). Every other request re-proves a code that
  just rotated; a cookie deliberately does not, for as long as the tab
  stays open and the serve process stays up. It buys the browser nothing
  the code could not already buy — `Gate#valid_session?` proves no more
  than `Gate#admit` did the moment the cookie was minted — but it buys it
  for longer without asking again, which is the trade §12 states rather
  than hides.
- **Said plainly, because the bullet above states the shape and not the
  number: a stolen cookie gets the whole database, for as long as this
  serve session runs, over the same unencrypted LAN channel the code
  already crossed in the clear** — where the code it was traded for was
  good for thirty seconds and one machine's screen. Nothing here widens
  *what* is exposed (§ above, "a snapshot is a whole database" already
  covers a code-holder) — this bullet is about *how long a single theft
  keeps paying*, which changed the moment a credential stopped rotating.
  This is the sentence #406 and #421 are easier to answer with in hand
  than with it left implicit in §12's own reasoning.

## Consequences

- **The retention policy became a networking parameter** (§4). Nothing
  needed to say that before, because nothing left the machine on its own.
- **Serving costs a full database copy per fetch** — 0017 measured 35–44 ms
  on a 39 MB `.burl` — plus that much spool space for the length of the
  transfer. The snapshot is unlinked as soon as it is open, so a crash
  leaves nothing behind and a failed transfer cleans itself up.
- **Two clients fetching between edits get byte-identical files.** 0017
  made the tail a pure function of the notes, so a `.burl` published twice
  from one state is the same bytes. Under §2 that is fine and under a
  lineage model it would have been a puzzle: they are related to the host
  and to each other because they share every root, and nothing has to
  decide which of them is "the" copy.
- **`burl-mcp` is untouched** and reintegration stays read-only there
  (#149). Nothing in this ADR adds an MCP tool, and §5's route assertion is
  a second guard of the same rule rather than a relaxation of it.
- **`ui/` called none of it at the time this was written, and that
  stopped being true 2026-09-06 (#394).** The sentence below was the same
  one 0017 had to write for `#publish_copy_to`, kept here rather than
  deleted because the "separate work" it anticipated is exactly what
  landed and where: a "Serve..." menu entry (`app_file_menu.cr`), a panel
  showing the code and the fingerprint and stopping the server
  (`app_serve.cr`), and a footer status line for as long as it runs
  (`Footer.serving_status`, `app_footer.cr`) -- the three UI questions
  this bullet named unanswered. See §6's own 2026-09-06 amendment for the
  mechanism and its bounds.
- **The server is a second writer in 0015's sense and a very light one.**
  It opens the database through `Burl::Database` like everything else, so
  it inherits `busy_timeout`, `wal_autocheckpoint=0` and the `flock`
  unchanged — but it never calls `#save`, so it never checkpoints, and
  never enters `#rebuild_lean_tail`'s window at all.
- **`Database#publish_snapshot_to` is a second publication verb**, and the
  two share one private writer so a snapshot and a published copy cannot
  drift into being different documents — the same argument 0017 made when
  `#save_copy_to` and `#publish_copy_to` were joined.
- **`ui/` gained a companion, and it is the same trade §12 states about
  itself: a browser reaches only what the code already reached** (#437).
  `Burl::HtmlExport`, previously reachable only from "Export HTML..." to
  a directory, now also answers a live request; nothing about what it is
  willing to render changed, and neither did its own gap (an inline
  `![img](...)` in a note body does not resolve against an attachment in
  either caller — a pre-existing limitation of that module, not one
  §12 introduced).
- **`Serve::Blobs` gained the forward direction of its own lookup**
  (`#hash_for_sqlar_name?`, #437): a tier-1 attachment's content hash, by
  name, hashing one row rather than `#index!`'s rescan of every row this
  session has not yet seen. Read-only and in-memory, the same bound
  `#index!` already held; it exists because a note page's attachments
  list needs exactly one row's hash where a by-hash *request* needs the
  reverse.

## Rejected alternatives

### Serving the live `.burl`

Cheaper by exactly one file copy, and it inherits every concurrency
question #311–#320 spent a day on plus the torn-read window 0017 measured
at one copy in three. There is no version of "serve the live file" that is
safe, because the hazard is not a race that can be locked out — it is that
a reader taking thousands of reads of a file being written assembles a torn
copy out of untorn writes. 0017's whole point.

### Minting a lineage per fetch, so each client keeps the stamped fast path

`#publish_copy_to` on every request. It would give each fetched file a
`published_copies` row and a `fork:<copy_id>` pin, so `Import` would take
its stamped fast path rather than discovery.

Rejected on three counts. It makes an authenticated network request a
**durable write with unbounded retention** on somebody else's database
(§3). It puts the network handoff back on the stored-side path this
decision exists to leave. And what it buys is smaller than it looks: 0026
says of base selection that "an older one costs a bigger diff and more
conflicts, never a wrong merge" and that the ordering is "a *quality*
choice, not a correctness one". Paying a permanent GC root per fetch for a
quality difference is the wrong trade.

### A pairing identity carried by the transport

#323 suggests the pairing carry enough identity to answer "which side is
this" before phase 2 needs it. Rejected, and the reason is #224's: anything
written into the served bytes is inherited by every `cp` of them, so an
identity minted at handoff time identifies a *lineage of files* and never
a file. Anything kept outside the bytes — a client-side note of which host
a file came from — is a second, unhashed truth about a file that may not be
the file that later shows up. Both are the shape that produced #195, #218,
#219 and #224.

What a client may reasonably keep is the *address it fetched from*, as a
convenience for fetching again. That is a fact about the client's own
history and evidence about nothing.

### TLS in v1

§ Security. It would encrypt without authenticating and needs key
management the premise does not fund; it should arrive together with host
authentication, not before it.

### A hand-rolled mDNS responder in v1

§8. Real protocol work, a fight with the Avahi already on the machine, and
— measured — nothing `nix flake check` can execute.

### An `--enable-network` setting, or a `BURL_SERVE` environment variable

Both were considered as the "nothing listens by default" mechanism and both
are weaker than absence. A setting is a promise that both values work; an
environment variable is a path a typo can reach. §6 removes the code from
the binary that matters instead.

## More information

- Ticket: [#323](https://todo.sr.ht/~ninjapanzer/burl/323); §12 is
  [#437](https://todo.sr.ht/~ninjapanzer/burl/437).
- Note 78 (2026-09-07, `burl-burl`) carries #406 and #421, both
  `needs:paul` and both named in §12 as sitting beside its own cookie-
  lifetime default without deciding it.
- [0017](0017-atomic-publication-not-an-atomic-save.md) owns publication
  and is why the live file is not served.
- [0026](0026-merkle-roots-are-named-roots-with-lifecycles.md) owns
  `merkle_roots` and `Import.discover_base`; its 2026-08-24 amendments are
  the history that made §2 the decision rather than a preference.
- [0015](0015-mcp-server-and-two-writer-burl.md) owns the two-writer
  `.burl` and #149's read-only reintegration rule.
- [0016](0016-sync-stable-ids-and-content-blocks.md) §7 called for "LAN
  peers first, cloud as a carrier" and listed "discovery, pairing,
  authentication, framing, resumption" as the transport's cost. This is
  the first instalment of it, and resumption is still unpaid.
