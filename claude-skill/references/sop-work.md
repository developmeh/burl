# Work guidance: how work gets done

This is the guidance for the *Work* note. The starter notebook carries
it as the Work note's guidance; this file is the same text, so a session
can read it before a notebook exists. *Product* carries its own guidance
for how work gets decided. The coordinator is the tech lead between the
two and reads both.

## The fleet, before anything else

- **Establish the fleet first**: which sessions exist, what model each
  one is, what each one holds, and what each one *is*. Only then read the
  plans under *Plans > Active*.
- **One coordinator, the tech lead, does no implementation.** It holds
  the check queue, merges, pushes and tags, and never edits a lane's
  worktree. It contributes by demanding a measurement, not by deciding
  about the work.
- **Implementing lanes** get one branch and one worktree each, named for
  the worktree: `<repo>-lane-<name>` beside the main checkout, on branch
  `lane-<name>`. Lanes never push and never merge. A lane's TODO note,
  under the slice it works, names its worktree. **A lane's session starts
  in the main checkout and makes its own worktree** off the sha its brief
  names: Claude Code keys project MCP servers by the starting folder, so
  a session started in a worktree does not load the notebook's server.
- **Staff a support seat deliberately.** It has no worktree, no branch
  and no build slot; it is consulted and never assigned. Ask it to try to
  *break* a thing, not to review it, and to report the clean reads as
  well as the findings. If it cannot be staffed, cut a lane rather than
  staff it from one. A seat that holds a worktree becomes one more party
  whose finished-looking work needs a second reader, and then nobody is
  left to be it. The capacity is not the scarce thing; the disinterest
  is.
- The three questions that have paid in a break pass: *does this assert
  what it claims, does the population it measures vary, and which way
  does the instrument fail?*
- **A lane closes by folding its TODO note and naming what it
  deliberately left undone**, with the reason. Undone work goes onto its
  plan's backlog. "Nothing outstanding" is not a close. A lane that
  finishes its slice asks for more; it never assigns itself.
- **A free slot does not sit idle while known bugs wait.** When a unit
  hands over or merges, the coordinator starts the next unit from the
  plans.

## Sessions per unit

- **One unit, one session, from dispatch to merge.** The coordinator
  starts a fresh session for each bug or slice, with its brief, its name
  (`lane-<name>`, or `lane-<name>-review` for a reviewer) and its
  worktree. The session that wrote a unit fixes that unit's review
  findings, because it still holds the context. A successor never
  rebuilds that context from a handoff.
- **Cap the sessions that are building, not seats.** At most 6 building
  sessions and 1 support session, and **one full check at a time,
  machine-wide** (`burl-buildslot.sh` defaults to one check lock). Nothing
  heavy runs beside a check; it queues behind it. The heavy-job pool stays
  at 4. A session waiting on review or
  on the owner is idle and does not count. When a unit hands over for
  review, start the next one. (Tune the numbers to your machine; measure
  one full check's peak memory first.)
- **One feature track and one bug track.** One feature plan is in flight
  at a time, with as many sessions as its slices can use. Bugs run beside
  it. The next unit started is a feature slice when the review queue has
  room, and a bug otherwise.
- **Watch the review queue.** When two or more units wait for a break
  pass, start a second reviewer (consulted, never assigned, no worktree).
  It exits when the queue drains.
- **A session ends at merge.** It folds its TODO note, writes its handoff
  under *Handoffs*, and removes its worktrees (keeping its generators).
  The coordinator waits for the note id and the idle notice, then ends
  the session by its pid and closes its pane. A unit parked on the owner
  keeps its session.
- **Layout:** tab 1 holds the coordinator and the support seat. Unit
  sessions open in other tabs, **two per tab**. See
  `steps/02-zellij-session.md` for the commands.
- **The brief** goes over cross-session messaging once the new session's
  socket appears. It is complete in itself: who the session is, what to
  read first (the guidance, the plan, any handoff), the unit, the AC, and
  where the others are working. The first reply confirms the model and a
  `complete:true` guidance read.
- **Name every session after its role and its unit**, so the owner can
  see which pane is which, and never leave two sessions with names that
  read as the same role. Sign cross-session messages
  `<session> (<unit>)`: a unit name is not a session name, and a reply
  addressed to a unit reaches nobody.

## The worklist

- **There is no global task list.** Work lives in plans under *Plans*:
  *Active* for what a lane is working, *Backlog* for what waits, ranked
  by the *Roadmap*. Bugs live on the backlog of the plan whose theme they
  belong to. The Plans guidance says how a theme becomes a plan and how a
  plan moves between the nodes and into the archive.
- **The granular list is per lane**: a todo.txt note under the plan,
  created at dispatch, kept by the lane while it works, folded at
  stand-down. It is short because it covers one slice.
- **A line's position goes stale the moment anything is inserted above
  it**: re-list immediately before editing or completing a task by
  position.
- A lane ticks its own TODO lines when the work is committed; whoever
  merges records the plan's slice as merged.

## Briefing a lane

- **A lane is briefed off one slice of a plan, or one bug on a plan's
  backlog.** The slice's or bug's AC is the stop condition, the plan's
  *Decisions* and dated rulings are what has been ruled, and anything not
  ruled there is undecided. The brief names the lane's TODO note.
- **Paste what the lane needs into the brief**, and check each claim
  before relaying it. Re-measure every number you quote, off the main
  branch. Quote the source, not your summary of it. Relay "I will" as an
  intention, and "it is in the tree" only after `git show`.
- **State undecided things as undecided**, so the lane can challenge the
  premise, including the coordinator's. Tell each lane where the others
  are working, by file and region.

## Verifying a change

- **Track every new file before running a check** that builds from git's
  tracked set (`nix flake check` does): an untracked test is silently not
  run.
- **Verify from a detached worktree at the exact commit**:
  `git worktree add --detach ../<repo>-<lane>-verify <sha>`. Never inside
  a live lane worktree, never a shared verify folder. Remove it once its
  unit has merged.
- **One full check per change, run by the coordinator on the batch.** A
  lane iterates and hands over on targeted checks: its tests, lint (gated
  on its own exit code), the format check, and a build of each component
  its change touches, each build through `burl-buildslot.sh`. Its
  handover names each check it ran and quotes its verdict. The
  coordinator runs the one full check on the combined batch tree, because
  lanes that each pass can still break each other:
  `BURL_BUILD_KIND=check burl-buildslot.sh <your check> > log 2>&1`, one
  at a time, machine-wide. A lane runs a full check itself only when the
  coordinator asks for one, or when its change is to the build itself,
  where a targeted build cannot see the effect.
- **Read a verdict off a file, never a pipe or a task notification.**
  Quote the check's own exit line and counts. Match every terminal form
  of the verdict in a watcher: if it failed right now, would your filter
  print anything?
- **A verdict names a tree.** A rebase or amend makes an in-flight check
  historical; finish or discard the check first, and say which.
- **Wait on a captured pid with `[ -e /proc/$pid ]`**, never on a
  `pgrep -f`/`pkill -f` pattern: the pattern matches its own shell, the
  neighbours' commands and the briefings. Kill by pid, never by pattern.
- **Heavy processes outside the check share one pool.** Wrap anything
  that runs a core per thread (a JVM, an image tool, a browser) in
  `burl-heavyslot.sh <cmd...>`: one machine-wide pool of 4 shared by every
  session. Cap a tool's own threads inside it where the tool allows (for
  example, ImageMagick's `MAGICK_THREAD_LIMIT=1`). A harness may run many
  workers; the pool is the limit. Quote timings with the load they were
  taken under.
- **Every agent tracks and cleans up its own disk use.** Run
  `burl-diskwatch.sh --mine <your scratchpad> <your worktrees...>` before
  any large dump or render and before every handover. Delete regenerable
  output as soon as its numbers are recorded; keep results, sets and
  generators. A full disk makes every lane's check die with ENOSPC, which
  reads like a code failure in a log, so grep a log for `No space left`
  before quoting a verdict from a window when the disk was full. The
  coordinator runs `burl-diskwatch.sh --loop 300` as the backstop.
- **Input-facing work gets a pass through the real input path**, never
  the owner's own session: bind to your own instance and refuse to fall
  back to another; check the layout before the first input; include a
  no-input hold as the absence control. Scripted input that skips the real
  event pipeline is blind to bugs that only exist there. For an X11
  desktop app that is a private Xvfb, events held about 0.3 s; for a web
  app, a browser profile of its own; for a terminal program, a pty.

## Instruments and claims

- **Every probe for an absence needs a case producing a presence**, and
  every presence probe an absence control.
- **Ask which way an instrument fails** before relying on it, and what a
  number is a number *of*. Measure the response you read, never the one
  you assumed (an error is shorter and faster than a success).
- **A comment justifying a decision by a fact about layout, size,
  ordering or what exists expires.** Re-measure it, then enumerate
  everything that cites it before scoping.
- **A green suite is not evidence that an assertion's premise still
  holds.** When a change turns an old example red, read the example
  first: it may be the finding. Do not write an assertion that cannot
  fail. **Red first**: a new test must be seen failing on the code before
  the fix, and **a mutant per arm**: break the source each guarded branch
  depends on and watch the named example go red, then restore it.
- **Verify a universal claim at the moment you make it**: a re-run, not a
  re-read. Having the information written down is not the same as it
  being in the argument you are making.
- **Label every claim measured or read off source**, and a report built
  from reading says so in its title.

## Commits, trailers, merging, releases

- **Ticket trailers** (`Implements:`, `Fixes:`, `Closes:`, `References:`)
  carry the full ticket URL and sit in the message's final paragraph with
  no blank line above them, or git does not parse them as trailers. Check
  with `git log -1 --format='%(trailers)'`. Work with no ticket names the
  plan and the item in the commit and merge message instead.
- **Squash a lane branch to ONE commit before merging it.** On a detached
  copy, `git reset --soft <branch point>` and commit one message that
  carries the argument, the measurements and the caveats (fold the lane
  commits' bodies in). Merge that commit with `--no-ff`.
- **The squash must leave the tree byte-identical to the one the full
  check verified**: compare `git rev-parse <sha>^{tree}` for both, and
  re-check if they differ. After merging, confirm the main branch's tree
  matches the tree you verified (or the combined tree, below).
- **Two lanes sharing a base**: merge both locally and run one check on
  the combined tree.
- **Never push a pending verdict.** Gate the push on the check's own
  verdict line in its log, not on a grep that also matches a failure.
- **Cut releases with the project's release recipe**, last, and ask once
  more before pushing the tag whether this commit is still the release,
  unless the owner has said to go ahead.

## The notebook

- Read guidance with `burl_guidance_read` on the note you work from, and
  stop if it is not `complete:true`. See `references/burl-notebook.md`.
- **Reintegration and conflict resolution stay with the person at the
  screen**: no session resolves a write conflict or drains a copy on the
  owner's behalf.

## Writing for people

- Prose read cold (the README, guides, ADRs, plan and handoff notes,
  commit and merge bodies) is written for a reader with no session
  context. Judge a draft by handing it to a fresh agent and asking for the
  first line it had to hold in memory or reread.
- Code comments explain why, match the surrounding density, and are
  checked by their diff's shape when the edit is comment-only.
- Replies to the owner are not documents; *Talking to the owner* in the
  Product guidance governs them.
