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

Without `--end` it shows the session and its pane and changes nothing:

```
<skill>/scripts/fleet-end.sh <pid>
<skill>/scripts/fleet-end.sh <pid> --end
```

The pid is the one its socket is named for, and only that one is taken: a session's child (its burl-mcp server) carries the same pane id and is refused. The script reads
`ZELLIJ_PANE_ID` from `/proc/<pid>/environ` at that moment, kills the pid
(never a pattern), waits for it to go, then
`zellij action close-pane --pane-id terminal_<id>`. It refuses its own
pane.

## Refresh instead of ending

When the unit is done but the session can carry on, refresh it. It must
have folded its TODO note, written its handoff, said it is ready, and gone
idle. The first line shows the plan and types nothing; `--clear` types
`/clear` into its pane and `--send` delivers the kickoff, once the clear is
seen to have happened:

```
<skill>/scripts/fleet-refresh.sh lane-<name> <handoff-note-id>
<skill>/scripts/fleet-refresh.sh lane-<name> <handoff-note-id> --clear --send
```

It refuses a busy session (typed input would queue behind the running turn
and land later; both its screen and Claude Code's own status are read), a screen it cannot read, and your own pane. `/clear` does
not restart MCP servers, so the kickoff says so; run `fleet-mcp.sh` and
Reconnect any stale server. The typing goes through the same empty-prompt
probe as `zpane.sh`, and is not yet exercised against a live pane: try it on
a scratch session first.

## 3. Then

- Archive the folded TODO note, done date first in its title.
- Remove the branch once merged: `git branch -d lane-<name>`.
- A free slot does not sit idle while known work waits: go back to step 4.
- When a plan's last slice has merged, rename it
  `DONE <YYYY-MM-DD> -- PLAN -- ...` and archive it.
