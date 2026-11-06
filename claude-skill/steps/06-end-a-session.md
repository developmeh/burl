# Step 6: end a unit's session

**Skip this step if** the unit has not merged, or is parked on the owner:
a parked unit keeps its session.

A session ends at merge, and the next unit gets a fresh one.

## 1. The session closes itself

Ask the lane to:

1. fold its TODO note: every open line into the plan (a slice or a
   backlog line), onto another plan's backlog, or dropped with the reason;
2. write its handoff under *Handoffs* (copy the TEMPLATE HANDOFF), naming
   what it deliberately left undone, and the
   `burl-diskwatch.sh --mine` line after cleanup;
3. remove its worktrees, keeping its generators somewhere stated.

Wait for the handoff note's id **and** for the session to go idle
(`SendMessage` with `notify_when_idle`). Never end a session mid-turn.

## 2. End it and close its pane

The first line shows the session and its pane and changes nothing:

```
<skill>/scripts/fleet-end.sh <pid> --dry-run
<skill>/scripts/fleet-end.sh <pid>
```

The pid is the one its socket is named for. The script reads
`ZELLIJ_PANE_ID` from `/proc/<pid>/environ` at that moment, kills the pid
(never a pattern), waits for it to go, then
`zellij action close-pane --pane-id terminal_<id>`. It refuses its own
pane.

## 3. Then

- Archive the folded TODO note, done date first in its title.
- Remove the branch once merged: `git branch -d lane-<name>`.
- A free slot does not sit idle while known work waits: go back to step 4.
- When a plan's last slice has merged, rename it
  `DONE <YYYY-MM-DD> -- PLAN -- ...` and archive it.
