# burl — working notes for Claude

**Read [`HANDOFF.md`](HANDOFF.md) first.** It is the context-recovery
document: what has landed, what was verified live rather than assumed, and
the gotchas that keep biting. If it disagrees with an ADR or the code,
trust the ADR/code.

## Establish the fleet, decide roles, then work (2026-09-12)

**Paul's standing contract, and it is the first thing a session does.**
Before any work is picked up: find out which sessions exist, what model
each is, what each is holding, and agree what each one *is*. Only then
consult *Open*.

It costs one round of messages and it is what makes the rest of this
file usable — every rule below about lanes, slots and collisions
assumes somebody knows who is in the fleet.

- **One coordinator.** Does no implementation. Holds the check queue,
  merges, pushes, tags, files tickets, adjudicates collisions. Its own
  contribution is **demanding a measurement rather than making a
  decision about the work** — that is the thing it can do without
  owning any of the code.
- **Implementing lanes**, one worktree each, named for the worktree and
  not the session. They never push and never merge.
- **A support seat: no worktree, no branch, no build slot.** Consulted,
  never assigned. **Staff this deliberately; it will not occur to you.**

  Its whole value is owning no code, so it can read every lane's work
  without defending any of it. Over two days it has caught, every time
  inside work that already looked finished: a data-loss hole in a fix
  two sessions had agreed on; a sentinel that could not fail; the fifth
  way a new guard stayed green through the regression it existed to
  catch; a false label on an example the coordinator had just endorsed;
  and a ticket's premise that was true and inoperative.

  **Ask it to try to break a thing, not to review it.** The three
  questions that have paid: *does this assert what it claims, does the
  population it measures vary, and which way does the instrument fail?*

  **And the reason it must not take a lane, in the seat's own words:**
  a seat holding a worktree becomes one more party whose
  finished-looking work needs a second reader, **and there is then
  nobody to be it.** The capacity is not the scarce thing; the
  disinterest is.

  It should also report the reads that came back **clean**. A seat that
  only reports findings looks like one that finds something in
  everything, and the next coordinator needs the hit rate.

**A lane closes by saying what it deliberately left undone**, with the
reason, so it reaches *Open* rather than the gap between waves. "Nothing
outstanding" is not a close.

## Talking to Paul: ask, never narrate (2026-09-12)

**His rule, in his own words, and it is a standing instruction rather
than a preference for one session.**

> *"Would it be possible to enforce a rule where you never write
> narratives and instead just engage me when you have questions and
> always communicate with tradeoffs."*

> *"The point being I am not reading most of this and you keep
> talking."*

> *"I need to stop asking you if there are questions all the time.
> There was ambiguity and you should measure that as a need to
> verify."*

> *"You can collect as it is bound to the work."*

**Two halves, and the second is the load-bearing one.**

**Speak only to ask.** No progress reports, no merge announcements, no
green checks, no findings, no corrections, no wrap-ups, no "nothing
needs you". Even a decision of his resting on a premise that turned out
false becomes a **question**, not a report. Everything else waits until
he asks for it. The running account belongs in the note database and on
the tracker, where it is retrievable, not in the conversation.

**Ambiguity is the trigger, and raising it is yours, never his.** He
must never have to poll with *"questions for me?"* — he did it twice in
one session before saying this. **Batching is fine**: a question may
wait for the point in the work it belongs to. Holding one until he asks
is not, and neither is picking the likelier reading and proceeding.
When a scope, a sentence or an instruction has two readings that lead
to different work, that goes on the pile and **you** raise the pile.

**Tradeoff form**, chosen by him from stated options: per option
**cost / buys / fails**, then one sentence naming which you would take
and the single reason. He can ignore the recommendation; offering one
is not the same as arguing for it.

**Why, so this does not get softened into "be concise".** Volume is the
failure, not tone. A long message costs him attention whether or not
every word is accurate, and on the day he said this **most of what had
been written at him needed nothing from him**. Batching questions also
makes him the scheduler of his own interruptions, which is the job he
is trying to hand over.

**The test before sending anything: name the decision it asks him for.
If there is none, do not send it.** And after finishing a task, stop —
no summary.


## Issue tracking

Open work lives on the sr.ht todo tracker `burl`
(<https://todo.sr.ht/~ninjapanzer/burl>), not in a markdown checklist.
`hut` is on `PATH` and already authenticated; the commands and the
tracker/`HANDOFF.md`/`docs/adr/` split are in the README's
[Where work is tracked](README.md#where-work-is-tracked).

**Session handoffs live in the note database, not here.** The repo's own
`burl.burl` carries them under *Work > Handoffs* (notes 177 > 60), whose
child *Open* (note 61) is the one live list -- the answer to "what should
I pick up". Read it through the `burl-burl` MCP server. Open work is
still the sr.ht tracker; that list carries what is owed *next*,
including the decisions that are nobody's ticket.

**And the coordinator protocol lives there too, in note 89,
*PROTOCOL -- how a coordinator runs parallel lanes here*.** It is the
document for running several sessions at once -- briefing a lane,
verification, merging, what to ask every time, escalation -- and it is
longer and more operational than this file's summary of the same
ground.

*It was unreachable until 2026-09-13, and that is why this paragraph
exists.* Nothing on disk named it: not this file, not `HANDOFF.md`, not
the README, not `AGENTS.md`. A session following this file's own
instructions -- read `HANDOFF.md` first, then this -- never learned it
was there, so it could only be found by somebody who already knew its
id. **A record that exists is not a record that arrives**, and that is
the same failure as a list too large to read and a decision buried in a
closed ticket's comment. If you write something every future session
needs, the last step is checking that a session following the written
path actually reaches it.

Conventions:

- **A ticket is an epic, or a bug large enough to be worth its own
  identity. Everything else is an action, and actions live on *Open*.**

  The test is one question, and it is checkable rather than a matter of
  taste: **could you hand this to an agent right now, on its own, with
  its own acceptance criteria?** A thing that only makes sense as *"the
  next step in delivering X"* is an action, however substantial.

  This replaced "one ticket per landable unit of work" on 2026-09-10,
  because that rule is why #490 acquired **fifteen** tickets in a day.
  Region ids, a section shape, row counts, a drawer, a results
  document, a golden pass — every one was a landable unit and not one
  of them was a ticket by the question above. The overhead compounds
  out of sight: once a step is a ticket it needs a trailer, and a
  trailer needs somebody to read a ticket body and adjudicate
  `Implements:` against `References:` — an apparatus that exists only
  because the step was ticketed.

- **An epic carries acceptance criteria, and they are how you know to
  stop.** The scope evolves as you iterate — that is expected and not a
  failure — so the AC is the fixed thing, written in terms of what a
  person can do rather than which tickets are closed. #490 ran a full
  day without any, and "are we done" was answered by "have the tickets
  closed", where the tickets were steps somebody had invented that
  morning.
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

  **All four keys CLOSE the ticket, `References:` included** (measured
  2026-09-12). The standing habit of using `References:` for a partial
  so the ticket outlives the branch does not work — #499 was trailed
  that way *specifically* to keep it open and the push resolved it. On
  a partial the trailer is not the tool: **leave it untrailered, name
  the ticket in the prose, and close by hand.** That is also the answer
  for follow-on work on a ticket that is already closed.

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
- **A request made in conversation gets a ticket before it gets an
  agent** — see the section below for what it cost not to.

## Where the work comes from (2026-09-07)

Two days, eighteen merges, and a review afterwards asking which of them
anybody had actually asked for. Both failures below are about **the
list**, not about the work — every individual thing built was
defensible, which is exactly why neither was visible while it happened.

- **A request made in conversation loses to the backlog by default.**
  Of nine tickets one session closed that day, **seven had no line on
  the Open list at all** — and every one of those that came from Paul
  directly (#436, #437, #448, #453) was among them. The one exception
  (#441) had a line only because the coordinator wrote one while
  dispatching it.

  The mechanism is arithmetic rather than carelessness. The tracker held
  **151 open tickets** and a Codex review generating findings
  continuously; those supply options every time somebody asks "what
  next". A request made in a conversation two days earlier supplies
  none. So when a coordinating session offered three options for the
  next lane, all three came off the tracker and **the standing ask was
  not among them** — and the answer, chosen correctly from that list,
  sent the day away from what had been asked for. Of the ten merges
  before the correction, three traced to a request; of the eight after,
  seven did.

  The fix is mechanical and it is the bullet above: **write it down
  where the competition happens**, so it argues for itself in the same
  place as everything else.

- **Read the scope back to whoever asked, before building it.** #437
  was asked for as *"the url isn't openable in a browser"* — a way to
  **move** a notebook from a browser. It was scoped, built, checked,
  merged and pushed as a way to **read** one: a browsable index, note
  pages, `HtmlExport` reused because it was there. Paul saw it ten and
  a half hours later and said *"you made a web ui for it… just give me
  a download link and an upload form"*, and it was deleted and rebuilt.

  **Every gate the project has passed it**, because specs, `just check`,
  a curl round trip and a browser all verify that the thing built
  works, and none of them ask whether it is the thing that was wanted.
  The error entered at scoping and everything downstream inherited it.
  One sentence — *"this will let you browse your notes and download the
  file; is that what you meant?"* — costs thirty seconds.

  The same reading error produced the merge-preview panel that drew a
  bare hash at a person (the exact defect #430's named-base fields had
  been added to fix, one layer up) and the browsable page that had to
  be deleted. **When an ask is one sentence long, the interpretation is
  doing most of the work — so the interpretation is the part to check.**

### #510: the rule above, already written down, and read by everybody (2026-09-12)

**Two days, four people, five explanations, one release — for a
control that was never broken.** This is the most expensive instance of
the rule directly above it, and the reason it is worth its own section
is that **nothing was missing.** The rule existed, in this file, and
every person who went wrong had read it.

Paul's report, in full:

> I found a new bug where the group and/or toggle doesn't work.

We read *"the group and/or toggle"* as the `any`/`all` chip **on** a
group row. He meant the greyed word `and` **between** groups. It is a
label. It never toggled because it was never a control. On being asked,
on the third day: *"any/all didn't fail"*, and *"it was and/or which
wasn't a bug because it wasn't supposed to toggle"*.

**What the two days produced, every item internally rigorous:**

- a routing defect in `PressRoute`, real, fixed, **not his** — and
  closed his ticket
- a relayout defect in the group-row click handler, real, fixed,
  shipped in v1.45.2, **not his**
- a no-rerun defect in the status line, real, still open, **not his**,
  and the only defect of the five that survives
- an affordance reading of the `any`/`all` chip, **wrong about which
  element** and right about the mechanism
- a chip-count hypothesis built on a version skew, **a correct and
  entirely wasted piece of reasoning**

Four of those five are measurements. One shipped. None was the bug.

**The three failures worth naming, because each is a rule this file
already carries, applied to everything except the report itself:**

- **A shape was invented for the reporter and then reasoned from.** The
  claim *"at his shape nothing wraps"* appears in a commit body under
  the subheading *"It is not Paul's bug, and that is reported rather
  than assumed"*. Paul never stated a shape. The premise was
  manufactured, the conclusion drawn from it was rigorous, and the
  subheading makes it self-refuting in place. **A fact about the
  reporter's configuration is a fact about the world, and expires the
  same way a fact about layout does** — the existing tell names *layout,
  size, ordering, or what exists*, and a bug reporter's setup does not
  obviously read as any of those. It should.
- **A non-reproduction was reported without a positive control for the
  thing it was testing.** The pass varied window size, group count,
  field open/closed and input method. The defect requires a wrap
  boundary, and the only axis that crosses one is chip count, which was
  not varied. So it returns *"toggles correctly"* on the unfixed tree as
  readily as on the fixed one. This also **subsumes** the question of
  which tree it ran against: a probe with no control for its boundary
  gives the same answer on both, so the provenance stops being
  answerable and stops mattering for one reason, not two.
- **A reopen read the absence of a fix as the failure of that fix.**
  Paul reported it still broken on v1.45.1. The fix was in v1.45.2. He
  had never run it. *"Still broken"* is the predicted observation, not a
  refutation.

**The cheapest available action was never taken.** *"Which control did
you click?"* was available on day one, and it is what ended it on day
three. Everything in between was rigour spent on an unconfirmed
interpretation — and rigour downstream of a bad reading makes the
reading **harder** to doubt, because each confirming measurement feels
like progress.

So the operational form of the rule above, for a **report** rather than
a request:

> **Confirm which thing is broken before measuring why.** A one-sentence
> bug report names a symptom, not a subject. The subject is your
> interpretation, and no amount of measurement downstream of it can
> test it — only the reporter can.

And the part that generalises past bug reports, which is the reason
this section is not simply a longer version of the paragraph above it:
**being right about the mechanism is fully compatible with being wrong
about the case.** Four correct findings pointed at the wrong element for
two days, and the tell was not available anywhere in the code, the
specs, the goldens or the tracker. It was available in one sentence from
one person, and nobody spent it.

### UI work starts with a wireframe (2026-09-23)

**Paul's rule: "when we do UI work we start with wireframes."** Before
any code for a change to what is on screen, draw the frames and put
them in front of him: today's frame from its golden, then every
proposed state (default, toggled, empty, the in-between the gesture
passes through), annotated with what each control does. He answers
on the picture; then a lane builds exactly what was drawn.

**Why:** #525's last slice was built, driven on a real display and
half-way through its full check before one question about a settings
row turned out to be about a different surface. The written
questions were accurate and still too shallow for him to answer, and
a wireframe settled in one read what two rounds of tradeoff questions
had not. Asking in words about a layout makes him build the picture
in his head, which is where the misreading happens.

**How to apply:** ASCII in the conversation is enough, drawn against
the real layout (read the golden, do not recall it). A slice whose
scope changes on-screen state gets a wireframe before its brief, and
the brief cites the approved frames. A lane that finds the design
needs a state nobody drew stops and asks for a frame rather than
inventing one.

## Verifying changes

Full command reference, the checks `nix flake check` runs, and the traps
around exit codes and the render harness live in the README's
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
  `lib/cmark/ext/`. `just spec` does the `nix develop` half for you and
  refuses with those instructions when the archives are missing, which
  is the failure you would otherwise meet as a linker error.
- **A copied `ui/lib` points at master, and only one of the two local
  loops goes through it (2026-09-12).** Vendoring a worktree's shards by
  copying the main checkout's `ui/lib` leaves
  `ui/lib/burl-backend` and `ui/lib/raylib-widgets` as **absolute**
  symlinks into `~/repos/burl`. `ui/lib/todotxt` is already relative and
  is the shape the other two should have.

  **The asymmetry is the part that bites**, because it makes one green
  sound and the other fabricated, with nothing distinguishing them:

  - `cd backend && crystal spec` **never resolves the shard** — the
    backend's own specs require `../src` relatively — so an un-repointed
    worktree still measures its own backend.
  - `cd ui && crystal build --no-codegen src/ui.cr` **does**, so it
    compiles the worktree's `ui/src` against **master's** backend. For a
    lane touching both halves that is not a weak green, it is a
    measurement of somebody else's tree.

  Repoint with `ln -sfn "$PWD/backend" ui/lib/burl-backend` and the same
  for `raylib-widgets`, then require every `readlink -f ui/lib/*` to
  start with the worktree path. And **the cheap proof that a spec read
  your source is the mutation you were going to run anyway**: revert the
  one file, watch the named example go red, restore it.

  Worth correcting even when the re-run agrees, which it did here: **a
  green you have since learned was measured wrong is still a wrong
  measurement**, because the next person inherits the method rather than
  your answer.

- `BURL_UI_SCRIPT` dispatches straight into `App#build_actions`, never
  touching raylib's real keyboard/mouse pipeline — scripted scenarios
  are structurally blind to bugs that only exist there. Drive the real
  binary on a real display with `nix shell nixpkgs#xdotool` for
  anything input-facing; that pass is what has found the showstoppers.

## The runbook is a justfile (#199)

Everything above is *why*, and a recipe cannot carry why. What it should
no longer be is something you have to have read to get a green run.
`./justfile` encodes the same paragraphs as gates that fail:

    nix develop -c just --list           # the default dev shell carries `just`
    nix shell nixpkgs#just -c just check # or don't take the shell at all

    just check      # refuse on untracked files, then flake check, then print the counts
    just spec       # the local Crystal loop -- one shard or all three
    just format     # crystal tool format to a fixed point -- twice if it takes twice
    just lint       # ameba, seconds -- `just spec` does not lint at all
    just format-check # ask whether it is formatted; `just format` fixes
    just ui         # nix build .#burl-ui --out-link result-ui
    just render     # verify the render goldens here; never writes them
    just goldens    # re-record them (destructive), then say what moved
    just play       # seed the playground pair, diverged and not yet drained
    just scenarios  # the named reintegration scenarios, files left behind
    just diagrams   # re-export docs/diagrams/*.svg from their .drawio sources
    just shots      # regenerate docs/how-to/img/

The traps each one closes, every one of them written down somewhere
first and hit anyway:

- **`git add` before `nix flake check`.** Nix builds this flake from
  git's tracked set, so a new spec or golden is invisible to the sandbox
  and the check passes without ever reading it. Edits to a *tracked*
  file are picked up from the working tree, which is what makes this
  feel like it works. `just check` refuses and prints the list rather
  than staging for you: it cannot tell a new spec from a scratch file,
  and the index is yours.
- **A stripped environment for anything that starts an Xvfb.** Measured
  three ways on one machine, changing only the environment:

  | `DISPLAY` | `LD_LIBRARY_PATH` | result |
  |---|---|---|
  | `:0` | host mesa + `/run/opengl-driver/lib` | **fails**, "Xvfb came up without the GLX extension" |
  | unset | kept | 172 passed |
  | `:0` | unset | 172 passed |

  **Neither variable breaks it alone; the combination does** — a real
  display *and* a host GL stack on the library path. That is why this
  has produced three different answers from three different sessions,
  each right about its own shell and wrong as a rule. `just goldens`,
  `just render` and `just shots` strip unconditionally, which is the one
  thing that does not depend on which shell you came from.

  **And the strip is a property of how `just render` and `just goldens`
  invoke the nix app, not something you reproduce by clearing two
  variables yourself.** Measured 2026-09-10: `harness.sh` called
  directly with `env -u DISPLAY -u LD_LIBRARY_PATH`, a one-line
  `SCENARIOS` file and `BURL_UI` from `packages.burl-ui` failed five
  times for five times — the wrapped binary put `/run/opengl-driver/lib`
  back on the path while the harness set `DISPLAY` for its own Xvfb, so
  the failing combination reassembled itself from the two ends after
  both had been cleared. To run a subset, change what the *app* is
  given; do not hand-roll the invocation.

  **Five identical failures are one measurement, not five.** Same
  session, and worth its own line because the trap above is exactly what
  makes re-running feel like progress. The error text was complete after
  the first run and named the cause; four more runs added nothing. When
  a command fails the same way twice, the next action is reading the
  message, not repeating the command.

  **That table is still true, and it was never the whole story (#233).**
  The same message — "Xvfb came up without the GLX extension" — was
  *also* being produced by an Xvfb that had GLX, from inside the
  stripped recipes, by the probe rather than the environment.
  `xdpyinfo -queryExtensions | grep -q '^    GLX'` reads its verdict off
  a pipe: `grep -q` exits on match, `GLX` is ~900 bytes into 27KB, so a
  **successful** match kills `xdpyinfo` with SIGPIPE and `pipefail`
  hands the `if !` a 141. The branch announcing no GLX could only fire
  when GLX was **present**; a real absence exits 1 with no signal.
  Measured twice independently, GLX present every trial: **~3–6% idle,
  ~58% with the cores busy, 0/400 once redirected to a file.**

  Two lessons, and the second is the one that generalises. Load is not
  noise this repo tolerates — several worktrees run `nix flake check` at
  once here by design, so that probe was a coin toss exactly when the
  machine was busiest. And **one symptom had two causes for months**,
  which is why "strip the environment" kept half-working: it fixed the
  real failures and could not touch the false ones.
- **`.rules` before goldens.** The harness refuses to record a golden for
  a frame its rules already reject, which is right. It does **not** do so
  silently: it counts the refusal and exits 1, and has since it was
  written. What exits 0 is `nix run .#update-render-golden | tail`,
  reporting `tail`'s status — the identical symptom from a different
  cause, and the two have been sharing one sighting. `just goldens` pipes
  nothing and reprints the refusals underneath everything else.

  **The full ordering is rules, rebase, record, add** (2026-09-07).
  Record goldens as the *last* step before handing work over, after the
  final rebase — never mid-work. `just goldens` re-records all of them in
  one command, so doing it once at the end costs nothing and removes a
  whole class: goldens recorded against a baseline that then moved fail
  as **"pixels red, rules green"**, which is indistinguishable from an
  unstaged golden (#343) and from a regression nobody wrote a rule for.
  **One symptom, three causes** — ask which master they were recorded
  against, and check `git status` for an unstaged PNG, before suspecting
  the third. A uniform **non-empty** bounding box across many scenarios
  means a uniform cause; scattered or single-scenario diffs mean a real
  change. **A box is only evidence when it is a box (#547)**: the
  harness printed `%@` of a threshold-0 difference, which trims a
  uniform surround -- so a change that reaches and fills the frame's
  edges reported the bounding box of the pixels that did NOT change
  (measured: 359933 of 360000 changed, printed `179x248+431+8`), and a
  change covering every pixel reported `0x0`. A uniform `0x0` satisfies
  the sentence above and means nothing. `diff-pixels.sh --bbox` now
  prints `(empty)` rather than `0x0` and takes the box off the same
  mask the count comes from. **A box quoted without its count cannot be
  checked at all — and not always with it**: the arithmetic that
  separates a correct trim from an inverted one (`count <= box area`
  against `count ≈ frame area − box area`) clears every box this
  project has ever quoted, and a 1px frame border defeats it — 2496
  pixels changed, printed `796x447+2+2`, the untouched interior, and it
  satisfies both tests. Validating an old box needs the frames.
  The ordering also makes a branch's own green check *sufficient*: the
  goldens provably match the tree that will be merged, and
  `git diff <branch> master` being empty proves that tree is master's.
- **Nix's exit code off a file, never off a pipe.** Every recipe here
  redirects and reads `$?`. **This is not only about `nix`, and #233 is
  the proof**: any `producer | grep -q` under `pipefail` can report
  failure *because it succeeded*, whenever the producer writes more than
  a pipe buffer and `grep` stops reading early. It cost months on the
  Xvfb probe above. `ui/help-keys-check.sh` and `ui/gl-primitive-check.sh`
  both did it; both read off files now (#247).

  **The rule names one substitute for a verdict; the class is anything
  that is not the verdict** (2026-09-07). A backgrounded
  `just check > log 2>&1; echo "exit=$?"; tail -N log` reports the status
  of `tail`, so a task notification reading "completed (exit code 0)" sat
  over a failed check. Neither a file nor a pipe, so the rule as written
  read as satisfied. **What saved it is local and will not travel**:
  `just check` prints `nix flake check: exit 0` *into the log*, a line
  #199 added for the counts and not for this, so a verdict here lands in
  a file even when the command around it does not. A bare
  `nix flake check` in any other repo has no such line. Quote the
  recipe's own verdict line and the counts from `nix log`; a status
  summary is not either of them.

  **The blast radius depends on polarity, and this rule never used to say
  so.** Those two carried the identical bug pointing opposite ways. Where
  a match is the *good* outcome — `help-keys-check.sh`, every documented
  chord has a live binding — a SIGPIPE 141 is a **spurious failure**:
  loud, self-announcing, wasteful but safe. Where the read is
  `if ! allowlist | grep -q` — `gl-primitive-check.sh`, a match means
  *already excused* — the negation flips it, and a genuine violation is a
  true non-match that reads to EOF and never meets the race at all, so it
  could only ever fail **closed**. Work out which way a given `grep -q`
  points before deciding how alarmed to be. "Reads a verdict off a pipe"
  is a bug every time and a severity never.
- **#233's real lesson is wider than SIGPIPE: load produces failures that
  do not look like load.** The Xvfb probe is one instance of it that got
  mistaken for the whole rule. Here is another, **and the first answer to
  it was wrong in a way worth keeping written down.** With seven
  worktrees compiling at once this box sat at ~25% iowait with the CPUs
  **65–70% idle** and 5.8 GB in swap, load average a healthy-looking 11
  of 14, and a 9:51 build stretched past 25 minutes. Each `crystal` peaks
  near 2.4 GB, so "memory, not cores" was the obvious reading and it is
  what this paragraph used to say.

  **It was correlational and #379 measured it properly.** A controlled
  run — same tree, same compiler, only `TMPDIR` moved from the sandbox's
  ext4 `/build` to a tmpfs — took `checks.burl-backend-spec` from
  **19:17 to 4:05**, with memory untouched. Of that 19 minutes, **17.3 s
  is compiling**; `/usr/bin/time -v` reports the job got **9% of a CPU**,
  and 20 `/proc/<pid>/wchan` samples landed 13 in `jbd2_log_wait_commit`,
  5 in `folio_wait_bit_common`, 2 in `submit_bio_wait` — every one in the
  kernel, none in userspace. 361 backend examples each build their own
  `.burl`, and `Burl::Database` sets no `synchronous` pragma, so SQLite
  fsyncs the WAL on every commit. **Concurrent worktrees serialise on one
  ext4 journal, not on cores and not on RAM.** The swap was real and was
  not the mechanism; capping parallelism helped by accident.

  The lesson is the one this file already states two bullets down and
  which I failed to apply to my own measurement: seeing swap *and*
  iowait, and attributing the iowait to the swap, is a comparison that
  cannot tell those two apart. Isolating one variable beat it.

  **UNVERIFIED AND UNREPRODUCED, 2026-09-13 — re-derive before citing
  again.** Not *wrong*: nobody has refuted the 4.7x, and the mechanism
  is sound. What has happened is that the number could not be
  reproduced and one of its supporting explanations died.

  - **The sandbox is not the explanation.** Same suite, same tree, nix
    against local: **340 s against 323 s — 1.05x.** A sandbox build of
    this suite costs five percent.
  - **The absolute figure does not reproduce.** #379's ext4 arm is
    **3.21 s/example**; the same suite on an idle box today is
    **0.205 s/example**, or ~0.314 corrected back to before #546. Still
    **ten times** apart. Normalising by *files* rather than examples —
    which is the right noun, since the tax is per-database — it is
    ~0.43 s/file against ~3.2, **still ~7x**.
  - **The 4.7x RATIO is untested.** Testing it needs the tmpfs arm run
    again, which nobody has done. It is on *Open* with its method.
  - **And part of the gap is now explained structurally.** #546 found
    `apply_schema` paying **172 fsyncs per new `.burl`** on a raw
    handle with no pragmas. tmpfs removes those; a `synchronous` pragma
    cannot reach them. So #379's ratio and the pragma's 1.04x were
    never measuring the same tax, and #546 alone took the suite
    **34.9%** without touching either.

  **What is NOT established is whether the 19:17 arm was taken on a
  contended box.** If it was, the ratio is partly a load artefact and
  the slot count and the rationing below rest on it. **Nothing here
  licenses changing those** — they are working, and a number being
  unreproduced is not a number being refuted. It licenses one thing:
  **re-derive before you cite it in a new argument.**

  Still true and unchanged: **an OOM kill surfaces as a confusing
  compiler or linker error** in a diff that is fine, and gets debugged as
  a code problem — check `dmesg` before the diff. And still worth using,
  though for the journal rather than for RAM: put heavy builds through
  `~/.claude/burl-buildslot.sh` — `flock` slots shared across sessions
  and agents, waiting rather than failing, passing the exit code through
  so it does not break the rule above. **Its default is 4, not the 2 this
  paragraph used to say**; #379 raised it on the measurement above.

  **A whole `nix flake check` is not one of those jobs, and 2026-09-07
  settled how it is run.** #379 timed single derivations; a flake check
  runs many at once, and Paul measured concurrent ones overflowing this
  box. So full checks are **rationed and serialised**: iterate with
  `just spec` or one targeted `nix build .#checks.x86_64-linux.<name>`,
  run a full check **once** before handing work over, and run it as
  `BURL_BUILD_SLOTS=1 ~/.claude/burl-buildslot.sh just check`. With
  several sessions working, one of them holds the queue and the others
  ask. Both facts hold at once — 4 for builds, 1 for a whole check —
  because they are measurements of different things.
- **Any probe whose finding is an absence must be run against a case that
  produces a presence, or it is measuring nothing.** Three of these in one
  afternoon, from three different people, every one a comparison that
  could not distinguish the two cases it was asked about. A probe for
  `$input/docs/adr/README.md` against a flake that passes that directory
  *flattened* — the path could not exist for anybody, so every check came
  back "no docs input", including the one check that exists to read the
  ADRs. `git merge-tree | grep -c 'changed in both'` read as a conflict
  count, when git prints that line for any file touched on both sides,
  conflicted or not. And one command run twice from one worktree, read as
  agreement across a rebase — it was one measurement printed twice, and
  only the build-slot wrapper's "waited 1060s" line revealed that the
  first run had not evaluated until after the rebase. The way out of the
  first was to stop probing the mechanism and **measure the outcome**:
  "does this commit change any check's derivation" needs no theory of how
  the flake passes its sources, and settled it in one diff — 1 of 23,
  `burl-adr-status`.
- **`crystal tool format` is not idempotent (#310).** Measured on the
  51 files #303 reformatted, with crystal 1.19.1: one of them —
  `backend/src/burl/cli.cr` — needed a *second* pass, so
  `checks.burl-format` failed a tree that had just been formatted. The
  trigger is narrow (a def-level `rescue` with a multi-paragraph comment
  directly above it and two statements before that); the fixed point has
  two blank lines there and a pass only ever adds one. What is not
  narrow is the confusion: the obvious recovery is "run the formatter",
  it does not clear the red, and the next four guesses are all wrong.
  `just format` runs to the fixed point and refuses if a third pass is
  needed; the check prints the sentence and stays a single `--check`,
  because one that reformats to decide whether reformatting is needed
  can never fail.
- **A new shard's name goes in twelve hand-kept lists and nothing
  compares any two of them (2026-09-24).** The grid — which shard is in
  which list, measured rather than recalled — is in
  [`CONTRIBUTING.md`](CONTRIBUTING.md) under *Adding a shard*, and it is
  worth reading before touching any of them, because **every miss is
  silent and most of them are silent in the reassuring direction**: an
  `.ameba.yml` glob for a directory the lint sandbox was never given
  matches nothing and reports success; a `just format` that skips a
  shard prints *clean after one pass*. Prove a gate saw the shard by
  planting the defect it exists to catch and requiring it to name your
  file — re-reading the configuration cannot distinguish an extended
  gate from a quiet one.

- **The two gates the fast loop cannot reach (#452).** `crystal spec`
  does not lint and does not read the formatter, so `just spec` being
  green is no evidence about either — and both findings that cost a
  check slot were ameba's. `just lint` and `just format-check` wrap the
  same derivations `nix flake check` runs, in about a second each, so a
  green here means what its name implies. They are deliberately not
  behind `burl-buildslot.sh`: a gate you ask permission for is a gate
  that gets skipped.

  **The one exception is a lane that has announced a measurement — ask
  the coordinator first (2026-09-13).** Both recipes *build
  derivations*, and the rule above is about the **slot**, not about the
  box. A lane held off "anything needing a slot", correctly by the
  letter, and started a spec suite underneath a neighbour's timing
  bench — because the sentence it had read named compiling work as
  free. The physics is *does this compile*, not *does this take a
  slot*: a concurrent `crystal` is the load that moves commit cost,
  where CPU saturation alone does not.

  It missed, and only because the bench had not started an arm. **The
  slot files are not the instrument for "is the box free" either** — a
  lane driving `crystal` directly takes no slot, so all four can read
  empty while the disk is saturated. Ask `/proc/pressure/io`, and hand
  the box over on that rather than on a claim.
- **A new script in the harness fails as a GEOMETRY ERROR if it is not
  executable (2026-09-12).** `Write` creates at 644, nix copies the mode
  into the store, a direct invocation fails, the comparison returns
  empty, and `harness.sh` correctly reads empty as *"could not compare
  against golden (differing geometry?)"*. Hit at **85 scenarios for
  85** — loud and closed, but a long way from its cause: you check image
  sizes, then the fixture, then the renderer, and the answer is a
  permission bit. Invoke as `bash "$THE_SCRIPT"`, the way `harness.sh`
  already runs `REGION_DRAWN_CHECK`. And put an is-it-set guard at the
  **top**, because one sentence naming a variable beats 391 geometry
  failures.
- **`xdotool mousemove` on a bare Xvfb with NO WINDOW returns exit 0 and
  does not move the pointer** — three times, `--sync` included. It works
  once a window exists, which is why a real-display probe that clicks
  can still be sitting on this. A fourth member of the family that
  answers the same whether or not the thing is there (`fuser`, the
  bracket trick, `dmesg`) and **the only one that reports success.**
- **A window matcher is a pattern matcher.** `xdotool search --class`
  matched *Paul's own open notebook* and drove four clicks into it. The
  `pgrep`/`pkill` rule above is the same hazard on a shared machine and
  nobody had written it down for a shared display. **Bind to your own
  pid, assert the binding, and refuse rather than fall back** — a
  matcher that falls back to "the only window I found" is the failure.
  The geometry assertion is what caught it.
- **An ADR's status is machine-read, and the parser reads the *last*
  qualifying paragraph (2026-09-12).** `checks.burl-adr-status` compares
  each ADR's own `## Status` section against the Status column of
  `docs/adr/README.md`, so **both move in one commit or the check goes
  red** — that half is loud and fine.

  The quiet half is how the file's own status is decided: the keyword of
  the first paragraph, **overridden by any later paragraph that begins
  with `**` followed by one of the five words.** So writing the history
  of a newly-accepted ADR as *"**Proposed — 2026-09-05.** …"* underneath
  the acceptance silently reverts it to Proposed, while reading exactly
  like history to a person. Green check, right-looking file, wrong
  status.

  Start a history paragraph with prose — *"It was proposed on …"* — and
  read `docs/adr/status-check.sh` before writing a Status section with
  more than one paragraph in it. **A booby trap with no failure mode is
  one only reading the parser finds.**

- **Counts printed, never remembered.** A commit in this repo carries
  example counts its own run never printed, because the derivations were
  cached and nix said nothing. `just check` reads them back out of each
  check's build log with `nix log`, which works on a cached derivation
  and costs nothing.
- **The playground pair, always re-seeded.** Seventeen seconds, rather
  than reusing what is there, because the state the screenshots need is
  *diverged and not yet drained* — and a drained pair still opens, still
  renders, and is silently the wrong picture. Since #221 `play.cr --
  fork` also *asserts* that state before it returns, through
  `Import.report` — the same question the app's merge dialog asks, and a
  read of both files rather than a write to either.

One gap the recipes surface that nothing else does: `render-rules` reads
an expectations file only `if File.exists?`, so a scenario with no
`.rules` is checked against the built-in invariants and reports `ok`
forever (#205). That is a **refusal** now rather than the warning it
started as, and it runs in three places off one script
(`ui/spec/render/census.sh`): `just render`, `just goldens`, and
`just check`, through `checks.burl-render-census`. So is a `.rules`
holding nothing but comments, which is the same gap one file later, and
so is a `.rules` or a golden with no scenario behind it. There is
deliberately **no way to mark a scenario as needing no expectations**:
#205 walked the seventeen that had none expecting to find deliberate
ones and found that every one of them was simply unfinished, and an
escape hatch is a thing the next scenario inherits by copying its
neighbour.

## A comment about the world expires; one about the code does not (2026-09-11)

Named after one method's two premises were refuted in an afternoon, and
it is the cheapest reading rule this file has.

**The tell: when a comment justifies a decision by a fact about layout,
size, ordering, or what exists, that fact is the thing to re-measure.**
Both false premises found that day were of that kind:

- *"All three overlays draw here, before the body pane, which costs
  nothing in z-order: all live inside the tree pane, and the body pane
  starts on the far side of the divider."* A measurement with a date on
  it. It stopped being true when the tree width became draggable —
  `settings_panel` crosses into the body in four recorded frames,
  `theme_editor` in one, `conflict_panel` in three.
- *"The divider is drawn unconditionally, so it is always assertable."*
  Another, and true only as a consequence of the first.

In the same paragraph, *"each is gated on its own mode"* is a property
of the **code**. It is checkable forever and is still correct.

And the probe is a frame, a bounding box or a grep rather than a
re-read, for the reason the same day produced twice: **the source says
what was asked for and only the frame says what survived.** #474's fill
was issued and arriving; the note's text was painted over it afterwards.

### The corollary is what decides scope

**A later member citing an earlier member's justification inherits it
unchecked.** Seven more overlays were added saying *"same gating"* after
the premise had already stopped being true. So on finding an expired
premise, the next move is to **enumerate everything that cites it**
before scoping anything.

That is why #474 was ten members rather than one panel — and why naming
`context_menu` and `file_menu` as *harmless* copies mattered as much as
naming the six that were not. **An enumeration that lists only the
broken members is a sweep; one that lists all of them is a scope.**

### The third member: true, checkable, and not the binding constraint (2026-09-12)

**The hardest of the three, because checking it *confirms* it.**

Sixteen comments in eleven files said the render goldens stay still
because no fixture carries a shader. Every one accurate. **None of them
the reason** — `ShaderFeature::ENABLED` is `false`, so the offer cannot
draw for any database whatever it carries.

The other two members fail by being *wrong* or by being right about the
*wrong population*. This one is right about the right population and is
standing where the operative fact belongs.

**The tell is that only the reader's next action exposes it.** Each of
those comments answers "why are the goldens still" in a way that
survives inspection and then sends somebody to do the wrong thing: go
find a fixture. **#516 is that misreading — filed, scoped, assigned and
worked, by us.**

And the reason a test suite cannot help:

> A test cannot fail because of *why* it is there, only because of what
> it checks. So a wrong reason sits in a green suite indefinitely, and
> the only thing that surfaces it is somebody reading the reason and
> acting on it.

3604 passing examples cannot tell you one of them is there for a wrong
reason. The justification is not executable, and no coverage changes
that. **An example with a wrong justification and a correct assertion
never fails.**

### An instrument has a fitness, and it is not its correctness (2026-09-12)

**Ask what a tool is fit for before asking what it says.** A rig can be
sound for the question you asked and unsound for the one beside it, and
a correct answer tells you nothing about which you were asking.

Three members, all found by somebody being right by accident:

- **A value read through a normalising filter is not the value.** An
  assertion was copied from a manifest read through a whitespace strip;
  the spaces were real. **Every convenience applied on the way to a
  measurement is a transformation of it, and the ones that feel like
  formatting are the ones nobody subtracts back out.**
- **A probe rig is fit for deltas or for absolutes, rarely both.** The
  real-display rig runs on `:0` with the host GL stack; goldens come
  from the nix app's llvmpipe Xvfb. Compared directly: 781x441 box,
  70.6 dB — #74's signature. Every conclusion survived **only because
  every measurement was a difference between two renders from one
  pipeline.** Drift cancels in a difference and does not cancel against
  a golden.
- **A cache hit is evidence, not the absence of it.** If a derivation
  did not rebuild, its inputs hash identically — so a byte-different
  restore *would* have rebuilt, and a skipped build is a **claim that
  your change did not touch it.** The inverse of #515's trap.

  **With one qualifier, established the same day and cutting the other
  way.** A cache hit says the inputs match **something already built**,
  and that something may be *your own build from five minutes ago*.
  Three mispredicted caches in one run were cached because the lane had
  built them by hand while working: `just lint` builds
  `checks.burl-lint`, and `nix build .#burl-ui` produces the binary a
  red/green comparison uses.

  So: **whether the match is against master's build or against your own
  is a fact about your session, not about the check**, and nothing in
  the output distinguishes them. The restore case still holds — a
  byte-exact restore hashes the same *because nothing was built in
  between*. **Before reading a cache hit as "my branch is innocent of
  it", ask whether you built it yourself.**

And the corollary that decided a check slot: **a rebuild changes the
store path; it does not necessarily change the program.** Stripped, two
`burl-ui` derivations across a comment-only commit were byte-identical —
`.text`, `.rodata` and `.data` all the same, differing only in a section
with flags `0` that is never loaded.

### A spec can assert the defect, and then a green suite holds it shut

**The worst member of the expired-premise family, because it does not
mislead a reader — it enforces the bug.**

`filter_picker_spec.cr` required a priority to be *unacceptable* in the
filter completion. Written when the query genuinely could not hold one,
and **green for weeks after #507 made it able to**. That is why Paul's
report survived a release.

> A comment with a dead premise misleads a reader; **an assertion with a
> dead premise makes the correct behaviour fail CI.**

Nothing re-reads an assertion whose premise has moved, and **a green
suite is precisely the signal that nobody needs to.**

Two consequences:

- **A green suite is not evidence that an assertion's premise still
  holds.** It is evidence that the code still does what the assertion
  says, which is a different claim.
- **A change is a coverage probe and what it breaks names what was
  asserting the old answer.** That fix could not have been *verified*
  against that suite — it went red **on** the fix, and that is the only
  reason the pinning was visible at all.

So when a change turns an old example red, **read the example before
fixing it**. It may be the finding.

### Watch for the artefact, not the actor

**A pid is a proxy that can be the wrong pid, can be a transient, or can
be reaped while the work continues in a child.** One session hit all
three in one afternoon — a transient captured by `pgrep -nf`, a pid
attributed to a neighbour that was its own, and a `cwd` test whose exit
status did not mean what it was written to mean.

`just check` writes `nix flake check: exit N` into its own log precisely
so a verdict lands in a file. **That line cannot be any of those, and it
is what you are going to quote anyway.**

**And match every terminal form of it, not just the one you are hoping
for.** A monitor waiting on that exact string was **structurally
incapable of firing on failure**, because a red run prints
`nix flake check FAILED (exit 1).` instead — so it would have waited out
its hour and reported nothing.

**Silence is the one signal that reads as "still working".** A confident
failure announces itself; a success-only filter on a red run produces
exactly what a healthy long job produces.

The question that catches it, before relying on any watcher: **if this
failed right now, would my filter emit anything?**

### A ticket number is a fact about the world, and can be wrong from birth

The expiry rule above covers facts that **become** false. This one was
false when it was typed.

A lane with no ticket for its work invented a plausible number, wrote it
into a comment, and then **cited the earlier comments eleven more times
rather than the tracker**. The number was a live unrelated bug and the
trailer would have closed it. Caught before the push by checking an
identifier against `hut` for the first time in six hours.

Two things, and the second is the reusable one:

- The section's own tell — *a fact about layout, size, ordering, or what
  exists* — **does not obviously include an identifier**, which is why
  it was never pointed at one.
- **The eleven copies are this file's own corollary applied to an
  identifier**: a later member citing an earlier member rather than the
  source. `hut todo ticket show` costs five seconds at any point.

**And the coordinator's half, because a failure recorded with one half
reads as a lane's carelessness**: the assignment named a reported defect
and gave no ticket, treating it as an action. `AGENTS.md` says a
ticket-worthy item gets **both** records. **The vacuum is what the
invented number filled.**

### A title summarises what a document used to say (2026-09-12)

The third member, and the cheapest of the three: not a fact that
**expired**, not a fact that was **wrong when typed**, but one that is
**false at the top of the document and true further down**.

`smart_view.cr:11` cites `(ADR-0041, amended)` for "a view is a note,
clauses are blocks". ADR-0041 is titled *"an aggregate is addressed by a
reference, never by a row"* — which says the opposite. A coordinator
read the title and the Context, found them contradicting the citation,
and struck it from a ticket as loose.

**Section 6 is an amendment** — *"a smart view is a `notes` row of
`format = 'view'`"*, *"a clause that is its own addressable content is a
block"* — and it opens by naming the title's own position as **an
argument to answer rather than a closed door**. So the title states
exactly the thing the document later overturns. **Checking the title
refutes the citation; reading the document confirms it.**

The tell was already printed in the citation being checked:

> **A citation carrying "amended", "superseded" or a section number is
> telling you the top of the document will not answer your question.**

It fires on a word that is already there, and it costs one section
lookup. Compare the rest of this file, which mostly asks for a
measurement.

Two failure shapes, and the second is the one to plan around:

- **Reading a prefix and concluding.** The read stopped at
  `## Consequences` and never reached line 201 — so the half of the
  document that *predates* the decision was the half consulted. A
  partial read of a document that changes its mind is not a weaker
  answer, it is the **previous** answer, stated confidently.
- **Accepting a correction.** The correction came from the coordinator,
  agreeing with it was free, and it would have left the ticket telling
  its next reader that an ADR does not say a thing it says in a numbered
  section. **A correction is a claim, and the direction it comes from is
  not evidence.** The rule about verifying at the moment you make a
  claim applies identically to a claim you are about to concede.

### An instrument you have just proved blind cannot predict the other one

**A golden is paint. Do not predict it from an assertion.**

A lane established that the manifest could not see a change — a row's
colour branches on a predicate the manifest never emitted — and got a
new manifest field approved on exactly that argument. It then predicted
**zero goldens would move**, reasoning from the manifest string, which
is identical before and after.

Three moved. 145 pixels each, one 19x15 box each, in three positions:
the glyph whose colour changed.

**The rule: once you have established that instrument A cannot see
change X, A is disqualified from predicting anything about X —
including what instrument B will show.** Easy to state and nearly
impossible to feel, because A is right about everything else in the
same breath.

The measurement that would have caught it was already read: the line
where the colour branches, opened hours earlier to name the field.
**Present, and not in the argument being made.**

**And a frame's explanation outlives the frame.** That scenario's
`.rules` said the offer shows *"a priority listed greyed"*, which a
re-record does not fix, because the assertion did not change — only the
pixels did.

### A guard has two failure modes, and every test is built around one

**Not firing when it should, and firing where it has no standing.** The
second is invisible to every test built around the first.

A new rule was run red against the real pre-fix manifest and green
after — the standing positive-control rule, satisfied. It then fired
nine times against the selftest's own fixtures, which carry their own
names and draw none of the panels. **Run a new rule against a corpus it
does not apply to, where the correct behaviour is silence.**

And after fixing that: **re-run it against the real case.** A seam that
silences the rule it is a seam for is the obvious way to make a red go
away by accident.

### A probe whose finding is a PRESENCE needs a case producing the absence

The inverse has been written here for months. This is the other half.

A real-display probe read 513 changed pixels as the app responding to a
click. **A two-second hold with no input at all changed the same 513**
— the footer repaints on its own. Without that control, "the frame
changed" was satisfiable by a frame that changes by itself.

Cheap enough to be standing method: hold, take nothing, and see what
moves anyway.

### An assertion that cannot fail should not be written

**Test the vacuity before writing, not by mutating afterwards.**

Two instances. Three ordering examples over a routing table all passed
— and all three **stayed green** under the mutation reversing the
order, because none put the pointer where two arms compete and the
fall-through arm is free to beat. And a greyed-control assertion was
declined outright: two layers refuse independently, so deleting either
guard leaves every frame identical.

**A guard defended in depth by the layer beneath it is a fine thing to
be and is not a thing a scenario can witness.** Ledger it with the
reason rather than writing an assertion that cannot go red.

### And ask which way an instrument fails

One question, asked before relying on anything that measures. Most of
that day's errors failed **confident** — a count that was true of a tree
four merges back, a universal claim read off the tail of a log, a
cached green reported as a fresh one, an intention reported as a state.
One failed **safe**: a patch fingerprint compared against a baseline
taken when the branch was shorter, which showed a difference that was
not there.

**A tool that fails safe can be trusted while it is still wrong. One
that fails confident cannot be trusted even while it is right.**

#### And a failure can fail FLATTERINGLY, which is worse than either

The confident/safe pair above is about direction. There is a third
case, and it is the one nobody interrogates: **a measurement taken off
a response you did not read.**

Measured 2026-09-13, probing `burl-mcp` for #511's acceptance criterion
"a one-line edit costs under 1 KB each way". The first probe reported
**76 bytes in** — a spectacular result, comfortably inside the AC, and
about to be quoted. It was the byte count of `Invalid JSON`, from a
missing brace in the probe's own request. The real figures were **418
in, 457 out**.

**A length is computable from a failure, and a failure is usually
SHORTER than a success.** So an error does not merely evade a size
check — it **flatters** it. Every other instrument error that day was
wrong in a *plausible* direction, which is what let a reader doubt it.
This one was wrong in the *impressive* direction.

**And it generalises past bytes: a refused call is also FAST.** The same
shape will bite the next person timing anything over a protocol, where
an error is the quickest possible round trip and reads as a win.

**The defence, and it is a habit rather than care: measure the response
you have read, never the response you assumed you got.** Print it, or
assert something only a success can satisfy, *before* taking its length.

**It is the same rule as reading a verdict off a file rather than a
pipe, and the pair is worth keeping together: in neither case did the
arithmetic fail.** `$?` really was `tail`'s status; 76 really was that
response's length. Both are **attribution errors wearing a
measurement's clothes** — a number correctly computed from the wrong
object — which is why neither looks wrong on inspection. There is no
digit to re-check.

**And the polarity is what tells you how long one survives.** The pipe
case fails *both* ways — a green `tail` over a red `nix` flatters, a
SIGPIPE 141 over a success alarms — which is why it was found twice,
from two directions, within an afternoon. A length taken off an error
can only ever flatter, because a failure is shorter and faster than a
success. **The alarming half gets found; the flattering half gets
quoted.** So the question is not only *which way does this instrument
fail* but *what is this number a number OF* — and a measurement that
can only err in the pleasing direction has no natural discovery path at
all.

### The thread through all of it (2026-09-12)

**Having the information written down is not the same as it being in
the argument you are making.**

Named after a build prediction that missed a derivation whose fileset
is described, correctly, in this very file — predicted cached on "no
Crystal changed", which is true and is not the question that fileset
asks. But it is the whole day, six ways:

- a seam was added directly **beneath the comment explaining why that
  seam exists**, and ignored it
- four files had already documented the problem somebody then spent an
  afternoon rediscovering — and the fifth was the file being edited
- nine comments were true and inoperative while the gate they omitted
  was two files away
- five enumerations were correct over an incomplete population
- a rule was held about one artefact and not carried to its neighbour
  in the same commit
- and a paragraph written to say *why counts do not belong in comments*
  contained a count, found by re-running the grep within a minute

**So the filter is a re-run, not a re-read.** Especially against a
sentence you have just written: *"every other X has been handled"* is
generated from the memory of having looked rather than from looking,
and is where the exposure is. **Verify the universal claim at the
moment you make it.**

Writing this down does not protect anyone either. Nothing here is
carried by attention that could be carried by a gate — #205's refusal,
the census, the exhaustive `case`, the selftests — and the parts still
carried by attention are the parts that will rot.

## The playground is also an integration suite (#221)

`play.cr`'s by-hand verbs — `list`, `revert`, `compact`, `compact-all`,
`fork`, `merge` — are unchanged and still the point of it. What is new is
that the reintegration paths it used to only *print* are named scenarios
that **assert**, and they live in `backend/spec/playground/` rather than
in `play.cr`, with two entry points over one library:

    just scenarios [name|--list]  # by hand; leaves playground-scenarios/<name>/*.burl
    just check                    # the identical bodies, via backend/spec/playground_spec.cr

`backend/spec/playground/harness.cr` argues the split at length. The
short version: what must not rot is the *assertion*, what must stay
hand-runnable is the *world*, and there is no reason those two live in
the same file. The scenarios reach the layer `backend/spec/import_spec.cr`
cannot — whole files closed and reopened between every step, WAL
checkpoints, and the polyglot lean tail, which does not exist until
something calls `#save` — and they deliberately do not repeat what that
suite already owns.

Two rules if you add one:

- **A scenario that asserts nothing fails.** #205's shape in a new
  place, so `Playground.judge` refuses rather than warns.
- **The spec enumerates the registry**, which is what makes "registered
  but never run" impossible. Do not replace that with a list of names.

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
- **Conflicts are two queues, and both are read-only here (#365).**
  `burl_conflict_list` reads `merge_conflicts` — what a drain parked.
  `burl_write_conflict_list` reads `write_conflicts` — what a *live*
  collision between two writers on this open file parked (#338). They
  are separate tables and the first answers `count: 0` about the
  second, correctly, which is exactly how #365 was found. The same
  #149 rule covers both: `Database#resolve_write_conflict!` is one call
  away and stays unexposed.

  Its own reason for existing is the one to keep in mind before
  deciding a listing is redundant: a write conflict's only other notice
  is `merge.awaiting_resolution` on the response that caused it, which
  dies with that session while the mark in the owner's gutter does not.

Driving it by hand is the fastest way to check a change, and needs no
client:

    printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}' \
      '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' | result/bin/burl-mcp notes.burl
