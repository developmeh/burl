# 0078. A save through a file pairs lines by guess

## Status

**Proposed -- 2026-12-28.** Slice 2 of the burl-mount plan.

## Context

burl merges a write line by line: each line has an id, and the writer says
which version it read. A file has neither. An editor hands back the whole
text, and it opens a new file handle to do so, so the handle that saves is
not the handle that read.

ADR-0016 part 3 rejects pairing lines by guess in the editor. There burl sees
each edit as it is typed and never has to guess. A file save gives nothing but
two texts, so the choice is to guess or to refuse the save.

## Decision

**What each process was given is recorded**: every version it opened for
reading since its last save, and the text of that save. Paul ruled the rest on
2026-12-28.

- The save is compared with the version closest to it: *"The one closest to
  your text, and ask on an undo"*. Of two as close, the older.
- A saved line that puts back what an older version said, where the writer was
  also given a newer one, is asked about on a card. A deliberate undo and a
  screen that is behind look alike.
- A process that read nothing and emptied the file replaces the note's text:
  *"Replace the text and keep the old version"*. A process that read, or one
  burl cannot tell about, never replaces: at worst its lines wait on a card.

**Lines are paired by text**, keeping their order (`ForceAlign`, plan 2052),
and then a line that moved is found by its text.

**A version is stored as its hash and a digest of its text**, not as text,
except for a save the note merged differently: that text is in no version.
The record is a file apart from the read log, because it is read back to
decide and the read log never is. It lives where it is gone after a reboot,
since it is about running processes.

## Consequences

- A line rewritten completely can pair with the wrong old line, so a remark or
  a task's record can end up on another line.
- A line deleted elsewhere stays deleted when the screen still shows it, with
  no card: there is no line left to hang one on.
- A program that saves from a child process, having read in the parent, read
  nothing by this rule.
- When the record is lost or full, saves wait on cards. Nothing is replaced on
  a guess about who read what.
- A program that holds one note twice, such as an assistant with several agents
  in one process, is one reader. After one of them saves, the older version is
  forgotten, and a save by the other can take that change back unasked. Keeping
  the older version would ask at every ordinary undo.
- A line added after a version the program was also given is kept when the save
  lacks it, without a card. Somebody who read the newer text and deleted the
  line has to delete it again.
- A whole-body write gives a line that changed place a new id. A version's line
  is then taken to be the note's line with the same text, which is a guess: two
  lines alike may be taken one for the other.
- An option a file adds to an answered question stays in its list, unticked, so
  the answer then reads against one option more than were offered. A card cannot
  hold it, since a card hangs on a line the note has. burl-mount says that an
  option was added.
- Whether a note has moved out of `--note` is checked just before the save, not
  in the save's transaction. A note moved between the two is still saved.
- When a save cannot be recorded, this mount treats what that process holds as
  not known, and cuts the record file so a later mount does too. If the cut also
  fails, a later mount can read the older record for a process still running.
