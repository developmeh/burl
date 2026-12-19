---
name: burl-fleet
description: "Run a fleet of Claude Code sessions on one software project, the way the burl project runs: one coordinator (tech lead) session, one support session that tries to break finished work, and one fresh lane session per unit of work, each in its own git worktree and zellij pane, with plans, reviews, TODO lists and the SOP kept in a burl notebook read through its MCP server. Use this skill whenever someone wants to set up or join a multi-session or multi-agent Claude Code workflow, start a coordinator, launch lanes or worktree sessions in zellij, staff a reviewer or support seat, dispatch, verify, squash and merge a lane's work, install burl and its Claude Code mod, or start a burl notebook for a project, even if they do not say 'fleet'."
---

# The burl fleet

A way to run several Claude Code sessions on one project without them
colliding, and without the owner having to read everything they write.

- **One coordinator**, the tech lead. It does no implementation. It
  briefs sessions, holds the check queue, merges, pushes and tags.
- **One support seat.** No worktree, no branch. Given a finished commit,
  it tries to break it and reports findings and clean reads to the
  coordinator.
- **One lane session per unit** (a plan's slice, or a bug), from dispatch
  to merge, in its own worktree and branch, two lanes per zellij tab.
- **A burl notebook** in the project holds the rules (as guidance every
  session must read), the plans, the reviews where the owner answers
  questions, the per-lane TODO lists and the handoffs.
- **The owner** is asked, never narrated to: questions go in the notebook
  with options and a recommendation.

## Where are you? Read one step file at a time

Work through these in order. Each opens with a **Skip this step if**
line: check it, and skip what is already in place. A coordinator
restarting into a running fleet usually starts at step 1 and skips 2 and
3.

| Situation | Read |
|---|---|
| burl, zellij, the scripts or the mod are not installed, or the project has no notebook | `steps/00-install.md` |
| You are starting (or restarting) the coordinator | `steps/01-coordinator.md` |
| Tab 1 is not laid out, or you need the zellij commands | `steps/02-zellij-session.md` |
| There is no support seat | `steps/03-support-seat.md` |
| A unit is ready and a building slot is free | `steps/04-dispatch-a-lane.md` |
| A lane handed over a sha | `steps/05-verify-and-merge.md` |
| A unit merged and its session should end | `steps/06-end-a-session.md` |
| You are the coordinator: its standing role and who rules what | `roles/coordinator.md` |
| You were briefed as a lane | `roles/lane.md` |
| You were briefed as the support seat or a reviewer | `roles/support.md` |

Read the step file when you reach the step, not all of them up front:
each is short and complete for its step.

## Rules that hold in every step

These are the load-bearing ones. The full set is in the notebook's
guidance (and `references/sop-*.md`).

1. **Read the guidance first, and stop if you cannot.**
   `burl_guidance_read` on the note you work from must answer
   `complete: true`. If the server is down or it is not complete, stop
   and say which note is blocked. Never work from memory of the rules.
2. **Establish the fleet before any work**: which sessions exist, what
   model each is, what each holds, what each one is.
3. **One unit, one session, one worktree, one branch.** Lanes never push
   and never merge. The session that wrote a unit fixes its findings.
4. **Ask the support seat to break it, not to review it**, and to report
   clean reads too. Findings go to the coordinator only.
5. **UI work starts with wireframes** the owner has approved; a lane
   builds exactly what was drawn.
6. **Red first, and a mutant per arm.** A new test is seen failing before
   the fix; each guarded branch is broken once to watch its test go red.
7. **One full check at a time, machine-wide**, through
   `burl-buildslot.sh`. Heavy jobs share `burl-heavyslot.sh`'s pool.
   Read a verdict off its log file, never a pipe.
8. **Squash to one commit, merge with `--no-ff`, and compare tree
   hashes**: the merged tree must equal the tree the check verified.
   Never push a pending verdict.
9. **Trailers go in the message's last paragraph** with no blank line
   above, or git does not see them.
10. **Kill and wait by pid, never by pattern.** `pkill -f` matches its own
    shell and the neighbours.
11. **Speak to the owner only to ask.** When the owner is at the keyboard,
    ask with a question prompt (AskUserQuestion). When they are away, ask
    only in the notebook, as a burl question: a blocking prompt to an
    absent owner idles the whole fleet. Every question stands on its own,
    with the recommended option first and each option's tradeoff (cost /
    buys / fails, then the pick and its single reason).
12. **Each session cleans up its own disk** and removes its verify
    worktrees after merge.

## What is in this skill

```
steps/        the setup and run steps, read in order
roles/        the coordinator's standing role; what a lane and the support seat read when briefed
references/
  sop-work.md     Work guidance: the fleet, checks, merging, releases
  sop-product.md  Product guidance: talking to the owner, plans, wireframes
  sop-plans.md    Plans guidance: plan, slice, review and TODO notes
  burl-notebook.md  the notebook's shape, the MCP server, upgrades
  mod-setup.md    starting sessions with the burl mod
scripts/
  bootstrap.sh        install everything; --check first
  make-starter.sh     build a fresh starter notebook from these references
  fleet-launch.sh     start a lane, reviewer or support session in its pane
  fleet-end.sh        end a session by pid and close its pane (read-only without --end)
  fleet-pane.sh       a session name to its pane id (read-only)
  fleet-mcp.sh        each session's burl-mcp servers against the installed one (read-only)
  fleet-brief.sh      brief a session by name once its socket exists (needs --send)
  fleet-refresh.sh    /clear a session and send a kickoff (needs --clear, --send)
  fleet-status.sh     one table of every session: state, model, note, MCP, worktree (read-only)
  fleet-lib.sh        the lookups the fleet-*.sh scripts share (sourced)
  burl-buildslot.sh   build and check slots (one check at a time)
  burl-heavyslot.sh   a pool of 4 for anything that runs a core per thread
  burl-diskwatch.sh   disk use per session; --mine before handovers
  zpane.sh            @dump a pane, or --type /clear, /rename or /mcp into an empty prompt (a name works for the pane)
  claude-usage-watch.sh  plan usage bars for a small pane
assets/
  starter.burl              a fresh notebook: Product, Work, Plans, Handoffs, templates;
                            made by make-starter.sh when the skill is built
  starter.burl.guidance-ids the notes whose guidance the owner accepts in burl
  templates/                the bodies make-starter.sh puts in the TEMPLATE notes
  claude-mod/               the burl mod, copied from burl's claude-mod/ when the skill is built
```
