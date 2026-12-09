# 0055. A drain carries attachments, matched by name within a note and decided by digest

## Status

**Accepted — 2026-11-04**, by Paul: "Approve, start building", his pick
that day on this record as it stood at `d6d2e4ba`, both readings named
under [Paul's answers](#pauls-answers-2026-11-04) included. He picked it by question prompt in the coordinator's
session, and the coordinator recorded it on REVIEW note 1133. Drafted
2026-11-03 by lane-attachdrain for plan 280, against master `3ae70bc1`.
Paul ruled the five behaviours this record maps to mechanisms on
2026-11-03, and answered the six questions the first draft left open on
2026-11-04. His answers are folded in where they apply.

**Amended — 2026-12-09**, by Paul: a skipped attachment now arrives at
the side that lacks it. See
[Amendment, 2026-12-09](#amendment-2026-12-09-a-skipped-attachment-arrives).
The sections above still describe "Keep it out" as it was ruled. The
amendment says what replaced it.

This record is for whoever builds attachment drains. It covers what a
drain does with the attachments of two copies of one notebook: how it
recognizes one attachment on both sides, which changes it applies, which
it queues, where the bytes come from, and what the merge preview says.

## Context and Problem Statement

Paul pulled a notebook from his Mac. The Mac's copy had one attachment
the Linux copy did not. The pull fetched the file, the merge said it
merged with no conflicts, and the attachment was not in the notebook
afterwards. The two files also differed in size.

The same thing happens on two scratch copies of a fresh notebook, with
the 1.70.0 binaries Paul ran. The drain code has not changed between
v1.70.0 and master. A copy that added a 50,000-byte attachment to an
existing note measured like this:

| | home before | copy | home after the merge |
|---|---|---|---|
| file size | 472,242 | 521,394 | 472,242 |
| attachment rows | 2 | 3 | 2 |
| live tree hash | `c19ca869…` | `b496dd62…` | `c19ca869…` |

The preview said `nothing would change`, and the merge said
`no conflicts`. `burl_merge_report` answered `empty: true` with
`nothing_to_do: false`. The burl window opens its preview for that answer
and shows `0 note change(s), 0 block change(s), 0 conflict(s)` with an
Apply button. That window behaviour is read off source, not driven. A copy
made by `snapshot`, which is what serve hands a pull, measured the same.

Every other attachment change behaves the same way. A copy that replaced
an attachment's bytes under the same name, deleted one, or added a
shortcut merged to home's unchanged tree. A copy that added a note
carrying an attachment brought the note and left the attachment behind.
A note edit with no attachment involved, the control, merged and moved
home's tree to the copy's.

The cause is that the drain reads only notes, lines, guidance and
remarks. An attachment's hash has been part of its note's hash since
attachments became visible to the tree (ADR-0042), so two copies that
differ by an attachment have different trees. The difference never
reaches the list of fields a drain merges. That was deliberate:
ADR-0042 made attachment differences visible and left moving them for
later. This record is the later.

### A drain that dropped an attachment leaves a trap for the next one

After the case above, home records the copy's tree as the state it
consumed. That tree includes the attachment. The copy was then edited
again and drained a second time. The second drain used the consumed
tree as its base and carried the edit. The attachment stayed absent.

Read three ways, that base says the attachment existed at the split and
still exists in the copy, and home does not have it. A drain that merges
attachments three ways reads this as home having deleted the attachment
and keeps the deletion. In the other direction, a drain of home into the
Mac's copy reads the same state as a deletion to carry, and removes the
attachment from the one copy that still has it. The design has to
recognize a base written by a drain that did not carry attachments.

### Three storage shapes, and a light copy changes the shape

A note's attachments live in three tables, and the tree hashes each kind
differently (ADR-0042):

| kind | where | hashed as |
|---|---|---|
| embedded, up to 64 MiB | `sqlar` | filename, mime type, content digest |
| embedded, chunked | `files`, `file_chunks`, `note_files` | content digest, role, mime type |
| shortcut | `shortcuts` | filename only |

The desktop app produces only the first and the third. A file larger than
the link threshold, 50 MB by default, becomes a shortcut, which is a path
on the machine that attached it.

A light copy, a `snapshot --without-attachments`, moves every embedded
attachment into the chunked tables and drops the bytes. The handle keeps
the same SHA-256 digest. Stripping does not rehash anything, so an
untouched note in a light copy still hashes as it did at home. A light
copy that edited a note *carrying* an attachment rehashes that note. Its
stored note object then lists the attachment as chunked, by digest
`7cf22cb5…` and role `embedded`, with no filename. Home lists the same
attachment as `keep.bin` with digest `7cf22cb5…`. Same bytes, different
shape. A drain that compared the two by kind would read a deletion and
an unrelated addition.

## Decision Drivers

- **Paul's five rulings of 2026-11-03**, quoted under
  [Decision Outcome](#decision-outcome).
- **An absent attachment never overwrites present bytes.** The digest
  says whether two sides hold the same thing, whatever table each keeps
  it in.
- **A row identifier never leaves its file.** `sqlar.name` embeds the
  note's local row id, so no identity may be built from it.
- **The preview is the drain run on a throwaway mirror** (`Import.report`),
  so anything the drain does, the preview shows without a second
  decision path.
- **Everyone else is offline.** A conflict and its bytes travel and wait
  in the file. Nothing asks the other machine anything at drain time.

## Considered Options

1. **Match by row identity.** No portable row identity exists. `sqlar`
   is keyed by `notes/<rowid>/<filename>`, and `files.id` and
   `shortcuts.id` are local integers. Rejected.
2. **Match by digest alone.** This finds the same bytes under any name,
   but cannot express Paul's first ruling. Two different files named
   `report.pdf` on one note have different digests and would read as two
   unrelated attachments, one added and one deleted. Rejected.
3. **Match by name within the note, and let the digest decide what
   changed.** Chosen.

## Decision Outcome

### How a drain recognizes one attachment on both sides

An attachment is identified by the pair **(note stable id, filename)**.
The note half travels already (ADR-0016). The filename half is what
`sqlar` and `shortcuts` key on within a note, and what a chunked row
keeps in `files.name_hint`.

The three sides of a three-way merge are not equally easy to read:

- **Mine** is home's rows, so every attachment has a filename.
- **Theirs** is the copy's rows, read while the drain has the copy
  attached, the same way it reads the copy's lines and remarks. Every
  attachment has a filename here too, including a light copy's handles.
- **The base** exists only as stored note objects. An embedded or
  shortcut entry has a filename. A chunked entry has only a digest and
  a role.

A base entry with no filename is matched to mine or theirs by digest.
After matching, every attachment on every side is a (filename, digest,
present-or-absent) triple, or a (filename, path) pair for a shortcut, and
the merge compares those.

**The digest decides whether a side changed.** Mine changed if its digest
differs from the base's. Theirs changed the same way. Which table holds
the bytes, and whether they are present, never counts as a change. That
is what keeps the light-copy case above at no change.

The tree diff gains `attachments` as a field
(`Merkle::Diff.differing_fields`), and the drain handles it the way it
handles remarks. The field is never applied as a scalar. A note that
differs in it is passed to a new attachment step in the drain
(`Import::Pass`), which does the three-way merge above.

### Paul's rulings, mapped

**1. Same name, different bytes: "Queue a conflict".** When mine and
theirs both changed the digest under one name, the drain keeps mine in
place and queues one row. The row is described below.

**2. The copy deleted one home still has: "Delete if unchanged".** When
theirs has no entry and mine's digest equals the base's, home's
attachment is removed. When mine's digest differs from the base's, home's
changed attachment stays and nothing queues. That is how a note deleted
on one side and edited on the other merges today: the edit wins. The
reverse case, home deleted and the copy changed the bytes, follows the
same rule, so the copy's changed attachment comes back to home. Paul
answered the first direction; the reverse is this record's reading of
that answer, chosen so both directions match notes.

**3. A shortcut: "Carry the path".** A shortcut theirs added arrives at
home as a shortcut, with the copy's path and the name of the machine it
points into. Home shows it as `on <machine>` and does not open it. No
bytes move, because a shortcut has none. A shortcut is still compared by
filename only (ADR-0042), so one that exists on both sides under one name
is unchanged whatever its paths are. `shortcuts` gains a nullable
`origin` column for the machine name. It stays out of the hash, for the
reason `external_path` does: it describes a machine, not the notebook.
The name is the sender's alias (ADR-0054) when one is set, then the
pull's host name, then the copy's file name.

**4. Light copies: an absent attachment never overwrites present bytes.**
Since presence is not a change, a light copy's absent handle for bytes
home has is no change. When theirs adds an attachment it holds only as a
handle, home gets the handle, absent, in the chunked tables. The
existing rehydrate verb can fetch it later by digest (ADR-0038). When
theirs changed an attachment to bytes it does not hold, the drain queues
a conflict, and its theirs side cannot be taken until those bytes are
fetched. Until then the dialog shows Take theirs disabled, with the
reason, and Keep mine works as usual.

**5. The preview: "Just a count".** The UI's preview, the report
`burl-backend report` and `pull` print, and `burl_merge_report` gain one
line, for example `3 attachments, 12 MB`. `Import::Report` gains
`attachment_count` and `attachment_bytes`, filled in by the dry run from
what the mirror's attachment step did. The count is every attachment the
drain changes at home: added, replaced, removed or linked. A queued
attachment conflict is not one; it shows in the conflict count, as every
other conflict does (Paul, 2026-11-04, "Only what it changes", after
the review found the first build counting it). The bytes are
the bytes that arrive, so a removal, a shortcut and a light copy's absent
handle count toward the number and add nothing to the size. The line is
omitted when the count is zero. Its size is printed as drawn, "12 MB", not
the footer's "12.0 MB" (Paul, 2026-11-04, after acceptance): bytes under
1 KB, then the largest unit reached, to one decimal under 10 and whole
from 10, with a ".0" dropped.

### A base from a drain that did not carry attachments

A drain records, on its `imports` row, that it carried attachments. Home
treats a base written by an import without that mark as **attachment
blind**. The trap above is the reason.

Paul ruled that copies already merged without their attachments are
left as they are, and he re-attaches by hand. So against a blind base,
an attachment the base lists is never moved by its absence from one
side. It is not brought to the side that lacks it and not deleted from
the side that has it, in either direction. That covers both halves of
the trap: the dropped attachment does not reappear at home on a later
drain, and a drain of home into the Mac's copy does not delete it there.
Different bytes under one skipped name queue, as Paul's first ruling
does, whatever the base says (below), and an attachment the base does
not list is an ordinary addition.

Only the attachments the older drain skipped are protected (Paul,
2026-11-04, "Narrow it"); every other attachment syncs, deletions
included. A skipped attachment on one side only does not move in either
direction: it is not deleted from the side that has it, and it does not
arrive at the side that lacks it, whatever tree the drain uses as its
base (Paul, 2026-11-04, "Keep it out"). A base newer than the old
drain, or older, need not list it, and the guard does not ask. The set
is kept by attachment, note and filename, not by drain:

- An old drain recorded nothing, so its set is read off the tree it
  consumed: what that tree lists and the side that drained it lacks,
  diffed so that only notes whose attachments differ are read. That
  tree is still held at the first new drain on that side, because the
  pin naming what a drain consumed moves only at the next drain. Home
  then writes the set on the old drain's own row, which settles it; a
  copy's old drain is read again on each drain until the copy settles
  it itself.
- Each drain records every member it read in
  `imports.skipped_attachments`. The next drain, in either direction,
  reads the latest such record on each side. Without the record the
  next drain back read home's lack as a deletion, and one merge each way
  deleted the attachment from the only notebook that still held it (the
  review's F1, 2026-11-04).
- A tree names a chunked file by its digest alone, so the side that
  lacked one records it as `"\0<digest>"`. A drain that finds a row
  holding those bytes, on either side or in the base, protects the
  filename that row carries and records it by name from then on. Before
  that, a chunked file the old drain skipped was protected under no
  filename, and home attaching its own chunked `x.bin` replaced the
  copy's only copy (burl-support's K11).
- A member never leaves the set (Paul, 2026-11-05, "Always ask, never
  replace"). No drain can tell that every notebook agrees on it. Both
  sides lacking it is not agreement: with three notebooks a drain
  between two that lack it dropped it, and the third's only copy was
  then deleted (the review's F5; Paul has three machines). Both holding
  the same bytes is not agreement either: home and a Lenovo holding
  home's own `x.bin` cleared it, and the Mac's drain of home then
  replaced the Mac's only copy, and Paul re-attaching the Mac's bytes by
  hand, the remedy this record first named, did the same to the
  Lenovo's (burl-support's S1). A notebook's record is the union of what
  every partner needs, and no pair identity is needed.
- A skipped name held on both sides with different bytes queues a
  conflict: mine stays, theirs is parked, as when both sides changed the
  bytes (Paul, 2026-11-05, "Queue a conflict"). The side that lacked it
  never held the base's bytes, so its own are a second file under the
  same name, not a change from them. Read by the base alone, home
  attaching its own `x.bin` after the old drain looked like "home
  replaced the Mac's bytes", and the Mac's next drain of home replaced
  its only copy with no conflict (the review's U5). The rule does not
  ask which side the base agrees with, because the record does not say
  which side was blind. So any change to such a file, by either side,
  asks: that is the cost Paul accepted with "Always ask, never replace".
- A pair of files a notebook has already queued under one name, answered
  or not, is not queued again there, whichever side each file is on now:
  the person's choice stands. Without this an answered row came back on
  every drain while the two sides differed, and rows piled up
  (burl-support's S2). A row's two digests are read off the note objects
  it names, so nothing new is stored: mine's is home's tree at that
  drain, or the base when home had not changed the note, which then
  lists the same bytes. A third file under the name is a new pair, and
  asks.
- On one side only, a skipped name still neither arrives nor is
  deleted ("Keep it out"), for good: a deletion of it, even after both
  sides held it, is kept where the other side has it rather than asked,
  because a conflict row is two files and a deletion is one. Kept,
  never lost.
- A record that does not parse as a list of [note, filename] pairs
  refuses the drain, naming the import and which notebook holds it, and
  nothing is written: it is read before theirs' objects are adopted
  (burl-coordinator's ruling, 2026-11-04). Read as empty it
  would let the next drain delete what it named. A valid value edited
  by hand is taken as the person's choice.

One case the narrowing cannot reach: a file the side that drained
blind deleted itself, after that drain and before any new one, reads
like a skipped file, because telling them apart needs that side's tree
from before the old drain, which history may have pruned. It is kept
where the other side has it, never lost.

A new file attached later under a skipped name on the same note is kept
where it is attached and does not travel; a different file under that
name on another notebook asks. Kept, never lost.

A blind base is also the case `nothing_to_do` short-circuits today. The
copy's tree equals the consumed tree, so `Import.prepare` stops before
any step runs. Paul's own notebook is in exactly that state, and by his
ruling it stays there. The first drain after this ships does not look
again.

### Where the bytes come from

**In a file import**, the bytes are in the file being imported, as
`sqlar` rows or `file_chunks`.

**In a pull**, they are in the file the pull wrote. Serve's `/burl` route
sends a whole snapshot (`Database#publish_snapshot_to`), attachments
included, and the pull saves it under `.pulls/`. The drain that follows
is a file import of that file. Nothing in the drain talks to the
network.

In both cases the drain already copies the source to a scratch file and
attaches it to read the copy's rows. Today `Import.prepare` deletes the
scratch as soon as the rows are read. It must instead live until the
apply's transaction ends, so the attachment step can copy each
attachment's bytes with `INSERT … SELECT` from the attached scratch.
That way no attachment is held in process memory, and a 64 MiB embedded
file costs what SQLite's copy costs. The dry run does the same against
its mirror and throws the mirror away.

A light copy's absent handle has no bytes anywhere in the file. It
arrives as a handle, and ADR-0038's rehydrate is the way to fill it.

### What a conflict row holds

An attachment conflict is one row of `merge_conflicts`, the table the
conflict dialog reads:

| column | value |
|---|---|
| `note_stable_id` | the note |
| `block_stable_id` | a key derived from the note and the filename: the first 32 hex characters of SHA-256 of `attachment\0<note stable id>\0<filename>` |
| `base_hash`, `mine_hash`, `theirs_hash` | the three **note** objects, as a note-field conflict stores them. Each lists that side's attachments with their digests. |
| `kind` | `attachment`, a new value in the column's CHECK |
| `attachment` | the filename, a new nullable column, so the dialog names it without reversing the key |

The note-sized key keeps two attachment conflicts on one note apart under
the queue's one-row-per-key index. Storing note objects keeps all three
sides reachable through the queue's existing garbage-collection roots.

Theirs' bytes have to outlive the scratch file. The drain parks them in
`files` and `file_chunks` under their digest, with no `note_files` row
pointing at them. An unresolved attachment conflict keeps its parked
bytes alive. Today's cleanup trigger only deletes a `files` row when a
`note_files` row is deleted, so a parked row is never removed by it. So
resolution removes the parked row itself, unless something else
references it.

Only two cases queue a row: both sides changed the bytes under one name
(ruling 1), and a light copy changed them to bytes it does not carry
(ruling 4). A deletion never queues (ruling 2), so neither side of a row
is ever "(deleted)".

**Keep mine** retires the row and drops the parked bytes. **Take theirs**
replaces home's attachment with the parked bytes, and keeps it embedded
when it fits. For a light copy's row there are no parked bytes, and Take
theirs waits until a rehydrate fetches them by digest. Neither side can
be edited, so the dialog shows two buttons, as it does for a note-field
conflict.

The dialog's rows show filename, size and a short digest for mine and
theirs, and the digest alone for the base, whose bytes home may never
have held. The import's guard that checks the kind of object each row
names (`Import.assert_conflict_kinds!`) and the conflict reader's rule
for which rows are note-field rows (`Conflicts::Pending#scalar?`) both
learn the new kind in the same change.

## Consequences

- A schema step adds `merge_conflicts.attachment`,
  `shortcuts.origin`, `imports.carried_attachments` and
  `imports.skipped_attachments`. It also widens
  `merge_conflicts.kind`'s CHECK, which SQLite can only do by rebuilding
  the table, as the step to schema 31 did. No note rehashes, because the
  hash already covers attachments.
- A drain from a copy with large attachments now writes those bytes into
  home, inside the drain's transaction. A merge that used to take a
  moment can take as long as copying the attachments.
- The comment above `differing_fields` that explains why attachments are
  hashed and not merged is replaced. `Import::SCALAR_FIELDS` does not
  change.
- Rehydrate's module comment says the merkle store reads no attachment
  table. That has been false since attachments joined the hash, and the
  claim it supports still holds for a different reason: filling an
  absent handle changes presence, which is not hashed. The comment is
  corrected with this work.
- ADR-0054's held proposals, when built, carry attachment items like any
  other item. An attachment conflict is a contested item, and a clean
  attachment change applies on arrival.

## Paul's answers, 2026-11-04

The first draft left six questions open. They were asked on plan 280's
review note (note 1133), and Paul's answers are folded in above.

1. **What the preview's count counts.** "Every change: added, replaced,
   removed or linked, and the bytes that arrive."
2. **The conflict row.** "As drawn."
3. **Copies already drained without their attachments.** "Leave it:
   older merges stay, re-attach by hand."
4. **Ruling 2 against note deletions.** "Match notes: home's changed
   attachment stays, nothing queues." This replaces the conflict row the
   ruling first described.
5. **A light copy that changed an attachment to bytes it does not
   carry.** "Conflict row; Take theirs waits for a rehydrate."
6. **The machine name on a carried shortcut.** "Sender alias, then the
   pull's host name, then the file name."

Two readings in this record go past what was asked. Both are named so
they can be checked:

- Ruling 2's reverse direction, home deleted and the copy changed, is
  read to match notes too, so the copy's change comes back.
- Answer 3 is read to cover both directions, so a blind base neither
  brings nor deletes an attachment it lists.

## Amendment, 2026-12-09: a skipped attachment arrives

Paul's Mac pulled his notebook from the laptop. Every pull, even one
that changed a single line, fetched about 464 files one request at a
time, around five minutes, and none of them stayed. The Mac's latest
drain record named 547 skipped attachments, on 39 live and 39 archived
notes, and the Mac held none of them. Home held all 547.

"Keep it out" was doing what it was ruled to do. A desktop pull rebuilds
home's whole tree before the merge, so it needed the bytes of every one
of those files. The merge then kept each of them out of the Mac, and the
next pull asked for them again. The Mac's notes were also missing their
files: restoring an archived note there showed none.

Paul, asked on 2026-12-09 to keep the ruling or let these files arrive:
*"yes, they arrive on the next pull; deletion stays blocked and
different bytes still wait for me"*. Asked the same day whether that
holds for a send as well as a pull: *"Both ways: a kept-out file arrives
wherever the other side holds it, on a pull or a send"*.

What changes:

- A skipped attachment held by theirs and missing from mine arrives,
  whatever the base lists, in every drain: a pull's merge, home's drain
  of a send, and a drain between two copies. That includes a note the
  drain would otherwise not visit. A notebook kept out of these files
  before this change holds a base that already lists them, and home has
  not changed those notes since, so only a separate pass over the record
  reaches them (`bring_skipped`). The Mac's next pull brings all 547, and the
  pulls after it fetch nothing.
- A large file whose bytes mine already holds under another name does
  not arrive again: one digest has one name (ADR-0056), and the note
  already has those bytes.
- Unchanged: a skipped attachment is never deleted by its absence on
  the other side, and different bytes under one skipped name on both
  sides still queue. The record keeps every member for good, as before.
- Resolved the other way: "One case the narrowing cannot reach" above
  was kept where the other side had it. It now arrives. A file the side
  that drained blind deleted itself, after that drain and before any
  new one, comes back on the next drain. It can be deleted again, and
  nothing is lost.

## References

- **Paul's rulings**: plan 280 (note 280), section "Requested by Paul,
  2026-10-15: drains carry attachments (#588)"; question prompts,
  2026-11-03; ticket <https://todo.sr.ht/~ninjapanzer/burl/588>.
- **The measurement**: lane-attachdrain, 2026-11-03; burl-backend and
  burl-mcp 1.70.0; master `3ae70bc1` has no change to `import.cr`,
  `attachments.cr`, `merkle.cr`, `merkle_diff.cr`, `strip.cr` or `serve/`
  since `v1.70.0`; cases and logs on the review note.
- **attachments became visible to the tree**:
  [ADR-0042](0042-an-attachment-is-hashed-by-its-name-and-its-bytes.md).
- **light copy**:
  [ADR-0037](0037-a-stripped-export-keeps-the-handle-and-leaves-the-bytes.md);
  `Burl::Strip.promote_sqlar!`.
- **rehydrate verb**:
  [ADR-0038](0038-re-hydration-is-a-fetch-by-content-hash.md);
  `backend/src/burl/serve/rehydrate.cr`.
- **held proposals, sender alias**:
  [ADR-0054](0054-an-import-is-a-merge-request.md); `senders.alias`.
- **stable ids**: [ADR-0016](0016-sync-stable-ids-and-content-blocks.md).
- **the list of fields a drain merges**:
  `backend/src/burl/merkle_diff.cr:289-335`.
- **the drain**: `backend/src/burl/import.cr`, `Import.prepare`
  (`:1283`), `Import::Pass`, `plan_annotations` (`:3812`).
- **the conflict reader**: `backend/src/burl/conflicts.cr`;
  `merge_conflicts` in `backend/db/schema.sql:1350`.
- **SPEC 1023**: *how an import combines two copies*, line 115.
