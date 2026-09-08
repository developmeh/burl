# burl — how the worklist works

**The list is note 61, *Open*, in this repo's own `burl.burl`**, under
the note *a. Handoffs*. Read it through the `burl-burl` MCP server —
`burl_task_list` with `note_id: 61`, or open the note in burl. What
gets worked on and what gets delegated comes from there, in that order.
Nothing is scheduled from a conversation, a handoff note, or a scan of
the tracker.

`CLAUDE.md` is how to work. *Open* is what to work on. This file is the
rules for the list itself, and it lives here rather than in the note
because a rule an agent needs before it can read the note cannot be
inside the note.

## Why the list is a note and not this file (2026-09-08)

It was this file for a day, and Paul moved it back. The reasons are
worth stating, because "keep it in the repo, it's in diffs" is a good
argument and it lost to better ones:

- ***Open* is a `todotxt` note, so the list gets burl's own tooling.**
  A/B/C are literally todo.txt priorities. The matrix and calendar
  lenses, the priority sort, `burl_task_list`'s filters and
  `burl_task_complete` all work on it for free. A markdown checklist in
  a repo file gets none of that, and re-implements the ordering by
  hand.
- **It is where Paul looks.** The 2026-09-07 audit's finding was
  *write it down where the competition happens* — and the competition
  happens wherever the person setting priorities can see all the
  candidates at once. That is his notebook, in his app, not a file he
  reads through an agent.
- **burl's own worklist living in burl is the dogfood.** #119, #180,
  #364 and note 81's whole search design are about exactly this use —
  a cross-tree task list you can filter and complete without drilling
  in. Running the project off it is how those get exercised daily.

The cost, stated plainly so nobody rediscovers it: **an agent in a
worktree needs the MCP server to read the list**, and both MCP servers
timed out at every start on 2026-09-07 (note 85). The workaround is in
that note — build `.#burl-mcp` through the build slot and drive it over
stdin. A coordinator briefing an agent should paste the lines that
agent needs into the briefing rather than making it fetch them.

## Rules

- **A line is a ticket number and one imperative.** No reasoning, no
  history, no links to notes. The *why* lives on the sr.ht ticket; the
  line holds the number that points at it.
- **Anything asked for in conversation gets a line before it gets an
  agent.** This is the rule the 2026-09-07 audit exists for: seven of
  nine tickets closed that day had no line, and every one that came
  from a direct request was among them. An ask that is not on the list
  is competing against 150 tickets with no entry in the race.
- **Both records are written.** A new item gets an sr.ht ticket and a
  line on *Open*. The ticket carries the argument; the line carries the
  priority.
- **A subtask closes when the work is committed** — the agent's own
  act, before anything merges. **A parent closes on merge**, through
  the commit trailer, and the line is ticked with
  `burl_task_complete` at the same time.
- **Priorities are the todo.txt `(A)` / `(B)` / `(C)` and they are the
  running order.** A is what a free session picks up. Re-rank rather
  than argue in the line.
- **Owner is an `owner:` key:value pair, or absent.** `owner:burl-09`
  means that session holds it; `owner:none` or no pair means unclaimed.
  This file said `@context` for one day and that was wrong: every line
  on the list has used `owner:` since long before, so
  `burl_task_list`'s `context` filter — the filter the `@context` rule
  existed to justify — matched nothing at all. Caught by an
  implementing lane reading the data instead of the rule. Filter with
  `grep`, or read the pairs off `burl_task_list`'s `pairs` field.
- **You tick your own subtasks; whoever merges ticks the ticket lines.**
  A subtask closes when its work is committed, which is the agent's own
  act. **A ticket line on this list is a parent** — it is what the
  commit trailer closes on merge — so an agent ticking it before its
  branch merges writes a false record. Report the commit; the merger
  strikes the line.
- **A line's address is `{note_id: 61, line: N}` and it goes stale the
  moment a line is inserted above it.** Re-list before you tick.
