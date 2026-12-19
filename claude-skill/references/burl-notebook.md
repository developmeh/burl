# The burl notebook and its MCP server

burl is a note database in one `.burl` file (SQLite): a tree of notes in
which every note is both a folder and a document. The fleet keeps its
SOP, plans, reviews, handoffs and per-lane TODO lists in one notebook
that lives in the project's repository, and every session reads and
writes it through the `burl-mcp` server. The owner keeps the same file
open in the burl app and answers questions there.

## The notebook's shape

```
Product                 guidance: how work gets decided (sop-product.md)
  Roadmap               plans in order, each linking to its plan; the owner ranks it
  Discussion
Work                    guidance: how work gets done (sop-work.md)
  Plans                 guidance: how a plan is written (sop-plans.md)
    Active              plans a lane is working now
      PLAN -- <theme>
        SLICE <ID> -- <what a person can do>
          REVIEW <date> -- <subject>     questions for the owner
          NOTE <date> -- <measurement or break pass>
          lane-<name> -- <unit>: <what it builds> (<date>)   todo.txt, one per lane
    Backlog             plans waiting their turn
  Handoffs              one note per ended session: branch, what to keep, what is undone
```

The starter notebook (`assets/starter.burl`) has this skeleton, the three
guidance texts, which wait for the owner to accept them in burl, and one
TEMPLATE plan, review and TODO note.

## Guidance: read it, and stop if it is not complete

Guidance is a note's standing instructions, and it cascades: reading it
on a note gives every ancestor's guidance, outermost first.

- Call `burl_guidance_read` on the note you are working from (the Work
  note, your plan, your TODO note) before any work.
- **If the server is down, or the answer is not `complete: true`, stop
  and say so.** Do not work from memory of the rules, and do not work
  without them. `complete:false` means a level in the cascade has not been
  accepted, and then no text comes back at all, deliberately: the outer
  levels are where prohibitions live.
- Guidance is inert until a person on that machine accepts it, and no
  MCP tool or script can accept it. The owner accepts it in the burl
  app, or types `burl-backend guidance <file> <note id> accept` at a
  terminal, with identity on, and types the word it asks for. Copying a
  notebook to a new machine needs the acceptance again there.

## Writing through the MCP server

- **Small line edits, never whole bodies.** `burl_note_read` returns a
  body and `blocks`, the line ids in order. Change one line with
  `burl_note_set_line`, add lines with `burl_note_insert_lines` after a
  line id (or `under` a heading), replace a run with
  `burl_note_replace_lines`. `burl_note_grep` finds a line in a long note
  without reading all of it, and `section` reads one heading.
- **A whole-body write carries `base` plus `lines`.** Pass the hash
  `burl_note_read` returned as `base`, and send `lines` (each line's text
  with its `stable_id` from the same read, null for a new line), never a
  bare `body`: the server then merges with whatever the owner typed in
  between. `force: true` is for a write that read nothing, and it does not
  overwrite: a line that already has text keeps it, and yours is filed as a
  "sent" proposal for the owner to pick (`merge.awaiting_resolution` is
  true: say so). Use `base` whenever you can.
- **A big note comes back a page at a time.** `next` is null only when you
  have the whole note.
- **`write_conflicts` non-zero** on a read means the owner owes a
  decision about text in that note: say so rather than writing it again.
  Resolving conflicts and draining copies stay with the person at the
  screen.
- **Questions for the owner** are `burl_question_ask`: a level-2 heading
  ending `{single}` (or `{multi}`), options as `- [ ]` lines, the
  recommended option first and marked "(recommended)". Read answers with
  `burl_question_answers`. Close a question nobody will answer with
  `burl_question_stale` (it reads as state `stale`, out of the owner's
  open questions); `stale: false` reopens it.
- **A link to a question needs the note's id**:
  `burl://note/<note stable_id>#<line stable_id>`. A bare line id opens
  burl with nothing loaded.
- **Reference notes by id and title together** ("note 62, *Plans*") in
  messages, so a reader can open it and a renamed note is still found.

## TODO notes and the burl mod

A lane's TODO note is in todo.txt format. One task line carries the
lane's worktree as a todo.txt pair, because the mod's `bind_todo` reads
the pair and never prose:

```
Worktree for this lane worktree:~/repos/myproject-lane-example branch:lane-example +SLICE-A1
(A) Write the failing test for the AC +SLICE-A1
(B) Make it pass, then the mutant per arm +SLICE-A1
Targeted checks: tests, lint, format, a build of each component touched +SLICE-A1
Hand over the sha to the coordinator +SLICE-A1
```

A lane binds it with the mod's `bind_todo {note: <id>, worktree: "<path>"}` at the start of
its unit; the status line then shows done/total, and `/burl-fleet` lists
every bound session, its worktree, its check slot and its waits.
`wait_on` marks a lane as waiting on a question (`burl://note/...`) or a
free-text reason; answered and stale questions drop by themselves.

## Upgrading burl while sessions hold the file

Every session's `burl-mcp` holds the notebook open. Version mismatches
between holders have corrupted a notebook before, so an upgrade is a
fleet operation:

1. Install the new release. Do not point a development build at the real
   notebook: a newer schema migrates the file under the owner's older app.
2. Read the file's format version, read-only, and write it down:
   `sqlite3 'file:<notebook>?mode=ro' 'PRAGMA user_version'`.
3. The coordinator stops every old `burl-mcp` holder **by pid** (find
   them with `ls -l /proc/<pid>/exe` on each `burl-mcp` process; a running
   process keeps its old binary after the profile moves). Never by
   pattern.
4. **Nobody opens the notebook in the new app, or a new server, until
   every old holder is gone.** Holders older than burl 1.71 do not
   re-check the file's format on each write, so an old holder keeps
   writing the old format into a file the first new holder has already
   migrated. The first new holder to open the file migrates it.
5. **A killed server does not reconnect by itself.** The owner runs
   `/mcp`, then Reconnect, in each pane. No session writes the notebook by
   any fallback in between.
6. Check every holder's `/proc/<pid>/exe` names the new release, and read
   `PRAGMA user_version` again, read-only: it is the new release's format.

## Driving the server by hand

When the MCP connection is down, or for a scratch notebook, pipe
JSON-RPC lines at the binary:

```
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"hand","version":"0"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_tree","arguments":{"depth":1}}}' \
  | burl-mcp notes.burl
```

stdout carries exactly one JSON object per line; logging goes to stderr.
Never do this against the real notebook while the project rules say it is
being upgraded.
