# 0038. Re-hydration is a fetch by content hash, and the digest is the whole of the trust

## Status

Accepted — 2026-09-05. Built: a fourth route (`GET /file/<sha256>`),
`Burl::Serve::Blobs`, `Burl::Serve::Rehydrate`, `Attachments#fill!` with
the digest gate inside it, and two verbs — `absent` and `rehydrate`.

Closes [0037](0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md)
§8's "not built", and answers the two questions that section left open by
name: what `role` a re-hydrated `note_files` row carries (§2), and
whether the bytes go back to the tier they came from (§3).

Extends [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
by one route, under its own §5 rule rather than around it, and inherits
its trust model (§10's pinned fingerprint, §7's code) unchanged. It
adds **no second trust model**, which is the property §4 below exists to
keep true.

## Context

[#337](https://todo.sr.ht/~ninjapanzer/burl/337) asks for the way back
from #333's stripped export, and is right that the missing half is small:

> a client holding a light copy asks a host that still has the bytes for
> one content hash; it verifies the answer against that hash before
> keeping it, so it trusts the host for **availability and nothing else**
> — which is the entire point of a content-addressed handle.

That is exactly what is built. Almost everything below is about the
three decisions #333's report named as undecided and about one cost
nobody had costed.

### The handle really is computable by a stranger, and that is checkable in one line

The claim the whole design rests on is that `files.content_hash` in a
stripped `.burl` is the SHA-256 a peer holding the original bytes would
compute for itself. Measured, on the real binaries, 2026-09-05 — a
40,000-byte file attached through `burl-mcp`, exported with
`burl-backend snapshot --without-attachments=true`, then asked for:

    $ sha256sum photo.bin
    b180133b8e76afb433de7f572d3ca15ad7eee2b166d7ccf0a68bddb688e165e9
    $ burl-backend absent light.burl
    {"content_hash":"b180133b…e165e9","name_hint":"photo.bin",…}

Two programs, no shared state but the bytes. 0037 §2 argued this when it
chose to mint the handle by hashing rather than to invent an identity;
this is the first thing that depends on it.

### The expensive half is the one the schema does not index

#337's shape assumes a host can look a hash up. **For tier 1 it cannot.**
`sqlar` has no content hash — [#60](https://todo.sr.ht/~ninjapanzer/burl/60)
says so, 0037 §Context measured it — and tier 1 is where every attachment
the desktop app can produce actually lives, because `Attachments#add`
sends everything at or under 64 MiB there and `Settings`' link threshold
is capped at exactly 64.

So the only way a host can answer a by-hash question about tier 1 is to
redo what `Burl::Strip` did on the way out: inflate every `sqlar` row and
hash it. That is O(bytes in the archive) **per question**, and the
questions arrive one per absent attachment — forty handles against forty
blobs is 1,600 inflations if nothing is kept.

The tempting fix is to store the hash next to the row, and it is
foreclosed twice over: 0037 §2 already refused a `content_hash` column on
`sqlar` (a schema change and a migration in every `.burl` anybody has),
and 0034 §3 forbids a fetch writing anything to the served database at
all. §5 below is what is done instead.

## Decision

### 1. A fourth route, and a by-hash fetch is a read

    GET /file/<sha256>   one attachment's original bytes

0034 §5's rule is that `ROUTES` takes the same assertion `mcp_spec.cr`
puts on the MCP tool table (#149): no name may match
`resolve|import|drain|upload`, so adding one has to be a decision rather
than a drift. This is that decision, made once and written down.

**It is a read in the strongest sense the table has.** The client already
holds the handle; it names the bytes by their own SHA-256; it checks the
answer against that hash before keeping it. Bytes move in the same
direction the other three routes move them, the host is asked for
something it already has, and nothing about the request can change what
the host holds. It also discloses strictly **less** than `/burl` behind
the identical gate — `/burl` hands over the whole database, attachments
included, and always has.

`ROUTES` grew to four and the pattern is unchanged. The fourth entry is
written `"/file/:hash"` because the resource *is* its hash and there is
one per attachment; the placeholder hides nothing from the assertion,
which is about verbs and not about arity.

**A hash is validated before the database is asked.** Sixty-four
lowercase hex characters, or a 400. Not defensive tidying: §5's index
means a *miss* costs a pass over every tier-1 blob, so an unfiltered path
segment would be a way for a holder of the code to spend the host's CPU
on questions that could never have matched.

### 2. Re-hydration writes no `note_files` row, so `role` is not its question

0037 §8 asked "what `role` a re-hydrated `note_files` row carries when a
peer holds several". The answer is that there is no such row to carry
one: **the rows are already there**, the strip preserved them, and
`#fill!` writes `file_chunks` and updates two columns of `files` and
touches nothing else.

That is not a dodge, because the reason generalises. `role` describes the
relationship between a note and a file — the capacity in which this note
attaches this file — and the bytes are addressed by content, shared by
every relationship that names them. A blob attached under `embedded` and
a future `preview` is **one** `files` row with **one** set of chunks, so
one fetch makes both present and neither role is a thing re-hydration
could sensibly choose. A design in which re-hydration picked a role would
be a design in which the bytes hung off `note_files`, which is not this
schema and would lose the dedup tier 2 was built for.

Two consequences follow and both are asserted rather than described:
`Attachments#absent_handles` returns **one row per `files` row**, not per
`note_files` row — a list that repeated a shared blob would make a caller
fetch it twice or remember not to — and a spec plants a second
`note_files` row with `role = 'preview'`, re-hydrates, and checks that
both rows read present, that one fetch was made, and that the roles are
byte-for-byte what they were.

### 3. The bytes come back to tier 2, and the reason is that nothing knows where they were

0037 §2 named this cost when it chose to promote rather than hollow out:
"a re-hydration would put the bytes back in tier 2 rather than tier 1".
It is accepted here, and the argument is stronger than "the content is
identical and the hash proves it".

**A stripped `.burl` cannot tell a promoted tier-1 handle from a native
tier-2 one.** Both are a `files` row with `size_stored = 0`,
`codec = 'stored'` and no chunks — 0037 §2 made absence one shape *on
purpose*, so that the predicate recognising it would be one expression
and a re-hydration would have one shape to fill. Which tier the bytes
left from is therefore not a fact the light copy holds. "Put it back
where it was" is not something this file could do; putting a small file
in `sqlar` would be a **guess from its size**, not a restoration.

And the guess would lose things the promotion did not:

- **Dedup.** `sqlar`'s primary key is `notes/<note_id>/<filename>`, one
  row per note. A blob four notes share is one `files` row and four
  `note_files` rows in tier 2, and would be four copies of the bytes in
  tier 1. A 200 MiB video shared by four notes would cost 800 MiB to
  "restore".
- **Per-note filenames.** `sqlar` names a row by note *and* filename;
  tier 2's name lives in `files.name_hint`, which is per file. After a
  strip, two notes that attached identical bytes under different names
  share one name — so a round trip would write the same filename into
  both notes and call it a restoration.
- **One shape, again.** Tier 2 begins above 64 MiB, so a stripped tier-2
  file *must* stay tier 2. A round trip would need a size test, which is
  two paths where absence has one — 0037 §2's property, undone by the
  thing it was written to enable.

**Amended 2026-12-12 (#418-b, plan 280): the second bullet no longer
holds.** Since format v44 each note's name lives in its own
`note_files.filename` (Paul, REVIEW 2402, 2026-12-08: *"each note keeps
its own name"*). The strip keeps those rows, and re-hydration does not
touch them (§2), so after a strip and a re-hydration each note still
shows the file under its own name. The decision stands on the other two
bullets: putting the bytes back in `sqlar` would still undo the dedup,
and would still give absence two shapes.

What this costs, stated rather than buried: **a re-hydrated `.burl` is
not the file the strip was taken from**, and `sqlite3 file.burl -A l`
lists nothing for a re-hydrated attachment. ADR-0011's recovery ladder
still covers it — tier 2's rung is the short Python `sqlite3` + `zlib`
snippet — but it is a rung down from where those bytes started. Anybody
who wants the tier-1 file back has the original, which is the file the
strip never touched.

The row it does leave is **the row `#add_chunked` would have written**:
same chunking, same per-file codec decision, same `size_stored`
arithmetic. A spec compares the re-hydrated row against the host's own
row for the same bytes rather than against a second reading of itself.
That is 0037 §5's reason for `Fetched` not being a `Presence` member,
made real: a fetched file *is* present, and afterwards nothing in the
schema says how it arrived.

### 4. The digest gate is inside the write, and it is the only trust there is

`Attachments#fill!` is the one door bytes can enter a database through,
and it refuses anything that is not what the handle names **before it
opens a write window**:

- the length first — free, fires before a SHA-256 over 64 MiB, and names
  the likelier failure ("this is a different file") in its own words;
- then `Digest::SHA256.hexdigest(bytes)` against `files.content_hash`;
- and only then `BEGIN IMMEDIATE`.

So a refusal leaves the row **exactly as absent as it was**. There is no
half-written middle to be in: the chunks for one file go in inside one
transaction, which is `#add_chunked`'s own shape and its own reason — "a
half-written file is exactly the state `#open_bytes` could not
distinguish from a truncated file", and here it would also be a `.burl`
that had stopped being honestly absent without becoming present.

**In the write rather than in the caller, and that placement is the
decision.** A check in `Serve::Rehydrate`, or in the CLI verb, would be a
property every future caller had to remember; a check here is a property
of the database. `Serve::Client.blob?` deliberately verifies nothing at
all, and says so in its own comment, so that nobody can later mistake it
for sufficient.

**What the gate defends against is not what host authentication defends
against**, and the two are easy to collapse into one. 0034 §10 answers
*which machine*: a pinned fingerprint and an HMAC proof over a nonce the
client chose. It cannot answer *which bytes*, and §10 is explicit that it
does not survive a live relay. The spec builds exactly that adversary — a
host with a real `HostKey`, an honest `/host`, a proof that verifies, and
a `/file` that answers with somebody else's 20,000 bytes — and the
re-hydration refuses it with `file_chunks` still empty and every
attachment still `Absent`. **The digest is the only thing standing
between a pinned, proven, authenticated host and a `.burl` full of the
wrong file.**

An honest burl host cannot trip it, and that is worth saying plainly
rather than treating as a gap in the testing: a content-addressed lookup
answers with bytes it hashed itself, so corrupting a blob on the host
makes it answer 404 rather than answer wrongly. The arm reachable from a
real binary is the length one, and it was driven that way (see
§Consequences).

### 5. A fetch still writes nothing to the host, and the tier-1 index is what that cost

0034 §3 is the strongest thing burl's first network surface says about
itself: `#publish_copy_to` would mint a `published_copies` row and a
`fork:<id>` pin, and a pin is a **GC root**, so serving through it would
make an authenticated read a durable write with unbounded retention.
Nothing about this route changes that, and one thing threatened to.

The §Context cost — hashing every `sqlar` row to answer a by-hash
question — has an obvious cure that is 0034 §3 broken. So the index lives
**in the process**: `Burl::Serve::Blobs` keeps `content hash -> sqlar
name` for the life of one serve session and dies with it. Two properties
make that safe rather than merely fast:

- **It is keyed on `sqlar.name`, a primary key**, so a miss rescans for
  names it has not seen. An index taken once at startup would be wrong
  about the owner's own file — silently, for as long as the process ran —
  the moment they attached something. A spec adds an attachment to a
  running host and fetches it.
- **A row deleted underneath it costs one failed lookup**, not a wrong
  answer: `#bytes?` reads the row back by name and treats a missing one
  as a miss, dropping the stale entry as it goes.

**Amended 2026-12-05 (PULLATTACH, note 2202): the in-process index is
gone.** It was wrong about a *replaced* attachment. `Attachments#replace`
deletes the row and inserts one under the same `sqlar.name`. The index
had already hashed that name, so it never hashed the new bytes: every
fetch of the new hash missed until the host restarted, and a pull by
diff stopped with "no longer holds attachment". The old hash still
pointed at the name, so it would have been answered with the new bytes.
Since v20 (ADR-0042) every `sqlar` row carries `content_hash`, written
at insert and indexed, so `Blobs#open?` now looks the hash up there,
as it already did for tier 2. The cost this section argued about is one
index lookup, and nothing is kept between requests. A spec replaces an
attachment on a running host, then fetches the new hash and the old one.

`shortcuts` is deliberately not consulted. A shortcut's bytes were never
in any `.burl` — it is a path into somebody's filesystem — so answering
from one would turn an authenticated read of a database into an
authenticated read of the host's disk, which is a far larger claim than
the code on the screen was offered for.

**And a blob is read out of the live database, which is not 0034 §1
broken.** §1's rule is that the *file* is never served, and its reason is
specific: a whole-file read of a live `.burl` assembles a torn copy out
of untorn writes — ADR-0017 measured roughly one copy in three. That is a
property of `read(2)` on a path. An attachment is a **row**, read through
SQLite's own read transaction on the pooled connection, exactly as
`/roots` already reads `merkle_roots`; it is consistent by the engine
rather than by a fresh inode. Publishing a whole snapshot to hand over
one 1 KB blob would cost a full database copy per attachment and buy
nothing SQLite was not already giving.

Asserted, not argued: the served `.burl`'s SHA-256 is unchanged after
nine by-hash fetches, `published_copies` is unchanged, and no root's name
starts with `fork:` — the same three checks `serve_spec.cr` makes one
route over, plus the file hash.

### 6. Relatedness is deliberately not required

Every other network verb asks `/roots` first. `related` and `pull` do it
because 0034 §2 makes reintegrability a question about shared merkle
roots and a fetch that could never be drained is tens of megabytes nobody
needed. **`rehydrate` asks nothing of the kind**, and that is a decision.

Relatedness answers "may these two files be merged", which is a question
about **history**. A re-hydration touches no history: no root, no
`imports` row, no conflict — and, because `Merkle#serialize_note` reads
no attachment table (0037's "stripping is invisible to the merkle
store"), it does not move a single hash. A spec asserts the root set is
identical before and after, which is also what keeps 0037's promise that
a light copy is drainable on the same terms every other copy gets: it is
still drainable *after* being filled.

Requiring a shared root would refuse a host that holds the bytes but
parted before `Merkle#prune_checkpoints!` reached the tree they parted
at, and would buy nothing — **a related host can no more forge a SHA-256
preimage than an unrelated one.** The hash is the whole of the
authorisation, which is the entire point of a content-addressed handle.

What is still required is #323's trust model, unchanged: the host is
pinned in `known_hosts`, and proves possession of its key on every
answer. That bounds *who is being asked*; the digest bounds *what may be
believed*. Two mechanisms, two questions, and neither is asked to cover
the other.

### 7. Two verbs, and `rehydrate` may apply where `pull` may not

    burl-backend absent PATH                        # contacts nothing
    burl-backend rehydrate PATH URL --code=…        # fetches, verifies, writes

**`absent` is `/roots`' argument one layer down.** 0034 §5 made the root
set a route so the shared-root question could be asked before tens of
megabytes moved; what a re-hydration would cost is knowable from the
light copy *alone*, because the whole premise of 0037 is that the handle
survives. So it needs no host, no code and no network, and it is a read
verb — one JSON object per line, exit `OK` even when everything in the
file is absent, on `copies`' precedent.

**`rehydrate` fetches and writes, and that is not a hole in #149's
rule.** Three places hold that rule today — the MCP tool table, 0034
§5's route table, and `pull` stopping short of a drain — and its reason
is one sentence: "both answers to a conflict discard something somebody
wrote". Re-hydration **has no two answers.** A byte string either hashes
to the handle or it does not; there is nothing for a person to choose
between, nothing is overwritten, and the only transition available is
`Absent` to `Present`. So the verb that fetches is also the verb that
writes, and the rule is untouched — it is about discarding somebody's
work, and there is none here to discard.

The rule that *is* load-bearing and does still hold: **nothing over the
network writes to the host.** The direction is unchanged, pull-only, and
there is still no route that causes a write on another machine.

`rehydrate` saves, for `merge`'s reason: filling chunks is an ordinary
write, and a CLI process that exited without saving would leave the
committed pages in the `-wal` sidecar and hand back a `.burl` that is not
the self-contained file ADR-0010 promises. It skips the save when nothing
was filled, so a run that found nothing to do does not rewrite the file
it was asked about.

A handle the host does not have is reported and left absent, and the run
exits `OK`. A partial answer is the *expected* answer for a copy carried
between three machines, and an exit code that treated it as failure would
make "fetch what this host has, then ask the next one" a thing scripts
had to work around.

## Consequences

- **The desktop app has no way to re-hydrate yet**, the same sentence
  0034 and 0037 both had to write and true for the same reason: the
  backend surface and its guarantees land here, and the menu entry is
  separate work with its own questions. **The UI needs no change to
  *read* one**, which was checked rather than assumed — `App#update`
  calls `#refresh_attachments` every frame, so the CONTEXT column drops
  `absent`, the click opens a temp copy, and `Attachments#open_bytes`
  returns the bytes, all within a frame of the fill. One exception is
  filed as a ticket: `#body_structured_memo`'s key does not name the
  attachment list, so an inline `![](photo.png)` that was drawn as
  `absent` keeps its span until something else in that key moves. That
  is a pre-existing staleness (an out-of-process `burl_attachment_add`
  has the same shape) that re-hydration makes likely rather than
  theoretical.
- **Driven on the real binaries, not only in specs**, which is where the
  `absent`/`sha256sum` agreement above was measured. The whole path:
  `burl-mcp` attaches a 40,000-byte file, `burl-backend snapshot
  --without-attachments` strips it, `burl-backend serve` hosts it,
  `curl -H 'X-Burl-Code: …' $URL/file/<hash>` returns 40,000 bytes whose
  SHA-256 is the original file's, `burl-backend rehydrate` fills the
  light copy, and `burl-mcp`'s `burl_attachment_list` reads it back as
  `"kind":"chunked","presence":"present"` with `role` still `embedded`.
  The host's `.burl` hashes identically before and after. A light copy
  whose handle was tampered to name a length one byte short refuses with
  one line on stderr, exit 1, zero `file_chunks`.
  *Since 1.85.0 (2026-12-22, plan 2622) the `curl` request above is
  answered 426; see [ADR-0075](0075-the-host-key-is-a-key-pair-vouched-for-by-homes-root.md),
  section 7.*
- ~~**A re-hydration is not resumable.**~~ **It is, as of #345.** This
  bullet said `/burl` answered Range requests and `/file` did not, that
  one blob was one response held in memory at both ends, and that a
  64 MiB attachment over a flaky link restarted from zero. All of that
  was true and none of it is now. `/file/<sha256>` answers a `Range`
  through the *same* `Host#requested_range` — it always took a size and
  an ETag and never knew which route was asking — and `Serve::Rehydrate`
  parks `<hash>.part` under `.<name>.parts/` beside the database being
  filled.

  Three things fell out of it that are worth recording here, because
  they are properties of a *content-addressed* resource rather than
  details of one implementation:

  - **`If-Range` needs no argument here.** `/burl`'s validator is sound
    only because two publications of one database state are
    byte-identical, which 0034 had to arrange and a spec has to keep
    asserting. A blob's validator is its content hash, so the resource
    is its own name: the failure that splices two representations
    together is not unlikely, it is unconstructible. A host answering
    with some other ETag falls into RFC 9110 §13.1.5 and hands over the
    whole thing, which is a restart.
  - **The partial needs no sidecar.** `/burl`'s `.part` is accompanied
    by a `.meta` holding the ETag it is a partial of and the length it
    is a partial *out of*. Neither is needed for a blob: the ETag is the
    filename, and the length is already in the light copy's own `files`
    row, which is the one thing ADR-0037 guarantees a stripped `.burl`
    still carries.
  - **The digest gate did not move**, which is what §4 above required of
    any resumption design. Nothing verifies a hash before
    `Attachments#fill!` does; a poisoned partial is discarded *because*
    `#fill!` refused what it assembled into, which is a consequence of
    the gate rather than a second one standing beside it.

  What is **not** fixed, and is filed rather than left here: a tier-1
  blob is still materialised whole on the host, because `sqlar` stores
  one BLOB per attachment and the driver hands a BLOB column back in one
  piece; and `#fill!` still takes a whole `Bytes`, so the client
  assembles on disk and then reads it back into memory to write it. Tier
  2 is what got bounded on the host side, at one `CHUNK_BYTES`.

  One claim in #345 turned out to be wrong, and it is worth correcting
  where somebody will look for it: chunking tier 2 at 1 MiB does **not**
  let a reader inflate chunk N without walking the N−1 before it. A
  chunk's *stored* length is in the row; its original length is recorded
  nowhere, and `files.size_raw` is a total — so a ranged read of a
  deflated attachment walks and discards. That costs CPU rather than
  network, which is the trade a resume wants, but it is not the random
  access `Attachments::CHUNK_BYTES`' own comment implies.

  **That correction stood for a day and is now itself amended (#398):
  the original length *is* recorded, per chunk, in
  `file_chunks.size_raw`.** Nothing above changes about a file already on
  disk — the paragraph is the exact truth about every `.burl` written
  before v16, and reading one is still a walk. What changed is the
  schema, and the reason it changed rather than the stored-codec fast
  path #398 also offered being taken alone is a measurement rather than a
  preference. That shortcut is exact where it applies: `codec = 'stored'`
  means `length(data)` *is* the original length, so an offset map costs
  one query and no migration. But which files land in `stored` is decided
  by whether deflate shrank them *at all*, and a census of the 23 files
  over 64 MiB on one developer's machine put nine there and **fourteen in
  `deflate`** — git packs at 0.987 and FLACs at 0.998, saving under 1.5%
  and paying full inflation for it. The shortcut is a coin toss on
  precisely the incompressible media tier 2 exists for, so it could not
  be the whole answer. It is kept, and it is what lets the column need no
  backfill: a `stored` file from before v16 is seekable with its
  `size_raw` still NULL.

  Two things about the column are worth recording here, because neither
  is visible in the `ALTER TABLE`:

  - **It is unreadable without its index.** `size_raw` sits behind a
    megabyte of `data` in the record, and SQLite reaches an oversized
    value through a chain of overflow pages, so reading a column
    positioned *after* the blob walks that chain — 68 ms against 0.2 ms
    over 300 chunks of 1 MiB, one machine. That is the defect
    `sqlar_list_idx` was created for in #65, one table over.
    `file_chunks_map_idx` covers the map query; without it the seek costs
    what the walk costs and every test still passes. `length(data)` does
    *not* walk it (0.45 ms), because a blob's own length is in the record
    header — which is why the pre-v16 `stored` map is a second query
    rather than a `COALESCE` naming `data` in the first.
  - **Nothing is backfilled, and NULL is a real value.** The obvious
    backfill is free-looking and is not: an `UPDATE` rewrites the whole
    row, so writing an integer into every existing chunk would copy every
    attachment byte on the disk, at open, to record something a `stored`
    file already implies and a `deflate` file cannot be given cheaply at
    all. `Attachments#chunk_start?` reads the column, falls back to
    `length(data)` for a `stored` file, and returns nil for a pre-v16
    `deflate` one — which walks, exactly as the paragraph above
    describes, and is still correct.

  `CHUNK_BYTES` remains something nothing may compute an offset from,
  and that is the point rather than an aside: the map is read off the
  file, so changing the constant stays free and a file written under a
  different one still reads back exactly.
- **The retention question gets a third edge.** 0034 §4 made the
  checkpoint policy a networking parameter and 0037 noted a light copy is
  likelier to be carried for longer. Now the *bytes* have a lifetime too,
  and it is not burl's: a host that deletes an attachment can no longer
  answer for it, and nothing warns the holder of the light copy until the
  fetch reports it absent.
- **`burl-mcp` is untouched.** No tool was added, and reintegration stays
  read-only there (#149). A re-hydration tool would be a decision with
  its own argument — the model would be choosing to move somebody else's
  bytes onto this disk — and nothing has asked for one. Not a ticket, per
  CLAUDE.md's rule; documented here.

## Rejected alternatives

### Putting a small file back in `sqlar`

§3. It cannot be a restoration, because the light copy does not know
which tier the bytes left; it would be a guess from size, and the guess
loses dedup, loses per-note filenames, and needs two paths where 0037 §2
deliberately left one.

### Storing the tier-1 content hash so the host can index it

§Context and §5. A `content_hash` column on `sqlar`, or a side table, is
a `user_version` bump and a `Migrate` step against every `.burl` anybody
has — 0037 §2 refused it for the export and the refusal holds here — and
writing one lazily, on the first fetch that needed it, is 0034 §3 broken:
an authenticated read would become a durable write on somebody else's
database. The in-process index costs a pass over the archive once per
serve session and nothing on disk.

### Requiring a shared merkle root before answering

§6. It would refuse hosts that legitimately hold the bytes, and it would
protect nothing: the hash is what makes the answer verifiable, and
sharing a root does not make a host more able to produce a preimage.

### Verifying the digest in the client rather than in the write

§4. It would put the property at the call site, where the next call site
has to remember it. Worse, it reads as sufficient — and a `blob?` that
verified would be one somebody could reasonably call from a context that
did not then verify again.

### An `upload` or `push` route so a host could be filled from a client

Refused, and 0034 §5 already wrote the argument: "burl never needs a push
surface, an upload route, or a way for one machine to cause a write on
another. Anyone tempted to add one should read this paragraph as the
argument against it." Re-hydration is the case that most looks like it
wants one — the bytes exist on A and are missing on B — and it does not,
because B fetches. The direction of every route is still the same.

### An MCP tool that re-hydrates

Out of scope, and it is a real decision rather than an oversight: the
tool would have a model deciding to pull somebody else's bytes onto this
disk over a network, which is a larger thing than any tool in that table
does today. #149's instinct — that the surface should not grow verbs
nobody needs — applies. Documented here rather than filed, per CLAUDE.md.

## Security, as bounded claims

0034's list still bounds this, and two entries change shape:

- **`/file` discloses less than `/burl`, behind the same gate.** A holder
  of the code can already fetch the whole database, attachments included.
  What is new is a *confirmation oracle*: an authenticated client can ask
  whether this host holds bytes with a given hash without fetching
  anything else. That is the same bound `/roots` already has for root
  hashes — behind the authentication, and stated rather than left to be
  found.
- **The digest survives what the channel does not.** 0034's channel is
  unencrypted and §10's host authentication does not survive a live
  relay. An attacker in the path can therefore read a re-hydration and
  can substitute bytes — and the substitution is refused, loudly, with
  the attachment left absent. That is a genuinely stronger position than
  `/burl` is in, where a spliced snapshot is caught only by the host's
  own claimed digest, which the same attacker can restate. Not a reason
  to skip TLS, which 0034 still owes; a reason a re-hydration is the one
  transfer here that does not depend on it.
- **A miss costs the host more than a hit.** §1's hex validation bounds
  the shape but not the rate: an authenticated client can make a host
  inflate and hash its whole `sqlar` archive once per serve session, and
  a client asking for hashes nothing holds pays nothing while the host
  pays a pass. The gate is the code and `Gate::MAX_ATTEMPTS`; there is no
  per-route limit, which is the same bound `/burl` has — where one
  request already costs a full database copy.

## More information

- Ticket: [#337](https://todo.sr.ht/~ninjapanzer/burl/337).
- [0037](0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md)
  owns the export, `Attachment::Presence`, and the promotion §3 argues
  from. Its §8 is what this closes.
- [0034](0034-a-burl-serves-a-snapshot-and-relatedness-is-a-shared-root.md)
  owns the transport, the route-table rule §1 works under, §3's
  "writes nothing to the host", and §10's host authentication.
- [0011](0011-sqlite-lean-tail-polyglot.md) owns the two embedded tiers
  and the recovery ladder §3 costs.
- [#60](https://todo.sr.ht/~ninjapanzer/burl/60) owns attachment
  identity, and is why §Context's expensive half exists.
- [0015](0015-mcp-server-and-two-writer-burl.md) owns #149's read-only
  reintegration rule, which §7 works under rather than around.
