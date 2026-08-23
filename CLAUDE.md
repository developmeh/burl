# burl — working notes for Claude

**Read [`HANDOFF.md`](HANDOFF.md) first.** It is the context-recovery
document: what has landed, what was verified live rather than assumed, and
the gotchas that keep biting. If it disagrees with an ADR or the code,
trust the ADR/code.

## Issue tracking

Open work lives on the sr.ht todo tracker `burl`
(<https://todo.sr.ht/~ninjapanzer/burl>), not in a markdown checklist.
`hut` is on `PATH` and already authenticated; the commands and the
tracker/`HANDOFF.md`/`docs/adr/` split are in the README's
[Where work is tracked](README.md#where-work-is-tracked).

Conventions:

- One ticket per landable unit of work.
- **Close the ticket with a commit trailer.** sourcehut reads four keys
  — `References`, `Implements`, `Fixes`, `Closes` — and the value must be
  the **full ticket URL**. The `#17` shorthand GitHub habits suggest is
  silently ignored, which looks exactly like the feature being broken:

      Implements: https://todo.sr.ht/~ninjapanzer/burl/17

  Name the ticket in the message prose too: the trailer is for the
  tracker, the prose is for whoever reads `git log` without one.

  **The trailer must sit in the same final paragraph as every other
  trailer, with no blank line above it.** Git parses trailers out of the
  *last paragraph* only, so this — which looks perfectly reasonable —
  sends nothing at all:

      Implements: https://todo.sr.ht/~ninjapanzer/burl/23
      <blank line>
      Co-Authored-By: ...

  Two pushes were burned on exactly that before `git log -1
  --format='%(trailers)'` was asked what git actually saw, and the answer
  was the `Co-Authored-By:` line alone. Check with that (or
  `git interpret-trailers --parse`) before concluding the *server* is at
  fault — the whole failure is silent on both sides.

  It fires on **push**, and the pusher needs triage access on the
  tracker. That timing is what makes it fit the worktree/agent workflow
  rather than fight it — an agent commits in its own worktree and never
  pushes, so a trailer an agent writes takes effect only when a merge
  somebody verified actually reaches `master`.

  It also needs the hub.sr.ht **project** at
  <https://sr.ht/~ninjapanzer/burl> to keep grouping the git repo, the
  tracker and the list. That is not decoration: the integration resolves
  a commit against the project its repo belongs to, and before the
  project existed the identical trailer parsed fine and closed nothing
  (see #23's history). If trailers ever stop working, check the project
  before suspecting the syntax.

  `hut todo ticket update-status` stays for what a commit cannot express:
  won't-fix, duplicates, and closing something a *previous* commit
  already landed.
- File a ticket for anything found-but-not-fixed rather than leaving it in
  a comment or a handoff paragraph.
- Do **not** file tickets for work that is deliberately out of scope — an
  open ticket claims something is pending. Those stay documented in
  `HANDOFF.md`.

## Verifying changes

Full command reference, the six checks `nix flake check` runs, and two
traps (reading the exit code through a pipe; `DISPLAY` breaking
`update-render-golden`) live in the README's
[Verifying a change](README.md#verifying-a-change) — read that before
debugging either. Two things worth restating here, since both are easy
to trip on from inside a session and costly once tripped:

- `crystal spec` only runs outside nix for `raylib-widgets/`.
  **`backend/` and `ui/` no longer do** — both depend on the `cmark`
  shard, whose `postinstall` git-clones and cmake-builds cmark-gfm, so a
  plain checkout's `lib/cmark/ext/*.a` is missing and `require "cmark"`
  fails. Run those two under nix instead, or hand-vendor once with
  `shards install --skip-postinstall` plus copying `libcmark-gfm.a` and
  `libcmark-gfm-extensions.a` out of `nixpkgs#cmark-gfm` into
  `lib/cmark/ext/`.
- `BURL_UI_SCRIPT` dispatches straight into `App#build_actions`, never
  touching raylib's real keyboard/mouse pipeline — scripted scenarios
  are structurally blind to bugs that only exist there. Drive the real
  binary on a real display with `nix shell nixpkgs#xdotool` for
  anything input-facing; that pass is what has found the showstoppers.

## The MCP server

`burl-mcp` (ADR-0015) gives an assistant real tools against a `.burl` —
and it is meant to be used *while burl has the same file open*, which is
the whole point and also the hard part. `nix build .#burl-mcp`, then
point an MCP client at `<store-path>/bin/burl-mcp /path/to/notes.burl`.
The database is chosen in the client's config; there is deliberately no
tool that opens another file. `burl_database_create` *makes* one and
never binds to it — the rule the tool surface actually defends is
**reach, not authorship**: nothing changes which database the other
tools act on. ADR-0015's 2026-08-22 amendment states the three
properties that keep that a distinction rather than a dodge, and
`mcp_spec.cr` asserts it rather than trusting it.

Three rules for anyone editing it:

- **stdout belongs to the protocol.** One compact JSON object per line,
  and nothing else may ever be written there — a single stray `puts`
  silently corrupts the session. Logging goes to stderr, which the spec
  blesses and clients do not read as failure. The *newline* half of that
  rule already shipped a bug once: a response containing a raw newline
  makes the client hang with no error on either side (see HANDOFF).
  Check with `printf ... | result/bin/burl-mcp db.burl | wc -l` — one
  line per request, always.
- **Never drop `wal_autocheckpoint=0` or the `flock` from
  `Database`.** They are what stop two writers' saves from truncating
  each other's committed pages, and with one writer removing them
  changes nothing observable. `backend/spec/concurrency_spec.cr` is the
  guard.
- **Reintegration is read-only here (#149).** `burl_merge_report` and
  `burl_conflict_list` say what a drain *would* do and what a past drain
  left queued; nothing in the table drains a copy or resolves a
  conflict, though `Import.apply!` and `Conflicts.resolve!` are both one
  method call away. Both answers to a conflict discard something
  somebody wrote — which is why burl's own resolver binds neither to
  `Enter` — so that decision stays with the person at the screen.
  `mcp_spec.cr` asserts no tool name matches `resolve|import|drain`, so
  adding one has to be a decision rather than a drift.

Driving it by hand is the fastest way to check a change, and needs no
client:

    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | result/bin/burl-mcp notes.burl
