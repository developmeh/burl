# 0070. A write log inside the .burl keeps the writes SQLite refuses, until a burl that can write replays them

## Status

**Proposed** (2026-12-07, burl-history; plan 2320, WLOG-PLAN, todo 2321). Written on top of ADR-0069, which put the write log behind the object store's write methods and left the log's own format to this record. Every file and method cited below was read on master `6a01ac419`.

**Amended 2026-12-07** (REVIEW 2322): Paul answered the record's three open questions. The log has one format number, and a new format starts a second log beside it (Q1, see section 3). An older window says in the footer that its changes are kept (Q2). burl warns once a change has waited a day (Q3). Both are in section 6. Section 5 is rewritten for RO-CRASH (`7ac3ce1ae`, merged in `bbb7efb3b`), which made a file that is read-only on disk open read-only. The status stayed Proposed until Paul accepted the record.

**Accepted 2026-12-07: Paul accepted the record as amended (REVIEW 2322, its final question, answered "Accept it").**

**Amended 2026-12-07** (WLOG-2, the coordinator's answer to its Q2): a save whose writer took no read records its `base` as `"unknown"`, and replay never applies one clean (section 1). Log format 1 is unchanged, because no entry had been written before this rule.

**Amended 2026-12-08** (WLOG-6, coordinator): a `create`'s change also names the note's `icon` and `extension` (section 1), fields added before any create entry was written. Without them a replayed code note would lose its extension. Log format 1 is unchanged.

**Amended 2026-12-08** (WLOG-7, coordinator): the change shapes of a `move`, a `delete` and a `restore` are named (section 1), before any such entry was written, so log format 1 is unchanged. Section 4's note that is gone is ruled for each case: a save or rename to a note in Deleted lands there; a save to an archived note queues the lines it changed as "sent" conflicts and adds the lines it added; a purged note's save becomes a new top-level note titled by a kept rename of it, else by its first non-empty line; a kept move of a note deleted or archived since is dropped.

## Context and Problem Statement

This record covers what burl does with a change to a note when the notebook will not take it, and who later puts that change into the notebook. It is for whoever builds the write log's slices, and for anyone changing note writes, `SchemaKnowledge` or note history afterward.

A person types into a window, and the notebook under it refuses the write. Today there are three ways that happens:

- **A newer burl upgraded the file while this window had it open.** `SchemaKnowledge` (`schema_knowledge.cr`) finds a table or a format this build does not declare and refuses every write, as ADR-0025 requires. Since STALEUI AC 1 (merged as `a7509862b`), the window turns read-only at the first refused write, and text typed before that is kept at quit in a recovered file ending `-upgraded.md` (`app_replaced.cr:247`, `recovered.cr`). The text survives as a loose file, not as a change to the note.
- **Another process holds the write lock past the busy timeout.** The write raises `WriteRefused` (`write_transaction.cr:45`). burl-mcp answers the model with its retry advice (`mcp/tools.cr:690`). The window retries on its next tick.
- **The file cannot be written at all**: a read-only filesystem, a permission, or damage. SQLite raises its own error, and each caller rescues `SQLite3::Exception` by name.

Paul's words on 2165 set the goal: *"the point is trust and no data loss it doesn't mean the merkle table is always in sync"*. Nothing typed is lost, even if sync and the hash see it late.

## Rulings this record takes as given

Paul ruled each of these on 2165 or 2184. They are not reopened here:

1. **A log only.** No note files go into the archive. Export stays the way to get notes out as files.
2. **The log lives inside the .burl.**
3. **Both burl-ui and burl-mcp append to it** when a database write fails.
4. **Replay sends any clash to the existing write-conflict path.** The log resolves nothing itself.
5. **Entries borrow `note_log`'s shape** (ADR-0067). A replayed change lands in note history as its own source, "from the write log", so it can be rolled back like any other.
6. **The log answers STALEUI part 2.** An older window keeps taking typing into the log, and the newer burl replays it. The question in REVIEW 2154 is closed in favor of this design.
7. **The object-store interface comes first, and the log is its first user** (ADR-0069).

## Decision Drivers

- **Nothing typed is lost.** A refused write leaves its text somewhere a later burl reads without a person's help.
- **A clash is a person's decision.** It reaches them through the write-conflict queue they already know, never as a silent overwrite.
- **Replay happens once.** An entry applied twice is a doubled paragraph.
- **An older burl can append to a newer file.** This is the case STALEUI part 2 needs, and it is the case `SchemaKnowledge` refuses today.
- **Every write that has a log entry can be undone** through History's Roll back.

## Considered Options

The rulings above settle what the log is for. What is left is how it is built, and each part below names the options it weighed. Six parts are decided here:

1. what an entry holds;
2. which writes get an entry;
3. how an older build may append to a newer file, and how the log's format changes;
4. how a burl replays an entry;
5. what happens when the log cannot be written either;
6. what the window shows, and when burl warns.

## Decision Outcome

### 1. An entry holds text, not hashes

`note_log` names a note's state by the hash of its note object (`version`). A refused write never stored an object, so an entry cannot name one. Each entry carries the text itself, the text the writer had read, and the note's place:

```sql
CREATE TABLE write_log (
    seq           INTEGER PRIMARY KEY,
    at            TEXT    NOT NULL,
    note          TEXT    NOT NULL,
    kind          TEXT    NOT NULL,
    base          TEXT,
    change        TEXT    NOT NULL,
    from_parent   TEXT,
    from_sort_key TEXT,
    by            TEXT,
    writer        TEXT    NOT NULL
) STRICT;
```

- `seq`, `at`, `note`, `kind`, `from_parent`, `from_sort_key` and `by` mean what they mean in `note_log`. `note` is the note's `stable_id`. For a `create`, it is the id the writer minted. `by` is NULL for the person at this machine, and `mcp` or `mcp:<client>` for burl-mcp, as in ADR-0067.
- `base` is what the writer read before it wrote, as JSON. For a `save` it is the lines as `[line stable_id, text]` pairs. A save whose writer took no read has the JSON string `"unknown"` instead: `Notes#set_body`, `#append_body`, `#set_body_lines`, and a forced `#merge_body_lines`. Such a base is never the note's current lines, which on a file a newer burl wrote are text the writer never saw. Replay asks about every line such an entry changes and never applies it clean (coordinator, 2026-12-07, WLOG-2). For a `rename` it is the old title. For a `move` it is NULL, because `from_parent` and `from_sort_key` already hold the old place.
- `change` is what the writer sent, as JSON, typed by `kind`: the lines for a `save` (the same pairs `Blocks#merge_buffer` takes), the title for a `rename`, for a `move` and a `restore` the place the note goes (`{"parent", "sort_key"}`, the parent as its `stable_id` or null for the top of the tree), `{}` for a `delete` (Deleted is where it goes; its old place is in `from_parent` and `from_sort_key`, as a `move`'s is), and for a `create` one object holding the title, format, parent, sort key, icon, extension and lines (`{"title", "format", "parent", "sort_key", "icon", "extension", "lines"}`, the parent as its `stable_id`; icon and extension named 2026-12-08).
- `writer` is the build that appended the entry, as `burl --version` prints it. Replay does not read it. It is there for whoever opens the table in `sqlite3` to ask why an entry is there.

An entry therefore needs nothing else in the file to be replayed. Compaction, a lost object or a newer object format cannot strand it.

**Considered: an entry that names hashes, as `note_log` does.** It fails at once, because the write that would have stored the object is the write that was refused.

**Considered: one row per changed line.** It is closer to the write-conflict queue, which is anchored to a line. But a `save` is one decision by one writer. Split into lines, replay could apply half of it, then meet a clash, and leave a note no writer ever saw.

### 2. The first entries are the note writes `note_log` records

The writers that record `note_log` rows (ADR-0067, *Who writes*) are the ones that get an entry:

- `save`: `Notes#set_body`, `#append_body`, `#set_body_lines`, `#merge_body_lines`, `#merge_body`;
- `create`: `Notes#create`;
- `rename`: `Notes#rename`;
- `move`: `Notes#move`;
- `delete`: `Deleted.trash!`;
- `restore`: `Deleted.restore!`, `Deleted.untrash!`.

When one of these meets a refusal, it appends an entry and returns as if it had written. Its caller sees a different result: a tool answer that names the log, or a window state (see section 6). Three of `note_log`'s kinds get no entry:

- `purge`, because deleting for good on a notebook that refuses writes is not something to save up and do later;
- `rollback`, because a roll back is itself a `save` of an older text, and is logged as one;
- the record kinds of ADR-0069 (annotations, settings, shaders, bindings, attachments and the rest), which are refused as they are today. Under R1, each record kind joins the log later with its own entry type. A new entry type is a new log format (section 3), so record kinds come in batches, each batch a new log. Each is a later slice, on the plan's backlog.

**Considered: every write the object store makes, from the first slice.** R1 makes that about ten entry types before a person's typing is safe. The note writes are where typed text goes, so they come first.

### 3. The log's table is frozen, and the one table an older build may append to

A log that only a build at the file's own format could write would be useless for the case that matters most. That case is a window older than its file. So:

- **`write_log`'s shape is frozen at v42.** No later format changes its columns.
- **One format number for the whole log** (Paul, REVIEW 2322 Q1, answer b). `write_log` is log format 1, and its format covers both its columns and the JSON in `base` and `change`. Neither changes within a format. A change to either, including a new `kind`, is a new format. That means a second log beside the first, a new table named `write_log_2`, then `write_log_3`. Entries carry no format number of their own.
- **No migration drops a log.** A file keeps every log table it has ever had, because an older window appends to the log of its own format for as long as it stays open.
- **`SchemaKnowledge` allows an append to the log of the build's own format on a file it otherwise refuses**, when that table has exactly the frozen shape. Nothing else is allowed: no other table, no other log, no update and no delete. The refusal of every other write stands, so ADR-0025's guarantee holds for everything but this one append.
- **A replaying burl always knows every log it finds.** Only a build that cannot write the file appends, so its format is at most the file's. Only a build that can write the file replays, so its format is at least the file's. A table the replayer does not know is left alone; by this argument the case does not arise. Replay reads every log it knows, and orders entries by `at`, then by format, then by `seq`.
- **A build from before v42 knows nothing of the log.** It refuses as it does today, and the STALEUI AC 1 path still keeps its text at quit. STALEUI part 2 is answered for every window from the release that ships v42 on.

**Considered: a log file beside the .burl.** It is writable whatever SQLite thinks of the notebook. Paul ruled the log lives inside the .burl.

**Considered: letting an older build write the whole file once its own tables match.** It is broader than the problem, and it would undo ADR-0025 for every table.

**Considered, and asked as Q1: a format number on each entry**, with one log holding entries of every format. It keeps one table, and replay would leave alone any entry whose number it did not know. Paul chose one number per log. The cost is that a replayer reads two logs while both formats are in use.

### 4. Replay applies each entry once, through the same writer, and sends a clash to the write-conflict queue

- **Who replays.** Any burl-ui or burl-mcp that can write the file at its format. It replays when it opens the file, after migration and before the first frame or tool call. It replays again whenever it sees another connection's commit add entries: it already watches `data_version` for other writers (`app_frame_events.cr`).
- **One entry, one transaction.** Each entry is applied and deleted in the same write transaction, in `seq` order. If two burls race, whichever commits first applies it, and the other finds the row gone. A crash between two entries leaves the rest for the next replay.
- **A `save` goes through `Blocks#merge_buffer`.** Its `change` lines are the incoming side, its `base` lines the base, and the note's current lines the person's side. Where the note has moved on since the writer read it, the three-way merge already queues the logged line in `write_conflicts`, with origin `Submitted` ("sent"), and keeps the current text in the body (`write_conflicts.cr`, `blocks_buffer_merge.cr:186`). That is the existing write-conflict path, as ruled. A `rename` or `move` whose base no longer matches is applied anyway, as a second rename or move would be today. Its history row records the old state, so Roll back can undo it.
- **A note that is gone.** A `save` or `rename` whose note is in Deleted is applied there. One whose note was purged becomes a new note at the top of the tree, with the entry's title and text, so the text is not dropped.
- **History.** `note_log` gains one column, `via TEXT`, NULL for a write made directly. A replayed write's history row has `via = 'log'`, and keeps the entry's `by` and `at`, so History shows who wrote it, when, and that it arrived late. The History tab's label for such a row is drawn with the UI slice. Roll back works unchanged, because the row is an ordinary `note_log` row with a version.
- **Copies carry no entries.** `write_polyglot_copy` deletes every log's rows, as it does `note_log`'s. A burl that can write has replayed them already. One that cannot leaves them in the file it was writing to, where the next replay finds them. A copy that carried them would be replayed twice, once from each file.
- **The log is outside the hash**, as `note_log` is. A logged change reaches the Merkle tree, and so sync, only when it is replayed.

**Considered: replay at open only.** It is simpler, but STALEUI part 2's newer window would then never see the older window's typing until it reopened the file.

**Considered: marking an entry replayed instead of deleting it.** It keeps a forensic trail. But the history row already is that trail, and a marked row is one more state for every reader to get right.

### 5. When the log cannot be written either

A lock and an unwritable file refuse the log's append as surely as they refuse the write it stood in for. The log covers only the newer-format case. The other two were measured in WLOG-0 (note 2324), and neither needs it:

- **A file that is read-only on disk opens read-only** (RO-CRASH, `7ac3ce1ae`). `SchemaKnowledge` records at open that the file is not writable. burl-ui shows the `read-only` chip and "read-only: this file's permissions do not allow saving", and its editor takes no typing. burl-mcp answers with `UnwritableRefused`: "this file is not writable on disk, so it is open read-only. Nothing was changed." Nothing is typed, so nothing needs keeping. This replaces the draft of this section, which assumed burl-ui kept such text in memory. WLOG-0 showed it did not: the window was editable and crashed at quit.
- **A lock held at open** opens the window read-only, as it does today (WLOG-0 case B). Nothing is typed.
- **A lock taken while the window is open** leaves the text in the editor, which saves it once the lock is released (case B2). The editor's buffer already is the in-memory copy, so no entry is added. burl-mcp keeps its retry advice.
- **A file made read-only while it is open** is not measured. Its write fails with SQLite's own error, as case A did before RO-CRASH. WLOG-10 measures it first, and is built only if text is lost.

### 6. What the window shows, and when burl warns

- **The window stays editable** whenever its writes go to the log: on a file a newer burl upgraded while it was open, and on a file that was already newer when it opened, if that file has this build's log. Today both cases are read-only (STALEUI AC 1, and WLOG-0 case C). A newer file without this build's log stays read-only, as today.
- **The footer says the changes are kept** (Paul, REVIEW 2322 Q2, answer a). The sentence goes in the save zone's slot, where `read-only: written by a newer burl, upgrade to edit` goes today, and the `read-only` chip is not shown. Its wording and its frames at 1280x800 go to Paul before WLOG-8 is built.
- **burl warns once a change has waited a day** (Paul, REVIEW 2322 Q3, "after 1 day"). The window compares the oldest waiting entry's `at` with the clock. It reads that `at` at open and sets it at its first append, so no query runs per frame. From a day on, the footer sentence becomes a warning that says how long the changes have waited and what empties the log: opening the notebook in a burl that can write it. A burl-mcp answer that names the log says the same. The wording is drawn with the footer sentence.
- **The clocks need not agree.** The age is a warning only. A machine whose clock is wrong warns early or late, and no entry's replay depends on it.

**Considered, and asked as Q2: a colored band across the top of the editor.** It is harder to miss, but it costs a new band and takes room for the whole session. The footer is where burl already says the notebook's state.

**Considered, and asked as Q3: a week, a count or size limit, or no warning.** Paul chose a day.

### Consequences

- Good: on a newer-format file, a person's typing and an assistant's writes become entries, and a burl that can write puts them into the notes, with a conflict question wherever they clash.
- Good: a replayed change is in History with its writer and time, marked as from the write log, and Roll back undoes it.
- Good: entries hold their own text, so nothing else in the file has to survive for replay to work.
- Bad: `SchemaKnowledge` gains its first exception. The frozen shape keeps it narrow, and the spec for it has to prove that every other write is still refused.
- Bad: a log's table and its JSON can never change. Anything new, a new `kind` included, needs a second log, and replay reads every log the file holds.
- Bad: a logged change reaches sync late, and only once some burl that can write has opened the file.
- Bad: annotations, settings and the other record kinds stay unprotected until each gets its entry type.
- Neutral: windows from before v42 behave as they do today.

## References

- **ADR-0069**: the object-store interface; R1, one entry type per record kind; `docs/adr/0069-an-object-store-interface-sits-between-burls-objects-and-its-sql-tables.md`.
- **ADR-0067**: `note_log`, its kinds and writers; `docs/adr/0067-a-per-machine-note-log-outside-the-hash-holds-a-notes-history.md`.
- **ADR-0025**: an unknown schema opens read-only.
- **2165**: the write-log design note and Paul's rulings; burl://note/01a24623e1317f308b051e42c8cf170f.
- **2184**: the object-store plan; the order ruling.
- **STALEUI AC 1**: `a7509862b`; handoff note 2164; REVIEW 2154.
- **Plan 2320**: this record's plan, slices and REVIEW; burl://note/01a2508e2cac760784b57bf3db5a379a.
- **REVIEW 2322**: Paul's answers to Q1, Q2 and Q3; burl://note/01a25090db557caa850495e97ffc8ed6.
- **WLOG-0, note 2324**: what each refused write does today, measured; burl://note/01a2509a2cd77cde89950a780f3b93ba.
- **RO-CRASH**: `7ac3ce1ae`; a file that is read-only on disk opens read-only.
