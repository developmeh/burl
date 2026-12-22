# 0074. A queue file beside the notebook keeps the window's writes while another process holds the lock

## Status

**Proposed** (2026-12-19, lane burl-writequeue; plan 2623, todo 2683). Amends ADR-0070 section 5 and Open 360's held-open rule (note 257). Every file and line cited below was read on master `316764b7`. Nothing here is built.

**Revised 2026-12-19** (burl-coordinator): the mark that makes each change land once moved from a new table to a copy-local key in `file_settings`, so the design needs no format change (section 3). The router's sync-up and a real phone drain are named as unmeasured.

**Amended 2026-12-19** (Paul, plan 2623 and REVIEW 2684): Q5, actions left by a closed window do not run, and the footer lists them (section 5). Q6, a waiting change shows as made in the tree and the note where it was made, and other panels catch up when it lands (section 6). The Q2 and Q4 frames are approved as drawn. The status stays Proposed until Paul accepts the record.

**Amended 2026-12-19** (Paul, REVIEW 2694): a waiting change that cannot be added is set aside in the recovered folder with any rename, move or delete that depended on it, and the changes after it land (item 1, option B; section 3). A queue file burl cannot add stays untouched beside the notebook, and the footer says why (item 2, as drawn; section 5).

**Amended 2026-12-19** (Paul, REVIEW 2685): the footer line at the next open reads `not run after closing:` and names each action that did not run as the File menu names it. It stays until the next change, or until the action is run again (section 5).

**Accepted 2026-12-19** (burl-coordinator, on Paul's rulings): every design question is ruled, by Paul's answers to plan 2623 Q1 to Q6 and REVIEWs 2684, 2685 and 2694.

## Context and Problem Statement

This record covers what burl's window does with a change while another process holds the notebook's write lock, and how that change reaches the notebook once the lock is free. It is for whoever builds plan 2623's slices, and for anyone changing burl-ui's writes, the write log (ADR-0070) or the held-open window (Open 360) afterward.

SQLite lets one connection write at a time. burl-mcp, the router, a drain and the recipe timer all take that lock, and burl-ui's window meets it in two ways today:

- **The lock is held when the window opens.** The notebook opens read-only (`Database.open_or_hold`, `held_open.cr:97`). The footer shows a grey `read-only` chip and `waiting N s`. The body editor does not open (`app.cr:5819`), a rename does not start (`app.cr:6737`), and every other write raises `HeldElsewhereRefused`, which `ui.cr:1312` swallows without a word, as Paul ruled on note 257. A probe asks every 0.25 s whether the lock is free (`HELD_PROBE_SECONDS`, `app_held_open.cr`) and upgrades the window in place when it is. Nothing typed is kept, because nothing can be typed.
- **The lock is taken while the window is open.** The body editor keeps its text and retries with a backoff of up to about 2 s (`app.cr:6560-6700`). A one-shot write, such as a rename, fails at once with `could not make that change` (`ui.cr:1324-1331`).

Paul's words on 2026-12-13 set the goal: *"I want the UI to keep allowing input while a write lock is happening and then let it catch up when it can acquire a lock. We might need a write queue"*. He then ruled four questions on plan 2623:

1. **Q1.** The queue lives in a side file beside the notebook. It survives a crash and is replayed into the notebook on the next open.
2. **Q2.** The window shows nothing for the first ~2 s, then a footer count such as "3 changes waiting for burl-mcp", which clears when the changes land.
3. **Q3.** Everything is queued, export, publish, sync, drain and recipe runs included. An action that needs the notebook's current state waits behind the edits before it, runs once they have landed, and reports its result then, not at the click.
4. **Q4.** On close with changes queued, burl waits up to ~5 s for the lock. If it is still held, the changes stay in the side file to land on the next open, and burl says so.

The ADR-0070 rulings stand: a clash goes to the write-conflict queue and is never a silent overwrite (its rulings 3 and 4), and every replayed write lands in History, where Roll back can undo it (its ruling 5).

## How long the lock is held

The plan named this as unmeasured. It decides whether the queue is the normal case or the rare one, so it was measured on the desk on 2026-12-19, with the installed burl 1.83.0 binaries, on a `.backup` copy of this repo's `burl.burl` (478 MB, format v43). A watcher read `/proc/locks` every 0.5 ms and logged each change to the locks on the notebook and its `-shm` file. The write lock is the POSIX write lock on byte 120 of the `-shm` file (SQLite's `WAL_WRITE_LOCK`), and `/proc/locks` names the process holding it. A control run on a scratch file, where `sqlite3` held `BEGIN IMMEDIATE` for 1 s, read 1,009 ms, held by `sqlite3`.

The desk's load average rose from 4.5 to 16 during the runs, from other jobs.

| What held the lock | Runs | Each hold | Notes |
|---|---|---|---|
| burl-mcp starting (`Database.open`, `Migrate.run`) | 11 | 346-370 ms in 9 starts (two of them split in two holds); 1,202 ms and 2,931 ms in the other 2 | What made the two long ones long was not found. |
| burl-mcp `burl_note_append`, three calls 0.4 s apart, in 2 sessions | 6 calls | 13-71 ms | |
| `burl-backend merge` of a snapshot with one changed note (a drain's `Import.apply!`) | 1 | 383, 1,772, 353 and 2,354 ms | Four holds over 15.8 s; 4.9 s held in all. |
| `burl-backend serve` start, then a stop after 6 s (the router opens a notebook the same way) | 1 | 368 ms | Nothing was due for compaction at the stop. |
| `recipes run-due` with nothing due | 1 | none | |

Two longer holds are already measured elsewhere. A compaction's `VACUUM` alone took 4.9 s on a 654 MB copy (`serve/compaction.cr`), and `compact!` took 3.4 s on a 116 MB copy (note 262).

Two holds were not measured: the router's sync-up when a peer sends changes, and a real drain of a phone's fork. The merge above stands in for the drain, with one changed note. A phone that changed many notes holds the lock longer, by an amount nobody has measured.

So a window meets the lock often, and for a second or two at a time: about a third of a second at every burl-mcp start, seconds through a drain, and several seconds through a compaction. A dozen burl-mcp sessions starting together hold it for about 4 s end to end, at 0.36 s each. That is why the queue has to be the ordinary path, with nothing shown in the first 2 s (Q2), rather than an error path.

## Decision Drivers

- **Nothing typed is lost**, through a crash of burl or of the machine, as ADR-0070 requires.
- **The frame never waits on the lock.** `busy_timeout` stays 0 on the frame (`app.cr:5695`), as Product's rule *slow is fine; blocking is not* requires.
- **A clash is a person's decision**, through the write-conflict queue they already know.
- **Each queued change lands once.** A change applied twice is a doubled paragraph.
- **Order is kept.** A change lands after every change made before it, and an export sees every edit made before its click.

## Considered Options

The rulings settle what the queue is for. Six parts are decided here, and each names the options it weighed:

1. what the queue file holds, where it lives, and what it is called;
2. which writes go to the queue, and when;
3. how the queue drains, once each, in order, with conflicts;
4. how a queued export, publish, sync, drain or recipe run runs and reports;
5. what happens at close, after a crash, and on the next open;
6. what the window shows, which amends Open 360's held-open rule.

## Decision Outcome

### 1. The queue file holds write_log entries as JSON lines

The queue is a file beside the notebook, named for it with `-queue` on the end: `burl.burl-queue` beside `burl.burl`, as SQLite's own `burl.burl-wal` sits beside it. A person who looks in the folder sees what it belongs to, and Q4's message can name it.

The file is JSON Lines: one JSON object per line, each line ending in `\n`. The first line is a header:

```json
{"burl_queue": 1, "queue": "01a28f...", "notebook": "<notebook id>", "created": "2026-12-19T15:02:11.204Z", "writer": "burl 1.85.0"}
```

- `burl_queue` is the file's format number. A build that does not know the number leaves the file alone and says so in the footer.
- `queue` is an id minted when the file is made. The notebook records, per queue id, the last entry it applied (section 3).
- `notebook` is the notebook's id (`Identity::Link.notebook_of`). A queue whose id does not match the file at its path is never applied to it. That covers a notebook moved and another put in its place.

The window that makes the file holds an exclusive `flock` on it for as long as it has the notebook open. A second window on the same notebook that cannot take the `flock` does not queue: its writes are refused as they are today.

Every other line is one entry. **An entry is a `write_log` row** (ADR-0070 section 1), with the same names and the same meaning: `seq`, `at`, `note`, `kind`, `base`, `change`, `from_parent`, `from_sort_key`, `by` and `writer`. `base` and `change` hold the same JSON text, typed by `kind` as log format 1 types them. Two keys are added:

- `group`: present when several entries are one gesture, such as a delete of a subtree or an undo. A group lands in one write transaction, or not at all.
- `cancel`: an entry with `kind` `cancel` names the `seq` of an earlier entry. Undo of a change that has not landed appends one (section 2).

**The format fits write_log's, so it reuses it.** The six note kinds (`save`, `create`, `rename`, `move`, `delete`, `restore`) are format 1's entries, byte for byte, and they land through the same code: `Notes#replay_kept!`'s per-kind writers, with `Blocks#merge_buffer` for a save. What a log entry needs to land, its text, the text its writer read and the note's place, is exactly what a queued change needs. Two things are new, and neither changes format 1:

- **Record kinds**, one per kind ADR-0069 names (settings, remarks, shortcuts, attachments and the rest), as R1 requires: each carries that kind's typed arguments, and lands by calling the kind's own method again. Q3 queues everything, so the queue needs these where the write log does not yet. Each is added by its own slice, and a new kind is a new `burl_queue` number.
- **Actions**: `kind` `action`, `change` naming the action and its arguments (section 4).

**Written append-only, and synced off the frame.** The window appends a line with one `write(2)` on the frame, which costs microseconds and lands in the page cache, so a crash of burl alone loses nothing. An `fsync` runs off the frame, as a job (`jobs.cr`, ADR-0051) on a context of its own, so a long export or preview does not hold it back, at most 0.25 s after an append. A crash of the machine can therefore lose the last quarter-second of typing. A last line with no `\n`, or one that is not JSON, is a torn append and is dropped at replay.

**Considered: write the entries into `write_log` inside the .burl.** It fails at the first entry: the append is itself a write, and the lock is what refuses it. ADR-0070 section 5 already says so.

**Considered: a SQLite database as the side file.** It gives transactions, but the notebook's commit and the side file's commit can never be one transaction, so it buys nothing for landing once (section 3), and every append is an `fsync` on the frame.

**Considered: one row per changed line**, as ADR-0070 considered and refused for the same reason: a save is one decision by one writer.

### 2. Every write the window makes goes to the queue while anything waits

A write goes to the queue when either holds:

- **the lock is refused**: the write's `BEGIN IMMEDIATE` meets another process's lock (`HeldElsewhereRefused`, `WriteRefused`), or the window was opened held;
- **the queue is not empty**. A write that skipped ahead of the queue would land out of order: a rename typed after a new note would land before the note it names.

The writers do this themselves, as ADR-0070 section 2's writers append to the log: a refused write appends an entry and raises `Queued`, which the window treats as success. Every caller of a writer therefore gets queuing without a list of controls. The body editor's flush becomes a `save` entry whose `base` is the text the previous entry left, so a run of saves to one note lands as a run of three-way merges, each clean against the last.

**Undo and redo never wait.** Today they wait out the connection's 5 s `busy_timeout` inside the frame (`edit_controller.cr`, `#replay`). Under this record, undo of a change that has not landed appends a `cancel` naming its entries, and they are skipped at replay. Undo of a change that has landed, while the lock is held, runs its steps against the queue as one `group`.

**Mints happen at the click.** A new note's `stable_id` is minted when it is made, as a write log `create` does, so later entries can name it before it exists in the notebook. Until it lands, the window addresses it by that `stable_id`.

**Considered: queue only while the lock is refused, and write directly otherwise.** It breaks order, as above.

**Considered: one-shot writes only, leaving the body editor's retry as it is.** The editor's buffer is lost in a crash, and Q1 rules a queue that survives one.

### 3. The queue drains on the existing probe, once each and in order

**The probe drains it.** The window already asks every 0.25 s whether the lock is free (`HELD_PROBE_SECONDS`). The same probe drains the queue: it opens a write transaction with `busy_timeout` 0, so a held lock answers at once and the frame moves on. While the window was opened held, the probe's first success is the upgrade Open 360 already does (`#upgrade_if_free!`), and the drain starts on the probe after it.

**A frame spends at most about 8 ms on it.** Entries land in order, each in its own transaction, as `WriteLog.replay!` lands its entries, and the drain stops for the frame once its budget is spent. The lock is released between transactions, so a process waiting for it is not starved, and the rest lands on the next probe.

**Once each, recorded in the notebook, with no new format.** The mark is a key in `file_settings`: `queue_applied.<queue id>`, whose value is the `seq` of the last entry that landed. Each entry's transaction writes it with `FileSettings.put_on!`, on the same connection and in the same commit as the entry's writes, and republishes the settings in the root as that commit's other writes do. At replay, an entry at or below the mark is skipped. That is what makes a crash between the notebook's commit and the queue file's deletion harmless. When every entry has landed, the window deletes the queue file, then the key. A key with no file is harmless, and a file whose entries are all at or below its key is deleted unread.

The key is copy-local, like `decor_base.<copy_id>` (`FileSettings::DECOR_BASE_PREFIX`), the precedent this follows: Paul chose a settings key over a new table for the drain's own progress mark, so there was no format change, and an older burl keeps such a key and reads nothing into it. A drain never merges a copy-local key. Two costs come with it, and both are small:

- **It is in the hash.** `Merkle#settings_blob` hashes every `file_settings` row, so the root moves when the mark moves. The replayed writes in the same commit move it anyway, and the key is gone once the queue is empty.
- **Sync can carry it.** A peer that syncs while a queue drains receives the key, and its deletion later. It names a queue id that exists only beside this file, so on the peer it is a dead key until the deletion arrives.

**Considered: a table of its own, `queue_applied (queue, through)`, outside the hash.** It is the cleanest home, but it is a new format, and every machine must update before any of them writes the file again. That costs Paul's phone and desk an update for a mark that lives for seconds.

**Considered: `note_log.via`, set to `queue:<queue id>:<seq>` on the replayed write's history row.** It is outside the hash and needs no format change, but only note writes have history rows. A record write or an action would have nowhere to record that it landed.

**Considered: no mark, relying on replay being safe to repeat.** A save with a known base is: replayed twice, its three-way merge finds both sides already equal. A create can check its minted `stable_id`, and a rename, move, delete or restore lands the same twice. A save with an `"unknown"` base asks again about every line it changed, though, and record writes and actions are not safe to repeat. A recipe run would run twice.

**Considered: a "landed" line appended to the queue file after each commit.** The gap between the notebook's commit and that line's `fsync` is the crash this exists to survive, so it moves the problem rather than closing it.

**A clash goes to the write-conflict queue.** A `save` lands through `Blocks#merge_buffer`, with the entry's `base` as the base, its `change` as the incoming side and the note's current lines as the other side. Where another process changed a line the queued save also changed, the three-way merge keeps the current text in the body and queues the queued line in `write_conflicts`, with origin `Submitted` ("sent"), as ADR-0070 section 4 rules for the log. A note that went to Deleted, was archived or was purged meanwhile follows ADR-0070's amended section 4, unchanged. A rename or move whose base no longer matches lands anyway, as a second rename would, and History holds the old state. On a file a newer burl upgraded meanwhile, the same writers append to `write_log` instead (ADR-0070 section 6), so a queued change still reaches that burl.

**A change that cannot be added is set aside, and the rest go on** (Paul, REVIEW 2694 item 1, option B). A writer can refuse an entry even once the lock is free: its note is guarded, or the entry does not read. That entry's text goes to burl's recovered folder (`Recovered`, the folder burl already uses for text it cannot save), its batch's mark still advances, and the entries after it land. No change disappears without a word. A rename, move or delete of a note whose creation was set aside, which the writers would otherwise drop, is set aside too, into the same recovered file. The footer names each change set aside and the folder (frame `q7-2-stuck-text-set-aside`). Text for such a note lands as ADR-0070 section 4 lands a save to a purged note: a new note at the top of the tree, titled by its first line. A rename after a set-aside move renames the note where it still is.

One gap is named for the slice that builds this: `Notes#replay_rename!` asks `write_log`, never the queue, whether a save for a missing note is still coming. So through the queue, a new note, then a rename of it, then text for it, lands titled by the text's first line instead of the rename. Plan 2623's slice 2 makes it land under the rename.

**Considered: stop at the change that cannot be added, and let everything after it wait** (REVIEW 2694 item 1, option A, and slice 1 as merged). It keeps the order exact, but a change that can never be added then blocks every later one for good.

**History says it arrived late.** A landed entry's `note_log` row keeps the entry's `by` and `at`, as a replayed log entry does, with `via = 'queue'`. The History tab's label for it is drawn with that slice.

**Considered: coalescing a note's saves before they land.** It saves transactions, but the queue is append-only, and a run of saves to one note merges clean against itself.

**Considered: drain in a job off the frame, on a connection of its own.** It would hold the lock for the whole queue and starve the other process, and the window would then read a notebook another connection is changing under it. The frame's own connection and an 8 ms budget avoid both, at the cost of a long queue taking several probes.

### 4. An action runs behind the edits before it, and reports when it runs

Export, publish, sync, drain and a recipe run are actions. Each needs the notebook as it is once every edit before its click has landed, so an action is an entry like any other, and the queue does not pass it:

- **It starts when it reaches the front.** The drain reaches the entry, and submits the action to the jobs context as a click would (`jobs.cr`, ADR-0051). Entries behind it wait until it finishes, because a drain or a recipe run writes, and an export must not see edits made after its click.
- **Its result is reported when it finishes**, in the place its click reports today: the save zone's `exporting <name>...` and `exported <name>`, a drain's and a sync's own lines, a recipe run's result. Until it starts, it is one of the changes the footer counts.
- **At most once.** The `through` mark for an action is committed when it starts. A crash while it runs leaves it not run again, and the next open says so (section 5).

**Considered: refuse actions while the lock is held.** Paul ruled Q3: everything is queued.

**Considered: run an export at once, against the notebook as it is.** It would miss the edits before its click, which Q3 rules out.

### 5. Close, crash and the next open

**At close, burl waits up to about 5 s for the lock** (Q4). The window stays on screen and keeps drawing, and its footer says it is closing and how many changes still wait. The drain runs as usual during the wait. Pressing Ctrl+Q again closes at once. If the queue empties, the window closes. If the lock is still held at 5 s, the window says the changes are kept in the queue file and will be added on the next open, then closes. The wording and the frames are plan 2623's REVIEW.

**A crash leaves the queue file**, synced to at most the last quarter-second. Nothing else is needed: the next open finds it.

**The next open lands it.** When burl-ui opens a notebook it can write, it replays `write_log` first (ADR-0070 section 4), then the queue file. The queue's entries were made by this build or an older one, and both readers land them through the same writers. A queue file whose `notebook` does not match, whose format this build does not know (a newer burl wrote it), or that has a line in the middle that cannot be read, is left in place, untouched, and the footer says why until the next change (Paul, REVIEW 2694 item 2, frame `q7-3-queue-file-not-added`). A newer burl adds the first kind when it opens the notebook. While such a file is there, this window does not queue, and a change made while another process holds the lock is refused as it is today.

**Considered: moving a file burl cannot add into the recovered folder.** It clears the space beside the notebook, but a newer burl would no longer find its own file, so those changes would never be added.

**Only burl-ui lands a queue file.** burl-mcp and the router never read one. An action in it is something a person clicked and waits to see, and only a window can show its result.

**Actions left by a closed window do not run** (Paul, plan 2623 Q5, 2026-12-19). On the next open, the edits in the queue file land and its actions are skipped, and the footer lists each action that did not run. A publish or a sync that ran a day after its click would be a surprise. The cost is that the person runs it again. The save zone reads, for example, `not run after closing: Export Markdown, Publish HTML`: each action named as the File menu names it, in the order it was clicked. The line stays until the person's next change, or until they run the action again (Paul, REVIEW 2685, frames `q5-1-one-action-not-run` and `q5-2-three-actions-not-run`).

### 6. The window opens editable while the lock is held

This amends **ADR-0070 section 5** and **Open 360's held-open rule** (note 257, frames R1c and R2).

- **ADR-0070 section 5, "A lock held at open opens the window read-only. Nothing is typed."** is replaced: a lock held at open opens the window editable, and its writes go to the queue.
- **ADR-0070 section 5, "A lock taken while the window is open leaves the text in the editor ... no entry is added"** is replaced: such a write goes to the queue, the body editor's included.
- **Open 360's `read-only` chip and `waiting N s`** no longer show for a held lock. The chip stays for what is read-only in fact: an archived note (A1), a file a newer burl owns without this build's log (#563), a file read-only on disk. An editing key on a held file is no longer silently ignored, because it is no longer refused.
- **The footer count** (Q2) takes the save zone while changes wait: nothing for the first 2 s after the oldest waiting change was made, then `3 changes waiting for burl-mcp`, gone when the last one lands. A change is a gesture: one rename, one new note, one tick, one action; a note's typing counts once however many saves it took. The holder's name comes from `/proc/locks` on Linux, the same read the measurement used; elsewhere, and for a process burl cannot name, the count says `another program`.

- **A waiting change shows as made where it was made** (Paul, plan 2623 Q6, 2026-12-19). The tree shows a renamed, new, moved or deleted note at once, and the note shows its text and its ticks. The tree and the note each keep the waiting entries over what they read from the notebook, and drop each one when it lands. A new note is addressed by its minted `stable_id` until then (section 2). Search, backlinks, the task lists and the other panels read the notebook alone, and catch up when the change lands. Since the lock is usually held for under a second, that gap is usually under a second too.
- **Frames.** The footer count (Q2) and the close message (Q4) were approved as drawn in REVIEW 2684 on 2026-12-19: frames `q2-1-first-2-seconds` to `q2-4-landed`, and `q4-1-closing-wait` to `q4-3-next-open`.

### Consequences

- Good: a person can keep working through burl-mcp's start, a drain or a sync, and through a window opened while the lock was held.
- Good: a queued change lands once, in order, through the writers a direct write uses, with any clash in the write-conflict queue and its history marked as late.
- Good: the queue survives a crash of burl, and of the machine but for the last quarter-second.
- Bad: every writer the window calls has to append to the queue on a refused lock, and Q3 adds one entry type per record kind, as R1 already costs the write log.
- Bad: the mark that makes each change land once is a hashed settings key, so the root moves with it while a queue drains, and a peer that syncs then sees the key. It needs no format change, which a table of its own would.
- Bad: the tree and the note keep their own layer of waiting changes, and every other panel shows the notebook as it was until the changes land. For a second or two, search can miss what was just typed.
- Neutral: burl-mcp keeps its retry advice; only the window queues.

## References

- **Plan 2623** and Paul's rulings Q1 to Q4: burl://note/01a270160f2575658a03b0f70da0357a.
- **ADR-0070**: the write log; section 5 is amended here. `docs/adr/0070-a-write-log-inside-the-burl-keeps-the-writes-sqlite-refuses-until-a-burl-that-can-write-replays-them.md`.
- **ADR-0069**: the object store, and R1, one entry type per record kind. `docs/adr/0069-an-object-store-interface-sits-between-burls-objects-and-its-sql-tables.md`.
- **ADR-0051**: jobs off the frame. **ADR-0067**: `note_log`.
- **Open 360**: note 257, frames R1c and R2 and Paul's rulings; note 262, the read-only measurement.
- **Plan 2556**: one burl-mcp per notebook, which removes most of the contention at its source.
- `backend/src/burl/held_open.cr:97`, `ui/src/burl_ui/app_held_open.cr`, `ui/src/ui.cr:1312-1331`, `ui/src/burl_ui/app.cr:5695`, `:5819`, `:6560-6700`, `:6737`, `ui/src/burl_ui/edit_controller.cr` (`#undo`, `#replay`), `backend/src/burl/write_log.cr`, `backend/src/burl/notes.cr:1370` (`#replay_kept!`), `ui/src/burl_ui/jobs.cr`.
