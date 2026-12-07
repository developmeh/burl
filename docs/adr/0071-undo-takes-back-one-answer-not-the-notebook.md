# 0071. Undo takes back one answer, not the notebook

## Status

**Accepted 2026-12-07: per-item Undo per Paul** (REVIEW 2339 Q1; plan 280, SLICE MR-UNDO, note 1066). It supersedes the last paragraph of ADR-0054's *Accepting, whole or per note*, and nothing else in ADR-0054.

## Context and Problem Statement

A copy's arrival is a proposal (ADR-0054). Its clean changes land when it arrives, and its contested items wait for Mine, Theirs or Edit.... Paul asked, on 1035 Q6, that *each accept can be undone as one step*. ADR-0054's last paragraph on accepting said how: before each answer home takes a history snapshot, and undoing the answer reverts home to that snapshot. Undoing an older answer also undoes everything done since.

That revert takes the whole notebook back, so it also throws away everything typed in any note since the answer. The words are kept in History, but you would have to go and find them. REVIEW 2339 put this to Paul with a worked example, and he chose the other way.

Building it also showed two costs the snapshot design had not counted:

- History keeps its newest 200 points (`HISTORY_KEEP_COUNT`, `database.cr`). A snapshot per answer, before and after, means "Theirs for the rest" on 100 items fills all 200, and the next compaction pushes every real history point out.
- A revert to before an answer also takes back the clean changes of any later arrival, without unwinding that arrival. That copy's fork pin still says those changes were consumed, so they are lost until it is published again.

## Decision Drivers

- Undo never takes away anything you wrote elsewhere (Paul, 2339 Q1).
- Undoing one answer leaves your other answers alone.
- History is for the person's own points in time. Undo must not crowd them out.
- An undo either does exactly what it says, or says plainly why it cannot.

## Considered Options

- **A. Per item.** Undo writes back only the places that answer changed, and the item waits again. Nothing else in the notebook moves.
- **B. Whole notebook.** Undo reverts home to a snapshot taken just before the answer, after a warning that lists what goes with it (ADR-0054 as written).

## Decision Outcome

Chosen: **A, per item**. Paul answered REVIEW 2339 Q1 on 2026-12-07 by ticking: *"Only that item: its line goes back to yours and the item waits for you again; nothing else in the notebook moves. Cost: if that line was edited after you answered, Undo refuses and you fix it by hand. Buys: Undo never takes away anything you typed elsewhere, and undoing one answer leaves your other answers alone. Fails: there is no single step that undoes several answers at once. This amends ADR-0054's last paragraph on accepting."* It was the recommended option.

### How it works

- **Two pins per answer.** Inside the answer's window, home pins its live tree just before the answer and just after it, as `undo:<row id>:before` and `undo:<row id>:after`. They are trees because every named root is a tree to its readers: a drain's base search walks them, as it walks history points. These are `pin` roots, not `history` roots, so they stay out of History and its 200-point count. `merge_conflicts.undo_root` records `undo:<row id>`. A tree shares every note but the answered one with the trees around it, so a pin costs a few small objects.
- **What an undo checks.** It compares the note as it is now against the after-object, at each place the answer changed: lines and their order, guidance lines, the note's fields (title, icon, format, extension, spans, and its place), and attachments by name. If any of those places changed since the answer, Undo is not allowed: *"Packing changed after your answer. Undo is not allowed."*
- **What an undo writes.** Each changed place goes back to the before-object. The row is open again, with no answer, and no `decided_by`. If the answer was the last one and closed the proposal, the proposal opens again, with the two pins its close dropped.
- **How long.** `Database#compact!` drops undo pins on history's age rule (90 days, `HISTORY_KEEP_MAX_DAYS`), and those of rows no longer answered. Once they are gone: *"This answer's history is no longer kept. Undo is not allowed."*
- **Attachments.** An answer no longer drops the copy's parked bytes (ADR-0055 dropped them on any answer). Taking theirs keeps home's displaced bytes parked too. Both stay while the answer's undo pins do, and the compaction that drops the pins drops them. With those bytes kept, attachments have the same two reasons an undo is not allowed as everything else. There is no third one.
- **Undo them** (Paul, 2339 Q2: the arrival is taken back and the proposal leaves the list). It reverts home to the tree just before the arrival, as reverting an arrival does today, and the proposal is marked declined. Anything written since the arrival goes too, kept in History. It is not allowed when any other copy has arrived after this one, whose clean changes the revert would take back without unwinding (burl-coordinator, 2026-12-07): *"Another copy arrived after this one. Undo is not allowed."*

### Consequences

- Good: an undo never touches a note the answer did not, or a line the answer did not write.
- Good: History keeps exactly the points it kept before MR-UNDO, however many items are answered.
- Bad: no single step undoes several answers at once (the cost Paul accepted).
- Bad: an older build does not drop `undo:` pins or the bytes they keep. That is growth, not a misread, and it stops once a build with this ADR compacts the file.
- Bad: an answered attachment keeps up to two files' bytes for 90 days instead of none.

## More Information

- ADR-0054, *Accepting, whole or per note*: its last paragraph now points here.
- ADR-0055: a resolved attachment conflict no longer drops its parked bytes at once. They go with the answer's undo pins.
- `backend/src/burl/conflicts_undo.cr` (`Conflicts.undo!`, `.prune_undo!`), `Proposals.undo!`, `Proposals.undo_arrival!`, and `burl-backend undo` and `undo-arrival`.
