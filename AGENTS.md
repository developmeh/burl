# burl — how the worklist works

**The list is note 61, *Open*, in this repo's own `burl.burl`**, under
*Work > Handoffs* (notes 177 > 60). Read it through the `burl-burl` MCP server —
`burl_task_list` with `note_id: 61`, or open the note in burl. What
gets worked on and what gets delegated comes from there, in that order.
Nothing is scheduled from a conversation, a handoff note, or a scan of
the tracker.

The guidance on *Work* (note 177) and *Product* (note 174) is how to work. *Open* is what to work on. This file is the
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

- **Most lines are actions and carry no ticket number.** A line is one
  imperative. No reasoning, no history, no links to notes. Where a
  ticket exists the line holds its number and the *why* lives there;
  where none does, the line is the whole record and the argument
  belongs in the commit that closes it.

  **A ticket is an epic, or a bug large enough to be worth its own
  identity — something you could hand an agent right now, on its own,
  with its own acceptance criteria.** Everything else is an action.
  That test is in *Product*'s guidance, and its cost is in note 178: #490 acquired
  fifteen tickets in a day under the older reading, and all but two
  were steps.
- **Anything asked for in conversation gets a line before it gets an
  agent.** This is the rule the 2026-09-07 audit exists for: seven of
  nine tickets closed that day had no line, and every one that came
  from a direct request was among them. An ask that is not on the list
  is competing against 150 tickets with no entry in the race.
- **A ticket-worthy item gets both records; an action gets one.** A
  ticket gets an sr.ht ticket *and* a line on *Open* — the ticket
  carries the argument, the line carries the priority. **An action gets
  the line only.** Writing a ticket for an action is what turned one
  epic into fifteen numbers, and the line is what makes work compete;
  the ticket was never the part doing that job.

- **An epic carries acceptance criteria, and the AC is how you know to
  stop.** Not "the tickets are closed" — a scope is allowed to evolve as
  it is built, so the closed set moves and the AC does not. Write them
  as what a person can do. An epic without them measures completion
  against a checklist somebody invented on the way in.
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

## What the list is read for, and when (2026-09-12)

**The fleet is established before the list is consulted.** Who exists,
what model each is, what each holds, and what each one *is* — then
*Open*. A list read before anybody knows who is in the room produces
work nobody can be given. *Work*'s guidance opens with that contract.

## Three dispositions the list has to carry (2026-09-12)

Found-but-not-fixed gets a ticket and a line. These are the cases where
that is the wrong answer, and each of them cost an argument to settle.

- **Deliberately uncovered, with the reason.** A guard defended in depth
  by the layer beneath it cannot be witnessed by a test — an assertion
  for it would be green before and after a mutation. It is not an
  oversight and it is not pending work, so **a ticket would claim
  something is owed that is not.** Line only, with the argument, so the
  next reader meets the reason rather than the gap.
- **Deferred into another document's precondition list.** #516 could not
  satisfy its own acceptance criteria while a feature is compiled out.
  Its three surviving items went onto **that feature's own "then, and
  only then" list**, which already enumerates the damage and is read by
  exactly the person who will need them. Better than a parked ticket: a
  ticket claims something is pending, a precondition is a condition of
  a decision somebody else will take.
- **Work that cannot be handed over as described.** When a ticket's
  premise dies, the ticket does not become smaller — it becomes a
  different ticket. Rewrite it or defer it with the analysis attached.
  **Do not shrink the scope until it fits what you happened to find.**

## Closing a lane (2026-09-12)

**A lane closes by naming what it deliberately left undone**, with the
reason and enough detail that somebody else could pick it up. Those
lines go on *Open* at close, not into a handoff paragraph and not into
the gap between waves.

"Nothing outstanding" is not a close. Every lane that ran today left
something, and in each case the reason was the useful part: one item
was product surface rather than a test convenience, one was a format
change rather than a scenario, and one was a distinction — *the corpus
still reaches most of its subjects through gestures nobody performs*,
which is true and is **not** the same finding as the one that was
closed.

## Counts in a report get re-read from source (2026-09-12)

The same rule the commit bodies already follow, applied to messages.

Three wrong numbers in one day from one session, all of them **counts,
in prose, about its own work**, while every measured claim in the same
messages was correct. Familiarity is the variable rather than care. One
of them — a progress figure quoted from memory — was two readings away
from costing a whole render cycle.

**And verify a universal claim at the moment you write it.** "Every
other X has been handled" is generated from the memory of having looked.
The grep that checks it takes seconds and has caught this twice,
including once inside the sentence explaining the rule.
