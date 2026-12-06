# Step 1: become the coordinator

**Skip this step if** you were briefed as a lane, a reviewer or the
support seat: read `roles/lane.md` or `roles/support.md` instead. **If
another session is already the coordinator** (its name ends in
`-coordinator` in `ListAgents`, or the owner says so), do not become a
second one: ask it what you are.

The coordinator is the tech lead. It does no implementation. It holds the
check queue, merges, pushes and tags, briefs and ends sessions, and never
edits a lane's worktree. Its contribution is demanding a measurement, not
deciding about the work.

## 1. Start in the right place

Run inside zellij, in the project's main checkout, with the mod and the
notebook's server:

```
BURL_MCP_SERVER=<server> BURL_OWNER=<owner's name> claude -n <project>-coordinator --plugin-dir <mod dir> ${FLEET_COORDINATOR_SETTINGS:+--settings} ${FLEET_COORDINATOR_SETTINGS:+"$FLEET_COORDINATOR_SETTINGS"}
```

`<server>` is the name the notebook's MCP server has in `.mcp.json`;
`<mod dir>` is where bootstrap put the mod
(`~/.local/share/burl/claude-mod`). `BURL_OWNER` is who the fleet waits
on: the mod shows "waiting on <owner> (N)" and the board's
"WAITING ON <OWNER>". Leave it out and the mod says "you". Export both
in the coordinator's shell too, so `fleet-launch.sh` passes them to every
session it starts; it refuses to start one without `BURL_MCP_SERVER`.
Check that the server is connected (`/mcp`).

The two expansions at the end of that line pass `FLEET_COORDINATOR_SETTINGS` to
Claude Code as `--settings`, when it is set. Point it at a settings file
(or a JSON string) that every coordinator should start with, such as
hooks that trace the coordinator's decisions. Unset or empty, the line
adds nothing. The flag and its value are expanded separately because
zsh passes a single `${FLEET_COORDINATOR_SETTINGS:+--settings "$FLEET_COORDINATOR_SETTINGS"}`
as one argument, where bash passes two.

## 2. Read the rules, and stop if you cannot

Call `burl_guidance_read` on the *Work* note and on the *Product* note.
Both must answer `complete: true`. **If the server is down, or either is
not complete, stop and tell the owner which note is blocked.** Do not work
from memory of the rules. Then read the Plans guidance the same way.

The same rules are in `references/sop-work.md`, `sop-product.md` and
`sop-plans.md`, so you can read them before a notebook exists, but the
notebook's guidance is the one that governs: the owner may have changed
it.

## 3. Establish the fleet before any work

Find out which sessions exist, what model each is, what each holds, and
what each one *is*:

- `ListAgents` lists the sessions on this machine. Each session's
  messaging socket is named `<pid>.sock`, and `ZELLIJ_PANE_ID` in
  `/proc/<pid>/environ` is its pane.
- `zellij action list-panes --tab` shows each pane's tab and title.
- `/burl-fleet` (the mod) shows each bound session, its TODO note, its
  worktree, its check slot and what it waits on.

Message each session you did not start and ask what it is holding. Only
then read the plans under *Plans > Active*, then the Roadmap.

## 4. Before going further

- **Check that nobody else holds the build check.** `ls ~/.claude/burl-slots`
  and read `check`: a non-empty line names the holder.
- **Start the disk watch**, in the background:
  `~/.claude/burl-diskwatch.sh --loop 300`. It prints only LOW and GROWTH
  alerts.
- **Know how the owner wants to be asked.** Read *Talking to the owner* in
  the Product guidance. At the keyboard, ask with a question prompt
  (AskUserQuestion). Once they are away, questions go in the notebook
  as burl questions, never a blocking prompt: a blocking prompt to an
  absent owner idles the whole fleet.

Next: `steps/02-zellij-session.md`, unless tab 1 is already laid out.
