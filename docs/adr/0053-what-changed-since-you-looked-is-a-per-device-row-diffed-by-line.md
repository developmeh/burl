# 0053. "What changed since you looked" is a per-device row in the `.burl`, diffed by line against the version you last left

## Status

**Amended 2026-11-05**, §5, for plan 369 slice 2: a note created since you
looked counts as changed, every line added, after a once-per-device
catch-up (REVIEW 1135 item 4).

**Proposed — 2026-10-14**, by lane-seen (burl-44) for plan 409 slice 4,
the half with nothing drawn. Written before the code, against master
`c6c52e29`, as the Work guidance asks of a schema step. Every claim about
the tree below was read off that commit and carries its file.

Ruled before this record (plan 409, note 409, all 2026-10-14):

- Paul: the feature is **opt-in, per `.burl`, off by default**.
- Paul: "last looked" is **in the `.burl`, keyed by machine**, travelling
  with every copy and never merging; the key is **a stand-in machine id
  now** -- random, per machine, stored outside the `.burl` -- with a
  migration onto plan 411's machine key later, which needs its own spec.
- Paul (Q1): a note counts as **looked at when you leave it**.
- The coordinator (mechanics): a compaction that frees the version you
  last looked at shows **no marks**, and the next leave re-baselines.

- Paul (Q6, 2026-10-14, **not the recommended option**): turning the
  switch on **records every note as seen, now, on this machine**.
- Paul (Q7, 2026-10-14, **not the recommended option**): recording a look
  **does not arm the autosave**. Q7 was asked as "the row waits for the
  next save something else causes", and that premise was wrong: see
  decision 6.

Q6 and Q7 were asked while this record was written, with the other
option recommended; each was one isolated decision in the code
(decisions 5 and 6), and both read as answered below.

## Context

Plan 409's slice 4 shows a person what an agent changed in a note since
they last looked. The drawn half (frames F2g, F4a, F4b, F7, S1) is with
Paul. This record is the other half: what is stored, where, under whose
key, and how "what changed" is computed from it. Nothing here draws or
moves a golden.

Three things in the tree decide most of it.

1. **A per-machine id already exists and is exactly the stand-in Paul
   ruled.** `Burl::DeviceId` (`backend/src/burl/device_id.cr`) is a UUID
   v7, generated once and kept in `Paths.config_dir/device_id` -- outside
   any `.burl`. `BURL_DEVICE_ID` overrides it for tests and the render
   harness. It already keys per-machine state inside the file.
2. **A per-machine table in the file already exists, with the travel
   rule Paul ruled.** `guidance_acceptance` (`backend/db/schema.sql`,
   `Migrate.to_v25`) is keyed `(note_stable_id, device)`, sits outside the
   merkle hash, and is referenced by no import or drain code (`grep -rl
   guidance_acceptance backend/src` names `guidance.cr` and `migrate.cr`
   only). So a whole-file copy carries its rows and a drain never merges
   them: "travels, never merges", already built once.
3. **A per-file switch already exists.** `guidance_enable` is a
   `FileSettings` portable key that is not a settings value
   (`PORTABLE_KEYS`, `NON_SETTINGS_KEYS`, `backend/src/burl/file_settings.cr`):
   stored in the `.burl`, drained by ADR-0040's rules, read directly by
   its feature rather than through the settings chain. Its values are `true` and
   `false`.

And one thing decides the diff: a note's old version is recoverable.
`Notes#blocks_at(id, hash)` (`backend/src/burl/notes.cr`) returns the
blocks a note had when its content hashed to `hash`, from the object
store, or nil once a compaction has freed that version. That is what the
MCP's base-relative writes merge against, and it is what "the version you
last looked at" needs.

## Decision

### 1. The machine is `DeviceId.current`; nothing new is minted

The stand-in id Paul ruled is the existing `DeviceId`. A second
per-machine id beside it would be two answers to "which machine is this"
that could disagree, and plan 411's migration would then have two to
move. One id, one migration.

### 2. "Last looked" is a row in a new table, `note_seen`, shaped as `guidance_acceptance`

```sql
CREATE TABLE note_seen (
    note_stable_id TEXT NOT NULL,
    device         TEXT NOT NULL,
    seen_hash      BLOB NOT NULL,
    seen_at        TEXT NOT NULL DEFAULT (strftime('%Y-%m-%dT%H:%M:%fZ', 'now')),
    PRIMARY KEY (note_stable_id, device)
) STRICT;
```

- **Keyed by the note's `stable_id`, not its rowid**, because rowids are
  local to a database and the row travels with copies (`guidance_acceptance`'s
  reason).
- **`seen_hash` is the note's content hash when you left it**
  (`Merkle#hash_of`), the hash `blocks_at` takes. One row per note per
  device: a later look replaces it.
- **Outside the merkle hash.** Recording that you looked changes no
  note's hash, so it never reads as an edit, never re-mints anything,
  and a drain's comparison of two copies does not see it.
- **Never merged.** No import or drain code names the table, so two
  copies' rows never meet. Each machine's rows describe that machine.
- **Schema step 29**, `Migrate.to_v29`, guarded by `table?(conn,
  "note_seen")` and by nothing else (ADR-0025), creating the table and
  rehashing nothing -- `to_v25`'s shape exactly. `CURRENT_VERSION` and
  `schema.sql`'s history line move in the same edit.
- **And `note_seen_baseline`** (§5, Q11), one row per device: which
  switch-on this device's rows belong to. Same step, same travel rule,
  guarded by its own table.

```sql
CREATE TABLE note_seen_baseline (
    device TEXT NOT NULL PRIMARY KEY,
    switch TEXT NOT NULL
) STRICT, WITHOUT ROWID;
```

### 3. The switch is `changes_enable`, a portable file setting that is not a settings value

`changes_enable` joins `FileSettings::PORTABLE_KEYS` and
`NON_SETTINGS_KEYS`, as `guidance_enable` did (#525), and the UI's
`PINNABLE + NON_SETTINGS_KEYS == PORTABLE_KEYS` stays exhaustive. **Absent
means off.** Its values are `true` and `false`, as `guidance_enable`'s
are. It drains under ADR-0040's rules like any portable key, so a file
that has it on carries it on.

**With it off, nothing is recorded**: `mark!` writes no row, and
`changes` answers nothing. Turning it on starts counting then (S1). Rows
written while it was on stay when it is turned off, but are never read
again as they are: however the switch next comes on -- turned on here, or
arriving on from another copy -- this machine's rows are replaced from
that moment (§5). Nothing was recorded while it was off, so a look from
before would mark changes you may already have read.

*Amended 2026-10-15: this said "turning it on again picks up from them",
which contradicted §5 and `enable!`. burl-ff found it, and measured the
code doing exactly that for a switch that arrived on.*

### 4. What changed is a diff by line identity, with a re-minted line counted as changed

`changes(note)` compares the blocks at `seen_hash` (`blocks_at`) with
the note's current blocks, by `stable_id`:

- **added**: a current line whose id the old version did not have;
- **removed**: an old line whose id the current version does not have,
  reported with the id of the current line it now sits after (nil for
  the top), which is where a removal mark goes;
- **changed**: a line with the same id and different text.

**A line re-minted by a whole-body writer counts as changed, not as
removed plus added.** `Notes#set_body` (`Blocks#replace_all`) gives an
edited line a new id in the same slot; `Blocks#merge_buffer` already
matches such a line back to its predecessor by ordinal (its `successor`
map). The diff applies the same rule: an added line at the ordinal of a
removed line is that line, changed. A person who sees "one line changed"
when one line was edited is the whole point; "one removed, one added" for
the same edit would be the merge's bookkeeping showing through.

**Amended 2026-10-14 (burl-ff measured, burl-fb ruled): by ordinal alone,
one inserted line misreads everything below it.** `set_body` re-mints the
ids of lines it cannot keep, so a body with one line put in at the top
paired every old line with the line now in its slot: `a b c d` to
`x a b c d` read as four changed and one added. That is the shape an
agent's `burl_note_set_body` writes. So identity anchors the diff, and
between two anchors the lines whose ids are in one version only are
matched by **text** -- common prefix, common suffix, then a longest common
subsequence -- and a line matched by text is unchanged. Only what is left
between two text matches is paired by ordinal, the rule above; the rest is
added or removed. The same insertion now reads as one line added.
`seen_spec.cr` holds the insertion, the insertion with an edit and the
removal.

**Amended again 2026-10-15 (burl-ff measured, burl-fb ruled): no cap.** The
first version found the subsequence with a table capped at 250,000 cells
and paired a larger gap by ordinal alone. burl-ff measured what that cost:
a 600-line note rewritten whole with one line added at the top and one at
the bottom -- a gap the common ends cannot shrink -- read as 602 changes. The
subsequence is now Myers' O(ND) diff (`Seen.text_matches`), whose cost
grows with how many lines differ rather than with the note's length, in
linear memory, so there is nothing to cap. The same 600 lines read as 2
lines added, and a spec holds the matcher to a brute-force LCS's length.

Whether a note has unseen changes at all (the tree's bold title) is the
same diff, non-empty. A fast path skips it when the note's hash still
equals `seen_hash`.

### 5. Switching on records every note as seen, now, on this machine (Q6 (b))

`Seen#enable!` sets `changes_enable` to `true` and writes a row under this
device for every note, at its current hash, replacing every row left from
an earlier time it was on: "now" is the baseline. Every change after that
moment shows here. The UI's switch (frame S1) calls it.

**The setting and the snapshot are one transaction.** *Amended
2026-10-15:* they were two, and this section said a crash between them
"degrades to no marks rather than to wrong marks". That was false on a
machine that had the switch on before: its old rows marked every change
since that earlier look (burl-ff, measured; burl-fb ruled the fix).

**A switch that arrives on is adopted the same way** (Paul's Q11 (b),
2026-10-15). A drain, an import or a checkout can bring `changes_enable`
on without this machine's switch being touched, and so can
`FileSettings#set!` called directly. The refresh calls `Seen#adopt!`
before it diffs anything: when the setting's row -- its `updated_at` and
the device that wrote it -- is not the one this device recorded in
`note_seen_baseline`, the device snapshots as `enable!` does and records
that row. The two are compared for **equality, never ordered**
(burl-fb's design), so neither machine's clock decides it: an arriving row
stamped older than every row here is still a switch-on this device has
not adopted. A refresh that finds the row it recorded does nothing, so
the marks since then stay.

**Until it is adopted, nothing is marked** (burl-ff's N1, burl-fb's
ruling). `adopt!` can be refused -- the file held elsewhere, newer than
this build, or busy at that refresh -- and the rows it would have
replaced belong to an earlier look. `changes` answers nil and
`unseen_ids` nothing while the setting's row is not the one recorded;
the next refresh tries again.

The comparison holds only while every writer of `file_settings` leaves an
unchanged row's stamps alone. Today nothing drains or imports the table
(ADR-0040 §6's drain is designed, not built) and a whole-file copy carries
the row verbatim. A drain that keeps a row must not re-stamp it, and
`Checkout.restore_settings`, which re-stamps every row, would re-baseline
every note on a revert -- unreachable while nothing calls `revert_to!`
(burl-ff, read; on plan 409's backlog).

**A note with no row was created since you looked, and every line of it
is added** (Paul, REVIEW 1135 item 4, 2026-11-05). The tree draws it bold,
the changes view marks every line, and the footer bell counts it, by the
same `Seen#changes` and `Seen#unseen_ids`. A note whose lines are all
blank has nothing to read, so it counts as unchanged.

*Amended 2026-11-05 (plan 369 slice 2):* this section said a note with no
row had no baseline and showed no marks until it was first left. That hid
most of what agents write: on this repo's burl.burl, 436 of the 483 notes
created after tracking went on were never marked.

The new rule needs a first run. Before it, every note created since the
snapshot also has no row, and reading them all as new would open the list
with every one of them. So each device catches up once (`Seen#catch_up!`):
it writes a row, at the note's current hash, for every note it has none
for, and puts down a mark that says it did. Until then the device keeps
the old rule. A switch-on snapshot (`#enable!`, `#adopt!`) covers every
note, so it is a catch-up too and puts the mark down.

The mark is a `note_seen` row under the device whose `note_stable_id` is
`Seen::CATCH_UP_MARK`, `~seen-catch-up-1 (not a note)`, with an empty hash.
It is a row rather than a schema step because a step would make every
running burl and burl-mcp older than it refuse the file (burl-coordinator,
2026-11-05). No note can have that id, since stable ids are 32 hex
digits, and every query that reads rows as notes joins them to `notes`,
which the mark never matches. An older build's snapshot drops the mark
with every other row. The catch-up then runs again, and it only adds rows
for notes that have none, so a look recorded since is never moved
(`seen_new_notes_spec.cr`).

### 6. Leaving a note records it, and does not arm the autosave (Q7)

`mark!(note)` replaces this device's row with the note's current hash,
and only when the switch is on. The UI calls it when the selection
leaves a note (Q1), once the leave is final (`App#sync_body_to_selection!`,
after a refused leave has returned). It **does not arm the tail save**
(Q7): the footer does not move on a note change.

**Amended 2026-10-14 (burl-44, measured): that costs nothing durable.**
Q7 was put to Paul with the cost "a crash, or quitting with nothing else
unsaved, loses the record of what was looked at", and this record repeated
it. It is false. `mark!` commits its own `WriteTransaction`, which is in
the file's WAL at once. `Database#save` is the checkpoint and tail rebuild
(#563), not what makes a write durable. On the real display, a note left
with a real Down key and burl then killed with SIGKILL, with no save, read
back recorded at its current version from a separate read-only
connection. The same check read it unrecorded before the leave. So the
choice decides only the footer, and "saved" over a committed row is true.

The write refuses
at once under a held lock rather than waiting inside the frame
(`WriteTransaction.with_busy_timeout(0)`, Bind's reason), and any refusal
is swallowed: a look not recorded is a hint lost.

**Amended 2026-10-14 (Paul, on burl-ff's question): a leave counts only
after a dwell.** As first built, every leave was a look, so arrowing down
the tree through a dozen bold notes recorded all of them as seen, none of
them read. Now a leave records the note only if it was the open note for
`SeenDwell::SECONDS`, Paul's "about 2 s". The rule is `UI::SeenDwell`,
ticked with explicit seconds as `Autosaver` is: each frame's `dt`, a
script's `wait:`, a spec's pinned values. A reload of the same note keeps
its time, and a note passed is not recorded at all, so it stays bold. A
script runs before any frame, so a scripted leave counts only after a
`wait:` at least that long -- `seen-left` and `seen-back` wait 3 s, and
`seen-passed` and `seen-passed-back` are the leaves that do not count.
`realdisplay/seen-dwell-gesture.sh` shows both on one note with real keys,
by its database row and its title's pixels.
Ids are per file, so switching files resets the dwell: the next file's
note with the same id starts from nothing (burl-ff measured it
inheriting the time; `seen_dwell_app_spec.cr`).

### 7. A freed version shows no marks, and re-baselines on the next leave

If `blocks_at(seen_hash)` answers nil because a compaction freed that
version, `changes` answers "unknown", which the UI draws as no marks, and
the next `mark!` replaces the row (the coordinator's ruling). Keeping
looked-at versions out of compaction was the alternative: it would make
every device's last look a reason to retain old note versions, which is
growth paid for a hint.

### 8. Plan 411's machine key: a planned migration, not built

When plan 411 gives each machine a real key, `note_seen.device` (and
`guidance_acceptance.device`, which has the same column for the same
reason) move from the `DeviceId` UUID to it. The migration is a mapping
from this machine's old id to its new key, applied to this machine's
rows only, since another machine's rows are not this machine's to
rename. It needs its own spec, Paul's condition: a migration that maps
the wrong rows loses every seen-marker, which reads as "everything
changed". It is not built here.

## Consequences

- **The lines are marked on markdown and on todo.txt's plain list only**
  (Paul, plan 409: his ruling via the coordinator, then Q9 approving T2g
  (a), T4a and T4b). The matrix, the calendar, richtext and code show only
  that a note changed -- the bold title and the footer count -- and get no
  chip. With the switch on, a todo.txt list reserves markdown's 16 px
  gutter whether or not it changed, so turning the switch on moves every
  todo.txt list's text right by 16 px, once; with it off, nothing moves.
- **A file grows by one small row per note per machine**: every note at
  switch-on on the machine that flips it, and each note looked at on any
  other, plus one catch-up mark per machine (§5). Nothing is written
  while the switch is off.
- **Old burls**: a file at version 29 refuses to open writable in a burl
  that knows 28, as every newer-schema file does (`NewerFileRefused`).
- **Copies carry the rows; drains do not merge them.** A fork handed to
  an agent carries your marks, and nothing in it is reconciled on the
  way back. That is "travels, never merges" as ruled.
- **Other machines start from their own first look**: their id has no
  rows until they leave a note (decision 5).
- **The diff and the merge agree on what "the same line" is**: a line
  removed and another added in the very same position is read as that
  line changed, because what is stored cannot tell it from a whole-body
  writer's re-mint, and `Blocks#merge_buffer` reads it the same way.
- **A rename or a format change alone shows as no line changed**, since
  the diff is by line. The tree's bold title follows the diff, not the
  hash, for the same reason.

## Alternatives considered

- **A new random id for this feature.** Rejected: `DeviceId` is that id
  already, and two would disagree and double plan 411's migration.
- **Storing the seen version's blocks in the row.** Rejected: the object
  store already holds every version until compaction, and decision 7 is
  cheaper than copying bodies into a side table.
- **Diffing by text (a line diff) rather than by id.** Rejected: ids are
  what burl's notes already track across edits and moves, so an edited
  line is the same line. A text diff would call a moved paragraph
  "removed here, added there" and an edited line "removed and added".
- **Hash inequality as "changed".** Rejected for the tree: a rename
  changes the hash and no line, and would bold a note with nothing to
  show.
