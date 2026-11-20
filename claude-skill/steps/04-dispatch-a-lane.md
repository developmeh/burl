# Step 4: dispatch a unit to a lane

**Skip this step if** every building slot is in use (at most 6 building
sessions), or nothing on the Roadmap is ruled and ready. Then wait, or
work the review queue (step 5).

One unit (a slice of a plan, or one bug on a plan's backlog) gets one
fresh session from dispatch to merge.

## 1. Pick the unit

- One feature plan in flight at a time; bugs run beside it. The next unit
  is a feature slice when the review queue has room, and a bug otherwise.
- The slice's AC is the lane's stop condition. Its plan's *Decisions* and
  dated rulings are what is ruled; anything else is undecided and the
  brief says so.
- A request made in conversation is written into a plan **before** it
  gets a lane. Check the plan is not parked on the owner.

## 2. Write it down in the notebook

1. Move the plan to *Plans > Active* if it is not there.
2. Make the lane's TODO note **directly under the slice note** (under the
   plan itself for a plan-level unit), in **todotxt** format, titled
   `lane-<name> -- <unit>: <what it builds> (<YYYY-MM-DD>)`, with the
   slice's steps. Copy the TEMPLATE TODO note. **One line carries the
   worktree as a todo.txt pair**, because the mod reads only the pair:

   ```
   Worktree for this lane worktree:~/repos/<project>-lane-<name> branch:lane-<name> +<ID>
   ```

   (Some plans nest their lanes' notes in a `LANES -- <ID>` folder as the
   slice's last child; that works too, but the note directly under the
   slice is what the fleet does today.)

## 3. Launch the session in the main checkout

Check the lanes tabs first (two sessions per tab), then, from the main
checkout:

```
<skill>/scripts/fleet-launch.sh lane lane-<name>
```

**The session starts in the main checkout, not in its worktree**, because
Claude Code keys project-scoped MCP servers by the folder a session starts
in: a session started in a worktree does not load the notebook's server,
and a worktree's own `.mcp.json` is a separate approval.

`fleet-launch.sh` picks the last `lanes-<n>` tab with room, or opens the
next one and closes that tab's default shell, and returns focus to you.

Find a session's pane from its name, without asking it for
`$ZELLIJ_PANE_ID`. The name is the pane's title. The script reads only the
pane listing, and refuses on no match or several:

```
<skill>/scripts/fleet-pane.sh lane-<name>
```

`zpane.sh` takes the same name where it takes a pane id. It reads (`@dump`) freely and types only with `--type`, never into its own pane.

After an upgrade, and whenever a lane's notebook writes are refused, check
which MCP servers the sessions are running. A session keeps the server it
started with, and `/clear` does not restart it:

```
<skill>/scripts/fleet-mcp.sh
```

It lists each session's burl-mcp servers against the installed one and
the notebook's schema version, and prints the fix for each stale one:
`/mcp`, the notebook's server, Reconnect, in that session's pane. It
changes nothing. A Reconnect leaves the old server running beside the new
one, so older servers are listed as superseded and not counted.

To see the whole fleet on one screen:

```
<skill>/scripts/fleet-status.sh
```

One row per session: name, tab, pane, state (Claude Code's own status:
busy, idle, shell), model, bound note, its MCP servers against the installed
one, and worktree. It only reads, moves no focus, and reads no pane's screen.

## 4. Brief it

When its socket appears in `ListAgents`, send one brief, complete in
itself:

- **who it is**: `lane-<name>`, working `<unit>`; it reads `roles/lane.md`
  in this skill;
- **its worktree, which it makes itself** off the sha you name (the
  current main branch, re-read with `git rev-parse` as you write):

  ```
  git worktree add -b lane-<name> ../<project>-lane-<name> <sha>
  ```

  It works there, and keeps its Claude session where it started;
- **its TODO note's id**, and to bind it with
  `bind_todo {note: <id>, worktree: "~/repos/<project>-lane-<name>"}`.
  The `worktree` argument as well as the pair: a prose worktree line is
  never read;
- **what to read first**: `burl_guidance_read` on its TODO note (which
  cascades Work and Plans), the plan, the slice, any handoff;
- **the unit and its AC**, pasted, with the rulings quoted from their
  source and every number re-measured off the main branch;
- **what is undecided**, stated as undecided;
- **where the others are working**, by file and region.

Its first reply must confirm its model and a `complete:true` guidance
read. Lanes never push and never merge. Relay its claims as relayed until
you have checked them with `git show`.

Write the brief to a file, then deliver it by name. The first line shows
what would go, and sends nothing; `--send` delivers it, once:

```
<skill>/scripts/fleet-brief.sh lane-<name> brief.md
<skill>/scripts/fleet-brief.sh lane-<name> brief.md --send
```

It waits, with a deadline (`FLEET_BRIEF_WAIT`, 60 seconds), for the
session's socket, which is named for the claude process in that pane. It
refuses a name that matches no pane or several, your own pane, and an empty
brief. A zero exit means the bytes were written to the socket, not that the
session read them: watch `ListAgents` or its first reply. It never retries,
because a second send would brief twice. To launch and brief in one step,
add `--launch lane` to the `--send` line, which runs `fleet-launch.sh` first
and refuses when a pane already carries that name.

Next: when it hands over a sha, `steps/05-verify-and-merge.md`.
