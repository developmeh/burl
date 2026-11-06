# Plans guidance: how a plan note is written, and where it lives

This is the guidance for the *Plans* note; the starter notebook carries
the same text. The Work guidance still applies; this adds what a plan is.

## Where plans live

- **Work comes in as themes, themes are projects, and projects need
  plans.** There is no standing list of loose tasks. A finding, a request
  or a bug joins the plan whose theme it belongs to, as a slice or on that
  plan's backlog. If no plan fits, a new plan is written under *Backlog*
  before any work on it starts.
- **Plans has two nodes, *Active* and *Backlog*.** A plan moves to
  *Active* when a lane is dispatched on one of its slices and back to
  *Backlog* when no lane holds it. The *Roadmap* ranks them: the node says
  the state, the Roadmap says the order.
- **A finished plan is archived, never kept in a done node.** Once its
  last slice has landed and its leftovers are folded elsewhere, rename it
  with the done date first (`DONE 2026-09-26 -- PLAN -- ...`), then
  archive it. Archiving is one-way and read-only, so settle its last line
  before the rename.
- **Each lane keeps a TODO note directly under the slice note it works**
  (under the plan for a plan-level unit): todo.txt format, titled
  `lane-<name> -- <unit>: <what it builds> (YYYY-MM-DD)`, created by the
  coordinator at dispatch with the slice's steps, and renamed
  `DONE <YYYY-MM-DD> -- ...` at close. One task line carries the todo.txt
  pair `worktree:<path>` (and `branch:<name>`), and the lane binds with
  `bind_todo {note: N, worktree: "<path>"}` as well: the burl mod reads the
  worktree from the pair or the argument, never from prose. (A plan may
  instead gather its lanes' notes in a `LANES -- <ID>` folder, the
  slice's last child.)
- **At stand-down a lane folds its TODO note**: every unticked line goes
  into the plan (as a slice or a backlog line), onto the backlog of the
  plan whose theme it belongs to, or is dropped with the reason in the
  handoff. The handoff links the TODO note. Once folded, the coordinator
  archives the TODO note the same way, done date first.

## What a plan is

- **A plan holds the reasoning, the decisions and the slices, each slice
  with acceptance criteria written as what a person can do.** Its first
  paragraph says where it is on the Roadmap.
- **A plan may carry a backlog section**: known work under its theme not
  yet sliced. A line that grows acceptance criteria becomes a slice.
- **A lane is briefed off one slice**, and the slice's AC is how the lane
  knows to stop. A bug a slice finds and does not fix goes on its plan's
  backlog.
- **One plan, one root.** A plan is one PLAN note while it can be read in
  one pass. Once its body passes about 300 lines, or it holds a second
  review, it nests: a short root (Status, Decisions, Does not decide,
  Backlog, Index) and a child per slice and per review. The TEMPLATE notes
  in the starter notebook show each shape.
- **When a plan is superseded or overruled, say so in a dated line at the
  top.** Never edit the reasoning underneath to match; the record of what
  was believed is the point.

## Kinds of note under a plan

| Kind | Title | Sits under | Format |
|---|---|---|---|
| PLAN | `PLAN -- <theme>` | Plans > Active or Backlog | markdown |
| SLICE | `SLICE <ID> -- <what a person can do>` | the PLAN, or a SLICE it splits | markdown |
| BUG | `BUG <ID> -- <what a person can do>` | the PLAN, once a lane is dispatched on it | markdown |
| REVIEW | `REVIEW <YYYY-MM-DD> -- <subject>` | the SLICE it decides, or the PLAN | markdown |
| NOTE | `NOTE <YYYY-MM-DD> -- <what it holds>` (a measurement, a break pass) | the SLICE or BUG it serves | markdown |
| TODO | `lane-<name> -- <unit>: <what it builds> (<YYYY-MM-DD>)` | the SLICE or BUG it works, or the PLAN for a plan-level unit | todotxt |
| LANES (optional) | `LANES -- <slice or bug ID>` | the SLICE or BUG, as its last child, holding its TODO notes | markdown |

A closed child keeps its kind: `DONE <YYYY-MM-DD> -- <its title>`. Link
children by stable id, `[[<title>::<stable id>]]`, because a closed
child's title changes.

## How it is written

- **First paragraph: who wrote it, when, at whose request, and the main
  branch's sha it was measured against.** A sha in prose expires at the
  next merge, so the date and the sha travel together.
- **Written against the code, not memory.** Every *exists* / *lacks* /
  *does* claim names a file and line read at that sha, and says
  *measured* or *read off source*. A grep that found nothing states the
  pattern and the paths.
- **Every decision it needs from the owner is in tradeoff form**: per
  option *cost / buys / fails*, then one sentence naming the pick and the
  single reason. Undecided things are stated as undecided.
- **Slices in order, smallest first**, each with an AC a person can
  perform.
- **A slice that changes what is on screen carries its wireframes** as
  SVG attachments, one file per state, today's frame first, each shown
  inline beside the text that describes it. Design questions go in a
  REVIEW child of the slice they decide, as burl questions.
- **Name what it does NOT decide**, and the risks it accepts.
- **Cite the owner's words as quotes with the date**; never paraphrase a
  ruling. A ruling is recorded under its question as
  `**Ruled by the owner, <YYYY-MM-DD>:** <their answer, quoted>`.
- **Short.** A plan's root is read by a lane at dispatch and by the owner
  at a decision. Anything that cannot be read in one pass is a child the
  root indexes.
