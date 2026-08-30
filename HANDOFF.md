<!--
This file is the context-recovery document. Two kinds of thing live in
it, and they are kept apart on purpose:

  * **Session entries**, newest first, from `# Handoff — <date>` down.
    They are a log: true when written, and superseded by the entries
    above them the moment they disagree.
  * **[Standing facts](#standing-facts)**, at the bottom — things
    measured once that stay true, and gotchas that keep biting. That
    section is not a log. Read it before re-deriving anything about
    this host, nix, raylib, SQLite or Crystal.

Entries older than 2026-08-22 were deleted on 2026-08-24 rather than
archived: they described a build with Nuklear in it, `fence_info`
deliberately unread, and a sync design that had not been written yet,
and every one of those is now false. They are in `git log -p HANDOFF.md`
if a reason to want them ever appears. What outlasted them was lifted
into Standing facts instead of going with them.

Where this disagrees with an ADR or the code, trust the ADR and the
code.
-->

# Handoff — 2026-08-25b (the goldens were photographing a clock)

`master` is `04eece9` plus six merges, a version bump and this entry.
**2103 examples, 0 failures; 225 render scenarios** — read out of each
check's own `nix log` on the merged tree. Version **1.21.0**.

Second wave of the day: six worktrees again, all cut from `04eece9`,
every ticket in it opened by the first wave. **Ten closed** — #191,
#252, #254, #255, #256, #257, #258, #259, #262, #263 — plus #253 closed
won't-fix with an ADR-0016 addendum, and two left deliberately open with
the reason recorded (#248's path half, #261's settings row).

## #263: the countdown digit measures how busy the machine is

`App#update` ticks both autosavers with `Raylib.get_frame_time`, and
`Footer.save_state` **draws** the result — `unsaved - autosave in 5s`.
So that digit is a wall clock, and a golden that contains it is a
photograph of how long the frames took. The failing frame, captured:

    bbox 8x11+779+434                             <- the digit, nothing else
    "save": "unsaved - autosave in 4s"            (golden holds 5s)
    "file": "untitled.burl - 212.8 KB - 1 note"   <- unchanged

**80 of the 202 scenarios end dirty and draw this** — 68 at `5s`, and 12
at `2s`, which is *half a second* of margin. The correlation was
**"ends dirty"**, never "creates a database": what singled out the
database pair is cost, because `run_script` replays before frame 1, so
`Database.create` lands inside the first `get_frame_time` sample.

**Both earlier hypotheses were measured dead rather than argued dead.**
Forcing `#destination_path`'s collision loop costs **197 px** and
**610 px**, and yields *one* alternate rather than a family —
`untitled-2` and `untitled-3` are the same length. `footer_file` was
identical across all **154** renders collected. The file size does move,
to `212.9 KB`, but at **frame 303**; captures are at frame 4.

| rig | before | after |
|---|---|---|
| 14 fragile scenarios × 20 trials | **12 / 280** | **0 / 280** |
| full suite × 3 | **1 / 606** | **0 / 606** |
| idle × 30 | 0 | — |

The clock is **pinned, not disabled** (`BURL_UI_FRAME_TIME`, 1/60, beside
`BURL_UI_CLOCK`/`BURL_UI_TODAY`): the autosavers still tick and still
fire, so changing the interval still moves these frames. Plus
`footer_save` rules at the sighting sites — because `just goldens`
refuses to record a frame its rules reject, which is the failure #263
actually describes.

**Still unexplained, and filed:** the 50 px and 67 px deltas are *not*
the countdown. Every reachable state of those frames now has a measured
cost — 4–12 countdown, 197/610 collision, 385/391 saved, 419 writing —
and none of them is 50 or 67 (**#266**). **#268** records the other wall
clock, `Raylib.get_time`, which gates the link picker's debounce and so
decides *which rows are on screen* rather than a digit. **#267** wants
the `footer_save` rule on the other 78 dirty frames.

## The pin paid for itself inside one merge

Wave 1 merged six branches and needed **48 goldens re-recorded**. Wave 2
merged six branches and needed **zero**: `just render` on the merged tree
reported **225 of 225 passed**, no rule failures, nothing to record.

The frame-clock fix was merged **first**, deliberately, so that every
later re-record would be deterministic. It turned out none was needed at
all — which is a stronger result than the one that was aimed for, and
the reason to keep merging a determinism fix ahead of the work that
depends on it.

## The merge was text, and all of it was one file

Every conflict in this wave was `ui/spec/render/scenarios.tsv` — five
branches each appending a scenario block at the same place — plus one
pair of adjacent `require` lines in `app.cr`. Every resolution was "keep
both sides". **No semantic code conflict occurred in either wave.**

A prediction that failed, worth recording: the dictionary branch
expected `app_file_menu.cr` to conflict, because it adds a conditional
14th File-menu row while the popup branch rewrites `#open_menu_with` to
page that same menu. It did not — they touch different regions. A
`git merge-tree` dry run against a scratch worktree found the real
conflict set in seconds and cost nothing; do that before planning a
resolution around a guess.

`build_actions` also moved to its own file this wave, and its new
comment states the honest version: it is file organisation, not
encapsulation, bought because **five of six agents touched `app.cr`** and
most of the collisions were in those six hundred lines.

## The ratio inverted

Wave 1 opened thirteen tickets and closed eight. Wave 2 closed ten and
opened five (#264–#268), every one of them from work rather than
planning — and three of the five are the honest remainder of #263 rather
than new ground.

# Handoff — 2026-08-25 (six worktrees at once, and the merge was all goldens)

`master` is `b9b4b1b` plus six merges, a version bump and this entry.
**2047 examples, 0 failures; 202 render scenarios** — read out of each
check's own `nix log` on the merged tree. Version 1.19.0 → **1.20.0**:
five of the eight tickets are features.

Six agents worked six worktrees in parallel, all cut explicitly from
`b9b4b1b` so none inherited a surprise base. Eight tickets closed —
**#87, #116, #182, #183, #184, #187, #188, #249** — plus **ADR-0029**
and an ADR-0022 status update.

## The merge: twenty-nine conflicts, none of them code

This is the number worth carrying forward. Six branches touching the
tree at once produced **zero conflicting lines of Crystal** and 29
conflicting **goldens**, because a golden is a whole-file binary and any
two branches that change one frame collide by construction.

Neither side of such a conflict is ever right. A settings frame needs
#187's `tab_size` row *and* #116's eight kilobytes of footer digits;
taking either copy whole silently loses the other. The resolution is to
**re-record on the merged tree** — and the order matters more than the
act:

1. `just render` **first**, and read the failing set before anything is
   overwritten. Here: 48 of 202, every one at one of six bounding boxes
   — the footer's digits (21), the settings panel (10), the TODO section
   (9), the browser panel (5), the find field (2). None structural.
2. `just goldens` second. It rewrote those 48 and **exactly** those 48,
   which is the check that the re-record fixed what was broken and
   touched nothing else.

Re-recording first would have made a regression indistinguishable from a
conflict resolution. That is #263's whole argument, and it is the
failure this order exists to prevent.

**One trap while verifying that:** during a merge, `git status
--porcelain` reports changes staged against **pre-merge `HEAD`**, so it
listed 197 goldens and looked like catastrophic churn. The re-record's
own footprint is `git diff` — worktree against index — which is the 48.
Comparing the wrong pair of trees costs ten minutes of alarm.

## #116 moves nearly every golden, and that is structural

The `dictionary` table costs **two SQLite pages** — the table root plus
the `sqlite_autoindex` a `TEXT PRIMARY KEY` brings, measured at 51→53
pages — so a fresh `.burl` is 8 KB bigger. The footer draws the file
size in **every frame**. 178 goldens moved on that branch alone.

The general fact: **the footer makes every golden sensitive to the
size of an empty database.** Any future schema change inherits this. It
is also why #263 matters more than it did last week.

## #263: three agents, one flake, and it is not #233

Three worktrees, three unrelated tickets, three sightings nobody would
have connected alone:

| ticket | scenario | delta |
|---|---|---|
| #187 | `import-refusal-wrapped` | 67 px |
| #188 | `import-refusal-wrapped` | 67 px, on 1 of 3 runs |
| #116 | `new-database-created` | 11 px, green on a re-run of the identical tree |

    $ awk -F'\t' '!/^#/ && NF>1 && $2 ~ /new-database,browse-confirm/ {print $1}' \
        ui/spec/render/scenarios.tsv
    new-database-created
    import-refusal-wrapped

**Those are the only two scenarios that create a database, and they are
exactly the two that flake.** 180 others, zero sightings. The first
suspect is `#destination_path`'s collision loop
(`app_file_menu.cr:739`): `NewDatabase` proposes `untitled`, and whether
the file lands as `untitled.burl` or `untitled-2.burl` depends on what
is in the directory at that instant — with the footer drawing the
result.

**It is not #233.** That was the GLX probe reading its verdict off a
pipe, a harness failure that never compared a pixel, and it is fixed.
This one produces a frame that differs. Calling it #233 is why it was
shrugged off three times.

## The scripted harness stayed blind, twice, and the live pass caught it

`BURL_UI_SCRIPT` dispatches into `App#build_actions` and never touches
raylib's input pipeline. Two real bugs came out of #183's xdotool pass
and could not have come from anywhere else: an open tag panel spent a
stray press closing itself when the click belonged to the *other* tag
row, and again when it belonged to DUE. In each case the second click
looks identical to the first and does something else, while the same
verbs from a script did it in one.

#188 found a third of the same shape: the ticket claimed Left/Right were
free in all three fields, and they are not — the theme editor's arrows
walk its swatch grid. It moved to Ctrl+arrows, with #259 filed for the
discoverability that costs.

## Two lines below are now stale, deliberately left

`HANDOFF.md:1565` and `:1575` (in the 2026-08-24 entry) name
`todo-context-dropdown-open` and `#todo_tag_limit`. **#183 removed
both** — the tag rows are no longer raygui dropdowns, so there is no
dropdown to overhang and no cap to compute. They are not corrected in
place because session entries are a log; this paragraph is the
correction.

## The work opened thirteen tickets and closed eight

**#251–#263**, none of them from planning. Two are bugs #187's soft tabs
made visible (#255, #257); one is a panel that has outgrown the window a
second time (#256, and #191 is the first); one is the flake above.

That ratio — thirteen opened against eight closed — is the same one the
2026-08-24 entry flagged, holding across a completely different set of
tickets and six times the parallelism.

# Handoff — 2026-08-24 (a cleanup session, and three checks that refuse)

`master` is `20b066b` plus eleven merges and this entry. **1915 examples,
0 failures; 182 render scenarios** — read out of each check's own `nix
log` on the merged tree, not from any branch. Version unchanged at
1.18.0: only #230 is a feature, and a small one.

Nine tickets in four batches, one worktree each, merged one at a time
and checked together. Most were filed as tidiness, and three of them
turned into a refusal that did not exist before — `burl-adr-status`,
`burl-render-census`, `burl-help-keys`, which is what the title counts.

**Twelve more tickets were filed from what the work found on the way.**
#236 through #247 came out of implementing #205, #236, #230, #240, #235
and #233 — none out of planning. That ratio is the thing worth noticing
about this session rather than the nine that closed: every ticket closed
here was a ticket somebody had to open first, and the work opened more
than it shut. Two are real bugs (#240, since fixed, and #246, which
`PressRoute` made visible by turning an arm into a line of a table);
one is a surface that does not exist (#241, burl's merge resolver has
no golden at all); one is a latent version of the bug that had been
haunting the render check for months (#247).

Three more were filed from Paul's asks rather than from the code —
**#244** and **#245**, the audio and video siblings of #87, plus the
SVG finding recorded on #87 itself.

## What landed

- **#234** `checks.burl-adr-status` reads every ADR's own Status section
  and the table row in `docs/adr/README.md` that links it, and fails
  naming the file, its own status and the table's claim. It also asserts
  every `docs/adr/NNNN-*.md` is linked exactly once — the same drift in
  the direction nobody could see. **It found nothing on the real tree**:
  #227 had already corrected the 0026/0027 rows the ticket describes, so
  the deliverable is the check, not a repair.
- **#205** all seventeen scenarios that had no expectations got them, and
  the census refuses rather than warns. See below — the verdict was the
  opposite of the ticket's premise.

## The premise #205 was filed on was wrong

The ticket assumed some of the seventeen were deliberate ("17 of 170
looks like a decision somebody made"), and the census warned rather than
failed for exactly that reason. Walking them settled it: **none of them
was.** The two groups the warning itself named as intentional — the
theme and settings frames, "whose whole assertion is the golden" — were
the worst of them. `theme-default` sits in the same file as six
`theme-editor-*` scenarios that all assert `theme <id>`, and never did.

So there is **deliberately no way to mark a scenario as needing no
expectations.** An escape hatch is a thing the next scenario inherits by
copying its neighbour, and nothing can tell a considered waiver from a
pasted one — which is #205's own failure mode with a marker on it. The
floor is one line and every frame has a mode. A `.rules` holding nothing
but comments is refused too, which is the same gap one file later.

## What the settings scenarios were hiding

`settings-autosave-interval` and `settings-attachment-threshold` each
differ from `settings-open` by **87 pixels inside an 8x12 box** — one
digit in a spinner, 0.02% of the frame, the same count in the same shape
at two different y offsets. A spinner wired to the wrong row would have
produced a frame nothing could distinguish from the correct one. That is
what the manifest's new `settings` object and the `setting <name>
<value>` rule are for; each of those scenarios now restates the five
untouched rows as well, because the likeliest bug in a stack of spinners
is hitting a neighbour.

## HANDOFF.md was cut roughly in half

5498 lines to 2773. Fifteen entries older than 2026-08-22 were
**deleted, not archived** — they described a build with Nuklear in it,
`fence_info` "deliberately unread" (v1.12.0 made both views read the
fence tag, so it had become simply false), and a sync design that says
outright it is superseded by ADR-0016. `git log -p HANDOFF.md` still has
them.

Two things were lifted out before the entries went, and are now
`# Standing facts` at the bottom of the file:

- **"Verified facts to carry forward" and "Gotchas that survive"** were
  sitting at the end of the *oldest* entry, where they read as history.
  They are not a log — they are the reference this file is actually
  opened for, and CLAUDE.md's traps are the short version of them.
- **The macOS/Android measurements.** `README.md` points at `HANDOFF.md`
  for what does not work on macOS, so deleting that section would have
  broken a live cross-reference rather than dropping dead weight.

The file now says in its own header which half is a log and which is
not. It had grown past the point where a session could read it in one
pass, which is a strange property for the document every session is told
to read first.

## Traps that cost real time

- **An agent stalled holding a finished `just check`.** Same shape the
  previous entry recorded: implementation done, background check
  finished, notification never arrived, five files staged and **no
  commit on the branch**. `git log master..HEAD` on the worktree is the
  cheap way to see it; a wave needs a poke, not a wait.
- **An agent's reported example count was wrong** (2168, against a real
  1878 that had not moved, because both tickets added shell checks and
  no Crystal examples). The counts in this entry came from `nix log` on
  the merged tree. This is the reason `just check` prints them and the
  reason a report is not evidence.
- **`hut todo ticket show` does print a full ticket body.** The previous
  entry says it "returns only the first line", and that was a `head`
  in the pipeline, not the tool. No graphql is needed to read a ticket;
  it is still needed to *edit* a description.

## Repository hygiene, done here

- `origin/history-153` (`ce9870b`) and `origin/raylib-gl` (`59103e5`)
  deleted — both had zero commits not already in `master`.
- `refs/remotes/local/master` deleted: a tracking ref for a `local`
  remote that no longer exists in `git remote`.
- Stale `result`, `result-backend` and `result-mcp` symlinks removed —
  they pointed at 1.6.0 and 0.2.0 builds. `result-ui` stays; the
  justfile names it. The playground pair was removed too, since
  `seed_playground.cr` always rebuilds both from scratch.

## A second batch: #236 and #230

- **#236** `census.sh` and `harness.sh` no longer sit inside
  `checks.burl-ui-spec`'s hashed src, so editing a shell script stops
  recompiling 594 examples. #168's shape, two files it missed. Excluded
  by **extension**, not by name and not by moving them: the two are
  named from a dozen-plus places (justfile, `ui.cr`, `app_actions.cr`,
  three `.rules`, `scenarios.tsv`, ADR-0013, CLAUDE.md), so a rename
  touches all of them or leaves them stale. Measured rather than
  asserted — touching either now leaves the drv hash unchanged, where
  before it moved.
- **#230** a queued conflict is reachable a session later, and the
  footer says it is there.

## The menu row is conditional, and that is why the footer moved

The brief argued for present-but-greyed, on the grounds that a
disappearing entry is undiscoverable. The implementer reversed it on
**arithmetic**, which is the better argument: the system menu is already
12 rows against the 280px a 500x300 window leaves above the footer, so
its top rows are *already* clamped off-screen at minimum size. A
permanent inert 14th row makes that worse for everyone forever to
advertise a feature; a conditional one makes it worse only when there is
work.

Which is what pulls the footer field into the same change rather than a
later one. A row nobody sees teaches nobody — and a database with
pending conflicts looking identical to one without is the ticket's real
complaint. `file_details` gained a fourth field drawn only when
non-zero: `notes.burl - 270.4 KB - 8 notes - 1 conflict`. A field rather
than a transient line, because the transient lines narrate *events* and
expire after 150 frames, while a queued conflict is a property of the
file.

The count is asked, not cached, on the per-frame line beside the
existing `stat` and note `COUNT(*)` — a cache would need invalidating
from the drain, from every resolution, **and** from an external writer
(`burl merge` in a terminal can queue rows under a running app), and
that last one is not a call site in this program. It is also refreshed
in `file_menu_entries` on the way in, which is not belt-and-braces:
`run_script` replays the whole `BURL_UI_SCRIPT` before the first
`#update`, so a menu built from the per-frame value alone would read a
stale zero and `just goldens` would have baked that in.

## A third batch: #239, #242, #240

- **#239** the rest of #236. Every file in `spec/render/` turned out to
  be unread by `crystal spec`, so #236's three exclusion predicates
  collapse into one difference against the directory rather than growing
  a fourth name. It found one the ticket did not name:
  `packages.burl-render-rules` took `src = ./spec/render`, the whole
  directory, to compile a single file that requires nothing local.
  **The premise was verified before the fix**: nothing under
  `ui/spec/*_spec.cr` reads any of the three, so #205's
  registry-enumeration worry — a spec that derives its coverage from a
  file, which excluding would leave compiling, passing and covering
  nothing — did not apply. Had it applied, two of three was the answer.
- **#242** `--help` stops naming a chord the app never answered, and
  `checks.burl-help-keys` fails when the two disagree.
- **#240** a resolution reloads what it changed.

## #240 turned out to be three bugs, and the fix was a method that existed

The brief leaned toward adding `#reload_body_from_tree!` to the
resolution path. The right answer was the other direction: **the early
return is not the bug** — it is what stops a per-frame sync rebuilding
the editor under a typing caret — and the two callers that needed past
it are *the same event wearing two names*, the database changing under a
selection that did not move. `#reload_from_disk!` already existed for
exactly that (ADR-0015 calls it "the third thing: same file, same place,
new contents"), so `#refresh_tree_after_resolution!` is **gone** rather
than extended.

That reuse repaired four things the two-line version would not have: the
outline keeps its expanded rows (the old fresh `TreeView` collapsed the
whole thing on every answer), the selection is restored through
`#reveal` rather than silently declined inside a collapsed parent, an
editor the caret is in is not clobbered, and an open find or task panel
refreshes.

Two more that no ticket named:

- **The refresh sat below the queue-empty check.** So the *last* answer
  of a queue — which is every answer of the overwhelmingly common queue
  of one — returned above it and refreshed nothing at all, not even the
  tree.
- **`flush_body!` had to move ahead of the write.** `#reload_from_disk!`
  flushes before re-reading, which is right for its own caller, but a
  dirty buffer reaching that flush would have written the editor's copy
  of *mine* straight back over the *theirs* just resolved to. That is a
  data-loss path closed by ordering, not by politeness.

The CONTEXT column was stale by the same route and falls out of the same
reload — BACKLINKS and LINKS OUT were memoised on `@tree.visible_rows`
*by identity*, so the old rebuild invalidated them by accident, except
on the last resolution where nothing was rebuilt at all.

## #233: one symptom, two causes, and the probe was lying

**"Xvfb came up without the GLX extension" has been fired by an Xvfb
that had GLX**, from inside the stripped recipes, for months.

    xdpyinfo -queryExtensions | grep -q '^    GLX'

reads its verdict off a pipe. `grep -q` exits the instant it matches;
`GLX` sits ~900 bytes into 27KB of output; so a **successful** match
closes the pipe with 26KB unwritten and `xdpyinfo` dies of SIGPIPE.
`pipefail` is on in both halves of this stack — `writeShellApplication`
writes it into the apps, nixpkgs' `setup.sh` has it on inside
`runCommand` — so the `if !` receives **141** rather than grep's 0. The
branch announcing no GLX **could only fire when GLX was present**; a
genuine absence makes grep read to EOF and exit 1, no signal, correct
verdict.

Measured twice, by different people on different days, GLX present in
every trial:

| condition | reported "no GLX" |
|---|---|
| idle | 57/1000, and 20/800 independently |
| 14 cores busy | 579/1000, and 237/400 independently |
| redirect-then-grep | 0/400 |

Every failure exits 141, and the two runs agree on the load figure to
within a point.

**Load is not noise this repo tolerates.** Several worktrees run
`nix flake check` at once here by design, so the probe was a coin toss
exactly when the machine was busiest — which is why it read as a
haunting rather than a bug, and why the standing advice was that
CLAUDE.md's environment table made it *rare*. That table is still true
and was never the whole story: stripping the environment fixed the real
failures and could not touch the false ones. Both halves are now in
CLAUDE.md.

**This is #233's second sighting only, and the ticket stays open.** Its
headline — 11 differing pixels on `import-refusal-wrapped`, PSNR 49.7 —
is an image comparison failing, not a status being misread, and nothing
here explains it. The commit says `References` rather than `Implements`
for that reason. What the next attempt inherits is the method: forcing
genuine hermetic re-execution past nix's cache, which is the part that
took the work.

Also filed **#247** — `help-keys-check.sh` reads two verdicts off a pipe
the same way, and is safe **only** because its payload is 642 bytes and
fits the pipe buffer. Nobody chose that and nothing checks it, and the
block grows whenever `app.cr`'s chord chain does.

## A fourth batch: #243 and #235

- **#243** two comments that stopped being true. The sweep was the point
  rather than the two fixes: every `never run`, `no golden`, `cannot
  compile`, `unreachable`, WIP and parallel-branch claim in all 2324
  lines of `scenarios.tsv` was checked by hand and
  **`merge-editor-open` was the only one**. Its "there is no golden for
  this scenario yet" was false *the moment it merged* — `3f26e0f`
  recorded the golden and `3847edb` brought both it and the comment in
  together.
- **#235** the body pane's press routing becomes a table a spec can
  read.

The answer #243 reached on whether that file should carry status claims
is narrower than the "strip them" the brief leaned toward, and better:
**strip present-tense operational status** — which `census.sh` already
answers mechanically, and which rots the instant an external dependency
lands — and **keep the frozen historical notes** like "#230 moved this
by 63px", which go incomplete rather than false.

## #235 is the one that pays for itself

`PressRoute` is a seam over the **routing decision**, not over the
raylib reads the ticket leaned toward. The reason is worth keeping:
injecting the reads only pays off with a constructible `App`, and
`App.new` wants a font, a `Notes`, a `Database` and a GL context — that
is a headless-window project, and the gesture would still be asserted
through whatever the fake mouse did next. The pane rectangles go in
whole because **#217's bug was the geometry**, and `wheel_scrolls_body?`
is now shared by `#update_tree` and `#update_edit_body` — the two lines
in two files that let #211 fix one and leave the other until #217.

**Proved by reintroduction, not by argument.** Put the old condition
back and the suite goes red: pre-#231 three failures, pre-#232 three,
pre-#217 four including the footer, restored 32/32. `burl-ui-spec` goes
599 → 631 *in the sandbox*, which is the new file's own count and
therefore evidence it runs rather than merely being tracked — the exact
trap that would have made this ticket produce fake coverage.

What it deliberately does not cover, and says so: the geometry of
`#in_body_pane?` and the three CONTEXT-control predicates arrive as
booleans, so arm *order* is asserted and edge positions are not; where
the caret lands is unasserted; `Mode::Tree`'s routing and the keyboard
are untouched.

It found one nobody knew about — **#246**, `accel` read on every frame
of a gesture rather than latched at the press, so taking Ctrl part-way
through a body drag freezes the selection until it is released.
Pre-existing and faithfully preserved; invisible until the arm was one
line in a table, which is the argument for the table made by the table.

## Still open

- **#206** the Clay epic — not yet under the settings panel, the CONTEXT
  column or the body blocks.
- **#214** the table source formatter, deferred by design.
- **#233** the 11-pixel half. Its GLX half is fixed and written up
  above; the image comparison is untouched. Held back across three
  batches because its first step is a reproduction rate and up to four
  worktrees were contending -- which turned out to be the finding.
- **#237** nothing checks the counts written in prose. **#238**
  `Settings#fill_columns` has no scenario. **#241** no render scenario
  can photograph `Mode::Conflicts`. **#246** Ctrl part-way through a
  drag freezes the selection. **#247** two more verdicts read off a
  pipe, safe only by payload size.
- **#87** inline images, which Paul wants next. Its siblings are now
  filed: **#244** audio (buildable in-process — raylib's audio API and
  `.wav/.ogg/.mp3/.qoa/.mod` are compiled in), **#245** video (raylib
  has *no* decoder; the only match for `video|ffmpeg|h264|mpeg` in
  `libraylib.so` is `glfwGetVideoMode`, a monitor query). **SVG is
  wanted at the same time as images and does not fit #87's premise** —
  zero SVG symbols in the pinned raylib, so it needs a rasterizer
  dependency, and #87's fixed bound "never scale up past natural size"
  has no meaning for a vector. Recorded as a comment on #87 with a
  recommendation to split it.
- The **file browser** is still the one of Paul's three asks that is
  entirely ahead. Unchanged by this session; see the entry below.

## Two branches left for a human

- `shader-frame-effects` — one prototype commit (`fe5b3af`), local and
  remote identical, still referenced by the v1.8.0 entry's "Two things
  this leaves for the shader merge". Kept on purpose.
- `backup/history-153-pre-rebase` was deleted on Paul's call: two
  commits (`ea35398`, `7a091b3`), the pre-rebase form of #149 work that
  landed rebased, so its purpose had expired.

`adr-0023-shaders-local` is being brought up to `master` in
`~/repos/burl-shaders` — **and it is a bigger job than "a rebase".**
The branch is 42 commits and was 237 behind; the merge surfaced 135
conflicts, 107 of them binary goldens, which take master's side and are
re-recorded because a golden cannot be copied between lineages.

The part that is not conflict resolution: the branch is
`CURRENT_VERSION = 7` and guards every migration step `if version < 7
&&`, while `master` is at **11** and has abandoned version-number
guards entirely for probes (`if !column?(conn, "notes", "extension")`).
So the shaders table must be renumbered to 12 *and* converted to the
probe form. The old sequencing plan — "merge the shader branch, which
takes 7, then #160's schema half takes 8" — is **dead**; master took 7
through 11 while the branch sat. That plan was in the region deleted by
this session's trim, which is luck: it read as live guidance and was
false.

A merge was used rather than the rebase that was asked for, deliberately
— a 42-commit rebase means resolving those 107 binary conflicts up to 42
times, and every intermediate commit would carry goldens from the wrong
lineage. There is a safety tag `backup-shaders-pre-rebase` at `23e9768`.

# Handoff — 2026-08-24 (later: the gestures that only ever worked in scripts)

`master` is `32ede47` plus this entry and the bump, pushed. Version
1.18.0. **1878 examples, 0 failures; 180 render scenarios** — read out
of each check's own `nix log` on the merged tree, not from the five
branches that made it.

Five tickets across five worktrees, merged one at a time and checked
together before anything was called green. The session opened as a
review — Paul asked for a read of the Clay work before any more of it —
and the review is what found the bug that mattered.

## The one that matters

**A double-click in the body has never selected a word under a real
mouse** (#231). #99 built the gesture, its scenarios passed, and every
subsequent reader — including the handoff that briefed this session,
which listed it under "WORKS" — confirmed it by reading
`select_word_on_double_click!` and finding it wired. It is wired to
`App#handle_click`, which a real double-click's second press cannot
reach: the *first* press moves the mode to `EditBody`, and from there
every in-pane press is answered in `#update_edit_body` and never
routed. `BURL_UI_SCRIPT`'s `click:x:y` goes through `#handle_click` in
**every** mode, so the scripted gesture exercised a path the mouse
cannot take.

That is HANDOFF's standing warning about scripted scenarios arriving
for the third time, and the first time it has invalidated something a
previous handoff asserted as working. **The rule that caught it: verify
a gesture by driving the binary, never by reading its wiring.** Two
presses through xdotool against the real 1.17.0 build left the word
unselected, while the identical gesture on a *tree* row opened a rename
— which is what proved the app was seeing the double-click and the body
was dropping it. Reading harder would not have produced that.

## What landed

- **#231** the double-click reaches the word check from inside the
  editor. The latch that stops the following hold-frames from dragging
  the fresh selection away is the Ctrl branch's answer, arrived at from
  the other direction. Word-wise drag stays unbuilt rather than
  half-built.
- **#232** Shift+click extends from the standing anchor — the half of
  "extend to here" burl had only for the keyboard. The anchor rule is
  asserted at the `TextEditor` level (three specs) rather than assumed
  at the call site, so Shift+click after a double-click grows from the
  word's *start*.
- **#217** ten more pane hit-tests ask the rectangle instead of an
  ivar. Filed as tidiness; **contained one live bug** — the `EditBody`
  wheel guard was an open x-band with no y bound, so a wheel over the
  CONTEXT column scrolled the note underneath it. #211 fixed exactly
  that in `Tree` mode; the editor's copy of the line was in another
  file and stayed broken. The Find and Tasks wheels over the footer
  came out in the same pass.
- **#216** `Burl::UI::ClayRender` owns the command walk, out of
  `app_merge_editor.cr`. The scissor bracket is now a **stack** that
  intersects going in and restores coming out; the private version
  mapped clip to raylib 1:1, which is correct for the three sibling
  panes and would have disabled scissoring mid-subtree for the first
  nested caller. Twelve headless specs, every layout a real Clay frame.
- **#227** ADR-0027 says Accepted, and the comments claiming its
  dependencies had not landed are gone. Two more of the same shape
  fixed while there: `docs/adr/README.md` had 0026 listed as Proposed
  too.
- **#228** a hash manifest verifies the `docs/diagrams` pairs inside
  `nix flake check`, with no drawio, no display and nothing unfree.
  Both sides hashed, so a hand-edited SVG is caught as well as a
  forgotten export.
- **#229** a failed export unmakes itself — and the two *directory*
  exports deliberately not the way #223 did it. `VACUUM INTO` refuses
  an existing path kernel-side, which is what makes #223's
  delete-what-you-made safe; `Dir.mkdir_p` refuses nothing, so those
  two build into a hidden temp sibling and rename into place.

## Two things believed and found false, both by measuring

- **"Double-click and Ctrl+click both work; only Shift+click is
  missing."** The briefing's read, from the code, and reasonable. The
  Ctrl+click half was right. The double-click half was wrong, and no
  amount of further reading would have said so.
- **"#217 is tidiness plus an open question about y bounds. Nothing is
  broken today."** The ticket's own words. An audit of all twelve sites
  found the wheel guard: live, reproducible with a mouse, and the same
  bug class the epic was filed to kill.

## Traps that cost real time

- **A session limit killed all five agents mid-flight**, before any had
  written a line. Worktrees were clean so nothing was lost — but on
  resume their completion notifications never arrived: three finished
  their implementation, started a background `just check`, and stalled
  holding results that had been ready for half an hour. **A wave needs
  a poke, not a wait**; check the worktrees rather than trusting the
  absence of a notification.
- **`hut todo ticket show` returns only the first line of a ticket
  body.** Two agents reported the tickets as one-liners and worked from
  the briefing instead. Anything an agent must know goes in its
  briefing; the tracker is not a channel to it.
- **A stray line at the top of a `hut todo ticket create --stdin`
  body** lands in the ticket and cannot be fixed with `hut` — the
  porcelain has no description edit. `updateTicket` over
  `hut graphql todo` does it (`-v "body=$(cat file)"`).

## Not verified, and worth knowing

- **#229's rename-into-place is atomic because the temp sibling shares
  the destination's parent.** That is what the code arranges and it is
  true on one filesystem; it has not been exercised across a mount
  boundary.
- **`ClayRender`'s bold-atlas path is unexercised, not covered.** No
  Clay-declared surface asks for bold text yet, and the module says so
  rather than claiming the case.
- **The gesture fixes rest on one manual xdotool pass**, by
  construction — see #235. Each commit says so rather than pointing at
  a scripted step.

## New this session, not started

**#233** `burl-ui-render` failed a clean tree once on
`import-refusal-wrapped` (11 pixels) and passed the identical
derivation on the next run — a hard FAIL, distinct from the known
`--rebuild` complaint, and the thing that teaches people to re-run a
check that means something. **#234** nothing checks
`docs/adr/README.md`'s status column against the ADRs it links; two of
eleven rows were wrong. **#235** there are no App-level specs, which is
why #231/#232/#217 could only be verified by hand.

## Still open

- **#206** the epic — Clay is under the panes and the merge editor, not
  yet under the settings panel, the CONTEXT column or the body blocks.
  #216 and #217 both close underneath it.
- **#230** a queued conflict is unreachable once the importing session
  ends. Touches the file menu, and so belongs with the file-browser
  work below.
- **#214** the table source formatter, deferred by design.

## What Paul asked for that is not done

The **file browser** — a path view and a typed filename — is the third
of his three asks and the only one still entirely ahead. The hole is
confirmed rather than suspected: `app_file_menu.cr:129` says "there is
no filename field anywhere in this" outright, and a second *Save as...*
from `untitled.burl` silently produces `untitled-2.burl` with no way to
have said otherwise (verified on the real 1.17.0 binary). Both halves —
no filename entry, no path view — are real. The design questions are
recorded and undecided: whether the field belongs in
`RaylibWidgets::FileBrowser` (reusable) or in burl's `app_file_menu`
(where the naming policy lives), what a typed name does about a
collision now that `save_copy_to` refuses to overwrite, and that the
`BrowsePurpose` members do not all want the same thing — two of the
exports write a whole directory tree. #230 lands in the same file and
should be weighed with it.

# Handoff — 2026-08-24 (Clay lands, and four tickets that rode with it)

`master` is `2cb4d02` plus this entry, pushed. Version 1.15.0.
**1840 examples, 0 failures; 180 render scenarios.**

**burl's layout engine is now Clay** (ADR-0028), and that decision
*overrides* #193, which recommended against it. #193 is not wrong and is
worth reading before regretting this: 172 goldens at
`MAX_DIFF_PIXELS=0`, and the settings panel's 0 delta standing on
`ROW_H - CONTROL_H` happening to be even. What changed is the judgement
of what the re-record buys, once "is Clay reachable from Crystal" was
answered with 221 specs. #193 closed as implemented-by-#211.

## What landed

- **#207** clay-cr vendored, pinned v0.14, `libclay.a` built in the
  sandbox (`fetchgit`, the first non-GitHub vendored source here).
- **#212** clay-cr's ergonomics decided against burl's own surfaces:
  flattened keyword arguments. Lands in clay-cr, closed by hand here.
- **#211** the pane row laid out by Clay; the eight hit-tests ask it.
  Closes #193.
- **#209** the body wraps on measured pixels, not an averaged glyph.
- **#208 / #210** the tree's two hit-test bugs.
- **#213** markdown table cells are editable where they are rendered.

Plus a concurrent session's **#215** (the editable three-way merge
editor, ADR-0027) which is the first surface *born* under the Clay
decision rather than migrated to it.

## Four things that were believed and turned out false

Each cost nothing because it was measured. Each would have shipped a
bug if it had been trusted.

- **"A bare `require` proves the vendoring."** It proves nothing.
  Crystal emits a lib's `@[Link(ldflags:)]` only when something reaches
  into it — demonstrated by deleting `libclay.a` and watching the build
  stay green. `layout.cr` carried a load-time call for exactly this
  reason until #211 put real ones on the frame path.
- **"clay-cr's 0.0px result settles the pane shape."** It settled that
  Clay *can* reproduce it. That measurement used a flat left-to-right
  row; burl takes the CONTEXT column off the **right edge first**. The
  two agree at ordinary window sizes — which is why a six-combination
  sample saw nothing — and diverge below `tree_pane_width + 210`. Over
  17 combinations: flat row differs in 6 of 68 rectangles (up to
  411px); nested fixed-left-group-plus-growing-CONTEXT differs in 0.
  **A zero measured on an approximation of a surface is evidence about
  the approximation.**
- **"The 1px pane floor protects a division."** Folklore. Pane width was
  the *numerator* in both divisions it gets attributed to, and #209
  deleted the later one. It protects the **sign**: the raw expression
  goes negative below `tree + 210` and reaches `glScissor` as
  `GL_INVALID_VALUE`.
- **"#210 is a visual bug — the row highlight stops at the title."** The
  highlight already spans the full pane. Right-click worked everywhere
  in `Tree` mode and **nowhere in `EditBody`**, on the title or off it:
  mode-dependent, not x-dependent. #115's shape, found a second time,
  with `BURL_UI_SCRIPT` passing throughout.

## Traps that cost real time this session

- **`crystal spec` cannot see a dangling constant** in a file it does
  not compile; only the full `nix build` does. #209 removed
  `BODY_WRAP_SAMPLE` and a concurrently-developed file still referenced
  it. This is the mirror of `just check` refusing on untracked files —
  two halves of one failure mode.
- **A worktree push ships the shared `master` ref.** Worktrees share the
  object store, so `git push origin master` from anyone's worktree
  pushes whatever is on master — including someone else's unverified
  merge. #209 reached origin this way, pushed by another session that
  had not built it.
- **`wal_autocheckpoint=0` means `cp` of a `.burl` loses your writes.**
  Seeding a fixture with sqlite and copying the file silently drops
  everything still in the `-wal` sidecar. `PRAGMA
  wal_checkpoint(TRUNCATE)` first.
- **A click on a `[[link]]` follows it instead of taking the caret**
  (#17). Aiming a scripted caret-placement click at body text that
  happens to be a link puts you in `Tree` mode with your keystrokes
  going in as shortcuts.
- **sr.ht dropped a `Fixes:` trailer in a batched push again.** Git
  parsed all three trailers cleanly on that commit — verified both ways
  — so it was server-side, not the blank-line bug. **Check every ticket
  after every push.**

## Known limitations, deliberately not ticketed

An open ticket claims something is pending; these are positions, not
backlog.

- **A long unbroken word typed into a narrow table cell overflows into
  the next column** (#213). Identical to the spill a read-only cell
  holding a URL already has. Columns freeze during an edit because
  unfreezing slides text out from under the caret, and clipping would
  hide characters — both alternatives are worse than the overflow.
- **`draw_clay_commands` lives inside `app_merge_editor.cr`** as a
  private method (#215). Correct for three sibling panes. Clip brackets
  nest in Clay and `BeginScissorMode` does not nest on its own, so it is
  untested rather than proven for the first nested caller. #216 is the
  extraction, and it is not urgent.
- **Degenerate windows**: burl keeps its `{..., 1}.max` floor as
  explicit Clay minimums rather than adopting Clay's starved-`GROW` 0.

## Still open

- **#206** the epic, still open — Clay is under the panes, not yet under
  the settings panel, the CONTEXT column or the body blocks.
- **#217** twelve more x-only pane comparisons outside `app.cr`. They
  can no longer *drift* from the drawing, since they read Clay-derived
  values, but they resolve on x alone and it was never asked whether all
  of them have a downstream y guard.
- **#216** the Clay render-command executor, extraction.
- **#214** the table source formatter, deferred by design.
- **#187** Tab in the body. #213 decided the collision —
  `TableCell.tab_owner` returns `Cell` iff a cell has the caret and the
  body does not, asserted for all four combinations — so #187 inherits a
  decision rather than a conflict.

## Not verified, and worth knowing

- **#209's second symptom is unproven.** That a 1px splitter drag
  reflows *continuously* rather than in column-sized jumps rests on a
  pixel-sweep spec, not on real input. A real drag changes every frame
  in both old and new builds, because the body pane's left edge
  translates with the splitter and swamps the wrap difference. Isolating
  it needs the pane origin held fixed while only width varies.
- **#211**: right-click in the CONTEXT column against a note *with*
  attachments, and the degenerate window live rather than
  arithmetically.
- The **margin fix itself is confirmed by real input**: a lowercase
  paragraph typed through xdotool leaves a 48px gutter on the old build
  and 8px on the new, matching the harness-derived number by a different
  route.

# Handoff — 2026-08-23 (#195 actually closes: the checkpoint tier)

`master` is `19eb787`, **local, not pushed yet** — the last entry's
`746962e` is three ADR commits and one merge behind. Working tree
clean. Version still 1.14.0, still deliberately not bumped.

**#195 is closed for real now**, not just its discovery half. The
previous entry left it open: `Import.discover_base` could find a shared
root, but only if one existed, and a `cp`'d file that only ever gets
*edited* afterward — no deletes, no re-copy — named nothing new on
either side. ADR-0026 gained a third amendment proposing a fourth
`merkle_roots.kind`, `'checkpoint'`, named unconditionally on every
save and thinned dense (48h) → daily (1yr) → monthly (10yr) instead of
expired outright, so that gap closes without touching
`discover_base` itself.

Before writing any code, the design was measured against a real
multi-month fixture (a throwaway harness, not committed): two files
forked with an OS-level `cp`, diverged independently for 6 and then 13
months with realistic edit density. Checkpoint rows stayed bounded
after thinning (183–187 at 6 months, 372–375 at 13, vs. 641–962
unthinned) and — the actual claim — both files kept naming at least
one identical shared hash the whole time, converging independently
with zero coordination: at 13 months the entire pre-fork period
collapsed to a single shared monthly survivor, chosen the same way on
both sides. That property, not just the row-count bound, is why the
design was trusted enough to build.

Implementation went to a Sonnet agent in `~/repos/burl-checkpoints`
(branch `fix-195-checkpoint-tiers`, now merged and can be removed):
schema v11 widens `merkle_roots.kind`'s CHECK via the same table-rebuild
`to_v10` used, guarded by reading the stored DDL rather than
`user_version` (ticket #162's rule — migration steps ask the schema
what it's missing, not what version claims). `Merkle#publish_root!`
(the one shared write path for `touch!` and `update_root!`) now
checkpoints every save, deduped against the most recent checkpoint's
hash. `Merkle#prune_checkpoints!` runs the three-pass cascade, wired
into `Database#compact!` alongside `prune_history!`, before `gc!`.
638 backend examples, 0 failures — reproduced independently, not taken
on the agent's word.

**One interaction worth knowing before it surprises someone**:
`forget_copy!`'s guarantee is now weaker than ADR-0026's second
amendment stated. A forgotten copy can drain through the checkpoint
tier alone, with no pin and no shared history row required —
`cli_spec.cr`'s "forget" test used to assert a refusal
("no common root") and now asserts a successful drain. This is
`discover_base` doing its job, not a leak: `forget` was always "stop
tracking this copy as consumed," never "make the two files strangers,"
and the ADR is corrected in place to say so. Worth restating if it
comes up in support: forgetting a copy does not make it undrainable on
its own anymore, only untracked.

**Not done**: pushing (so the #195 trailer hasn't fired yet — verify it
after), and the checkpoint tier's bounds (48h/365d/3650d) are starting
numbers, not tuned against a fleet of real files. That tuning is
explicitly deferred in the ADR, not a blocker.

# Handoff — 2026-08-23 (later still: #195's discovery half, #196–#200)

`master` is **`746962e`, pushed**, working tree otherwise clean. Version
is still **1.14.0, deliberately not bumped** — everything in this entry
landed after the #149/#153 bump (`197a3b8`) and before any release names
it. `nix flake check` was green on the merged tree before the push:
**1714 examples, 0 failures, 172 render scenarios**, read out of each
check's own `nix log` rather than remembered.

## What landed

- **#196 — every copy-out stamps a fork point, not only
  `publish_copy_to`.** `Database#stamp_fork!` runs on every copy-out: a
  `published_copies` row, a `fork:<id>` pin, the id written into the
  file. *Save a copy...* is gone from the File menu; *Save as...* is now
  the single copy-out verb and the session follows the new file. Menu is
  13 rows.
- **#195's discovery half — `Import.discover_base` works without a
  stamp.** Gating purely on a `copy_id` this database issued meant a
  plain `cp`, a file-manager copy, or a synced folder could never import
  — only a copy burl itself had written. Discovery now intersects both
  files' *named* `merkle_roots` hashes and takes the newest; ADR-0026
  gained an amendment explaining why *named* beats *present* (a store
  holds a root for every state it ever passed through, not just the
  states it stood at — the ADR has the measured four-note fixture where
  "present" would have picked the wrong base in silence).
- **#197/#200 — the browser hint wraps instead of clipping a refusal.**
  A discovery refusal's reason used to be cut mid-sentence in the import
  browser; it now wraps inside its frame (`import-refusal-wrapped` is a
  golden), and #200 adds the render rule that fails any frame whose hint
  is drawn truncated, rather than passing one silently.
- **#198 — refusal text stays in glyphs the render harness can draw.**
  Found by two parallel agents colliding on disjoint files: one added
  em-dash refusal text the same day the other discovered em dashes
  render as tofu in this font. Integration caught it; neither agent
  could have alone.
- **#199 — the runbook is a justfile, not prose that can't fail.**
  `./justfile` gives `check`/`spec`/`ui`/`render`/`goldens`/`play`/
  `shots` as recipes that fail loudly instead of paragraphs a reader has
  to remember and apply by hand: `just check` refuses on untracked files
  rather than leaving them invisible to `nix flake check`, the Xvfb
  strip is unconditional, `.rules` are checked before goldens, exit
  codes come from a file never a pipe. `CLAUDE.md`'s "The runbook is a
  justfile" section has the trap each recipe closes.

## Still open

**#195 itself is not closed** — every commit above references it, none
closes it. Discovery still needs *both* files to still name the tree
they parted at; a divergence of pure edits and creates (no copy-out, no
destructive write) names nothing new on either side, and the drain
refuses even though both stores still hold the fork object as garbage.
What rescues this in practice, per #196, is that a database that has
ever produced a copy carries a named tree for good, and every `cp`
inherits that name — so the gap is real but narrow. Closing it properly
is a retention-policy decision ADR-0026 owns and does not take; not
filed as its own ticket, per that ADR's amendment.

New tickets out of this wave, none started: **#201** golden contact
sheet, **#202** a trailer verifier (sourcehut has silently dropped
trailers three times this month), **#203** this file is 5,000+ lines
with unchecked ordering, **#204** this file's render-harness gotchas
are stale (the `SKIP`-vs-pipe-exit-0 distinction, since fixed here and
in `CLAUDE.md`), **#205** seventeen render scenarios have no `.rules`
file and `render-rules` reports `ok` forever rather than flagging the
gap — `just render`/`goldens` now name those scenarios first instead of
passing silently. Older and still open: #191 (File menu vs. the 500x300
minimum), #60 (attachments do not travel).

**ADR-0026 moved from `Proposed` to `Accepted`**, in this entry's
commit. Flagged three times across two sessions and never decided; the
code has shipped and both of its amendments (fork-pin retirement,
base-discovery-by-named-root) held under #195/#196's real use, so there
was no open question left for `Proposed` to be waiting on.

## Untouched by this session

`~/repos/burl-shaders` (`adr-0023-shaders-local`, `23e9768`) — unpushed,
not looked at. `backup/history-153-pre-rebase` still holds two commits
that exist nowhere else and needs a force-delete nobody has authorised.
`origin/history-153` is fully reachable from master and can go:
`git push origin --delete history-153`.

# Handoff — 2026-08-23 (evening: `history-153` lands on master)

**`master` carries #153 and #149.** `history-153` merged as `d7306b4` —
thirteen commits, no version bump, because the release that names them
is the next one. `nix flake check` **exit 0, seven checks**, read out of
a file rather than a pipe.

## One thing the branch tip carried that master should not

`backend/lib` was a **symlink to `/home/paulscoder/repos/burl/backend/lib`**
— an absolute path into one machine's checkout, and, since that is where
the symlink itself lives, a link to itself. Any checkout that resolved
it got `ELOOP`; `crystal run` from the repo root through the root `lib`
symlink got it too, which is what made the playground scripts look
broken until it was found.

`git add -A` in `9a85d16` committed it and nothing noticed, for a reason
worth keeping: `backend/.gitignore` says `/lib/`, and **the trailing
slash matches a directory, not a symlink standing where the directory
goes**. The three shard `.gitignore`s now say `/lib`.

`nix flake check` could not have caught it in either direction —
`backend/flake-module.nix` narrows its source to `./src`, `./shard.yml`,
`./shard.lock` and `./db/schema.sql` (#168), so `backend/lib` was never
in the sandbox to dangle. Green on the branch tip was a true answer to a
question that did not include this.

## The import how-to says where its two databases come from

Every screenshot in `docs/how-to/reintegrate-a-copy.md` is the
playground pair, and the page did not say so — the two scripts that
build it were named only inside a comment in
`regenerate-screenshots.sh`, so a reader could not open the file in the
picture.

They are on the page now, with the `nix develop .#backend` wrapper they
need, and with a table of what `play.cr -- fork` diverges: one row per
merge tier, which turns the single conflict in the resolver screenshot
from an arbitrary example into the one case out of five that cannot
compose. **Every row was read back out of a real drain** rather than off
the script — including the note deleted at home and edited on the road,
which comes back, and the note moved on one side while its body was
edited on the other, which lands silently because those are different
fields.

The copy gets a frame of its own beside home's (`merge-01-travel.png`),
and `shot()` grew an optional third argument to take it. The six
existing images are byte-identical across a re-seed, a re-fork and three
regenerations, checked by sha256 — which is the property that makes a
screenshotted how-to worth having.

`.gitignore` also learned `playground.burl` and its WAL sidecars, so
following the page leaves nothing behind to commit by accident.

## The #149 entry was six entries down

It is directly below this one now, and the move was verified as a move —
`sort` over the file before and after is identical, so nothing was
edited on the way.

The branch wrote its handoff section against its *old* base, and the
rebase onto v1.13.0 does not move prose: the newest work in the file sat
between v1.9.0 and v1.8.0, which is the one arrangement a newest-first
file cannot survive being read. Its opening paragraph still says the UI
surface is open and the ticket must not close — that was true when the
engine landed and the two sections under it are what overtook it. Left
as written, because the entry is a record of a moment and not a status
board.

# Handoff — 2026-08-23 (the #149 merge engine, rebased onto v1.13.0)

**Branch `history-153`** (worktree `~/repos/burl-history`), rebased onto
`master` **v1.13.0**, carries two commits: the #153 retention/revert
work, and the **#149 reintegration engine** — publish stamp, diff3,
tree/block merge, conflict queue, revert unwind. Backend 509/509
outside nix. **Engine only**: the UI surface (`Import >` menu, visual
resolver) is still open, which is why the commit says `References:` and
the ticket must not close on this work.

> **Correction, appended the same evening.** The UI surface landed in
> `b5af8d3`, the last three pieces in `bcf9196`/`be1e5ec`/`bf22645`, and
> **#149 closed** — `ce9870b` says so and the tracker agrees. The menu
> row is spelled `Import from a copy...`; `Import >` was rejected,
> because `>` in that menu means "a list of its own" and one row is not
> a list. The paragraph above is left as written: this entry records the
> moment the engine landed, and the two sections below it are what
> overtook it. It is only misleading where it sits, which is at the top
> of the file, so the correction sits there too.

**What the rebase cost.** It crossed 121 commits and three releases.
Four things moved, and only one of them was mechanical:

- **The schema number went 8 → 10.** 8 was this branch's when nothing
  else was past 6; master reached 9 first, for `notes.extension` (#160).
  `#to_v8` is now `#to_v10`, and `CURRENT_VERSION` and `schema.sql` say
  10.
- **Its guard stopped being a number.** #162 removed `version` from
  every step in `Migrate.run`, so `version < 8 && !column?(...)` became
  `!column?(conn, "merkle_roots", "kind")`. That is the house rule now
  rather than a concession this branch makes, and it is why the number
  above is bookkeeping.
- **The step moved above the tree rebuild, and that is load-bearing.**
  #169 made the final `Merkle#rebuild!` the only thing in the file that
  builds the tree, and put it last. `#rebuild!` used to insert the live
  root *without* naming `kind`, relying on this step running afterwards
  and backfilling it — an order that no longer exists. `#rebuild!` now
  names `kind = 'live'` itself. Leaving it alone published every
  migrated file's live tree as a `'pin'`, in silence;
  `migrate_spec.cr`'s fresh-vs-migrated schema comparison is the only
  thing that caught it.
- **ADR-0025 became ADR-0026.** Master's 0025 is #162's, released and
  cited from `migrate.cr`, so this branch was the cheap side to move —
  `docs/adr/README.md` had already reserved 0026 for exactly this.

The scoping session's decisions live in the repo's `burl.burl` under
*Reintegration (#149)* → *HANDOFF — merge engine, scoped 2026-08-22*;
everything there is now implemented. The short map:

- **`Burl::Diff3`** (`backend/src/burl/diff3.cr`) — pure Crystal
  character-region merge inside one block's text. Hunks over base
  offsets; adjacent composes, overlapping (and two different
  same-offset insertions) conflict; trims prefix/suffix then bails to
  conflict past a size cap rather than going quadratic.
- **`Database#publish_copy_to` now returns a `copy_id`** and stamps the
  lineage: `published_copies` row in both files (`is_copy = 1` flipped
  inside the temp before the rename), `fork:<copy_id>` pin on both
  sides. A failed publish unwinds the home-side stamp.
- **`Burl::Import.apply!` / `Database#import_from!`** — the drain.
  Preconditions refuse loudly (not a copy, foreign lineage, pin
  mismatch, newer schema, non-empty source WAL); an older source
  migrates forward on a scratch copy; already-consumed-at-this-root is
  a friendly `nothing_to_do`. The source is never opened writable by
  the merge: it is copied to a scratch and the scratch ATTACHed —
  **URI filenames are off in this SQLite build, so
  `ATTACH 'file:…?mode=ro'` does not work; do not "simplify" back to
  it.** Theirs' objects are adopted `INSERT OR IGNORE` so both diffs
  run in one store; theirs' *rows* are buffered for ordinals.
- **The pin advances to theirs' drained root, NOT the merged root** —
  `import.cr`'s module comment carries the why (the merged root is not
  an ancestor of theirs; diffing from it would read every home change
  as a theirs-side deletion). A conflicted import pins
  `import:<id>:base` / `import:<id>:theirs` so queued hashes stay
  reachable; `Checkout.revert!` to the pre-import root unwinds queue,
  pins, fork pin and consumed record (the `imports` row stays, as
  provenance).
- **Block identity is the tier boundary**: `Blocks#set_text` /
  `reconcile` preserve stable ids, so those edits meet diff3;
  `set_body` re-mints changed lines, so two `set_body`s of one line
  arrive as two *new* blocks and keep-both compose. The specs edit via
  `set_text` on purpose.
- **Read-only sources**: consumed lands home-side only; the copy-side
  record checks `File::Info.writable?` *before* opening, because a
  best-effort open of a read-only WAL file strands `0444` `-shm`/`-wal`
  sidecars that wedge the next writable open (found live, specced).

`backend/spec/import_spec.cr` is the handoff's test matrix, one example
per line of it; `diff3_spec.cr` pins hunk offsets, adjacency and the
todo.txt acceptance case. `play.cr` gained `fork` / `merge` verbs
(fold-in of the deleted `fork_playground.cr`/`merge_report.cr`), and the
full loop ran live against `playground.burl`: one tier-3 conflict
queued, deletion lost to edit, re-drain said nothing-to-do naming the
import.

**The goldens were taken from master and re-recorded, not merged.** All
169 conflicted — this branch had re-recorded ~120 of them for its own
footer-size change, master had since re-recorded every frame for #164's
palette and #173's todo.txt colours, and both sides were wrong about the
size the schema now produces. Resolving to master's copies and
re-recording the whole set is the only resolution that means anything
here, and `git status` naming exactly the expected files is the check
that nothing else drifted.

## ...and then the UI landed on top of it (#149 pieces 2 and 3)

The engine was headless and the ticket's remaining pieces were the
surface. Both are now built, on the same branch.

**`Burl::Conflicts` had to exist first.** The engine only ever *wrote*
`merge_conflicts`; nothing could read a row back or retire one — the
playground script was reaching into the table with raw SQL. The new
module resolves a row's three hashes to text through `Merkle`, applies a
side, and retires the two `import:<id>:*` pins when an import's last row
goes. That last part is not tidiness: each pin holds a whole tree
against `gc!`, so a resolver that left them would have made every
conflicted import a permanent leak of two roots. `Notes#set_icon` came
with it — `icon` was the one scalar field with no setter, and a
note-scalar resolution has to be able to write every field the two sides
disagreed about.

**The menu row is `Import from a copy...`, not the `Import >` the ticket
names.** `>` in that menu means "this row replaces the menu with a list
of its own"; `...` means "this row opens the file browser". This opens
the file browser, and a `>` promising a submenu of one would have been
punctuation deciding the design. If a second import source ever lands it
becomes `Import >` and the two become its rows.

**The resolver shows one conflict at a time**, with base/mine/theirs and
two answers. No "keep both" (every shape of it is a guess at an ordering
the person is better placed to make in the editor) and nothing bound to
Enter (both answers lose something somebody wrote). `app_conflicts.cr`
carries the argument against the two-pane list.

### Three things found by building it

- **The File menu has outgrown its own budget.** `Settings::MAX_RECENT_PATHS`
  was sized against "twelve rows is the hard ceiling" at the 500x300
  minimum window. The fixed menu was already twelve on its own and
  thirteen with `Open recent >`; this row makes it fourteen.
  `#open_menu_with` now clamps its top at 0, which turns "rows drawn off
  the top of the window, silently" into "the bottom rows tuck under the
  footer". **That is not the fix** — the fix is a scrolling menu, a real menu
  bar, or grouping the three exports, and it is #191.
- **An em dash renders as `?`.** The panel's subject line had one; the
  bundled font has no glyph for it. The footer has always used a plain
  hyphen and now so does this.
- **`import_copy!` must flush the body autosaver first**, gated on
  `Autosaver#dirty?` rather than on `@mode` — by the time it runs the
  mode is `FileBrowser`, so a mode check could never fire. Unflushed,
  the merge would read a block at its *old* text: mine loses an edit
  silently and the queue describes a state that never existed.

### What the xdotool pass cost, and what it proved

Six failures before it drove the flow, none of them in burl:

`xdotool key --window` delivers via XSendEvent and GLFW discards
synthetic events, so every key went nowhere silently. The desktop's
window manager tiles the window a moment after mapping — it starts at
the requested 800x450 and is 1920x1170 by the time a coordinate is
computed — and `windowactivate` never actually gave it focus. Chained
`xdotool mousemove --sync ... mousedown ... mouseup` produced no button
event; separate invocations do. With no window manager the window is not
at 0,0, so window-relative coordinates sent as root coordinates land
outside it entirely. And the file browser lists *directories*, so a
screenshot folder beside the fixtures became a row and shifted what
`browse-down` selected.

The answer to all of it is the one the render harness already uses:
**bring your own Xvfb.** `docs/how-to/regenerate-screenshots.sh` is that
recipe, and it doubles as the thing that keeps the how-to's images from
drifting.

What it proved, verified against the database rather than the pixels:
F10 opens the menu, a real click on the menu row opens the picker, the
browser's keys select and confirm, and a real click on **Take theirs**
lands on raygui's hit box and writes theirs' text. The scripted path
reaches none of those — it calls the action directly.

### Documentation

`docs/how-to/` is new: task-shaped docs beside `adr/` (why) and
`design/` (shape). Two of them, [reintegrate a
copy](docs/how-to/reintegrate-a-copy.md) and [rebase a long-lived
branch](docs/how-to/rebase-a-long-lived-branch.md). The screenshots are
generated by the real binary through `BURL_UI_SCRIPT` and regenerate
byte-identically, which is the only version of a screenshotted how-to
that does not rot.

**170 render scenarios** (`import-browser-open` is new; `file-menu-open`
moved because the menu grew a row). Backend **552 examples**.
`nix flake check` exit 0, read from a file.

### The dry run: `Import.report` runs the drain rather than predicting it

`Burl::Database#import_report` → `Import::Report` answers "what would
this do" and writes to neither file. The design decision worth carrying
forward is how it gets its answer: it **drains onto a `VACUUM INTO`
mirror of home and describes what that drain did**. It is not a second
differ over the tiers.

That was the whole risk in the item. A report that re-derived "what
merges, what queues" would agree with `apply!` the day it was written
and drift on the first tier anybody edited — and a preview that
disagrees with the drain it previews is worse than no preview, because a
person acts on it. So `.check_source_file!`, `.prepare`, `.plan` and
`Pass#apply!` are now shared verbatim between the two verbs, and the
only report-specific code is a before/after row comparison, which cannot
drift because it observes the result instead of predicting it.

Three things that turned out to be forced rather than chosen:

- **A mirror, not a transaction rolled back on home.** `read_source`
  *writes* — it adopts theirs' `objects`/`object_edges` into the home
  store, which is what lets `Merkle::Diff` run in one store at all. A
  dry run against home itself could only be honest by wrapping that in
  `BEGIN…ROLLBACK`, and ATTACH/DETACH cannot happen inside a
  transaction. The mirror makes "does not write" structural rather than
  argued.
- **`VACUUM INTO`, never `File.copy`.** `wal_autocheckpoint=0` means
  home's WAL routinely holds committed pages the main file does not, so
  a byte copy would mirror a database missing exactly the recent work
  somebody is previewing against. Not `save_copy_to` either — that is
  the same statement plus a lean tail, and the tail is a markdown export
  of every note in the file.
- **`Pass#apply!` really runs on the mirror, and the `imports` row goes
  in with it.** Two reasons, one discovered by a failing spec:
  `merge_conflicts` holds a foreign key to `imports`, so a report that
  skipped the row would have crashed on precisely the drains it exists
  for; and `Pass#update` can queue a *cycle* conflict that planning
  alone never sees, because whether a move closes a loop depends on the
  parent chain as earlier updates in the same apply left it. Stopping
  after `plan` would undercount conflicts in the one case worth warning
  about.

The vocabulary is `NoteChange` (`created`/`deleted`/`moved`/`renamed`/
`retitled`) and `BlockChange` (`added`/`removed`/`merged`/`conflict`).
`moved` covers a re-parent and a re-order both; `retitled` covers the
rest of the title line — icon, format, extension, note-level rich spans.
A note that both moved and was renamed gets two rows. A `conflict` row
is not also a `merged` row: the engine leaves mine's text exactly where
it was, so nothing in `blocks` changed and the row exists to say a
question would be waiting.

`import_report_spec.cr` (10 examples; backend **562**) asserts the
report against the file rather than against `Import` — it recomputes the
change set from the database's own before/after rows in SQL, because a
report checked with its own machinery proves only that the machinery
agrees with itself. The last example reports, drains, and demands the
two sets are equal.

**Found on the way, filed as #192, not fixed here:**
`Merkle::Diff.differing_fields` reports `"extension"` (since
`burl-note-v3`, #169) and `Import::SCALAR_FIELDS` does not list it, so a
copy where only a note's extension changed raises
`unknown scalar field "extension"` out of `take_theirs` and the whole
drain rolls back. Reproduced against `b5af8d3`. The dry run inherits it
exactly, which is the sharing working as intended rather than a second
bug.

## #149 is finished, and what "finished" means here

All five pieces the ticket splits itself into are built, and so are the
**three surfaces** its Decided section names — the CLI, `burl-ui` and
MCP, sharing one engine. Three agents built the last of it in parallel
worktrees off `b5af8d3`, against an API contract fixed up front so they
could run at once: `Import.report`, `burl-backend`'s verbs, and
`burl_merge_report`.

**The dry run runs the drain.** `Import.report` does not re-derive the
tiers and report its opinion of them — it runs the real `Pass#apply!` on
a `VACUUM INTO` mirror of home and describes what happened. A second
differ would have agreed on the day it was written and drifted from the
first tier anybody edited, and a preview that disagrees with the drain
it previews is worse than no preview, because a person acts on it. Three
things were forced rather than chosen: the mirror (`read_source` writes
— adopting theirs' objects is what lets `Merkle::Diff` run in one
store), `VACUUM INTO` over `File.copy` (`wal_autocheckpoint=0` keeps
committed pages in the WAL, so a byte copy mirrors a database missing
the very work being previewed), and writing the `imports` row on the
mirror (`merge_conflicts` has a foreign key to it, so skipping it
crashed the dry run on exactly the drains it exists for).

**Two defects found by finishing, both fixed here.**

*A refusal was a write.* `read_source` adopted every object out of the
source before `prepare` asked whether the source was ours. A `.burl`
that is a published copy of **somebody else's** database clears the
cheap `is_copy` gate, so its notes landed in this store and were only
then refused for having no common root — measured, 4 objects to 7 with
the stranger's text among them. Nothing rooted them, so `gc!` would free
them, but collectable is not gone: until somebody compacted, another
database's text sat in the file and travelled with the next published
copy. The lineage check moved ahead of the adoption; 4 to 4 now. The
existing spec asserted only the refusal and passed throughout, which is
why it now counts objects and matches on the text — a delta says
something was written, the text says whose.

That one matters beyond hygiene: `burl_merge_report` hands this path a
client-chosen file, and ADR-0015 omits `burl_attachment_read` precisely
so burl's tools cannot compose into an arbitrary-file read. This refusal
is what keeps that tool from being an arbitrary-`.burl` read.

*#192, extension.* `Merkle::Diff.differing_fields` gained `"extension"`
with `burl-note-v3` and `SCALAR_FIELDS` never followed, though the
comment above it says they must track each other. One loud failure (a
drain crashing over one note's syntax highlighting) and one silent
(theirs' value dropped when both sides changed the note, with nothing
recording that a decision was skipped). Both branches added; the silent
one's regression test asserts a conflict is *queued*, because "no
conflict" is what the bug looked like.

**The fork-pin lifecycle, which ADR-0026 asked and left open.** Nothing
ever retired a `fork:<copy_id>` pin — every drain *advances* it, which
is what lets a copy be drained again — so ten copies over a year is ten
pinned trees the store can never free, with `garbage_bytes` reporting
none of it because reachable is the definition of not-garbage.
`forget_copy!` / `published_copies`, surfaced as `burl-backend copies`
and `forget`. A verb and not a retention policy: pruning pins by age
would silently destroy the ability to drain a copy that still exists,
and only the person knows whether the stick is still in the drawer. The
amendment in ADR-0026 carries the argument.

**Piece 4 was already done** and is now verified rather than assumed: a
`0444` source drains, home takes the content and the authoritative
consumed record, no `-wal`/`-shm` sidecars are stranded beside the copy,
and it reopens writable afterwards.

**610 backend examples**, `nix flake check` exit 0.

Deliberately *not* in this: attachments, which are #60's and which the
ticket's own correction narrows to exactly that; and a git merge driver,
which was floated in a comment but is a fourth surface the Decided
section never asked for. Both stay open as themselves rather than as
unfinished business here.
---

# Handoff — 2026-08-23 (v1.13.0: todo.txt becomes a format burl can write)

**`master` is v1.13.0 and pushed.** Thirteen tickets on top of v1.12.0,
run as agents in three dependency-ordered waves of parallel worktrees.

`nix flake check` green before the push: **seven checks, exit 0**, nix's
own exit code captured into a file rather than a pipe's.

**169 golden renders**, up from 146. Twenty-three added; of the frames
that existed at v1.12.0, the ones that moved were the todo.txt palette
(#173), the dangling link (#172), the File menu gaining a row (#151),
and the checkbox becoming its own measurable run (#176) — each named in
its own section below with the count and the reason.

**Minor, not major.** `user_version` stays 9: nothing here touches the
schema. What changed is that `Todotxt` moved between shards and four
modules moved into `raylib-widgets`, which would be breaking for an
outside consumer — burl is the only consumer of either. Ctrl-K stopped
opening Find, which is the sort of behaviour change the middle number is
for.

## todo.txt became a first-class format

Seven tickets, and the order they had to land in is the shape of the
feature: a lossless writer, then a reader that can address a task, then
three surfaces over it.

### #175 — `Todotxt` moves down a shard, keeps its dates, and can write

It lived in `ui/`, and `burl-mcp` and any cross-note reader live in
`backend/`. `ui/shard.yml` already depends on `burl-backend`, so it
moved with no new shard. **The reason is reach, not shape** — a reason
`docs/design/0004-bounded-contexts.md` did not have a name for, and its
survey's blind spot is now recorded: it measured "requires nothing" when
the question is "requires nothing *outside the destination*".

`TodoLine` gains `completion_date`, `creation_date`, `due` and a
`Layout`. Two decisions everything downstream inherits:

  * **The dates are `String?`, not `Time?`.** `2026-13-45` is a
    well-formed todo.txt date *token* and not a date, and files contain
    `due:tomorrow`. `Todotxt.parse_date` is the single place with an
    opinion.
  * **`due` is an index into `text`**, like `projects` and `contexts`.
    That makes "unknown `key:value` pairs survive verbatim" true *by
    construction*: `t:`, `rec:`, `pri:` and `id:` are never lifted out,
    so they can never be dropped.

`Layout` keys each whitespace run by **which token it followed**, not by
position — marking a task done inserts two tokens at the front, and a
positional list would smear every gap one slot left.

The round trip is asserted over 58 lines of mostly other people's
todo.txt, including the format README's own counter-examples (`(b)`,
`xylophone`, `X 2012-01-01`). Fuzzed out of band over 1M token
combinations and 500k random strings, zero mismatches — not committed,
because that is a search rather than a regression.

### The completion bug, and its mirror

**Found by driving `burl_task_complete` against a live database, not by
reading.** Completing `(A) Call Mom` produced `x (A) 2026-08-23 Call
Mom`. The format requires the completion date **directly after the
`x`**, so that is a line no other tool writes — a reader finds no date
there, takes `(A) 2026-08-23 Call Mom` as the task text, and loses the
date in silence.

`#to_line` was not wrong. `priority_after_dates` is false on an open
`(A) Call Mom` because the priority genuinely came first, and nothing
updated it when `done` flipped. **The error was treating a transition as
a field edit.**

Hence `#completed` / `#reopened`, which set marker, date and layout
together. Reordering inside `#to_line` would have fixed the transition
and broken the round trip on a file that genuinely contains the
malformed shape — there is an example asserting that file still comes
back byte-identical.

**Two things about how it hid, both worth keeping.** `.parse_line`
deliberately accepts a done line's priority in either position, so burl
read its own malformed output back perfectly and every round-trip
example passed: *the property that protects a tool from itself is silent
about interop.* And two `mcp_spec.cr` expectations had the wrong string
written into them — the specs asserted the bug. A spec here should
assert what a **stricter** reader sees, not that we can re-read our own
output.

#176 then found the exact mirror in the fix: `#reopened` cleared
`priority_after_dates` only when no creation date remained, so un-ticking
`x 2026-08-22 2026-08-01 (B) Deep clean` wrote a line that re-parses as
priority-less text beginning `(B)`. Same hiding place — `to_line` of the
reparse equals the string, so only an assertion about `priority` sees
it.

### #179 — a task knows which line of which note it is

`Burl::Tasks`, beside `Notes`. A `Task` is `{note_id, note_title, line,
todo}`, filterable by bare tag (no sigil, matched exactly — **a filter
UI can fold case, it cannot unfold it**).

**`line` indexes `Blocks.split(body)`** — every line, blanks counted —
not `Todotxt.parse`'s array, which drops them. Because `notes.body ==
blocks.map(&.text).join("\n")` (ADR-0016), that same number is the
*ordinal of the block* holding the task, so a block-level write path is
free. And `Blocks.split` over `String#lines` because `#lines` chomps a
`\r\n`, which would hand `parse_line` a line the file does not contain
and cost #175's round trip on a Windows-written file.

Filtering happens **after** the parse: `LIKE '%+Family%'` matches
`+FamilyDinner` and `LIKE '%@example%'` matches an email address.

**The blocks-instead-of-body optimisation is priced and declined**: of
11.8 ms over 8,000 tasks, the parse alone is 8.6, so the entire ceiling
is 3.2 ms — bought by coupling the reader to the block representation,
which breaks the day a block stops being a line.

### #176 — a checkbox is clickable in the reading view

The hit target is **the rectangle the `[ ]` run is drawn into, banded to
`ROW_HEIGHT`** — 16×22px at the default font, straight out of
`#place_structured`, so drawn and hit-tested are the same arithmetic by
identity. The whole line was rejected (it would swallow a click meant
for a `[[wikilink]]` in the task text, and the fixture has one) and so
was a fixed width (it parts company with the glyphs the moment
`font_size` moves, and `Settings` allows 10–20).

**`RaylibWidgets::Button` was examined and not used**, with the reason in
the code: its value is bounds-plus-state for a control an owner *lays
out*, and a checkbox here has no layout of its own — its rectangle is a
byproduct of word wrap, font metrics and scroll offset. Placing a
`Button` from `#place_structured`'s output puts a second copy of that
rectangle beside the drawing's, which is exactly the two-computations
bug that method exists to prevent. What it kept is the rule:
`StyledSpan#action` is a **`String` resolved in `#build_actions`**, not
a `Proc`.

Twelve goldens moved, and the reason is worth knowing rather than
blaming on drift: a done line draws its box and its words in the same
`Palette.muted`, so `#coalesce` used to merge `[x] ` into the sentence.
`action` joins the merge key, so it no longer can — and `#measure_text`
rounds to whole pixels, which is `#coalesce`'s own stated reason for
existing.

### #180 — a read-only task list, and a view per tag

`Mode::Tasks`, in the shape `Mode::Find` set rather than
`Mode::Settings`: it replaces the outline column's contents and floats
over nothing.

**The synthetic tree root lost on a checkable claim.** `TreeView(T)`
projects `parent_id`/`sort_key` over items with an id, so rename,
delete, indent, reorder, drag-to-reparent's drop targets, the context
menu, `#sync_body_to_selection!` and `EditController`'s undo would each
grow a guard whose whole content is "…unless it is the fake row" — the
must-not-be-a-`notes`-row constraint leaking out of the database into a
dozen call sites instead of being enforced in one.

The mode also **composes with read-only**: the body pane keeps drawing
beside the list, moving the highlight reveals the task's note, and Enter
puts the caret on that task's line. The aggregate is the way *to* where
#176 allows editing, not a second place that allows it.

**No named action per tag**, and that is forced rather than chosen:
`build_actions` holds zero-argument entries, and its `open-recent:n`
comment says a named-index action is affordable only for a set that is
"fixed, small, statically known". A tag vocabulary is none of those.

### #173 — the seventeenth slot, and why it is burl's not base24's

**The format is `base16 + burl00`.** base16's sixteen are unchanged, in
base16's order, still argued from `styling.md`; one slot is appended
after them, and a scheme that does not carry it gets it derived. Every
`.yaml` in `tinted-theming` is still a scheme burl reads whole.

**base24 lost on its own specification.** Read `styling.md` in
`tinted-theming/base24` before re-opening this: it is a table of ANSI
terminal indices and it *retracts* the sentences burl's mapping is
argued from — `base08` stops being "Markup Link Text" and becomes "1 —
Red", `base03` stops being "Comments, Invisibles" and becomes "8 —
Bright Black (Gray)". The eight it adds are two background shades plus
six *bright* ANSI variants, and base24's own semantic column gives all
six the description **"NA"**. burl adopted base16 because its slots
carry documented roles; base24 hands back hues, which is #163's
starting position with a version number on it. The bright six are also
the wrong direction for a light-only v1. And the ticket's premise did
not hold: `schemes/base24/` carries neither `solarized-light.yaml` nor
`one-light.yaml`, so two of the three shipped schemes had no rendition
to adopt and no licence chain to reuse, and `BURL` would have needed
eight invented values regardless.

**No licence work was needed and none was done.** No scheme was added,
removed or edited; `THIRD-PARTY-LICENSES.md` is untouched and still
correct. base24 would have required the whole chain again.

The six todotxt colours are six roles: `[ ]`→`marker`, `(A)`→`strong`,
words→`text`, a done line→`muted`, `+project`→`link`,
`@context`→**`qualifier`**, which reads `burl00`. The split between the
last two is the one #164 could not make: a `+project` names a thing you
could follow (a note could *be* `+kitchen-remodel`), a `@context` is a
condition on doing. base16 has a slot for the first and no word for the
second.

**`code_comment` is `muted`.** base03 is "Comments, **Invisibles**" and
a done task is that role, but a finished errand cannot honestly be
called a code comment — so the *role* was renamed rather than the new
reader borrowing a name that did not fit. No pixel of a fenced comment
moved.

**The default did not move, and that is checkable.** `Theme::BURL`
*carries* `burl00` (`DARKBLUE`, what a `@context` has always been)
rather than deriving it — derived it would be `MAROON`. No new pigment
entered burl's ten; `DARKBLUE` was already `base0E` and `base0F`, so
this is a third coincidence in exactly #163's shape, three slots and
one value, each free to move alone.

**Two colours moved under the default, on purpose**: `[ ]`/`[x]`
`DARKGRAY`→`DARKBLUE` and `+project` `DARKGREEN`→`BLUE`. Twelve
goldens moved for that — `todotxt-view`,
`format-switched-to-todotxt`, and the ten other frames that happen to
have "Second root note" selected (the five `attachment-*`,
`click-selects-second-root`, both `context-menu-*`, both
`rename-double-click*`). Verified pixel-by-pixel that the diff is the
box and the project token and nothing else. **No frame drawing prose,
markdown or a fenced block moved.**

**Six more goldens moved for geometry**, all `theme-editor-*`. The
editor had to show the new slot, and a third swatch row was impossible:
another row costs 22px and `THEME_PANEL_Y + THEME_PANEL_H` is already
274 against 280. So the panel did not grow and the swatches did — 33px
to 29px, nine per row where eight fit (9·29 + 8·2 = 277, inside 284).
The grid is two *uneven* rows now, and that is the format's shape: the
ramp's eight, then base16's eight accents with `burl00` as a ninth cell
carrying on past where base16 stops. `App.theme_swatch_other_row`
replaced `+8 % 16` for Up/Down, and one scenario was added
(`theme-editor-qualifier`, 151 now).

**`settings.json` stores seventeen hexes and still accepts sixteen.**
Not leniency: sixteen is what burl itself wrote until this ticket, so
rejecting it would discard every custom scheme on disk over a slot its
owner never saw. `Theme.derive` fills the missing one. Fifteen is still
nothing.

**Legibility is not a second mechanism**, which the ticket asked for
explicitly: `burl00` is in `SLOT_ROLES`, so it is in `#slot_contrast`
and `#illegible_slots`, and a `@context` nobody can read fails the same
assertion base16-gruvbox-light failed. `theme_spec.cr` asserts it.

The derivation is `base09`, not a dim of `base08`. base09's own words
include "**XML Attributes**", which is what a qualifier is, and base16
already pairs it with the tag slot `link` takes. A dim of `base08` was
tempting and wrong twice over: `link_dangling` (#172) is already
exactly that, and a derived value is the right shape only for a role
*defined as* a relationship to another one.

### #167, #169 — shipped in v1.11.0, see that entry

### #181 — burl-mcp lists tasks and completes one

`burl_task_list` and `burl_task_complete`. Completing goes through the
same `set_body` `burl_note_set_body` calls, so a task ticked by an
assistant and one ticked in the app are indistinguishable afterwards.
Already-done is a no-op with `changed:false`, so a model's retry does
not restamp a date set a week ago.

It declined `Tasks#of` for the write path, with the reason in a comment:
that method returns `[] of Task` both for a todotxt note with no tasks
*and* for a note that is not a task list, which is right for a renderer
and dangerous for a model reading "you are done" about a note whose
every line is work.

### The two that shared a file

`app_todotxt.cr` was the collision point three times, and the last one
had a decision in it. #180 extracted `#todo_spans` so the aggregate and
the body pane render a task identically; #176, branched earlier, added
an `action:` to the checkbox span in that same loop. Merging naively
would have made **the aggregate's boxes clickable**, silently undoing
#180's read-only decision. `#todo_spans` now takes an optional
`toggle_index` — the body pane passes one, the aggregate does not — so
read-only is a property of the caller rather than a second renderer,
which is the whole reason the method is shared.

### #178 — CONTEXT gets a TODO section, and it is the first per-line one

PRIORITY, DUE, PROJECT and CONTEXT in the right-hand column, in the slot
REFLOW and EXTENSION share. Unlike either of those it is about one
*line*.

**It drives the caret's line, and is drawn only in `EditBody` on a
todotxt note.** That is `app_reflow.cr`'s own argument for its own gate,
met rather than borrowed: a control whose subject is the caret is honest
exactly while the caret is visible. Outside `EditBody` the caret is
still *somewhere*, which is what makes showing the section there a trap
— it would name a task the user cannot see it is pointing at, and one
click rewrites that task's text.

Two different "no line"s, drawn differently on purpose: a note that is
not todotxt draws nothing at all, and a caret on a blank line draws all
four rows disabled reading `(none)` — because that is a state users walk
*through* every time they press Return.

**It built nothing on #176.** The reading view has no selection today;
`#structured_link_at` is its only hit test. `#todo_selected_row` is the
single seam a reading-view selection would arrive at — every other
method asks *it* which row. What it wants from a future #176 is one
thing: a public `Int32?` naming the buffer row of the last-clicked task,
**stable across frames**. A transient "which box did this click hit" is
not enough.

Because `due` is an index into `text`, setting one is a token rewrite:
`#with_priority` / `#with_due` / `#with_project` / `#with_context` over
one shared `Todotxt.rewrite_token`, matching on the `(?:\A|\s)`
word-start anchor every tag pattern already opens with — so `match[0]`
carries the *separator* and removal never leaves `Call Mom  @Phone`
behind.

**It found a writer bug in #175.** `"x 2026-08-10"` parses with an empty
`after_creation_date` (`LEADING_DATE`'s `\z` arm), so giving it a body
produced `"x 2026-08-10due:2026-09-01"`. The last gap is now forced to
one space when there is text to separate — provably a no-op on every
parsed line, and asserted over the corpus twice.

**Two bugs the scripted harness is structurally blind to**, both found
with xdotool:

  * **Z-order.** raygui draws in call order, so the three dropdowns had
    to be drawn in *reverse* row order; before that an open PRIORITY
    list had `+family` and `@phone` painted across its middle entries.
    `todo-context-dropdown-open` cannot see this — CONTEXT is the bottom
    row and overhangs nothing — so there is now a scenario at each end
    of the section.
  * **The tag cap could drop the line's own tag.** At 800x360 the limit
    computes to zero and PROJECT read `(none)` on a line that said
    `+family`. The current tag is now always in the list, which can
    exceed the cap by one: a transient overhanging popup beats a wrong
    readout that persists in the file.

Measured at 800x450: top 222, bottom 332, 98px spare, with the open
`@context` list the binding constraint — so `#todo_tag_limit` computes
how many tags fit rather than trusting a constant. **What gives: below
about 352px of window height the section is not drawn at all.** Watched
live, drawn at 800x360 and gone at 800x330.

Deliberately out of scope, documented rather than ticketed: the calendar
has no keyboard binding, because the body editor owns every arrow,
Delete and Backspace while the section is on screen and a second
claimant would be an invisible mode. Every movement verb exists as a
named action, so it is scriptable.

## The backlog four that rode along

  * **#152** — `file_browser.cr`, `context_memo.cr`, `body_memo.cr` and
    `body_selection.cr` move into `raylib-widgets`. Move-only: zero
    goldens. It found three things its own 2026-08-21 inventory missed,
    all of which fail the build rather than going quiet — a spec helper
    whose only caller was the moving spec, `body_frame_bench.cr` as an
    uncounted fourth `BodyMemo` call site, and `FileBrowser`'s
    `EXTENSION = ".burl"`, a genuinely burl-shaped constant left alone
    with the reasoning beside it.
  * **#172** — a dangling link follows the theme. `#desaturated` blends
    toward the colour's own relative luminance **in linear light**, and
    because base16's luminance weights sum to 1.0 the operation
    *provably cannot change legibility against anything*. That matters
    because #166 lets a person edit all sixteen slots: a hand-tuned dim
    would be right for three schemes and unknown for the rest. Two
    goldens.
  * **#174** — both panels declare the region they cross into at a
    narrow tree pane. Clamping was rejected on a measurement: the swatch
    grid is 278 and raygui's picker 266 against the 284 the panel has,
    so there is no 200px theme editor. The old constants' numbers
    survived; their argument did not — "340 is left of the divider's
    380" was every clause true and the conclusion false, because 380 is
    a default and 200 is the bound. Added a `region` rule to the
    harness, because the ink invariant reads only the region *union* and
    is satisfied equally by an honest declaration and a generous one.
  * **#150, #151** — Find answers to Ctrl/Cmd+F and has a File menu row.
    Ctrl-K is retired rather than aliased, on the ticket's own stated
    condition. No render scenario can catch a key binding, so the
    xdotool pass is the verification: eight cases, and the load-bearing
    one is a click 22px below the new row landing on `Settings`.

## What this release says about the harness

Three tickets found bugs that were green in every scenario, and the
pattern is now consistent enough to state: **`BURL_UI_SCRIPT` dispatches
straight into `build_actions` and never touches raylib's real input
pipeline**, so it is structurally blind to z-order, to held-button
behaviour, to keyboard bindings and to anything that depends on where a
pixel actually is. Four releases running, the xdotool pass against the
built binary has found something no scenario could.

Two process notes from this wave, both cheap to re-learn the hard way:
`xdotool click --delay N` does **not** hold the button (the delay is
between repeats), and an agent's `xdotool search --name burl` will
happily match *the user's own running burl* — pin the window by
`_NET_WM_PID` against the process you started.

And a merge-side lesson worth keeping: after resolving anything that
touches drawing, `update-render-golden` re-records all of them and
`git status` naming exactly the expected files **is** the check that
nothing else drifted. It refuses to record a golden for a frame that
fails its own rules, which caught a `.rules` file still asserting a date
the merge had changed.

# Handoff — 2026-08-23 (v1.12.0: colour gets names, and the schema decides)

**`master` is v1.12.0 and pushed.** Seven tickets on top of v1.11.0,
queued and run as agents in parallel worktrees over one sitting.

`nix flake check` green before the push: **seven checks, exit 0**,
nix's own exit code captured into a file rather than a pipe's, and the
render check's derivation built — which *is* the pixel assertion, since
`MAX_DIFF_PIXELS=0` fails the build on one differing pixel.

**146 golden renders at v1.12.0**, up from 133. Thirteen were added by
new scenarios, and of the original 133 exactly **seven moved — every
one of them a `settings-*` frame**. The panel gained a THEME row
(#164), and then that row moved from position 4 to 2 (#166, once
`"custom"` made a fourth entry and four items at row 4 opened past the
280px minimum-window budget).

**No frame that draws a note body moved anywhere in this release**, and
that is the assertion to check first if any of this needs re-deriving.
It is what says the default palette did not change: burl's own ten
colours became a scheme named for what they are and stayed selected.

> **After v1.12.0**, #173 moved eighteen of them — twelve drawing a
> task list and six drawing the theme editor — and added one, for 151.
> That is the *todotxt* palette changing, not burl's ten colours; see
> "the seventeenth slot" in the **v1.13.0** entry above, which is where
> that work shipped, for why each frame moved and for the check that the
> rest did not.

## The two that change how future work is written

### #162 — a migration step is guarded by the schema, not by a number

**No step in `Migrate.run` reads `version` any more.** The number
survives only as the forward-only `PRAGMA user_version` stamp at the
bottom. This generalises the single guard #160 landed, and it is now
**ADR-0025**.

The failure it closes was never hypothetical: `version < N && !probe`
short-circuits on the number, so a file another lineage stamped *above*
N arrives missing the thing and is skipped in silence. Four real files
on disk carry three different lineages' numbers.

Two steps could not be probed structurally, and they were resolved
differently on purpose:

- **v2** (wikilink id binding) changes no table, column or index. The
  exact answer is computed *inside* the step — `to_v2` returns false
  when no bindings are missing — and the guard beside it,
  `!table?(conn, "blocks")`, is a **precondition rather than a
  has-it-run claim**. v2 writes `UPDATE notes SET body`, and from v5
  that column is derived from `blocks.text`; running it on a blocks-era
  file would leave column and rows disagreeing and the binding destroyed
  by the next re-materialisation, silently. A blocks-era file with an
  unbound link is repaired by `Notes#bind_link_ids!` on save instead.
- **The v3 rehash** (#169, shipped in v1.11.0) reads the serialisation
  tag off the live tree, because that version *is* recorded — in the
  first field of every note object.

**`invalidate_live_tree` is the interlock nobody briefed.** Once steps
can run on files that already have a tree, a `blocks` reseed produces
fresh block stable_ids and ordinals — both hashed — leaving a tree that
#169's `live_tree_current?` still reads as current, because that guard
only asks which *serialisation* the live root is in. Deleting the
`'live'` row makes the same guard answer "no live root", which it
already defines as rebuild. `to_v3` also purges
`object_edges`/`note_hashes`/`merkle_roots` when `objects` itself was
missing, or `check_foreign_keys` refuses the whole migration.

The specs were proved by **running them against the pre-change
`migrate.cr`: 11 of 13 fail there.** The two that do not are explained
in the file rather than left to be noticed.

### #163 — the text palette becomes ten named roles

`ui/src/burl_ui/palette.cr`. `BACKGROUND`, `TEXT`, `HEADING`, `STRONG`,
`EMPHASIS`, `MARKER`, `LINK`, `CODE`, `CODE_KEYWORD`, `CODE_STRING`,
`CODE_COMMENT`. The `MD_*` constants are gone; `TOKEN_COLORS` keeps its
shape but every entry is now a `Palette::` *reference* rather than a
copied value, which is how #155's drift happened in the first place.

**The judgement the ticket existed for: both coincidental pairs are
coincidence.** `MARKER`/`CODE_KEYWORD` (both `DARKBLUE`) and
`STRONG`/`CODE_STRING` (both `MAROON`) get two names holding one value,
with a comment at each end. A list bullet and the word `def` share no
view, were never chosen against each other, and base16 has separate
roles for punctuation and keyword — so a theme mapping them apart is
expected, not a regression.

The scope line is **ink that forms a glyph in a note's own content**.
Sixteen other files still name a stock `Raylib::` colour and that is
deliberate; three borderline cases said why in place. `app_todotxt.cr`
was one of them: its six colours all collided with a `Palette` value
and none of the collisions was meant — recorded rather than renamed,
because calling `TODO_CONTEXT` "`MARKER`" because both are `DARKBLUE`
asserts exactly the relationship #163 exists to stop fabricating.
**#173 has since closed that one** (see below); the file names no
colour now.

## The rest

### #170 — `notes.format` gets one canonical list

`Burl::Note::FORMATS`. schema.sql's `CHECK` remains the **authority** —
it is SQL applied before any Crystal runs — and the constant is an
asserted mirror. The MCP `FORMATS` set *is* the constant; both JSON
tool-schema enums are now interpolated from it rather than hand-typed;
`CONTEXT_MENU_FORMATS` is computed as an *order* applied to the
canonical list, so a new format can be unordered but cannot be missing.

Four sites stay **snapshots, not duplicates**, each saying so at the
line: `migrate.cr`'s `#to_v1` and `#to_v9` CHECKs and two frozen
fixtures. Widening `#to_v1`'s would silently change what a v0 file
migrates into.

`backend/spec/formats_spec.cr` is the half that makes it stay true, and
it defends its own failure mode: it asserts the CHECK regex matched
**exactly one** constraint, since a regex matching nothing would make
every example pass vacuously, and it strips SQL comments first because
schema.sql's own prose about the constraint contains the words
`CHECK (format IN (...))`. The tool-schema example finds every
definition carrying a `format` property **by looking rather than by
name**, so a third tool added later with a hand-typed enum is caught.

It also found real drift: `notes_spec.cr` still listed four formats, so
`code` had never been exercised there since #160.

### #165 — a block comment can outlive the line it opened on

`tokenize_code` returns a `CodeResult` (tokens plus the `Delimiter`
still open). It is deliberately **not** a fourth field on `Result`:
`Result` describes the markdown *around* a fence, `CodeResult` the
language *in* one, and folding them makes each function carry fields it
cannot compute. `BodyTokens.for_lines` clears the open delimiter **at
each opening fence** — an unterminated `/*` must not bleed into the next
block, and there is no closing event to clear it on.

Five profiles became twelve, each named for the line `SHARED` gets
*wrong* rather than merely leaves plain: `#include <stdio.h>` grey from
column zero; `start, end := 0, len(s)` with `end` shouting in keyword
blue; `fn f<'a>(x: &'a str)` pairing two lifetimes into a nine-character
string; `#[derive(Debug)]` read as a comment. JSON, YAML, TOML and Ruby
were considered and **rejected in the code** with reasons.

`SHARED.blocks` is empty with a spec saying so: it is the one field a
fallback must not guess at, because every other field's failure is one
token and this one's is the rest of the block.

### #161 — the lexer learns CommonMark's other code block

The third instance of #157's shape, and the last. An indented
(four-space) block was `Palette::CODE` green while reading and
uncoloured prose while editing.

Option 2 — decide the unambiguous case, stay silent otherwise — with
one improvement on the ticket: "the previous line is blank" became
**"may not interrupt a paragraph"**, CommonMark's actual rule, already
threaded as `Result#paragraph` since #157. A heading, a thematic break
and a closing fence also end a paragraph, and four spaces after any of
them opens a block, so reading existing state got three cases free.

State went on **`Result`**, by #165's own test: an indented block is
markdown, decided by indentation and by what encloses the line — things
`#tokenize` sees and `#tokenize_code` cannot. *A language has no opinion
about whether four spaces open a block.*

**The new branch runs before `#fence?`,** which matters more than one
line's colour: `    ```crystal` at top level is a code block, and
letting `#fence?` see it would flip `in_code_block` on a fence that
never opened and colour the rest of the buffer.

`Container` is `None`/`Open`/`AfterBlank` — a one-field
over-approximation that can only ever *refuse*, never decide. It carries
no marker column, no content column and no nesting depth, so it cannot
say where a container's indent baseline is; that is what a block parser
is for, and the module's header still argues against becoming one.

**`    ---` became decidable** where the lexer can prove it — the case
#157 explicitly gave up on. Under a paragraph or inside a container it
is still left alone.


### #164 — base16 as the palette format, and the palette becomes runtime

`ui/src/burl_ui/theme.cr`. A `Theme` is sixteen `RGB` values plus id,
name, author, licence and licence source, with `#luminance` and
`#contrast` on `RGB` because a scheme can be unreadable and somebody has
to be able to say so.

**The mapping is a bijection, and that it fits exactly is luck.** base16
is a ramp (`base00`–`base07`) plus eight accents (`base08`–`base0F`).
Burl has the page, the body text, the comment grey — three the ramp
names directly — and eight others, which is exactly the number of
accents. Nothing spare, nothing doubled.

Two slots are genuinely contested and the tie-break is recorded where it
was made: base08 names *both* Markup Lists and Markup Link Text, base0B
names *both* Strings and Markup Code. Only two whole assignments are
consistent. The one taken puts **base16's least agreed-upon slot
(base0F) behind the least ink** — `marker` draws sparse punctuation,
while `code` since #160 can be an entire note. `emphasis` could not have
base0E, base16's named italic slot, because that is also its keyword
slot and burl needs the two apart; keywords kept it.

`Theme::BURL` puts #163's two coincidences in **separate slots**, which
is the payoff for #163 having refused to collapse them: a scheme moves
one without the other, and `theme_spec.cr` asserts both the shared value
under `BURL` and the split under Solarized.

**The palette had to stop being constants.** `App::BACKGROUND` could not
survive as an alias — no alias to a constant stays right under a theme.
`TOKEN_COLORS` became `Palette.token_colors`, rebuilt inside
`Palette.current=`, which makes that the single mutation site *by
construction rather than by discipline*. `StructuredKey` names the theme
id, or a themed body keeps stale memoised colours.

`Theme` holds `Theme::RGB` rather than `Raylib::Color`, which is what
lets `theme_spec.cr` run in `burl-ui-spec` (it vendors no raylib-cr)
instead of relying on goldens alone — and it is the shape #145 needs to
carry a theme through `burl-mcp`.

**Licences were checked against each scheme's own repository.**
Solarized Light and One Light ship, both MIT, both licence files read
and SPDX-confirmed, attribution carried in
`THIRD-PARTY-LICENSES.md`. **Gruvbox Light was rejected** and the
rejection recorded: `morhetz/gruvbox` has no LICENSE file at all — the
licence API 404s and the only claim is a `package.json` string — and
independently its `base03` on `base00` is **1.9:1**, which is where
`code_comment` maps.

Seven settings goldens moved because the panel gained a THEME row, at
row **4** rather than appended: at row 6 the open dropdown reaches
y=314, against 280px above the footer at the minimum window size. **No
frame that draws a note body moved**, which is the constraint the ticket
set — burl's own ten colours became a scheme named for what they are and
stayed the default.

### #166 — a theme is editable, and `Mode::ThemeEditor` is where

`ui/src/burl_ui/app_theme_editor.cr`, a panel in the **tree** pane at
the settings panel's own geometry. A Settings *section* was measured and
rejected rather than assumed: #164 argued about six pixels to fit one
dropdown into that panel, and the editor is 250px on its own. The shape
that would have fitted — one slot at a time, no grid — is the one shape
it cannot be, because a palette is judged as a set. It sits in the tree
pane specifically so the note keeps drawing beside it: **that note is
the live preview**, so the editor's only obligations are to not cover it
and to recolour immediately.

The `Mode::SpellMenu` wiring took the **`Settings` shape rather than the
`SpellMenu` one** — opened from the settings panel with the keyboard in
the tree, so `#editing_body?` correctly gets no arm and the footer chip
correctly falls to `nav`. Both are stated in place, or they read as
omissions.

`Raygui.color_picker` fits at 800x450 (240px square plus raygui's own
8px padding and 16px hue bar, read out of `GuiLoadStyleDefault` rather
than guessed), plus a **hand-drawn hex field** — the call
`draw_find_field` and `draw_rename_field` already made twice, because
raygui's text box reads the keyboard inside its own draw call and
`BURL_UI_SCRIPT` can never reach it. Typing routes through
`App#type_char`, so `type:#1d2021` is a scenario step. Swatches are
burl's own hit test dispatching `theme-slot:N`; every action resolves a
name in `build_actions`, which is ADR-0018's bar.

**Contrast has two thresholds, and the lower one is #164's.** 4.5:1 is
WCAG SC 1.4.3. The floor is 2.0 because #164 already drew that line —
it rejected gruvbox-light at 1.9:1 and shipped One Light at 2.5:1. A
first attempt at 3.0 failed two shipped schemes in the spec, which is a
warning that cries at what burl itself distributes. The verdict is drawn
in a fixed `MAROON` so it stays readable inside the scheme it is warning
about.

An edited theme is sixteen hex strings plus a `custom_theme_parent` id
in `settings.json`. Hex because base16 is published as hex and because
**#145 can carry sixteen strings into the `.burl` unchanged** rather
than reinterpret a representation. `Theme.derive` keeps licence and
author verbatim and puts the derivation in the *name* — a fork of
Solarized Light is still Ethan Schoonover's under MIT.

**Two bugs that only a real mouse and a real keyboard could find**, both
green in all 146 scenarios beforehand:

- **The press that opened the editor was driving the panel underneath
  it.** "Edit theme…" sits at y=252 and the picker occupies y=186–262;
  raygui responds to a *held* button, so opening the editor dragged
  `base00` to `#211a1a` and wrote it to disk — the app went dark on the
  frame you asked to look at the colours. Fixed with a held-button check
  plus `Raygui.lock`, not a frame count.
- **The hex field was dead under a real keyboard.** Every text mode
  drains `GetCharPressed` itself and `update_theme_editor` did not, so
  the field worked from scripted `type:` (which calls `type_char`
  directly) and from nothing else — the exact inverse of the failure
  `Raygui.text_box` would have had.

That is the third release running in which the xdotool pass against the
built binary found something no scenario could. `BURL_UI_SCRIPT`
dispatches straight into `build_actions`; it is structurally blind here.

**`Palette.current.id` could no longer be the memo key.** An edited
scheme keeps its id while all sixteen colours change, so `StructuredKey`
would have said "same theme" and handed back stale `StyledLine`s — the
failure `BodyMemo`'s header names, through the door #164 thought it had
shut. It is `Palette.generation` now, one writer by construction.

The THEME row moved from 4 to **2**: `"custom"` is a fourth
`THEME_OPTIONS` entry and four items at row 4 open to y=286 against the
280px minimum-window budget. That is what moved the eight settings
goldens.

## Filed by this work, and open

- **#171** — dark themes. The blocker is not `base00`: it is sixteen
  files of chrome plus raygui's global style, and `BACKGROUND` being
  what `rules.cr` checks "no ink outside a declared region" against.
- **#172** — `LINK_DANGLING` does not follow `link` under a theme,
  despite its own comment saying it must. **Closed in v1.13.0.**
- **#173** — **closed in v1.13.0, and it is a format change.** See "the
  seventeenth slot" in that entry, above.

*(This list records what was open at v1.12.0. #172, #173 and #174 all
closed in v1.13.0; #171 and #149 are still open.)*

## Still open, unchanged

- **#149** reintegration, and it is the deadline on v1.11.0's downgrade
  hazard: once a second device holds hashes, a serialisation bump stops
  being a local rehash.
# Handoff — 2026-08-23 (v1.11.0: the hash learns what language a note is in)

**`master` is v1.11.0 and pushed** — two tickets on top of v1.10.0,
neither of them user-visible, both of them things a later ticket would
have had to pay for at a much worse exchange rate.

`nix flake check` green before the push: **seven checks, exit 0**,
captured into a file and read before anything piped it, and the render
check's own log read rather than inferred — **133 scenarios, 133
goldens, 0 pixel differences**.

**Minor, not patch, and the schema number is not why.** `user_version`
stays at **9**: nothing here adds a table, a column or an index. What
changed is the *serialisation* — `Merkle::NOTE_TAG` went
`burl-note-v2` → `burl-note-v3` — and that carries the same asymmetry
the middle number exists for. A 1.10 file opens here and is rehashed on
first open; a 1.11 file opened by a 1.10 binary is read as v2, and the
two disagree about what a note hashes to **without either of them
saying so**.

That is the sharpest downgrade hazard any release has carried, and it
is harmless today for exactly one reason: **nothing syncs yet.** No peer
holds a hash anybody has to agree with, so the disagreement has no way
to become a wrong merge. Ticket #149 (reintegration) is the point after
which this stops being free, which is why #169 was pulled in front of it
rather than folded into it.

## #169 — `extension` joins the content hash

#160 added `notes.extension` and deliberately left it outside
`Merkle.serialize_note`, so two peers holding the same body as Crystal
and as SQL hashed **identically**. It is now hashed, immediately after
`format`, and the position is the argument: `format` says how the body
is meant to be read, `extension` refines exactly that for a `code` note,
and hashing one without the other asserts that markdown-vs-todotxt
changes what a note is while Crystal-vs-SQL does not.

**A second bug fell out of the same reasoning, and it was worse than the
first.** `MerkleDiff.differing_fields` did not know about `extension`
either, and `#record` drops a change whose field list comes back empty.
A field inside the hash but outside that list is the one combination
that makes the tree right and the merge wrong: the roots disagree, the
walk descends to precisely the right note, and the change is dropped —
two peers reported as *agreeing* about a note they do not agree about.

### The guard reads the tag, not a number

A rehash is the one migration step with nothing structural to probe for,
so the shape #160 established — probe, never a version number — had no
obvious instance here. It turned out the premise was wrong. **The
serialisation version is already recorded durably**, in the first field
inside every note object, put there so a format change is a different
hash rather than a silent reinterpretation. So the step reads the tag
off a note the **live root reaches** and compares the netstring prefix.
One indexed three-way join, **11.6 µs** on a 9.7 MB / 408-note store.

Three things that shape is deliberately not:

- **Not `version < 10`.** It would inherit #160's exact failure, and the
  symptom would be worse — a missing column fails loudly the first time
  something writes it; wrong hashes fail silently and only once a second
  device exists to disagree.
- **Not "recompute one note and compare".** A genuine probe, but it
  answers the wrong question: a hash disagreeing with the rows means
  *either* an old serialisation *or* a write path that forgot to hash,
  and the second is a bug `Merkle#consistent?` exists to name. Quietly
  rehashing over it on every open would hide it.
- **Not reachability-free.** A rehash does not delete old objects; they
  wait for `gc!`. "A v2 object exists in the store" is true forever after
  the first bump and would rehash on every open.

"Cannot tell" resolves to *rehash*: an unnecessary rebuild costs one
idempotent pass, a skipped one leaves wrong hashes nothing will notice.
The single genuine no-op — a file with no notes — is checked explicitly,
or a brand-new empty `.burl` reports itself migrated and saves on every
open.

### The tree is now built exactly once, at the end of `.run`

Unplanned, found by a crash rather than reasoned about, and the most
useful thing in the release. `to_v5` ended with an unconditional
`Merkle.new(conn).rebuild!`, which was fine while the serialisation
covered only columns that existed by step 5. `burl-note-v3` hashes
`notes.extension`, and that column arrives in **step 9** — so step 5
failed with `no such column: extension` on every 0.x file.

The fix is not to move the column earlier. `to_v3`'s comment already
had the rule: **a migration step is a historical artifact and `Merkle`
is not.** There is one `Merkle` in the binary, it speaks today's schema
and today's serialisation, so a numbered step calling it is asking for
whatever `Merkle` happens to be rather than for its own version. The
tree is therefore built once, last, after every step that can touch a
row or a column it hashes — and **the next field to join the hash cannot
break a numbered step, because no numbered step hashes any more.** It
also removed a redundant rebuild: v3 and v5 both used to do it.

Rehash cost, one-time, inside the migration's own transaction: **55.4 ms**
for 408 notes / 9,792 blocks / 10,201 objects.

## #167 — `app.cr`'s two hottest merge regions become files of their own

`app.cr` 3,363 → **2,446** lines. `#build_actions` moved to
`app_actions.cr` (654) and `#run_script` / `#run_script_step` to
`app_script.cr` (335). Those two blocks are where nearly every ticket
this month collided.

Move-only, so the acceptance test is unusually sharp and it passed:
five files changed, all under `ui/src/`, **zero goldens and zero
`.rules` touched**. Crystal reopens `class App` across ~20 files and
private methods are per-*type*, so this is file organisation, not
encapsulation — nothing became reachable that was not reachable before.

**It declined to split `app_body.cr`, and the reason is worth keeping.**
A third cluster — `#prefix_width`, `#segment_bold_ranges`,
`#token_runs`, `#body_line_tokens`, `#visual_column_for_pixel`,
`#body_misspellings` — is called from *both* the drawing side and
hit-testing, so assigning it a side is a judgement call, and "zero
pixels differ" cannot check whether the judgement was right. That is
recorded in `app_body.cr`'s own header rather than here, and
deliberately **not** filed as a ticket: an open ticket would claim work
is pending when the decision was to leave it.

One consequence for whatever comes next: the colour sites in
`build_actions` moved with it, so **#163's palette rename touches
`app_actions.cr`, not `app.cr`**.

## Still open, and still right

- **#162 (a probe on every migrate step).** #169 narrowed nothing here.
  A file with `objects` missing but `user_version >= 3` still reaches
  the end with no object store at all, because step 3's
  `version < 3 && !table?` short-circuits on the number. #169's guard
  returns "nothing to do" there rather than crashing, but the file is
  already broken by the time it is asked.

# Handoff — 2026-08-23 (v1.10.0: a note that is a source file)

**`master` is v1.10.0 and pushed** — #160's deferred half merged onto
v1.9.0, plus the version bump.

**#168 rode along**, and it is the change you will feel every day:
each derivation's `src` was narrowed to what it actually reads, so
editing a golden or a `.rules` file no longer rebuilds the binary.
`nix build .#burl-ui` after a `.rules` edit went **42.5 s to 1.3 s**.
The larger half was not even in the ticket: `vendorShards` interpolated
`${../backend}` and `${../raylib-widgets}` whole, so editing
`backend/spec/` relinked `burl-ui` too.

**Minor, not major, even though it carries a schema migration**, and
there is precedent rather than a judgement call: `user_version` 4 and 5
shipped in v1.1.0 and 6 in v1.3.1-rc1-perf. The asymmetry the middle
number is for — a 1.9 file opens here, a 1.10 file may not open
correctly in 1.9 — is exactly this shape.

**Downgrading is not supported, and this is the first release where it
is actively wrong.** Files are stamped `user_version = 9`. An older burl
opening one runs *none* of its steps (they all guard `version < N`, and
9 exceeds every one), then reads a `notes` table carrying an `extension`
column it has never heard of, possibly with rows whose `format` is
`'code'` and whose renderer it has no branch for.

`nix flake check` green before the push: **seven checks, exit 0**, captured into a
file and read before anything piped it, and the render check's own log
read rather than inferred — **133 scenarios, 133 goldens, 0 pixel
differences**.

## What landed

`code` is `notes.format`'s fifth value, `notes.extension` is the column
that says which language a code note is in, and the CONTEXT column has
an EXTENSION control that sets it. A code note is a note whose entire
body is one fenced block — which is the framing that made this small,
because it means no new rendering path, only the existing one told which
language it is in without a fence line to read it off.

## The schema number stopped being the guard

**Read this before the section below it, which it supersedes in one
specific way.** The plan of record was

    if version < 9 && !column?(conn, "notes", "extension")

and writing the spec for the case that plan exists for is what showed it
does not do what its own comment claims. The `&&` short-circuits on the
number: a file some later lineage stamped to 12 reaches the step with no
`extension` column and is **skipped in silence**. The example failed
with `table notes has no column named extension` — the step never ran.

The `version < N && !probe` shape both precedents use only *narrows*. It
stops a step running on a file whose schema already has the thing under
a version that says otherwise — a `SqlExport` restore, which carries the
current schema and no `user_version`. It does nothing for the opposite
disagreement, and the opposite disagreement is the whole subject.

Taking 9 clears 7 and 8 by the luck of being above them. It does not
clear the 10 a branch cut from here will take, and there is no reason to
believe that branch will not exist — two already do.

So step 9's guard is the probe and nothing else:

    if !column?(conn, "notes", "extension")

One `pragma_table_info` per open, and the ordering question is gone.
`migrate_spec.cr` asserts both directions — at 8, which is what
history-153 really stamps, and at 12, which the number alone would skip
— plus that the version is not dragged backwards, that the step is
idempotent, and that the rebuild keeps every `updated_at`, row, cascade,
hash and FTS entry. **#162 (a probe on every step) is still open and
still worth doing**; this is one guard, not that refactor. *(It landed
in v1.12.0 as ADR-0025 — this line records what was true at v1.10.0.)*

`fixtures/notes_pre_extension.sql` winds a migrated file back to
master's `notes` so there is such a file to point at, and one example
asserts the fixture is genuinely missing the column — without it the
other two could pass against a fixture that already had it, which is
how a migration spec rots into proving nothing.

## Things worth not rediscovering

**Every golden moved, and the reason is the footer.** Step 9 rebuilds
`notes`, the seeded `.burl` grows 210.1 → 214.1 KB, and the footer
prints that string in *every* frame — so 124 goldens changed for a
schema change, plus 4 new ones. Seven `.rules` files pin the number and
have to be updated **before** re-recording, or `update-render-golden`
refuses to record those seven and records the other 126, leaving the
suite half-moved. That is also why all four new scenarios reach `code`
through `set-format-code` at runtime rather than through a seeded sixth
note: a seed change would have moved every golden *again*.

**Crystal will not resolve a class's own constants inside a block in an
instance-variable initializer.** `EXTENSION_BTN_W` in there is
`undefined constant`, and so is a bare `App`. Hoisting the block into an
ordinary class method (`App.extension_buttons`) fixes it. Separately, an
early `return lines.map { ... }` out of a method still being inferred
comes back as **"can't infer block return type"** — an error naming
neither the method nor the type involved; building an explicitly typed
`Array(Array(Token))` removes the question.

**The xdotool pass earned its place for the third release running**, and
this time by confirming rather than by finding. A real press on an
EXTENSION button *while editing* keeps the caret, the mode and the
unsaved text — because `#in_extension_controls?` is asked in
`#update_edit_body`'s click-away arm before `flush_body!`. That is
exactly #158's showstopper shape, and no scenario can see it: a scripted
`click:x:y` calls `#handle_click` directly with the mode still
`EditBody`. Also worth knowing: `pgrep -f burl-ui` on this host matches
the user's *real* burl holding their real notes — check `ps -o lstart`
before killing anything.

## The interface decision, made and not hedged

The EXTENSION section is **not** gated on `editing_body?`. #158's REFLOW
section one slot up is, because its two verbs act on a selection or a
caret that does not exist outside `Mode::EditBody`. An extension is a
property of the note, the note is named by the tree selection, and that
is visible in every mode — so this section behaves like BACKLINKS, LINKS
OUT and ATTACHMENTS instead. `code-extension-controls` photographs it in
`Mode::Tree` with no `edit-body` anywhere in its script, so the decision
is a test rather than a paragraph.

The two share a slot at the bottom of the column and can never collide:
one wants a markdown note, the other a code note.

## Performance

A code note is the all-fence worst case by definition, so the question
was whether it is a *new* worst case. It is not. 60 KB of Crystal:
**0.993 ms per cache miss, 6.0% of a 60fps frame, 3011 lines** — against
1.105 ms for the same content inside a fence, on the same host. 0.330 µs
per line against 0.367, the difference being the markdown pass and the
fence state machine a code note does not run. #157's figure stays the
ceiling.

`#34`'s tokens memo is now keyed on `{format, extension}` rather than on
`Nil` — a widening, not a weakening: the tokens depend on the profile as
well as on the characters, and with the old key the memo would have
served the previous language's colouring forever on text it still
considered unchanged.

## Open, and new

  * **#169** (filed by this work; **closed in v1.11.0** — this bullet
    records what was open then, not what is open now) — `notes.extension`
    is outside `Merkle.serialize_note`, so two peers holding the same note with
    different extensions hash identically. Not reachable as a bug yet
    (nothing syncs), and fixing it is a `burl-note-v2` → v3 bump plus a
    whole-file rehash. #149 is where "the same note" gets defined and is
    where this belongs.
  * **#161**, **#162** — unchanged, see below.
  * `extension` is deliberately **not** cleared when a note leaves
    `code`, for the reason `rich_spans` is not cleared when a note leaves
    `richtext`: the switch has to be reversible. An extension on a
    markdown note is inert, not wrong.
  * The MCP surface gained `extension` on `burl_note_create` and
    `burl_note_set_format` rather than a tool of its own — deliberately
    out of scope for a sixth note-mutating tool, and therefore *not*
    ticketed. Presence, not truthiness: an omitted key leaves the
    extension alone and an explicit `null` clears it, because `#arg_s?`
    folds both into one `nil` and here they have to differ.

---

# Handoff — 2026-08-22 (v1.9.0: the two views finally agree, and source reflows)

**Historical entry — the section above is #160's second half, on a
branch. This described v1.9.0 and is still accurate for `master`.**

**`master` is v1.9.0 and pushed** — four merges on v1.8.0, plus the
version bump. `nix flake check` green before the push: **seven checks,
exit 0**, captured into a file and read before anything piped it, and
the render check's own log read rather than inferred — **129 scenarios,
129 goldens, 0 pixel differences**.

    Merge #159 and #158: a button widget, and markdown source reflow
    Merge #160 (part): a fenced block's tag picks the highlighting rules
    Merge #157: both markdown constructs outside #155's table now read the same in both views

**#157, #158 and #159 are closed. #160 is deliberately still open** for
its schema half — see the schema section below, which is the most
important thing in this handoff.

## What landed

**#157** finished what v1.8.0's #155 started. The editing view now runs
`tokenize_code` inside fences, and thematic breaks are `:marker` in both
views. The language-less-fence question answered itself: `app_markdown.cr`
already refuses to consult a fence's info string, so matching it was the
only way to stop the two views drifting again — asserted by a spec, not
a comment.

**#160 (part)** then overturned exactly that, on purpose: five language
profiles (Crystal, Nix, SQL, shell, Python) in `raylib-widgets`, with an
unknown or absent tag degrading to **byte-for-byte the old rules**. That
degradation is asserted by comparing a `"wombat"` tag against the
no-argument call, so "it still works like before" is a test rather than a
claim.

**#159** gave `raylib-widgets` a button — it had seven widgets and none —
and ported richtext's four toolbar buttons onto it in the same change.
All 8 richtext goldens report 0 pixels differing, which is the real proof
a port changed nothing.

**#158** added `Reflow`: unwrap a hard-wrapped paragraph, or fill it to N
columns, driven from a REFLOW section in the CONTEXT pane.

## The schema numbers are already contended, on files in daily use

This is the thing to read before touching a migration. Measured on disk,
not reasoned about:

| database | `user_version` | `shaders` table |
|---|---|---|
| `~/Documents/untitled.burl` (live personal notes) | **7** | yes |
| `~/repos/burl/burl.burl` (live dev notes) | **7** | yes |
| `burl-history/playground.burl` | **8** | no |
| `burl-history/playground-travel.burl` | **8** | no |

`master`'s schema is still 6. The shader lineage's `to_v7` stamped 7 into
both live databases; `history-153`'s `merkle_roots.kind` step stamped 8
into the playground files. **Neither branch is pushed and it makes no
difference** — the numbers are in the files.

`Migrate.run` guards most steps on `version < N` alone, so a file stamped
8 by one lineage silently skips a `version < 7` step arriving later from
another. Nothing errors; the column or table simply never appears, and
the probe that would have caught it usually lives *inside* the step,
behind the guard that skipped it.

**The fix already exists in the tree, twice, arrived at independently:**

    if version < 3 && !table?(conn, "objects")                 # master
    if version < 8 && !column?(conn, "merkle_roots", "kind")   # history-153

A probe-guarded step is idempotent and order-independent. **#162** is
filed to give every step one. Until then, any new migration should probe,
and #160's schema half should be
`if version < 9 && !column?(conn, "notes", "extension")` carrying both
the widened `CHECK (format IN (...))` and the column.

## Open

  * **#160** — `code` as a fifth format, the `extension` column, and the
    CONTEXT control for it. The highlighting core is in; the schema half
    is not. Needs #162's thinking, or at least a probe-guarded step.
  * **#161** — an indented (4-space) code block is `MD_CODE` while
    reading and plain prose while editing. Same drift one construct
    over: the reading view branches on `Markdown.code_block?` (both
    kinds) and the lexer only knows fences. It also constrains #157's
    work — `    ---` is left alone precisely because the lexer cannot
    prove it is not inside such a block.
  * **#162** — every migrate step should guard on a probe.
  * The shader work stays on its own branch (`adr-0023-shaders-local` at
    `~/repos/burl-shaders`, unpushed) — a decision, not a backlog item.

## One interface decision that is still open to change

The REFLOW section is gated on `editing_body?` as well as
`format == "markdown"`. That is **narrower than the request**, which said
"in the context for markdown", and the implementer flagged it rather than
doing it quietly: both verbs act on the selection or the caret, neither
of which is visible outside `Mode::EditBody`, so a button acting on a
caret you cannot see reflows whichever paragraph you last left it in. It
also cut golden churn from roughly every markdown scenario to 30.
Widening it is easy and moves goldens.

`Settings#fill_columns` (default 72, clamped 20–200) is its own key and
deliberately does **not** seed from `wrap_at`. Seeding it would make
choosing "80 columns" in Settings change what a later Apply writes to
disk — a data change wearing a display preference's clothes, which is the
rule #158 exists to keep.

## Two things the scripted harness cannot see, both found by real input

**A press in the CONTEXT column while editing** ran `flush_body!` and set
`@mode = Mode::Tree` *before* routing, so a real click landed on a
section that no longer existed. A scripted `click:x:y` calls
`#handle_click` directly with the mode still `EditBody`, so no scenario
could ever have caught it. This is the second release in a row where the
xdotool pass found the showstopper.

**`Burl::WikiLinks`' scan is per-line** — `.extract` breaks at `\n`. A
fill that splits `[[Text::id]]` severs the link and every symptom is
silent. `Reflow.protected_ranges` takes wikilink bounds from
`WikiLinks.extract` itself rather than a second bracket scanner, and the
spec fills a bound link at **every width from 4 to 60**, because one
width passing is luck.

## Driving the real binary with xdotool

xdotool's events are **faster than raylib's per-frame poll** and get
missed entirely: hold them (`mousedown; sleep 0.3; mouseup`), modifiers
included. A `ctrl+Return` that loses its modifier that way **inserts a
newline**, because `#update_edit_body`'s Enter branch is gated on
`!@accel_down.call` — a real-input artefact that looks exactly like a
burl bug.

Bare Xvfb has no window manager, so `xdotool windowactivate` fails and
keyboard input silently goes nowhere; use `windowfocus --sync`. And
`xdotool search --pid` can match a *different* running `burl-ui` — there
are usually several on `:0`, one holding the user's real notes. Use a
private Xvfb, and kill what you start.

## Nix's source filter only sees tracked files

`git add` new `.cr` files and new goldens **before** running
`nix flake check`. An untracked golden fails as
`no golden at /nix/store/...`, which reads like a recording failure
rather than a staging one.

# Handoff — 2026-08-22 (v1.8.0: three UI tickets land together)

**Historical entry — master is v1.9.0 now.** What follows described
v1.8.0 and was accurate for it; the section above supersedes it.

**`master` is `82a4ee9` (v1.8.0) and pushed** — the three merges below,
plus the version bump on top of them. `nix flake check` green at 1.8.0
before the push, and again on the merged tree before the bump: **seven
checks, exit 0**, captured into a file and read before anything piped
it. The render check compared **124 scenarios, 124 goldens, 0 pixel
differences** — confirmed by reading its build log rather than inferred
from the check's exit code.

**#154, #155 and #156 are all `RESOLVED IMPLEMENTED`** — verified with
`hut todo ticket show` after the push, not assumed from the trailers
being well-formed. Worth recording that this worked: the trailers live
in the *branch* commits and the merges were `--no-ff`, so pushing
`master` carried both and the integration resolved every one.

## What this release is

Three tickets, implemented in parallel worktrees off `ecdee9f` and
merged with `--no-ff` so each lands as its own merge:

    46d8e13  Merge #156: an http URL in a note body opens, through #94's platform seam
    604a3e0  Merge #155: the editing view stops repainting the note in a second palette
    707e497  Merge #154: copy a note's reference from the tree's right-click menu

**#154** — `Copy reference` in the tree's right-click menu writes the
note's database path, `id`, `stable_id` and title to the clipboard, for
pasting into a chat with an assistant holding burl MCP tools. Both
identifiers on purpose: `id` is what every `burl_*` tool takes today,
`stable_id` is what still means this note after a reintegration.

**#155** — the editing view now reads the *reading* view's palette by
reference instead of keeping a second copy of it. Split `:emphasis` into
`:strong`/`:emphasis` and added `:marker` in `raylib-widgets`, which
turned up a real off-by-two on the way: `__bold__` was returning the
inner underscores, because the single-`_` rule matched first.

**#156** — an `http`/`https` URL in a body opens, on the `Platform` seam
from #94. See the section below, which the implementer wrote.

### Three things worth not rediscovering

**The `app_body.cr` merge composed rather than conflicted, and the
resolution matters.** #155 replaced every `measure_text(wl.text[0, n])`
with `#prefix_width`, because DejaVu Sans Bold is 6–8% wider than the
regular face and the caret, the selection band and each run's origin all
have to agree. #156 independently narrowed the same lines with
`ref.is_a?(Burl::WikiLinks::Ref)` and `link_manifest_target(ref)`. Both
sides are needed; taking either alone silently breaks the other.

**The three branches disagreed about the golden count** (113 / 114 /
121), each measured against a different base. The merged tree is
**124 scenarios / 124 goldens / no duplicate names**, counted from
`scenarios.tsv` and the golden directory rather than taken from any
branch's `CLAUDE.md` edit.

**The stale-golden risk did not materialise, and that was checked.**
#156's nine URL goldens were recorded before #155's palette change, so
any of them drawing a heading, strong text, a marker or a fenced block
in the *editing* view would have gone stale. None do — all nine report
0 pixels differing. Worth knowing that the two features are only
independent because #156's fixtures happen to be prose plus a URL; a
future URL fixture with a heading in it is not free.

## Still open

The shader work is **not** here and still on `adr-0023-shaders-local` at
`~/repos/burl-shaders`, unpushed. It now has three more merges to
reconcile against.

**#157** (filed off #155): a fenced block's *contents* are keyword
-highlighted only in the reading view, and `---` is `MD_MARKER` only
there. `TOKEN_COLORS`' comment currently claims that drift is
impossible, which is false.

**The body context menu never landed** (#156's remaining half).
Right-click in the body is `#open_spell_menu_at`, which returns unless
`Mode::EditBody`, so a read-only right-click still does nothing. It
needs a third `PopupMenu` owner and a new `Mode`. "Copy link" is the
only way to reach the address behind a `[docs](https://…)`, which the
view never shows — deliberately not ticketed, because nobody has decided
to build it.

**Archiving notes** is an idea note in `burl.burl` (*Archived notes: a
read-only section*), deliberately not a ticket. Two things are unsettled:
whether "a section" is a place in the tree or a flag on the note, and
what enforces "not editable" — a check living in `App` is not read-only,
because `burl-mcp` writes through `Burl::Notes` directly and sails past
it. ADR-0015's reach-vs-authorship amendment is the precedent.

## Driving the real binary with xdotool

Three false "the click does nothing" diagnoses were paid for during
#156. **xdotool's events are faster than raylib's per-frame poll** and
get missed entirely: hold them (`mousedown; sleep 0.3; mouseup`), and
the same for modifiers. A `ctrl+Return` that loses its modifier to that
poll **inserts a newline**, because `#update_edit_body`'s Enter branch
is gated on `!@accel_down.call` — a real-input artefact that looks
exactly like a burl bug.

Bare Xvfb has no window manager, so `xdotool windowactivate` fails and
keyboard input silently goes nowhere; use `windowfocus --sync`. And
`xdotool search --pid` can match a *different* running `burl-ui` —
there are usually several on `:0`, including the one holding the user's
real notes. Use a private Xvfb, not `:0`.

## An `http` URL in a body opens now (#156), on #94's seam

`ui/src/burl_ui/platform.cr` is the platform seam ticket #94 asked for,
holding the half that unblocked #156: **one place in burl starts a
process.** `App#open_attachment`'s hardcoded `xdg-open` moved onto it
(`Platform.open_path`) and the new URL gesture goes through
`Platform.open_url` beside it. Compile-time dispatch
(`{% if flag?(:darwin) %}` → `open`), and the module states #94's policy
out loud: burl claims a platform when somebody has run it there, not
when the code compiles for it. #94's config-directory half is **not**
here — `settings.cr:201` and `device_id.cr:62` still spell `~/.config`
themselves.

`StyledSpan#link` widened from `Burl::WikiLinks::Ref?` to
`LinkTarget?` — a **union** with `ExternalLinks::Ref`, not a second
field. The argument is written where the alias is declared: a span links
to exactly one thing, so one nilable field keeps "is this a link?" one
question at all four readers and pushes the branching into
`#follow_body_link_at?`, which is supposed to look like a two-armed
decision.

### Two scanners, and why that is not the drift `BodyTokens` warns about

The structural view gets its URLs from **cmark** (a `link` node's
destination, now copied into `Markdown::Node#url`); the source view gets
them from **`Burl::UI::ExternalLinks`**, a new raylib-free scanner.
`Burl::WikiLinks` is one scanner for `[[...]]` because both views can
use it; a URL genuinely has two sources, and they can disagree at the
edges. That is acceptable because neither is authoritative over the
other — each describes only the view it is drawn in — and both funnel
into the same `Platform.open_url`, so the *security* answer has one
implementation.

GFM bare autolinks were **confirmed, not assumed**: `cmark-gfm -e
autolink -t xml` turns both `https://x` and `<https://x>` into `link`
nodes, so they came along for free.

### The gestures, and the one that overrules an existing one

  * Read-only body: a **plain left click** follows a URL, on ticket
    #17's existing rule and its existing condition. **Ctrl/Cmd+click
    there needed no code at all** — `#update_tree`'s body arm tests the
    button and consults no modifier, so it already arrived as an
    ordinary click.
  * Editing: **Ctrl+Enter** from the caret, extending D7's binding.
  * Editing: **Ctrl/Cmd+click on a URL opens it and adds no caret** —
    the reporter's call, overriding the ticket's own recommendation. It
    lives in `App#add_body_cursor`, which both the real gesture and
    `"add-cursor:x:y"` pass through. **The accepted cost: the one place
    you cannot put a second cursor is inside a URL.** A `[[wikilink]]`
    does *not* take the gesture — following one is navigation, which
    would abandon the multi-caret state; opening a URL leaves burl
    where it was.

Only `http`/`https`, by allowlist, enforced inside `Platform.open_url`
so no call site can forget it. A refused link stays blue, stays in the
manifest, gets no hand cursor, and its click **falls through to the
ordinary click** — the same treatment a dangling `[[wikilink]]` has had
since #17, because what a person can do about a link that goes nowhere
is edit it.

### `BURL_UI_NO_LAUNCH`, and why it is not a back door

A scripted `click:x:y` on a URL now reaches the real `Platform.open_url`.
In the sandbox that finds no `xdg-open`; on a developer's machine
`nix run .#verify-render` would open a browser tab per scenario. So
`harness.sh` sets `BURL_UI_NO_LAUNCH=1` and `ui.cr` swaps the
**launcher** for one that logs to stderr. The gesture, the hit test and
the allowlist all still run — only the `execve` does not, which is the
one part no headless frame could observe anyway. It is deliberately
*not* keyed on `BURL_UI_SCRIPT` being set: a person scripting a run by
hand may want the launch, and a step that silently means something other
than the keystroke it names is exactly what `build_actions`' "no back
door" rule exists to prevent. Each scenario's own log records what would
have run, which is how the click frames were checked.

### The xdotool gotcha that cost three false negatives

**`xdotool click` and `xdotool key ctrl+Return` are too fast for
raylib's input poll**, and the symptom is indistinguishable from burl
ignoring the event. `IsMouseButtonPressed` / `IsKeyPressed` are per-frame
polls of `glfwGetMouseButton`/`glfwGetKey`; xdotool puts ~12 ms between
down and up, which fits inside one 16.6 ms frame, so the whole gesture
can fall between two samples. Three passes reported "the click does
nothing" before that was the answer rather than a bug. Hold the events:

    xdotool mousedown 1; sleep 0.3; xdotool mouseup 1
    xdotool keydown ctrl; sleep 0.3; xdotool keydown Return; sleep 0.3
    xdotool keyup Return; sleep 0.3; xdotool keyup ctrl

Two more, both from the same session. On a bare **Xvfb there is no
window manager**, so `xdotool windowactivate` fails with "your
windowmanager claims not to support _NET_ACTIVE_WINDOW" and keyboard
input silently goes nowhere — use `xdotool windowfocus --sync`. And a
`ctrl+Return` that loses its modifier to the poll does not do nothing:
it inserts a **newline**, because `#update_edit_body`'s Enter branch is
gated on `!@accel_down.call` and the modifier had already gone up.

Verified live, on the real binary through real XTEST events: plain click
opens; Ctrl+click in the read-only body opens; Ctrl+Enter from the caret
opens; Ctrl+click on a URL while editing opens and adds no caret;
Ctrl+click ten pixels outside the address adds a caret and opens
nothing; a click on prose and a click on a URL *in the editor* open
nothing.

### Not done, and deliberately named rather than ticketed here

**The body pane has no context menu for a link.** Right-click in the
body is `#open_spell_menu_at`, which returns unless `Mode::EditBody`, so
a right-click in the read-only body still does nothing. Adding an "Open
link"/"Copy link" menu means a third `PopupMenu` owner, a new `Mode`,
and the mode wiring `Mode::SpellMenu`'s own comment records getting
wrong once (`#editing_body?`, `#modal_overlay_bounds`, the footer chip,
the manifest). It is worth having — "Copy link" is the only way to get
at the address of a `[docs](https://…)`, which the view never shows —
and it is the half of #156 that is not landed.

## `burl-mcp` went 14 tools to 18

`burl_attachment_list` / `_add` / `_delete`, and `burl_database_create`.
Both are thin adapters over backend APIs that already existed
(`Burl::Attachments`, `Burl::Database.create`) — no new storage, no
schema change.

### Detaching returns no bytes, and that is a decision

`burl_note_delete` returns every deleted row so `burl_note_restore` can
put them back, and the server's own instructions call that "the only
undo on this side". Attachments deliberately do **not** follow it.

A note is kilobytes of JSON-safe text. An attachment is up to 64 MiB in
tier 1 and unbounded in tier 2, base64 inflates it by a third, and the
transport rule is one JSON object **per line** — so the undo payload for
a single PDF is a multi-megabyte line entering the model's context
whether anyone wanted it there or not.

"Return the bytes when they are small" was considered and rejected for a
sharper reason than cost: it makes reversibility unpredictable *before*
the call, which is worse than it being absent. What replaced undo is
addressing — resolve by exact filename rather than index, refuse an add
whose filename the note already has, report the names that *are*
attached on a miss, and refuse an ambiguity rather than deleting
whichever `ORDER BY filename` sorted first.

### There is deliberately no `burl_attachment_read`

`burl_attachment_add` takes a path **on the machine holding the
database**, so a read-back tool would compose into an arbitrary-file
read for a client holding only burl tools. A spec asserts that exactly
three `burl_attachment*` tools exist, so a fourth has to be somebody's
decision rather than a drift.

### Creating is not opening, and three properties make that true

`burl_database_create` writes a new `.burl` at a path the caller names
and **never binds to it**. Verified by hand rather than taken on trust:
after a create, a `burl_note_create` landed in the *served* database
(1 note) while the newly made file stayed at 0.

What holds the line, since "creating is not opening" is only true if
something makes it true:

- the new `Database` is **closed before the tool returns**, so no handle
  survives the call — and no `-wal` is left beside a file that is
  supposed to be complete on return;
- every other tool still acts on the served database, which
  `mcp_spec.cr` **asserts** rather than any document merely claiming;
- the result carries a `serving` field naming the database actually
  being served, because a model that has just made a database has every
  reason to try writing into it next, and every note tool would
  otherwise land those writes in the other file *with a success result
  each time*.

Absolute paths only (`~` refused, not expanded — the client cannot see
this process's working directory), missing parent directories refused
rather than created, overwrite a hard error rather than a soft
"already exists, 0 notes" that is indistinguishable from success.

### What genuinely widened is disclosure, not capability

"Already exists" versus "no directory at" answers a question about the
host's filesystem. That is the same class of answer
`burl_attachment_add` already gives for a path it cannot read, and it is
bounded by the tool refusing to manufacture directories. It does **not**
compose with the attachment tools into an arbitrary-file write: the
bytes laid down are a fresh burl-format file that no argument controls —
only the filename, and only where nothing exists.

## ADR-0015 was amended, and why an amendment rather than a footnote

Its Consequences asserted that `burl-mcp` "offers no tool to open
another". That read as a promise about **authorship** when the property
being defended was **reach**, and `burl_database_create` made the
sentence false as written. An ADR that is wrong about the code is worse
than one that records a revision.

The rule is now stated as what it always was: **no tool changes which
database the other tools act on**, and the client's config remains where
a person decides what an assistant can get to. The exception is named,
with the three properties above as the conditions that keep it an
exception rather than a crack.

`README.md` and `CLAUDE.md` kept their existing sentence — it was never
false, since creating is not opening — with one clause each so the
tool's existence is not a surprise to somebody who read only the
promise.

## Two things this leaves for the shader merge

**`docs/adr/` now diverges in both directions.** `master` has an amended
0015 that `adr-0023-shaders-local` lacks; that branch has 0023 and 0024
that master lacks. Nothing should conflict textually, but it is one more
file set to check.

**`tools.cr` is the collision to expect.** #133 adds shader tools to the
same file these six landed in. The trial merge measured before any of
this (172 files, 3 conflicts) was taken on `83a8eff` and does not
include it — re-run the trial rather than trusting that number.

## Where the working notes live

The burl-side record is four linked notes in `~/repos/burl/burl.burl`,
reachable from **"START HERE — session handoff 2026-08-22"**: the
content merge, reintegration (#149), history and undelete (#153), and
that entry point. `burl.burl` is a live database with an MCP writer
attached and is gitignored as of `83a8eff` — not cruft, do not delete
it.

# Handoff — 2026-08-22 (v1.6.1: a tree row's ink stays in the tree pane)

**Historical entry — master is v1.9.0 now.** What follows describes
v1.6.1 and was accurate for it; the release sections above supersede it.

**This release is deliberately narrow.** It is 1.6.0 plus one UI fix and
the scenario that proves it, and nothing else. `nix flake check` is
green: seven checks, 112 render scenarios.

**The ADR-0023 shader work is not here, and that is on purpose.** Forty-
two commits — shader icons, schema v7, per-file trust, the icon picker,
`burl-mcp`'s shader tools, ADR-0024, and two toolchain commits
(`crystalline`, `burl-docs`) — live on the branch
**`adr-0023-shaders-local`**, checked out at `~/repos/burl-shaders`.
None of it is lost and none of it is pushed. Whoever picks that up
rebases it onto this release; the two touch `app_draw.cr`,
`app_manifest.cr` and the goldens, so expect real conflicts there rather
than a clean replay.

## The bug

A note titled wider than the outline column drew straight over the pane
divider and into the body pane's text. Whoever drew last won, so the
overshoot did not even reliably paint — it interleaved.

`app_draw.cr` now wraps `#draw_tree_column` in a scissor over exactly
the rectangle `app_manifest.cr` emits as the `"tree"` region, so that
region stays a true statement about where this pass's ink can be.

`#draw_empty_state` is deliberately **outside** that scissor and has to
be: it is two halves, one in each pane, so clipping it to the tree
throws the body half away.

**A scissor, not a truncation with an ellipsis.** Those are different
features. This one is about ink staying inside its pane and costs
nothing to be sure of; an ellipsis decides what the user *reads* on a
row too narrow for its title, and would also have to answer the rename
field, the hit test, and what `#measure_text` means afterwards. The
splitter already widens the column.

## The fix was half-done, and the scenario is what said so

The scissor stops the pixels. It did **not** stop the manifest claiming
them: a 66-character title reported `text_bbox` `[10, 32, 495, 18]`,
whose right edge sat 129px past a panel ending at 376 — describing ink
the GPU had already discarded.

`rules.cr` caught it on the first recording attempt, with a rule nobody
wrote for this: **`row N is inside the panel`**, a global invariant that
had held across every scenario only because each demo title happens to
fit. The harness then refused to record a golden at all — *"refusing to
record a golden for a frame that is already wrong"* — which is the
behaviour that turned an incomplete fix into a failure instead of a
committed picture of one.

`app_manifest.cr` now clips the reported `text_bbox` to the panel,
because this manifest describes ink that reached the framebuffer rather
than ink a draw call asked for. That narrows what the rectangle
*claims* and decides nothing about what the row *reads*. The width
floors at zero rather than being dropped, so a rule keyed to a row
entirely outside the panel reads "nothing visible" instead of a negative
width that would silently invert every comparison.

## Committing a rename was the one input path no script could reach

`long-title-clipped` is scenario 112, and getting to it exposed the
gap. `BURL_UI_SCRIPT` could open the rename field (`create-sibling` ends
in `#begin_rename!`) and could type into it (`type:` reaches
`#rename_type_char` through `#type_char`), and then had nowhere to go —
`"escape"` abandons the edit, and Enter was handled by a bare
`Raylib::KeyboardKey::Enter.pressed?` inside `#update_rename` with no
name anywhere. So no render scenario could put a title of its own
choosing on a row, and every one of the 111 goldens was recorded on demo
titles that happen to fit.

The Enter branch's body became `#commit_rename!`, and `build_actions`
gained `"rename-commit"` naming the same verb. `#update_rename` calls
the method rather than the table entry, for the reason that table's own
comment gives about `#begin_rename!` — the method *is* the input path,
and reaching into the table from inside it would make the table its own
caller.

Worth carrying forward: **an input path with no entry in
`build_actions` is invisible to the render harness by construction.**
`"rename-commit"` was one. Nobody has looked for the others.

## `pane_gap_clear`, the first rule that asserts ink is *absent*

Every other rule in `spec/render/rules.cr` asserts that ink **is**
somewhere. A clipping bug needs the opposite, so the new verb measures
the strip between the `tree` region's right edge (plus two pixels, since
the divider rasterises into that last column) and the `body` region's
left edge, and requires an ink ratio of exactly 0. Both rectangles come
from the manifest, so the rule follows the splitter instead of pinning
it.

**Deliberately not a check that runs on every scenario.** The modal
overlays are floating surfaces that legitimately cross that strip, so a
global version would need a list of exempt modes, and a list like that
goes stale silently.

**The scenario was verified to fail without the fix**, which is the only
thing that makes it worth committing: the same frame re-rendered with
the scissor removed carries real glyph ink in the strip (`#4A4A4A` plus
its antialiasing) and moves 1358 pixels; with it, the strip is 7310
pixels of background and nothing else.

## Two traps this cost, both cheap to avoid again

**`mode` is case-sensitive and spells the enum member.** An expectation
file saying `mode tree` instead of `mode Tree` costs a full
`nix flake check` to find, because golden recording succeeds either way
— the frame is correct, it is the assertion that is wrong.

**A golden cannot be copied between lineages.** This scenario was first
recorded on the shader branch, where the tree has a gutter and the
footer reports a larger file; re-recording here produced a visibly
different image at the same 800x450. Goldens are recorded where they
ship.

# Standing facts

Not a log. These were measured once and stay true; the session entries
above are what changed. Everything here outlived the entries it was
written in.

## Verified facts to carry forward (don't re-derive)

- **xdotool against the real binary has a ceiling as well as a floor**
  (2026-08-25, #188). The floor was already written down: a bare
  `xdotool click` or `key` is faster than raylib's per-frame poll and is
  missed entirely, so events are held. The ceiling is burl's own key
  repeat — **0.35s delay, then 0.04s interval** — and a hold that runs
  past it repeats the key. One "press" of Delete removed **four**
  characters, silently, and it reads as a caret bug rather than a
  harness one.

  The trap is not the `sleep` value. It is **shelling out through `nix
  shell nixpkgs#xdotool` per call**, whose startup stretches a nominal
  0.3s hold past 0.35s. Resolve the binary once — take the shell around
  the whole pass, or capture the store path — and hold **0.25s**.

- **`DISPLAY=:0` on this host can go deaf mid-session** (2026-08-25,
  #188). Window focused and active per `xdotool`, `import -window`
  returning stale content, `import -window root` at the window's
  geometry returning solid black, no ibus, screensaver disabled. A
  private Xvfb worked first try. Do not spend a session debugging `:0` —
  the private Xvfb is strictly better here anyway, because `xdotool
  search --pid` on `:0` can match a *different* burl-ui, including the
  one with somebody's real notes in it.

- **`App#shutdown!` before `Raylib.close_window` is a constraint again**
  (2026-08-25, ADR-0029). `ui.cr`'s comment had downgraded that ordering
  to "a habit rather than a constraint" when the last thing needing it
  went away. #87 put a texture on the GPU — the first time burl has ever
  held a GPU resource it must give back — and `UnloadTexture` after
  `close_window` is unsafe, the same trap `app_context_menu.cr`
  documented for `UnloadNuklear` before ADR-0018. A `finalize` is not an
  answer: it runs when the collector feels like it, which is exactly the
  guarantee nobody can make about the window.

- `crystal spec` outside nix is **`raylib-widgets/` only** as of D8
  (2026-08-14). That shard has no dependencies, so it still iterates in
  milliseconds. `backend/` and `ui/` both depend on the `cmark` shard now
  (the HTML exporter and the structural view), and its `postinstall`
  git-clones and cmake-builds cmark-gfm — `cmake` is not on this host, a
  nix sandbox could not run it either, and the binding's
  `@[Link(ldflags: ".../ext/libcmark-gfm*.a")]` wants archives that are
  therefore never built. A checkout's `crystal spec` fails at
  `require "cmark"`. Run them under nix (`nix flake check` covers all
  three suites now — `checks.burl-backend-spec` was added with D8 for
  exactly this reason), or hand-vendor once:
  `shards install --skip-postinstall`, then copy `libcmark-gfm.a` and
  `libcmark-gfm-extensions.a` from `nixpkgs#cmark-gfm` into
  `lib/cmark/ext/`. `ui/` has needed that second recipe for a while and
  nothing said so.
- A Crystal shard's `require "shard-name/sub/path"` needs its `src/`
  subdirectory to **literally match the shard name, hyphen included**, not
  the underscored form Crystal identifiers use — `raylib-cr` itself
  follows this (`src/raylib-cr/raygui.cr`); `raylib-widgets` didn't
  originally and its requires silently failed to resolve until the
  directory was renamed. A flat `src/<file>.cr` with no subdirectory
  (`burl-backend`'s shape) is the other valid pattern; an underscored
  subdirectory is not.
- `ptrace_scope` blocks *attaching* `strace`/`gdb` to an already-running
  process, but not launching a process *under* either from the start.
  Don't conclude "no profiling possible here" from the attach form failing.
- `Array#insert` in Crystal takes exactly one object, no variadic form.
  `Array#delete_at` *does* accept a `Range`, unlike `#insert`.
- Crystal's `0` is truthy (only `nil`/`false` are falsy) — `return unless
  idx`-style guards throughout this codebase rely on that to not bail out
  on a legitimate id/index of `0`.
- Hardware and llvmpipe raylib renders are byte-identical on this setup
  **for filled shapes and text** — exact-pixel golden comparison in
  `checks.burl-ui-render` is a real assertion there, not a fuzzy
  approximation. **Not true for thin 1px primitives** (`draw_line`,
  `draw_rectangle_lines`): the drag-to-reparent visual's insertion line and
  outline boxes rasterised ~122 pixels differently between the two,
  caught by `nix flake check` failing after a golden recorded with a real
  `DISPLAY` set (hardware GL, via `nix run .#update-render-golden`) was
  compared hermetically (llvmpipe, no `DISPLAY`). Fix: record goldens for
  any scenario using thin-line drawing with `env -u DISPLAY nix run
  .#update-render-golden` so the recording renderer matches
  `checks.burl-ui-render`'s — the existing divider line already worked
  around the same class of issue by asserting a 2px-wide region rather
  than an exact line position, not by relying on pixel-identical goldens.
- **`nix shell nixpkgs#xdotool -c xdotool ...` and `nix shell
  nixpkgs#xtrace -c xtrace ...` both work with no sudo needed on this
  host.** This superseded an earlier, narrower finding ("no xdotool, no
  python-xlib") that was really only about the plain OS package managers —
  nix itself was never tried before this session. This is what made real
  interactive verification of every input-facing item possible at all,
  and it's what found the ibus/XIM and Escape-quits-the-app bugs below.
- **`packages.burl-ui`'s wrapper forces `LC_ALL=C`.** Whenever the
  desktop's `XMODIFIERS` points at a running `ibus` (a very common Linux
  setup) and the process locale is UTF-8-capable, GLFW opens an XIM
  connection for Unicode composition and every keystroke gets forwarded
  to ibus's XIM server and never comes back — the window has real X input
  focus, the X server genuinely delivers the `KeyPress` event (confirmed
  with `xtrace`), and the app still never sees it. `LC_ALL=C` keeps
  `XSupportsLocale()` false so GLFW never opens XIM at all. The narrower
  `LC_CTYPE=C` does **not** work — Crystal's own runtime resolves the
  process locale before GLFW's own check runs, undoing a category-scoped
  override; only the full `LC_ALL` holds. Same fix is on `devShells.ui`.
- **`Raylib.set_exit_key(Raylib::KeyboardKey::Null)` is required in
  `ui.cr`.** raylib defaults the exit key to Escape, and nothing here had
  ever called `SetExitKey` to change it — every Escape press was arming a
  real window close *underneath* whatever `App#build_actions`'
  `"escape"` entry did. `BURL_UI_SCRIPT`'s `"escape"` step calls the
  action directly and never touches raylib's key callback, so no render
  scenario could have caught this; only a real keypress could, and did.
- **`xdotool key`/`xdotool click` send press+release close enough together
  (~12ms) to land inside a single 60fps frame, and raylib's
  `IsKeyPressed`/edge-triggered polling silently drops the whole gesture
  when that happens** — it reads as "this key/click does nothing" with no
  error. Every worktree agent this session hit this independently before
  finding the fix: `xdotool keydown X; sleep ~0.15; xdotool keyup X` (and
  the mouse equivalent, `mousedown`/sleep/`mouseup`) instead of the atomic
  `key`/`click` forms. Typed *characters* (`GetCharPressed`, used for text
  entry) are queued and unaffected — only discrete key-press/button-press
  detection is at risk, which is why "typing works but shortcuts don't"
  is the specific symptom to recognize.
- **Mouse position drifts between separate `xdotool` invocations on this
  setup** (real cursor movement between commands, possibly a real user or
  another process on the same shared display — see below). Pin position
  with `xdotool mousemove --sync --window <id> x y` immediately before
  *both* `mousedown` and `mouseup`, not just once at the start of a drag.
- **This machine's `DISPLAY=:0` is a real, shared, interactively-used
  desktop, and multiple `burl-ui` windows from concurrent worktree agents
  end up on it at once.** `xdotool search --name burl` is ambiguous the
  moment more than one is running — several agents this session
  accidentally drove *each other's* windows for a few keystrokes before
  noticing (no persisted damage in any reported case, but it cost real
  time to diagnose). Prefer `xdotool search --pid <your own launched
  process's pid>`, or launch a private `Xvfb` (see `ui/flake-module.nix`'s
  `softwareGlPreamble` for the exact `LIBGL_DRIVERS_PATH`/`+iglx` recipe)
  when running any future multi-agent session that does live input testing.
- **A Crystal object reachable only through local variables that stop
  being read partway through a long-running loop can be garbage-collected
  mid-use, not just mid-function.** `cr-cmark-gfm`'s `Cmark::Node`s are
  owned by their document, which frees the whole tree once collectable;
  a markdown-rendering method that used the document for its *last* time
  early on (to get the root, walk from there) made the whole tree
  collectable for the rest of the walk — and running inside `#draw` at
  60fps allocated hard enough to actually trigger that GC within seconds,
  segfaulting on real hardware while simply arrowing onto a markdown note.
  Invisible to the render harness (four frames, then exit); found only by
  driving the real binary and pinned down with a several-thousand-frame
  soak run via `BURL_UI_SCREENSHOT_FRAMES`. Fix: read the object again
  *after* the walk to keep it (and everything under it) live across the
  whole method, the standard keepalive shape for exactly this class of
  GC/FFI interaction.
- **`Raylib.measure_text_ex`/`draw_text_ex` round to whole pixels, so
  measuring a string in pieces and summing is not the same width as
  measuring it once, whole.** A word-wrap pass that emits one span per
  word for layout purposes has to *coalesce* adjacent same-styled spans
  back into one string before the final measure/draw, or plain prose
  renders up to a pixel off from the exact same text drawn by a single
  `draw_text` call — eleven committed goldens disagreed the first time
  this was tried without coalescing. Same family as the original cursor-
  misalignment bug: a string's width is not the sum of its pieces' widths
  once rounding is involved.
- **SQLite's `:memory:` database is per-*connection*, not per-process** —
  two connections opened against `:memory:` are two unrelated, empty
  databases. A pooled `DB.open("sqlite3::memory:...")` will silently open
  a second connection the moment two operations overlap, unless the pool
  is pinned to exactly one (`initial_pool_size=1&max_pool_size=1
  &max_idle_pool_size=1`) — `Burl::Database.in_memory` does this and a
  spec (`backend/spec/database_spec.cr`) exercises 100 overlapping
  checkouts to prove it holds under real pressure, not just once.
- **`VACUUM INTO :path` writes a fresh copy of a live SQLite database from
  a read transaction on the current connection**, sees committed WAL
  content with no checkpoint required first, and touches nothing about
  the connection, its pool, or `@path` — the right primitive for "save a
  copy elsewhere while staying open on the original," confirmed by
  copying without checkpointing and reading the copy's rows back
  (`Database#save_copy_to`). Its own output size is exactly
  `page_count * page_size` with no trailing slack, so a lean tail appends
  straight onto it the same way `#save`'s does.
- **The `sqlite3` shell's own `.dump` is not cleanly replayable into a
  plain connection** for a schema using FTS5 — confirmed by running it,
  not assumed. It requires `SQLITE_DBCONFIG_DEFENSIVE` disabled, writes
  `notes_fts` back by inserting into `sqlite_schema` under
  `PRAGMA writable_schema=ON`, and dumps FTS5's private shadow tables
  (`_data`/`_idx`/`_docsize`/`_config`) as raw blobs. A real export
  (`backend/src/burl/sql_export.cr`) instead emits the ordinary
  `CREATE VIRTUAL TABLE` and one documented `INSERT INTO
  notes_fts(notes_fts) VALUES('rebuild')` after the data, skipping shadow
  tables entirely — FTS5's own supported reindex path for an
  external-content index whose content table was just repopulated.
- **raylib-cr's `Raylib.get_clipboard_text` is declared as `Char*`, and
  Crystal's `Char` is a 4-byte codepoint, not C's byte.** Reading the
  returned UTF-8 C string needs `ptr.as(UInt8*)` before `String.new`;
  passing it straight would walk four bytes per character. The
  neighbouring `set_clipboard_text` binding gets this right
  (`LibC::Char*`, which is byte-sized, and Crystal converts a `String`
  to it automatically). Check the declared type before trusting any
  other `Char*`-returning binding in that shard — `get_monitor_name` has
  the same shape.
- **Cross-process clipboard testing works with a private Xvfb and
  `xclip`, and needs no shared display**: `Xvfb :99 -screen 0
  1280x1024x24 +extension GLX +iglx` with `LIBGL_DRIVERS_PATH` pointed
  at nixpkgs mesa's `lib/dri` (same recipe as `softwareGlPreamble`),
  then `printf ... | xclip -selection clipboard` before launching, and
  `xclip -o -selection clipboard` after. `xclip` stays running as the
  selection owner, so it is a genuinely separate process — an in-process
  buffer cannot pass the test. Under Xvfb there is no window manager, so
  use `xdotool windowfocus --sync <wid>` (XSetInputFocus) rather than
  `windowactivate`, which needs a WM to honour it. This is strictly
  better than driving `:0` for anything clipboard-related: it neither
  fights the user's desktop nor overwrites their real clipboard.
- **`Fonts.load` bakes `Fonts::CODEPOINTS`** — ASCII printable plus the
  punctuation ranges (dashes, curly quotes, bullets, arrows) — passed to
  `LoadFontEx` explicitly. Before 2026-08-30 it was a null codepoint list,
  i.e. raylib's default 95 ASCII glyphs, and any Unicode symbol (a real
  bullet •, a real checkbox ☐/☑) drew the atlas's tofu glyph. Emoji is
  still absent from the list on purpose: DejaVu covers almost none of it,
  and the MCP server's instructions ask assistants for plain ASCII
  instead. Labels drawn by burl itself remain ASCII by style, not by
  necessity.

## Gotchas that survive

- **Nix flakes only see git-tracked files.** `git add` before any
  `nix build`/`nix flake check` — including *after* `nix run
  .#update-render-golden`, which writes new goldens straight into the
  working tree.
- **`mkShellNoCC` leaks to the host toolchain** — every devShell here uses
  `pkgs.mkShell`; keep it that way for new components.
- **A single-header C library (like raygui) needs its own compiled
  artifact under nix.** nixpkgs shipping the header does not mean there's
  anything to link against — raygui is header-only upstream too. See
  `ui/flake-module.nix`'s `raygui-lib` derivation (compiles
  `RAYGUI_IMPLEMENTATION` into a real `.a`) before adding a second such
  dependency and hitting the same surprise. Related: Crystal only emits a
  library's `@[Link(...)]` linker requirement once code actually *calls*
  into that binding — `packages.burl-ui` linked fine without `libraygui`
  existing until the first `Raygui.*` call was added.
- **`RETURNING` can report a different SQLite type than a plain `SELECT`
  of the same column**, for `REAL`-affinity columns holding whole-number
  values, specifically through crystal-sqlite3's `sqlite3_column_type()`
  path. `CAST(... AS REAL)` in the `RETURNING` list is the fix, not a
  Crystal-side workaround — see `backend/src/burl/notes.cr`.
- **A `Proc(T)`-typed field/parameter can silently accept a literal that
  doesn't return `T`, and segfault instead of failing to compile or
  raising.** End proc literals passed where `Proc(Nil)` is expected with
  an explicit trailing `nil` if the last expression isn't already
  `Nil`-typed by its own method signature.
- **A Crystal local assigned both inside a block and at method level is
  method-scoped, and a closure over it reads a different cell than the
  direct assignment writes** — same family as the `Proc(Nil)` bug above;
  give closured locals distinct names. Bit `ui/spec/render/rules.cr` once.
- **SQLite specifics**: `PRAGMA foreign_keys = ON` and `PRAGMA
  journal_mode = WAL` are set via URI query params on every
  `Burl::Database` connect, not a one-time setup — SQLite doesn't persist
  `foreign_keys` in the file. The `sqlar` table's `-A`/`.archive`
  compatibility requires it to be a real table, not a view.
- **Crystal heredocs process backslash escapes like double-quoted
  strings** (a literal `\` meant for SQL, e.g. `ESCAPE '\'`, needs `\\` in
  Crystal source), **and a heredoc argument's enclosing call must close on
  the same source line the heredoc starts on** — splitting the argument
  list across lines before the heredoc body begins silently turns the next
  line into heredoc content instead of code.
- **A nix-built binary reporting "no GPU" on non-NixOS Linux is probably
  lying** (ADR-0013). nixpkgs' libglvnd only searches
  `/run/opengl-driver/lib` (a NixOS-only path) for the GLX vendor library
  it dlopens, so on any other distro it finds nothing, never loads mesa,
  and raylib fails with `GLX: No GLXFBConfigs returned` — indistinguishable
  from an actually-missing GPU unless you check. Before believing it, run
  the *host's* `glxinfo` on the same display; the two disagreeing is the
  signature. Fix is `ui/gl.nix` on `LD_LIBRARY_PATH`, applied by
  `packages.burl-ui`'s wrapper and the devShells already. Same trap awaits
  anything else here wanting GL/Vulkan/VA-API from nixpkgs.
  - A bare `crystal build` binary run straight from the shell still fails
    this way — use the wrapped `packages.burl-ui`, or `nix develop`.
  - Xvfb needs a *second*, different variable — `LIBGL_DRIVERS_PATH`, for
    its own GLX module to find `swrast_dri.so` — plus `+iglx`. Without it,
    Xvfb starts fine and silently doesn't advertise GLX at all, and the
    client fails with "GLX extension not found," which reads like a
    client bug and isn't one.
- The WASM/wasmer gotcha list (errno numbering, table lifetimes, invoke
  semantics, etc.) lives in `docs/adr/0009-wasm-embedded-postgres.md` and
  in `git log -p HANDOFF.md` for the sessions before the SQLite pivot.
  Only relevant if `pglite-embed/` research resumes.
## Platform reach, measured rather than assumed

Prompted by #94 (a platform seam). Both cross-compile targets **work
today** on Crystal 1.18.2 — `crystal build --cross-compile --target
aarch64-linux-android` succeeds and emits an Android-specific link line
(`/system/lib64/libdl.so`), as does `aarch64-apple-darwin`. So the
compiler is not the obstacle for either, which is the opposite of what
was assumed before checking.

What actually stands in the way:

- **macOS** — two things. `xdg-open` is hardcoded with no fallback
  (`app_attachments.cr:568`), and the config dir is
  `${XDG_CONFIG_HOME:-~/.config}` where macOS wants
  `~/Library/Application Support`. That is the whole of it; the clipboard
  already goes through GLFW, and the desktop-entry work is `isLinux`-gated
  so a darwin build simply skips it. Render verification would not work
  (goldens are pinned to llvmpipe since #74) and that is accepted.
- **Android** — not a seam problem. raylib there is NativeActivity with
  Java glue and APK packaging, and burl's UI is keyboard-and-mouse
  shaped: a tree pane, F10 menus, right-click menus, a multi-cursor
  editor. A different application, not a port.

**Sharing the data needs none of this.** A `.burl` is a SQLite database
(ADR-0011), plus HTML/Markdown/SQL export — which is what
one-database-one-file was for.

`meta.platforms = lib.platforms.linux` stays until somebody has actually
run it somewhere else. #94's stated policy: burl claims a platform when
it has been run there, not when it compiles for it.
