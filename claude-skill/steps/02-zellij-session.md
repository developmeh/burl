# Step 2: lay out the zellij session

**Skip this step if** `zellij action list-panes --tab` already shows tab 1
holding the coordinator, and you are only adding sessions: go to step 3
for the support seat, or step 4 for a lane.

Everything here was measured on zellij 0.45.1. Older zellij has no
`--tab-id` or `--no-focus`, and launching there moves the owner's focus
for about a second, so a key they press lands in the wrong pane.

## The layout

```text
Tab 1                                   lanes-1               lanes-2
+------------------+------------------+  +---------+--------+  +---------+
|                  | support          |  | lane-a  | lane-b |  | lane-c  |
|  coordinator     |                  |  |         |        |  |         |
|                  +------------------+  |         |        |  |         |
|                  | usage-watch      |  |         |        |  |         |
+------------------+------------------+  +---------+--------+  +---------+
```

- **Tab 1** (tab id 0): the coordinator full height on the left; the
  support seat on the right, with a short `usage-watch` pane under it.
- **Other tabs, `lanes-<n>`: two unit sessions per tab**, so the owner can
  read them. Pair a lane with its reviewer where you can.
- **Never restart a running session to move it.** The zellij CLI cannot
  move a pane between tabs (only the Ctrl+t `[` / `]` keybindings can),
  and a restart kills its running check.

## Commands

Run from the coordinator's pane. `$me` is `terminal_$ZELLIJ_PANE_ID`.

The usage pane under support (after step 3 has started support in
`terminal_<s>`). `--no-focus` with `-d down` places the pane beside the
pane that ran the command, not the target, so focus support briefly:

```
zellij action focus-pane-id terminal_<s> && \
  zellij action new-pane -d down -n usage-watch -- ~/.claude/claude-usage-watch.sh
zellij action focus-pane-id "$me"
```

`claude-usage-watch.sh` polls the plan's usage through the token Claude
Code already stores and draws bars; it needs `jq`.

A lanes tab, and a session in it, where `list-tabs` gives the new tab's
TAB_ID (`scripts/fleet-launch.sh` does all of
this, including choosing the tab):

```
zellij action new-tab --no-focus -n lanes-<n> --cwd <repo>
zellij action list-tabs
zellij action new-pane --tab-id <id> --no-focus -n <name> --cwd <repo> -- \
  env -u CLAUDECODE -u CLAUDE_CODE_SESSION_ID -u CLAUDE_CODE_MESSAGING_SOCKET ... \
  BURL_MCP_SERVER=<server> BURL_OWNER=<owner's name> claude -n <name> --permission-mode auto --plugin-dir <mod dir>
```

`BURL_OWNER` is passed only when the coordinator has it set; without it
the mod says "waiting on you".

- **`env -u` every `CLAUDE*` variable** in the coordinator's environment
  (list them with `env | grep ^CLAUDE`), so the child does not inherit the
  coordinator's session id or messaging socket. The script builds the list
  itself.
- **`new-tab` opens a default shell pane.** After the tab's first session
  is in, close it: `zellij action list-panes --tab`, then
  `zellij action close-pane --pane-id terminal_<shell>`.
- **Check focus after every launch.** `--no-focus` has still moved focus:
  `zellij action list-clients` (column 2 is the focused pane), then
  `zellij action focus-pane-id "$me"` if it moved.

## Don'ts

- **No `zellij action override-layout`.** It replaces the layout of the
  owner's active tab; build panes one at a time with `new-pane` instead.
- **No `pkill -f` / `pgrep -f`.** A pattern matches its own shell, the
  neighbours' commands and the briefings that mention them. Kill by pid;
  wait on a pid with `[ -e /proc/$pid ]`.
- **No typing into panes for anything a message can carry.** Typing
  (`scripts/zpane.sh`) is only for `/clear`, `/rename` and `/mcp`, and only
  into an empty prompt; the script probes and refuses otherwise. Not while
  the owner is typing in the session either.

## Messaging between sessions

- **A session's name is its address.** `SendMessage` to the name
  `ListAgents` prints. A brief goes once the new session's socket appears.
- **Sign every message `<session> (<unit>)`**, e.g.
  `lane-search (SLICE A1)`: the unit is what it is about, the session is
  where a reply goes. A unit name is not a session name, and a reply sent
  to a unit reaches nobody.
- Name every session after its role and unit (`lane-<name>`,
  `lane-<name>-review`, `<project>-support`), and never leave two
  sessions with names that read as the same role.

Next: `steps/03-support-seat.md`.
