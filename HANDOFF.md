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
- **#205** 17 render scenarios have no expectations and report ok
  forever.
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

# Handoff — 2026-08-19 (the perf cluster lands: #65 and #68)

**Both surviving perf branches are merged into `master` and neither is
pushed.** `2ef4091` (#68) and `de2391a` (#65) sit on top of `a503ad0`,
tree clean, `nix flake check` green. Push is the human's call, and it is
the push that closes both tickets — each merge commit carries an
`Implements:` trailer, verified with `git log -1 --format='%(trailers)'`
rather than eyeballed.

**#68's branch commits deliberately carry non-closing `References:`, so
the closing trailer is on the merge commit alone.** That was the wave's
design — an agent commits in its own worktree, and a trailer should only
fire once a human has merged. It means the note in the old handoff that
"#68 will need a manual `update-status`" is discharged: the merge closes
it on push, and a hand-closed ticket would now be closed twice.

**Both were re-scoped away from what their tickets asked for, and in
both cases the ticket's premise was the thing that was wrong.** The
merge messages carry the full argument; the short version:

- **#65** asked to memoise `refresh_attachments` behind
  `#context_links_key`. That would have hidden a 44 ms frame behind a
  cache rather than removing it. `Attachments#list` never selects
  `data` — which is exactly why nobody looked — but `sqlar.created_at`
  is declared *after* it, and SQLite reaches a column behind an
  oversized value by walking the blob's whole overflow-page chain.
  **Position, not size, is what costs.** The fix is `sqlar_list_idx`
  covering that arm (schema v6, `to_v6`), and the per-frame query
  stays. `attachments_spec.cr` asserts `EXPLAIN QUERY PLAN` says
  `USING COVERING INDEX` against the same `LIST_SQL` constant the app
  runs, because adding one uncovered column to that SELECT restores the
  44 ms with every other test still green.
- **#68** asked for `OR IGNORE` on the `object_edges` INSERT. Measured:
  the second pass wrote no edges at all — `#store`'s `rows_affected`
  guard already skipped them — so `OR IGNORE` was redundant. The real
  cost was a doubled `Merkle#recompute!` at six call sites, now a
  note-keyed hash deferral (`Blocks#deferring_hash` /
  `#touch_or_defer!`). Block SHA-256 calls 2000 → 1000 on a 1000-line
  note with one line retyped.

**All four `LEAVE-IT` verdicts now have their evidence on `master`.**
`perf-66`, `perf-67` and `perf-80` are merged (`85f7051`, `5ca8e71`,
`2900b37`) — one bench file each, no source change, no ticket trailer,
following the branch commits' own choice: all four tickets are already
closed `WONT_FIX` with the reasoning in a tracker comment, and a
push-time trailer would only comment on a closed ticket. A `LEAVE-IT`
still costs a merge, because the bench is the whole product and a branch
is not an archive.

What the three of them say, since a `WONT_FIX` is only as good as its
number: #66's N+1 is real and is the *smaller* half (`WikiLinks.distinct`
is 52-62% of a 1.67 ms method, and no query rewrite touches it). #67's
missing `UPDATE OF` list is a real defect worth ~0.1 ms. #80's
"per-frame table scan" is a covering-index scan costing 0.054% of a
frame, bounded across the entire range the file format permits.

**#53's artifact was in no commit at all**, and this is the shape to
watch for. `perf-53` holds zero commits, which is *correct* for a ticket
whose verdict is to take no fix — but the researcher's bench
(`ui/bench/draw_text_bench.cr`, 537 lines, cited by name in #53's
closing comment) was therefore never committed by anybody, and lived
untracked in `~/repos/worktrees/burl-base-53`. A `LEAVE-IT` verdict is
exactly the case where nothing lands, so it is exactly the case where
the evidence has no branch to sit on. It is committed on `master` now
(`f63c147`), unchanged from what was measured. Check every base worktree
for untracked files before tearing a wave down.

**Still open from the wave's routed findings:** #105 (`Notes#all` at
15 068us, three hot paths call it), #106 (the 65 535-note ZIP ceiling),
#107 (`burl-ui-render` is not bit-reproducible — one scenario log
captures a `File.tempname` path; no PNG differs).

Every earlier section here saying the perf cluster "needs re-scoping
before anyone implements against those tickets" is discharged by this
one. The re-scoping happened; its verdicts are above.

All twelve `~/repos/worktrees/burl-{base,perf}-NN` worktrees are removed
and the tmux session `burlperf` is gone; the `perf-NN` branches survive,
since `git worktree remove` takes the checkout and not the ref. The one
thing discarded with them is `burl-base-80`'s untracked copy of
`note_count_bench.cr` — 43 lines of comment prose divergent from the
committed one on `perf-80`, each correcting the other in a different
place (the worktree copy fixes a header still saying `100k rows` where
`SIZES` uses `CEILING = 65_534`; the committed one carries a `100x` →
`32x` correction the worktree copy states differently). No measurement
differs. If that header nit is worth fixing it is a one-line fix on
`perf-80`.

### The idle CPU was still half clock-polling, and `ps` could not see it

Found by running the thing rather than building it — the observation
that started it was "cpu still seems a little high", made while the app
was on screen. `nix build` and the render harness both pass without ever
pacing a real frame.

`3c3aeff` fixed the ~100% pin by disabling raylib's
SUPPORT_BUSY_WAIT_LOOP and landed on the *partial*-busy pacer, which
sleeps ~95% of each frame and spins the last 5%. `perf record` on an
idle window over an empty `.burl`: **57.2% of all samples in
`WaitTime`**, 36.0% in `__vdso_clock_gettime` alone, against ~17% for
the rest of `EndDrawing`, ~6% for glyph drawing and ~3% for SQLite. A
pacer that sleeps 95% of every frame can still own the profile, because
the 5% is 5% of the *wait* and an idle text editor has almost no work.
Disabling SUPPORT_PARTIALBUSY_WAIT_LOOP too takes idle from 7.1-7.9% of
a core to 3.0-3.4% with the frame rate unmoved (600 frames in 10.33s
either way, 58.1 fps against 58.1) — `567204f`, and `flake.nix` carries
the reading.

**`ui.cr`'s "~2.5-6% of one core" did not reproduce, and nothing had
regressed.** The binary built from `3c3aeff` itself measures 6.5-6.6%
today against master's 6.4-6.9% — sampled simultaneously, which is the
only way to compare on a box carrying other load. Two builds agreeing
means the old *figure* is out, not the code. That comment read like a
target; chasing it would have been chasing nothing, and it is corrected
in place.

Three method notes, each of which cost time:

- **`ps`/`top` `%CPU` is an average over process lifetime**, so it
  reports startup forever and cannot A/B anything. Sample `utime`+`stime`
  from `/proc/<pid>/stat` across a fixed interval.
- **`perf` works here despite `perf_event_paranoid=2`** (user-space
  sampling of your own process is what that setting allows), and the nix
  build strips with `-S`, so Crystal method names still resolve.
- **Backgrounding the launch through an agent's task runner kills the
  app when the task is reaped** — it exits cleanly, so the log says
  `Window closed successfully` and looks like a graceful quit rather
  than a kill. `setsid ... < /dev/null & disown`.

And the input caveat HANDOFF already gives, confirmed again: `xdotool
key --window` against an unfocused window silently did nothing, so three
"different view" measurements were three samples of one unchanged view.
The screenshot is what caught it. Read the state, not the command's exit
code.

### Re-recording goldens across a merge, which is where the time went

#65's branch re-recorded 101 goldens against `d45d8ae`. Master had since
moved the renderer *and* added six scenarios, so only 13 of them
conflicted — and a non-conflicting binary merge silently takes the
branch's file. **Taking 88 goldens recorded against the old renderer is
the failure mode here, and git reports it as a clean merge.** The fix is
to not merge goldens at all: `git checkout HEAD -- ui/spec/render/golden/`
after the merge resolves, then re-record on the merged tree, so every
golden is a product of the tree it ships with.

Two things make that safe rather than a rubber stamp:

- **Run the check *before* re-recording and read the pixel counts.** 20
  pixels moved per frame (the footer's `202.1 KB` becoming `210.1 KB` as
  the index grows the fixture), 41 on `footer-writing` which prints the
  size twice, and 0 on the four scenarios showing no file size. Every
  rule passed at that point, which is what proves the branch's `.rules`
  edits are right on *this* tree. Re-recording first would have thrown
  that evidence away.
- **Ignore `diff bbox`.** It reads `781x440+10+5` — very nearly the
  whole frame — on a 20-pixel difference, because the diff image keeps
  the original faded underneath and the trim finds that, not the changed
  pixels. The pixel count is the number to read.

And the mechanics, both of which fail quietly:
`env -u DISPLAY nix run .#update-render-golden` (with `DISPLAY` inherited
it dies claiming Xvfb has no GLX, which is not the real problem), and
the harness **refuses to record a golden whose rules already fail** while
still exiting 0 — so `.rules` go first or those scenarios are skipped in
silence.

---

# Handoff — 2026-08-19 (v1.5.0: keyboard controls; v1.4.x: spellcheck and burl.app)

**#118 and #99 are built** — the accelerator modifier and the two
selection gestures. What is *not* done is confirming the Command half on
a Mac; everything below the horizontal rule is the argument, and this
paragraph is the state.

- **#118 — Command is an accelerator now.** `@ctrl_down` became
  `@accel_down` (the rename is the point: the name is what a reader
  trusts about which key this is) and on darwin it accepts Super as well
  as Control. Both, not either, so muscle memory from Linux still works.
  `--help` names the right one via a new `Burl::UI::ACCEL`.
- **#99 — `TextEditor#select_all` and `#word_range_at`** are new, specced
  (`raylib-widgets/spec`, 279 examples, no display needed), and wired:
  Ctrl+A/Cmd+A through a `"select-all"` action, and double-click through
  `App#select_word_on_double_click!`. The double-click token is the
  **word's start column**, not the pixel — two clicks inside one word
  pair up however far apart they land, and two clicks on different words
  never do.

**Verified:** the unit specs; `select-all` and double-click end to end
through render goldens; Ctrl+K and Ctrl+A through a *real* X11 keypress.
**Not verified:** anything with Command, which needs a Mac.

### The headless keyboard harness half-works, and knowing how saves an hour

Mouse clicks under Xvfb never reach the app at all — a left click
squarely inside the text does not move the caret, so a click test there
proves nothing (this is what made #115's bugs invisible to me). **Keys
are different: they do arrive**, via `xdotool key --window <id>`.

But a chord sent as one token races the frame loop:

    xdotool key --window $w ctrl+a      # unreliable: Ctrl is up again
                                        # before the 60fps poll reads it

so the key registers unmodified, or not at all. Holding the modifier
across separate frames is much better:

    xdotool keydown --window $w ctrl; sleep 0.25
    xdotool key     --window $w a;    sleep 0.25
    xdotool keyup   --window $w ctrl; sleep 0.4

...and is still flaky — the identical sequence selected the whole buffer
in one run and did nothing in the next. Treat a *positive* result as
proof and a negative one as inconclusive, and reach for a scripted
action or a unit spec whenever the behaviour can be expressed as one.
The real display with a window manager remains the only trustworthy
place for input work, which is what HANDOFF has said all along.

---

**The ask was Ctrl+A and Ctrl+C/X/V on both platforms**, and it split in
two:

- **#99 (already filed)** — Ctrl+A selects nothing because `TextEditor`
  has no `select_all` at all, on any platform. Same ticket carries
  double-click-to-select-a-word, where most of the work already exists
  (`TextEditor#select_word_at_primary` is written and private, with one
  caller; `App#double_click?` exists and is token-based, so the body pane
  needs a token identifying the *position*, not the pane).
- **#118 (filed today)** — Command is not a modifier burl knows.
  `app.cr:638` is the whole of it:

      @ctrl_down = -> { LeftControl.down? || RightControl.down? }

  No `Super` anywhere in the codebase, so on a Mac every chord is
  reachable only by pressing Ctrl. Twelve keys go through that proc (C,
  X, V, Z, Y, K, S, E, D, Comma, Backspace, Enter) and all of them are
  affected — the clipboard three are just the ones noticed first.

  **Ctrl+C/X/V are already bound and already work** (`app_body.cr:1011`);
  the bug is which key reaches them. The clipboard *itself* needs no
  seam — `Raylib.get_clipboard_text` is GLFW's, NSPasteboard on darwin,
  and #94 is right to say so. `@ctrl_down` being a one-line `Proc(Bool)`
  is the seam already; the rename to `@accel_down` is the part not to
  skip, or the next reader believes the name.

  Nothing scripted can cover it. `BURL_UI_SCRIPT` dispatches named
  actions and never touches raylib's keyboard pipeline, so a chord bound
  to nothing is indistinguishable from one that works. xdotool for
  Linux; a real Mac and real fingers for the other half — which is how
  every input bug in this file was found, including all three in #115.

**v1.5.0 is tagged and pushed** — the keyboard work above — with v1.4.1
and v1.4.0 before it. Spellcheck is
[ADR-0022](docs/adr/0022-spellcheck-is-a-layer-over-the-buffer.md) and
burl.app is #112; both are detailed below. Confirmed on a real Mac:
spellcheck works. Confirmed the hard way: `nix profile install` puts the
bundle at `~/.nix-profile/Applications/burl.app` and **Finder does not
look there** — `nix run .#install-macos-app` is the second half of a
macOS install, and the README claiming otherwise is what sent somebody
looking for an app that was already on their disk.

**Every save on macOS hung forever, and the fix is
[ADR-0021](docs/adr/0021-the-save-lock-moves-off-the-burl.md) (#110).**
The symptom was a beachball on the first save that never came back;
Linux was and is unaffected, which is exactly why it survived to a
release. `#with_exclusive_file` took its `flock` on the `.burl` itself,
and burl's own WAL connection holds a **POSIX read lock on that same
file** for as long as it is open (SQLite's SHARED region,
`PENDING_BYTE 0x40000000 + 2`, 510 bytes — read straight out of
`/proc/locks` against an idle connection). Linux keeps `flock` and
`fcntl` locks in separate namespaces and grants the exclusive lock
instantly. BSD kernels, macOS among them, keep one namespace with
different owners, so the save waited on a lock it held itself and could
not release. The lock now lives under `$XDG_CACHE_HOME/burl/locks/`,
keyed by a hash of the `.burl`'s `realpath`.

Two things worth carrying forward from it:

- **The old comment was right and still lost.** It scoped its safety
  argument to Linux in writing — "advisory and, *on Linux*, an entirely
  separate mechanism from the `fcntl` record locks SQLite itself uses" —
  and that hedge was the whole bug. A correctly-scoped claim is not a
  guard; nothing runs it.
- **The guard cannot observe the deadlock**, because Linux will not
  produce it. `concurrency_spec.cr` pins the property that makes it
  impossible instead: an `flock` held on the `.burl` itself must not
  block a save. Verified in both directions — put the lock back and that
  spec fails on Linux immediately (3 failures), take it off and the suite
  is 337/0.

**`meta.platforms` now claims `aarch64-darwin`.** Not decoration: without
it `nix profile install` refuses on a Mac with "not available on the
requested hostPlatform", which is a hard stop. It is a weaker claim than
the rest of `meta` — the render goldens are pinned to llvmpipe and cannot
run on darwin at all, so `nix run .#verify-render` on a real Mac is that
path's only coverage. The rest of the macOS gaps below (hardcoded
`xdg-open`, XDG-only config dir) are untouched.

**burl is an application on macOS now, not just a binary.** On darwin
`packages.burl-ui` builds `$out/Applications/burl.app` — `Contents/Info.plist`
(`ui/assets/Info.plist`), `Contents/Resources/burl.icns` (built from the
same `assets/burl.svg` the Linux hicolor icons come from), the executable
at `Contents/MacOS/burl`, and `$out/bin/burl-ui`/`$out/bin/burl` as
symlinks *into* the bundle. That direction matters: macOS decides whether
a process is an application by walking up from its executable's resolved
path looking for `Contents/Info.plist`, so the real file has to be in the
bundle for a terminal launch to get the icon, the menu-bar name and
first-click focus. `nix run .#install-macos-app [dest]` copies it to
`/Applications` (or anywhere), because the store is read-only and not
somewhere Finder looks. This is the macOS counterpart of the XDG block,
not a port of it — there is no `share/applications`, `share/icons` or
`share/mime` equivalent; all three live inside the bundle.

Four things worth carrying forward:

- **`png2icns` (libicns) is the wrong tool, and says so in its own
  output.** It writes `Using icns type 'ic08' (ARGB)` — but ic07 through
  ic10 are defined as PNG payloads. `ui/icns.nix` assembles the container
  by hand instead (magic, `uint32be` total, then type/length/payload
  triples, every length counting its own 8-byte header). It is ~15 lines
  of `rsvg-convert` and `printf`, depends on nothing Apple, and therefore
  **builds and can be checked from Linux** — verified here: 10 elements,
  every payload a PNG at the size its type claims, ending exactly at EOF.
- **An XML comment may not contain a double hyphen.** The plist was first
  written with this repo's usual `--` dashes, which makes a file macOS
  rejects *wholesale* — the symptom is a bundle that will not launch, with
  the parse error nowhere a person would look. `checks.burl-macos-bundle`
  now xmllints it and asserts the icns header length equals the file size,
  on whatever system runs `nix flake check`, which is the point: both
  files only fail on the platform that reads them.
- **A double-clicked `.burl` cannot reach burl, so the bundle does not
  claim the type.** macOS delivers documents as an `'odoc'` Apple Event to
  the `NSApplication` delegate, never as `argv`, and that delegate is
  GLFW's inside raylib — `applicationShouldTerminate`,
  `applicationDidFinishLaunching`, `applicationDidHide`, and no
  `application:openFile:` (read out of raylib's bundled
  `src/external/glfw/src/cocoa_init.m`, not assumed; there is no file-drop
  handling in burl either). `CFBundleDocumentTypes` would therefore open
  burl on an empty in-memory database while the clicked file sat
  untouched. `UTExportedTypeDeclarations` declares the type without
  claiming to handle it. Ticket #111.
- **`CFBundleIdentifier` is `ht.sr.ninjapanzer.burl` and should not
  churn.** LaunchServices, the Dock, window restoration and TCC grants all
  key off it; changing it later reads as a different application that has
  none of the old one's permissions.

**Verified on a Mac after v1.4.0: spellcheck works.** The bundle half is
still only half-confirmed — `nix profile install` was reported as
installing "no app, all cli", which turned out to be true-as-stated and
not a build failure: a profile does symlink `$out/Applications` (checked
on Linux against a throwaway profile — every top-level output directory
comes through), so the bundle is at `~/.nix-profile/Applications/burl.app`,
and **Finder does not look there**. `nix run .#install-macos-app` is the
step that closes it. The README claimed `nix profile install` linked into
`~/Applications` by itself; it does not, and that wrong sentence is what
set the expectation. Fixed.

**The rest has not been run on a Mac yet.** What is verified is the
Linux-observable half: the plist parses, the icns is structurally sound
and its lengths agree, the darwin derivation evaluates
(`nix eval .#packages.aarch64-darwin.burl-ui.drvPath`), and the generated
darwin `installPhase` was extracted from the `.drv` and executed against a
fake `$out` — bundle laid out correctly, `@version@` substituted, both
symlinks resolving into `Contents/MacOS/burl`. What that cannot tell you
is whether Finder shows the icon, whether the Dock name is right, or
whether `lsregister` behaves.

One specific thing to watch on that first Mac build: the binary moved out
of `$out/bin` and into the bundle, and nixpkgs' strip phase only walks
`bin sbin lib libexec`. So the darwin binary is no longer stripped, which
means the ad-hoc signature the linker applies at link time is also no
longer invalidated and re-applied. That should be strictly safer on Apple
Silicon, where an unsigned binary will not run at all — but it is a change
in behaviour, and "it launched" is the only way to know.

## Spellcheck, end to end bar the dictionary

[ADR-0022](docs/adr/0022-spellcheck-is-a-layer-over-the-buffer.md).
**#113, #117, #114 and #115 have landed** — the checker, the setting,
the red wave under a misspelled word, and a right-click menu of
hunspell's suggestions over it. `ui/src/burl_ui/spell.cr` is a
libhunspell binding plus the raylib-free half of the policy, with
`ui/spec/spell_spec.cr` beside it; `ui/src/burl_ui/app_spell_menu.cr` is
the menu. Still open: **#116**, persisting learned words in the `.burl`
— "Add to dictionary" works and forgets at the end of the session.

**Three bugs in #115, and two of them existed only in the real input
path.** This is HANDOFF's standing warning about scripted scenarios
paying out three times in one afternoon, so they are worth naming:

- **The right button was never polled in the editor.**
  `#handle_right_click` is called from `#update_tree`, which runs only in
  `Mode::Tree`, so the new body arm was unreachable by mouse — while
  `BURL_UI_SCRIPT`'s `right-click:x:y` step, which calls the handler
  directly, was perfectly happy. `#update_edit_body` now polls it too.
- **`#close_spell_menu` cleared the target the action needed.**
  `#update_spell_menu` closes the menu *before* dispatching the entry
  (the ordering `#update_context_menu` argues for at length), so every
  clicked suggestion silently did nothing. The target now outlives the
  close and `#replace_word!` guards instead, by checking the buffer still
  reads the word it is about to replace.
- **A new mode has to be recognised by everything that asks "am I
  editing".** `Mode::SpellMenu` is not `Mode::EditBody`, and
  `#structured_body_lines` returns nil only for the latter — so opening
  the menu swapped the body pane to its read-only structural rendering
  and the text **re-wrapped and slid around underneath it**. The caret,
  the selection band and the squiggles went with it. Reported from the
  outside as "the text slides around, maybe the wordwrap changes", which
  is exactly what it was.

  The fix is `App#editing_body?`, one predicate, used by every site that
  means "the editor is up" — the view/source swap, the caret, the
  selection band, the squiggles, the rich-text toolbar, the
  external-reload guard, the body-link click guard. Sites that genuinely
  mean the mode itself (the link picker's sync, the paste dispatch) still
  compare it directly. **The next mode opened over the editor is one line
  here rather than eight scattered comparisons** — that is the whole
  point of the predicate, and the reason its comment records the symptom.

All three were found by a person clicking, not by anything in this repo.
`spell-menu-open` and `spell-suggestion-applied` are the goldens that
would now catch the third one.

The decision that shapes the rest is that spellcheck is a **layer over
the buffer, not a token kind**. `SyntaxHighlighter` tokens are
non-overlapping by contract, and `## Teh heading` is a heading token
*and* a misspelling in the same three columns — a `:misspelled` kind
would either break that invariant for every consumer or drop every
misspelling inside a heading, a link or a bold run, which is most of
them.

Four things found by measuring rather than reading, all of which
contradict something that sounds obvious:

- **`@[Link("hunspell")]` does not link.** nixpkgs ships
  `libhunspell-1.7.so` with no unversioned symlink beside it, so the
  bare name fails at `ld`. `@[Link(pkg_config: "hunspell", lib:
  "hunspell-1.7")]` is what works; `hunspell.pc` lives in the **dev**
  output, which is also why `hunspellInputs` names `.out` and `.dev`
  explicitly — `pkgs.hunspell` alone is the **bin** output, so
  `${pkgs.hunspell}/lib` is a path that does not exist.
- **Affixes are per entry, not per rule.** `burl` is in the dictionary;
  `burl's` is not, because that entry does not carry the possessive flag
  while `note`'s does. The first draft of this asserted `burl's` passed
  — it does under the 2018 wordlist and not under the 2026 one the flake
  now pins, and the spec caught it. Both facts are pinned in
  `spell_spec.cr` so the next person meets them together.
- **`Hunspell_add` copies no affix flags.** After learning `zzzqqq`,
  `Zzzqqq` passes (hunspell's own capitalisation rule) and `zzzqqqs` and
  `zzzqqq's` do not. #116 has to decide whether a learned word takes
  endings; that is `Hunspell_add_with_affix` and an example word to copy
  from, deliberately not bound yet.
- **The two-stage word split is load-bearing.** Chunk on whitespace
  first, reject the chunk *whole*, and only then split into letters —
  because `https://example.com` reduces to `https`, `example` and `com`
  if you go straight to letters, all three correctly spelled and none of
  them a word anyone wrote. Same for `body_tokens`, `v1.3.0`, `+project`
  and `me@example.com`.

**The goldens were re-recorded, and the harness was deliberately not
configured around this.** The tempting cheap move was to have the harness
write `{"spellcheck": false}` for every scenario so no existing golden
moved. That is ticket #74's mistake in a new costume: #74 was the harness
*rasterising* differently from what users get, and a harness
*configuring* differently from what users get is the same divergence one
layer up — the render suite would then cover a configuration nobody runs.
So spellcheck is on in the goldens because it is on for users.

The bill was smaller than that argument makes it sound: **13 of 105
scenarios moved**, seven of them the settings panel growing a row (#117)
and six of them squiggles, at 24–28 pixels each. The re-record wrote all
107 and changed exactly those 13, which is also the check that nothing
drifted — a re-record that touches a scenario you cannot explain is the
thing to stop and look at.

`spellcheck-squiggle` and `spellcheck-off` are a matched pair: the same
buffer, the same script, the setting the only difference, so the two
images differ in exactly the 104 pixels of three waves. Their fixture ends
in a full stop and that is load-bearing — typing goes in at the top of
the seeded body, so `type:teh recieve adn` runs the last word into the
body's own first word as `adnStart`, which `Spell.words` skips as camel
case. The scenario would have quietly asserted two misspellings instead
of three.

**Speed is not the problem it looks like.** Every keystroke invalidates
the memo and re-checks the whole buffer, which sounds alarming for a
60 KB note. Measured against the pinned dictionary: 12 000 words is
1.9 ms all-known, 3.0 ms with a tenth of them wrong. That is a keystroke
frame, not a per-frame cost, and it is well inside the budget — the word
*extraction* is the same order as the tokenise that already happens
there. No ticket; if this ever does show up it will be in
`ui/bench/body_frame_bench.cr`, where the numbers above belong.


**`v1.3.0` is tagged and pushed**, a minor: the `.burl` format is
untouched but strikethrough, hard line breaks and a real bold face are
new capability rather than corrected defects. `VERSION` is the single
source — the flake reads it into `burlVersion`, every derivation's
`version` comes from there, and `BURL_VERSION` bakes it into the binary,
so a bump is one file. Verified rather than assumed after the edit:
`burl-ui-1.3.0`, `burl-mcp-1.3.0`, `burl-backend-1.3.0`, and
`burl-ui --version` agreeing.

**Nothing rich-text is built.** [ADR-0020](docs/adr/0020-rich-text-is-an-input-mode.md)
is Proposed and #98–#102 are its landable units. Read the ADR before
touching any of them; the short version:

- **#98 is a confirmed bug and goes first.** A toolbar click drags the
  selection's active end by a character, so `select → B → I` styles
  0–17 and 1–17. It is the *same* defect the Ctrl+click branch twelve
  lines below it already documents: the guard tests `pressed?`, true for
  one frame, while a real click is held for several, and the later
  frames fall through to the drag path. **Scripts cannot see it** —
  measured with xdotool on a private Xvfb, and the scripted path shows
  0–18/0–18, perfectly healthy.
- **`RichText.apply`'s own comment is wrong** where it says attributes
  cannot be cleared: `bold: false` passes straight through
  (`bold.nil? ? s.bold : bold`), so toggling B and I off is free. Only
  **colour** genuinely cannot be cleared, because `nil` is already the
  "leave it alone" sentinel every B press depends on (#101).
- **`TextEditor#select_word_at_primary` already exists**, private, used
  only by Ctrl+D — so double-click-to-select-a-word is wiring (#99).
  There is no select-all anywhere in the body editor.
- **The composed rich-text editor widget is deliberately not filed.**
  ADR-0020 §4 defers it: burl's rich text is entangled with
  `rich_spans` rebasing, `BodyDisplay`'s hidden-id mapping, `WikiLinks`
  and the `#flush_body!` protocol, none of which may cross into
  `raylib-widgets`. A `Button` (#100) does qualify and is filed.

Also open from the v1.3.0 work and unrelated to the ADR: **#95**
(richtext's B button still only recolours, while markdown's `**strong**`
gained real weight), **#96** (no oblique face, so `*emphasis*` is
colour-only), **#97** (a dangling richtext link is indistinguishable
from a live one).

**One method note worth keeping.** Two hypotheses died this session
because a control was run. The toolbar-click bug was first "the click
destroys the selection" — the selection band after clicking B is
byte-identical to a control that only drags, so that was wrong. And the
first drag probe found *no* selection at all, in the control too: three
`xdotool` calls complete inside one 16ms frame, so the gesture has to be
paced with `sleep` between mousedown, mousemove and mouseup or the app
never sees a drag. A real-input probe that skips the control can confirm
anything.

---

# Handoff — 2026-08-16 (the bold face, and three waves after v1.2.1)

**Tree clean, pushed, 105 render scenarios green.** Six tickets in four
merges on top of v1.2.1, all closed on the tracker: **#92**, then
**#64/#86**, **#24/#22**, **#77**. Nothing is tagged yet — the version
is still 1.2.1 and a bump is the obvious next housekeeping.

## burl loads a second font atlas, and that is the through-line

Everything below leans on it, so it is the thing to know first.
`Fonts.load_bold` loads DejaVu Sans **Bold** from the package the
regular face already came from, and `#draw_text`/`#measure_text` take a
`bold` parameter — a parameter and not a mode, because the drawn glyphs
and the measured width must come from one `(font, size, spacing)` triple
and a mode is a fourth way for those to drift. There is a **second
`MeasureCache`**: that class invalidates by comparing the font it was
handed against the last one it saw, which is right for one face and
pathological for two.

A second *face*, not a bigger atlas. `fonts.cr` had already run the
bigger-atlas experiment and written down why it lost, and #64's own
audit comment said so — a 40px atlas puts `MIN_FONT_SIZE` on the wrong
side of the 2x reduction `BASE_FONT_SIZE` exists to hold.

## `StyledSpan` grew four flags, and they are the layout vocabulary now

`bold`, `strike`, `hard_break`, `underline`. Each is a layout property,
which is why they are on the engine's record rather than in any one
producer:

- **`strike` is a flag and not a `SpanBox`** — a box *replaces* its
  text, and a strikethrough is the one case where something is painted
  over glyphs that still have to be drawn.
- **`hard_break` is never drawn.** `#wrap_rows` consumes it, so a table
  cell containing one works without `#append_table` knowing it exists.
- **`underline` is `strike`'s sibling** and is why #77 became possible
  (below).

**The rule-drawing primitive is `draw_rectangle`, never `draw_line`.**
HANDOFF's own note that `draw_line` rasterises differently between
hardware GL and llvmpipe is what made underlining look impossible; a 1px
filled rect over a span's placed width has none of that. Anything that
wants a rule in future should copy this, not reach for `draw_line`.

## What each wave actually changed

- **#92** split `app_structured_view.cr` (961 lines by then) into the
  engine plus `app_markdown.cr` and `app_todotxt.cr`. Pure move, 102
  goldens byte-identical. The file table is in the entry below.
- **#64** — h3+ headings drew at exactly body-text size. Headings are
  bold at every level now, and `HEADING_BUMP` still deliberately has no
  h3–h6 entry: `heading_size` is capped at `Fonts::BASE_FONT_SIZE` and
  `ROW_HEIGHT` caps it again, so size could never have carried this.
  `**strong**` and table header rows are bold too.
- **#86** — strikethrough and hard line breaks render. The ticket's
  other three bullets were *decisions*, and they are now written where
  the code makes them: **external URLs stay colour-only** (opening one
  means the hardcoded `xdg-open` that #94 wants to get behind a seam,
  not spread to a second caller), raw HTML stays literal text, footnotes
  keep their marker text.
- **#24** — creating a note opens its title field, whole title
  selected. `#begin_rename!` is shared by the `"rename"` action and both
  creates. Four of the five create-driving scenarios gained an `escape`
  so they stay pictures of their own subject; `sibling-created` is the
  one left in Rename mode and *asserts* the behaviour via `mode`,
  `rename_text` and `rename_select_all`.
- **#22** — `Settings.recent_labels` disambiguates only on collision, so
  the mktemp-dir harness still records a stable label. Six specs, in
  `settings_spec.cr` rather than a golden, because that is exactly the
  assertion the harness cannot make.
- **#77** — richtext wikilinks, below.

## #77's answer, because it will come up again

A richtext body's colours are **the user's**. Drawing a link in
`MD_LINK`, or a dangling one in `LINK_DANGLING`, overrules a swatch
somebody applied to those characters, and burl still has no rule for
which colour system wins. The fix was to say "link" in a channel the
user does not own — an underline — so no such rule was needed. **A
dangling richtext link is therefore not distinguished, knowingly.**

Both views go through one splitter (`#rich_link_pieces`), and refs are
extracted from the **buffer** line then mapped with
`BodyDisplay.visible_col`. Scanning the visible line is shorter and
quietly undoes #42: the id is already gone from it, so every ref comes
back *unbound*, and unbound resolves by title — the fall-back #57
refused to add.

## Two traps that cost real time this session

- **A scenario's script is comma-separated, so pasted text may not
  contain a comma.** It fails loudly (`unknown script action`) but only
  after you have written the whole fixture.
- **A fixture can be consistent with the bug it is supposed to
  disprove.** The first hard-break scenario used sentence-length lines,
  where a hard break and an ordinary wrap put the text in exactly the
  same two places. Every line in the committed one is short enough not
  to wrap. Likewise the first richtext click scenario used the bound
  fixture's fake id, which `resolve_ref` correctly refuses to follow —
  producing a frame identical to #77 being unfixed.

## Next

The markdown thread's remaining pieces are **#87** (inline image
thumbnails) and **#93** (attachment chips), both inheriting #84's
`SpanBox` model — and #87 is burl's first GPU texture with a lifetime,
so it is a wave on its own, not a branch. The **perf cluster
(#65/#66/#67/#68/#53/#80) still needs re-scoping before anyone
implements against those tickets** — that warning below is unchanged and
still current. Also open: #94, #91, #83, #81, #79, #78.

---

# Handoff — 2026-08-16 (v1.2.1: four fixes landed)

**Tip is `v1.2.1`, tree clean, pushed.** A four-ticket wave shipped after
the markdown/desktop batch below, all merged and tagged:

- **#54 — two processes can open a non-WAL `.burl` at once** without one
  dying. Measured with a real forked second process: 23 deaths in 200
  simultaneous opens before, 0 in 400 after. `journal_mode=WAL` left the
  connect URI and became a retried pragma after `DB.open`, because the
  driver turns any URI-pragma failure into `DB::ConnectionRefused` with
  nothing to catch. Copies (`save_copy_to`/`publish_copy_to`) are made in
  WAL too, on a raw handle whose `sqlite3_close` return is checked — a
  silently-skipped close is the stranded `-wal`/`-shm` bug. The ticket's
  own diagnosis was wrong and is corrected in the code: `busy_timeout`
  is *not* uniformly bypassed; only the exclusive-lock upgrade inside the
  WAL conversion returns `SQLITE_BUSY` with no handler, which is why the
  failure is instantaneous and why an in-process lock-holder reproduces a
  *different*, slower failure both old and new code survive.
- **#18 — the visual-row clamp**, now shared by `#move_visual`,
  `#add_cursor_visual` (added by #63) and `#position_at` through the one
  bound `#visual_end_col` already computed. A committed golden was
  **photographing the bug** — `richtext-bold-over-bound-link` had the
  caret drawn on the row below where a drag ended; the rules caught it
  only because a `rich_spans` assertion moved with it.
- **#82 — the body pane draws its selection**, in every format. The only
  surface where a selection was invisible. Column math is in a new
  raylib-free `BodySelection` module (7 specs) because the risk is
  off-by-one and a golden can only say the picture changed; the manifest
  gained `body_selection` and the rules check each band is
  `most_common == HIGHLIGHT`, which catches a band drawn *over* the text.
- **#76 — the render harness** now prints each scenario's rules under its
  own name, not the previous one's.

Everything the sections below call "still open" that names **#54, #18,
#76** predates this wave and is superseded — those three are closed.
(#82 was inside #3's bullet list; still true that #3's *other* three
rich-text gaps are open.) The audit that produced #79–#83 also stands:
its findings on #65 (proposed fix would introduce a bug) and #68 (fix
already in the tree since `831b5ec`) mean the **perf cluster needs
re-scoping before anyone implements against those tickets.**

The markdown thread is the natural next work and has a **strict order**:
**#92 (split the renderers out of `app_structured_view.cr`) first**,
then #86/#87/#93 — landing those three into that file before the split
just makes the split harder. #87/#93 both inherit #84's `SpanBox` layout
model (an optional origin + a box payload on `StyledSpan`); do not invent
a second.

**#92 has since landed** (`6d0f279`), so that order is discharged and
#86/#87/#93 are next, in the layout it left:

| file | job |
| --- | --- |
| `app_structured_view.cr` | the engine — the `StyledSpan`/`StyledLine`/`PlacedSpan` records, `#place_structured`, `#draw_structured`, `#structured_link_at`, the wrap/`#coalesce` passes, `#widest_word`. Knows nothing about any format. |
| `app_markdown.cr` | the markdown producer and the `MD_*` palette |
| `app_todotxt.cr` | the todo.txt producer. Named its own `TODO_*` colours until #173; draws in `Palette` roles now |
| `app_rich_text.cr` | the richtext producer, unchanged — it is the precedent the other two were named after (a producer beside its raylib-free parser) |

So **#86 and #87 land in `app_markdown.cr`**, and the `SpanBox` they
build on is in the engine, where it is now visibly a layout primitive
rather than a markdown one. **#64** (h3+ headings drawn as body text) is
`#append_block`'s `HEADING_BUMP` lookup, also in `app_markdown.cr` now.

The split was a pure move: every non-comment line of the old file is in
the three new ones, and all 102 goldens came back byte-identical — the
only check worth trusting for a refactor claiming to change no pixels.
Two judgement calls in it that a later reader might otherwise undo:
`#widest_word` sits in the engine rather than beside its only caller,
because its comment's claim that it agrees with `#wrap_rows` about what
a word is "by construction" is only checkable while the two are read
together; and the `MD_*` colours stayed in `app_markdown.cr` even though
`app_rich_text.cr` aliases three of them into `RT_TEXT`/`RT_BOLD`/
`RT_ITALIC`, because an alias naming its origin says "the same colour on
purpose" more cheaply than a neutral third home does.

---

# Handoff — 2026-08-16 (markdown rendering, and a desktop entry)

**The markdown view renders tables and highlights fenced code** (#84,
#85), and **burl installs itself into a desktop menu** with an icon, a
`.desktop` and a mime type. Also on paper but unbuilt:
[ADR-0019](docs/adr/0019-a-window-layer-inside-one-window.md), a window
layer, with #87–#92 filed against it.

## The layout model #84 chose, because three tickets inherit it

`StyledSpan` gained an optional `x` (explicit origin, relative to the
line's left edge) and an optional `SpanBox` payload (`dy`/`w`/`h`, a
filled rectangle drawn instead of glyphs). **A table is still a list of
ordinary `StyledLine`s.**

Making a table its own line kind was rejected, and the reason is the hit
test rather than tables: a second line kind forks `#place_structured`
into a text path and a table path, and `#structured_link_at` walks that
method's output — so it would end up agreeing with whichever branch it
happened to agree with. Instead `#span_width` is the single answer to
"how wide is this span", and drawing, placement, hit test and
`DrawnLink` width all go through it.

What that hands the follow-ons, recorded here because it is the whole
point of doing #84 first:

- **#86 (strikethrough)** gets its drawing primitive for free. One font
  face cannot strike anything through; a 1px `SpanBox` over the run is
  what a strike is.
- **#87/#91 (images)** get a block that is not a line of text: same
  explicit origin, same `dy`/`w`/`h` inside the row band, same
  `#span_width` advance. An image is one more optional payload on the
  same record.

**Rows stay on the fixed `ROW_HEIGHT` grid.** What varies is how many
grid rows one *table* row occupies — a cell that does not fit wraps, and
the table row is as tall as its tallest cell. That keeps `DrawnLink
h: ROW_HEIGHT` honest and leaves virtualisation a row count.

**Overflow is shrink, then wrap, then clip**, decided rather than
inherited: two widths per column (max-content and min-content), surplus
shared in proportion to what each column still wants. Horizontal scroll
was rejected because it would be the only horizontal scroll in the body
pane, needing a second offset the plain path, the editor and the hit test
would all have to learn.

The min-content half was **found by the first recorded golden**, not
reasoned out: without it a squeezed column does not wrap, because the
wrapper leaves an over-wide word alone (right for a URL), and
`[[Getting` was drawn on top of the next cell's text.

## Rules are rectangles, and that is not a style choice

No box-drawing characters and no `-`/`|` glyphs: `Fonts.load` rasterises
raylib's default 95-glyph ASCII set, so U+2500 draws as the fallback box.
Column rules are 1px × `ROW_HEIGHT` repeated per row so they tile into
continuous verticals; the header separator is a full-width 1px rect at
`dy: ROW_HEIGHT - 2`, costing no row of its own.

## `fence_info` is deliberately unread (#85)

`SyntaxHighlighter` gained `tokenize_code`, a second entry point rather
than a per-language set — so the ```` ```crystal ```` tag is parsed,
available, and ignored. That is written in the two places that point at
each other *and* photographed: the new scenario puts a `crystal` fence, a
bare fence and a `wombat` fence in one frame, so "the tag is ignored" is
visible rather than only asserted. The structural view reads
`App::TOKEN_COLORS` rather than declaring a second palette beside
`MD_CODE`.

## The desktop entry lives in the package, not in anyone's config

home-manager collects `share/applications` and `share/icons` out of a
package, so a config that already installs burl needs **no change** — the
entry has to ship from here. `bin/burl` is a symlink beside `burl-ui`,
made *after* `wrapProgram` so it resolves to the wrapper.

Three things checked rather than guessed: `StartupWMClass=burl` is read
off the running binary with `xprop` (`WM_CLASS = "burl", "burl"`); `Exec`
is an absolute store path, because a launcher does not inherit a shell's
PATH; and the mime type is a `sub-class-of application/vnd.sqlite3` at
higher magic priority, which is honest about ADR-0011 — a `.burl` really
is a SQLite database.

**Flake trap that cost a build:** flakes copy only **git-tracked** files,
so `ui/assets/*` failed as "no such file" until `git add`ed.

## A window layer was proposed and rejected the same day

[ADR-0019](docs/adr/0019-a-window-layer-inside-one-window.md) is
**Rejected**, and worth reading anyway — the reason it was rejected is
worth more than the design was.

Inline images arrived with a viewer attached: click a thumbnail, several
open at once, a footer list closes them. That is a window manager, and
the ADR worked out what burl would have to grow to have one (z-order,
focus, N manifest regions, a hit test before mode dispatch).

**The better question was whether burl should show the image at all.**
`App#open_attachment` (`app_attachments.cr:501`) has handed attachments
to `xdg-open` since attachments landed — extracting a `sqlar` or chunked
blob to a temp file, and launching a `shortcut` from its own path so the
user edits the real file rather than a copy. The mechanism was already
built and already documented; the ADR proposed a window manager beside
it.

So burl keeps the link, the storage and the optional inline placement,
and the OS shows the picture. #88/#89/#90 are closed won't-fix, #87 keeps
the thumbnail half, and #93 is the general case — a chip for any
attachment.

Two findings in that ADR outlast its rejection and are why it is kept:
**raylib exports only `InitWindow`/`CloseWindow`**, so a second OS window
means a second process (against ADR-0012 and ADR-0015's `flock`); and
**burl's input model has no z-order on purpose** — every surface is a
mode, `#modal_overlay_bounds` returns exactly one rectangle, and
`nuklear.cr` said out loud that burl "has no event-propagation system and
doesn't want one".

## macOS and Android, measured rather than assumed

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

## Scenario counts in prose go stale

`CLAUDE.md` said 91 and this README said "Twenty-one" while the real
number was 99; two agents in a row noticed and both deliberately left it
rather than collide. Count it —
`grep -cvE '^\s*#|^\s*$' ui/spec/render/scenarios.tsv` — rather than
trusting either line.

---

# Handoff — 2026-08-16 (the wikilink cluster, and key repeat)

Six tickets, in two waves: **#57, #58, #61, #62, #63** (everything that
had gone stale in links since #43 made the id authoritative), then
**#52**. All closed. What is worth carrying forward is mostly what the
work *found*, since three of the six tickets turned out to describe the
problem imprecisely.

## Three tickets were wrong about themselves, in instructive ways

- **#58 said `WikiLinks.targets` had a caller. It had none.**
  `app_context_pane` migrated off it in #42, and `Notes#sync_links!`
  carried the same six lines with its own comment arguing them — so the
  module's helper held the pre-#43 rule with nobody using it, beside two
  copies of a better one. Now `.distinct(body)` returns `Ref`s and both
  copies call it.
- **The obvious dedupe key was wrong.** `{id, target}` is the natural
  reading of "dedupe by resolved id", and a spec written for #58's *own
  opening complaint* — two spellings of one renamed note counted twice —
  fails against it, because adding the id is strictly more
  discriminating and so fixes only the other direction. The key is
  `Ref#identity`: **the id when there is one, the text when there is
  not.**
- **#57's "fall back to the title" would have been a bug.** A bound link
  now resolves by id and *only* by id, mirroring `Notes#resolve_ref`
  rather than inventing a second rule. Its refusal to fall back is the
  point: in a subtree export a stale title could anchor a reader at a
  note the link never named, while looking entirely correct.

## The one check no picture can make

`@rich_spans` are offsets into the stored `body`. Re-basing them in place
renders correctly, passes every pixel rule and matches the golden —
while walking the note's formatting 34 columns left every time it is
drawn. So the manifest now carries `rich_spans` as `#flush_body!` would
write it, and the richtext scenarios pin the **id-inclusive** offsets.

Worth generalising: a golden proves what was painted, never what was
stored. Anything where the display is a projection of persisted state
needs the state in the manifest, not just the pixels.

`RichText.hide` is `RichText.shift` with the insert half empty — hiding
a run *is* a deletion — folded **backwards**, because every cut is stated
in the original body's offsets and applying the earliest first would
invalidate the rest.

## Why #62 and #63 compose, since they landed independently

Both touch the caret machinery and neither tested the other. They are
safe by construction rather than by luck: `#atomic_link_at` (what #63's
`Ctrl+D` filter consults) asks `WikiLinks.on(line, pos.col)` and checks
`bound?` — it knows nothing about format or hidden runs, so it never
depended on the exemption #62 removed. And `#rich_hidden_cuts`
deliberately lifts the existing `#body_hidden_runs` rather than deriving
a second scanner that would have to keep agreeing with it.

#63's shape is worth keeping in mind for the next one of these: it
refuses an occurrence rather than snapping a caret out of it, because a
*selection* with one end inside a hidden run has no honest place to be
snapped to. `raylib-widgets` gained `#move_each` and a block on
`#select_next_occurrence` and still knows nothing about wiki links —
242 specs in under 2 ms, no GPU.

## Input, which is where the time actually went

`xset r off` **is a no-op on this host's Xvfb** — it returns 0, `xset q`
still reports `auto repeat: on`, and `xev` still counts ~10 KeyPress
events for a one-second XTEST hold. The bullet further down that told you
to rely on it is corrected in place. It does not change #32's conclusion
(GLFW enables XKB detectable autorepeat, so a server repeat reaches
raylib as `GLFW_REPEAT`, never as a fresh press — which is *why* #32's
bug existed with autorepeat on), but the harness must not rest on it.
**A/B against a binary built from the pre-change tree is the evidence
that holds**: `git stash` + `nix build .#burl-ui -o result-base`, then
the same hold on the same display. Baseline moves one row; patched moves
eighteen.

Two more that each cost an hour, one of them mine:

- **Chorded keys need the modifier held across several frames.**
  `xdotool key ctrl+e` does nothing at all — the app polls modifier state
  per frame. `keydown ctrl` / `sleep 0.5` / `keydown e` / `keyup e` /
  `keyup ctrl` works.
- **Plain keypresses drop often**, perhaps a third arriving in bursts.
  Verify each step landed rather than assuming a sequence arrived. A
  dropped keystroke is indistinguishable from a feature that does not
  work, and it reads as the latter every time.

## Still open from this batch

- **#77 — a `[[link]]` in a richtext note is drawn as ordinary prose**
  and clicking it does nothing in either view. Pre-existing, and sharper
  now the id is gone, since the text no longer looks like machinery. Not
  a one-liner: colouring it `TOKEN_COLORS[:link]` would overrule a
  swatch the user applied to those same characters, and there is no rule
  yet for which colour system wins.
- **#78 — the file browser's rows are invisible to the render
  manifest.** It declares a `file_browser` region but records no
  `@drawn_rows` and has no object beside `find` and `link_picker`, so
  nothing can assert which entry is selected. Verifying #52's browser
  half had to be done by scanning a PNG for the highlight colour.
  `link_picker` is the precedent — #41 added it for this reason.

Also noted, not ticketed: `[[a [[]]` used to be a link to `a [[` and is
now nothing (strictly better, but a behaviour change nobody's ticket
names), and `add_cursor_below`/`add_cursor_above` exist in the shard
bound to no key — now safe by construction, but nothing exercises them.

---

# Handoff — 2026-08-16 (Nuklear removed)

**There are two UI toolkits now, not three.** Nuklear is gone —
[ADR-0018](docs/adr/0018-remove-nuklear-two-toolkits-not-three.md),
implemented as #70 (context menu), #71 (file browser) and #72 (the
teardown). `ui/src/burl_ui/nuklear.cr`, the `nuklear-lib` derivation and
both `fetchFromGitHub` pins are deleted. The rule from here: **raygui for
stock form controls, `raylib-widgets` for anything with burl-specific
behaviour.** Sections further down still describe the three-toolkit world
and are marked superseded where they do.

`#12` (migrate the settings form *onto* Nuklear) is closed won't-fix — it
had the right complaint pointed the other way. `#5` (a theme system) is
unblocked and smaller for it: one palette instead of two, since Nuklear's
chrome was styled through `nk_style_*` and could never have been reached
from a raygui theme.

## Why it went, since "the menu looked wrong" undersells it

The trigger was cosmetic — the context menu drew in raylib's built-in
bitmap font under dark-grey chrome — but the argument was not. Nuklear
landed 2026-08-10 for two overlays. Every panel built *after* it — find
and attachments and the CONTEXT pane (08-11), the link picker (08-15) —
was hand-drawn on `Scrollbar` + `each_visible_list_row`, and not one
reached for it. It never displaced the hand-drawing; it added a second
look to it, plus a 238-line FFI binding with a live ABI hazard
(`NK_INCLUDE_STANDARD_BOOL` is what makes every `Bool` return correct), a
from-scratch nix derivation because nixpkgs has no `nuklear` attribute,
and a second input path that had to be hand-sequenced every frame.

ADR-0018 states **the bar a future C toolkit must clear**, so the next
candidate gets judged rather than adopted: packaged in nixpkgs *or*
rendering through burl's own renderer; drivable by `BURL_UI_SCRIPT`;
leaves the widget state machine headless. Surveyed against it and
rejected: microui, clay and cimgui (no nixpkgs attribute), imgui (C++,
unbindable without cimgui), `nativefiledialog-extended` (packaged, but
detects its own input — the same objection that killed
`nk_contextual_begin`).

## Two things Nuklear was doing incidentally, found by removing it

Both are the "second input path" claim showing up as concrete bugs, in
the *removal* direction. Neither was visible until burl owned the frame.

- **`UpdateNuklear` drained `GetCharPressed`.** Without it, a letter
  typed at the file browser sat in raylib's queue and surfaced in the
  body editor on the first frame after the panel closed — possibly
  minutes later. `#update_file_browser` now drains explicitly, and the
  comment there says why, because this is exactly the kind of behaviour
  that reads as gratuitous until it regresses.
- **The mouse wheel was dead the moment burl owned scrolling.**
  `Scrollbar#ensure_visible` runs in the *draw* pass and undoes the
  update pass's offset on the same frame, so the wheel scrolls to the
  edge of the selected row and stops. Fixed in the browser with a local
  follow flag, then everywhere by **ticket #75**, which moved that flag
  into `Scrollbar` — see the section below.

## The wheel, everywhere (#75)

`Scrollbar` owns the wheel-versus-selection fight now. `#follow(index)`
replaced the per-frame `#ensure_visible(selection)` in the tree, the
find panel, the wikilink picker, the file browser and the body pane;
`#scroll` (the wheel) drops following, and following comes back the
moment the followed index *changes* — so a key, a click, creating a
note, an undo or a search re-running under the list all re-arm it with
no call site remembering to. `#follow!` is the explicit re-arm, and it
exists for the presses that leave the index alone: Right expanding a
row in place, Down on the last row of a list, a character typed into
the middle of a line. `@file_browser_follow` is gone; there is one
mechanism, not four.

Two things worth knowing:

- **The body pane had it too**, in `Tree` and `EditBody` both, and no
  ticket said so. `#draw_structured`'s comment had noticed half of it
  ("the plain path re-pins the offset to the cursor's line, which is
  always 0") and read it as a quirk of that path rather than the same
  bug.
- **The wikilink picker had no wheel handler at all**, so its half of
  #75 was unobservable until one was added: the wheel over an open
  dropdown was the *body's*, which scrolls the text and therefore drags
  the dropdown across the screen, since the box is positioned from
  `caret_y` every frame.

Verified with `xdotool` on the real display, since no render scenario
can turn a wheel: in the tree, the find panel, the picker and the
browser the wheel now scrolls past the selection and stays there, and
Down (or a click, or Enter creating a note, or Right expanding a row)
snaps the view back to it. `nix flake check` green, no golden moved --
which is exactly what a scripted harness *can* say about this and all
it can say.

## Verified live, not inferred

Driven with `xdotool` against the real binary on a real display, because
`BURL_UI_SCRIPT` dispatches straight into `build_actions` and is
structurally blind to all of it:

- Right-click opens the menu; clicking `[ ] plain` moved the column,
  re-rendered the body as plain text and set the footer to
  `unsaved - autosave in 3s` — mouse to `set_selected_format!` to the
  tail autosaver, end to end.
- Browser: single click selects, double-click navigates in and out with
  the came-from row selected, Cancel closes, confirm creates and switches
  databases (a mid-draw `reset_to!` is safe).
- Typing at the browser then Escape leaves the body unpolluted — the
  drain above, checked rather than assumed.
- `nix flake check` green after *each* of the three merges, not only at
  the end. No golden moved in #72.
- The binary carries **zero** `nuklear` strings (`strings` on the
  not-stripped ELF), the link line has no `-lraylibnuklear`, and stderr
  never prints `NUKLEAR: Initialized GUI` — the string this file
  originally used to confirm Nuklear was live.

`xdotool` facts that cost time here, worth knowing before concluding the
app is broken. **Read the first one before writing any script that
searches for a window.**

- **Never find burl's window by name substring.** `xdotool search --name
  burl` matches *other people's windows*, because `#open_attachment`
  extracts to `/tmp/…burl-attachment-…/` and hands that path to
  `xdg-open` — so any editor holding an attachment has "burl" in its
  title. In the #82 session a script matched a Sublime Text window that
  way and typed a test string into somebody's open document before
  noticing. Nothing was saved (no Ctrl+S was ever sent) and one Ctrl+Z
  reverted it, but the next one might be typing into something that
  autosaves.

  Match the **pid you launched** and `--name '^burl$'`, and **abort
  rather than guess** when the result is not exactly one window. burl's
  own `WM_CLASS` is `burl`, confirmed with `xprop`, so
  `xdotool search --pid "$PID" --name '^burl$'` is the reliable form.

  Also: use a **private Xvfb**, not `:0`. `:0` is the user's real
  desktop, and a stray click there lands on whatever they were doing.
  Note `-displayfd` can silently pick `:0` if the environment already
  points at it — check which display you actually got.
- **`click` and `key` send press+release too fast for raylib to latch.**
  Use `mousedown` / `sleep 0.3` / `mouseup`; the wheel is button 4/5.
- **`xdotool key --window <id>` is unreliable; plain `xdotool key` is
  not.** The `--window` form sends a synthetic `XSendEvent`, and roughly
  two thirds of them were dropped — 40 Return presses created 15 notes.
  Without `--window` it goes through XTEST as real input and lands every
  time. A dropped keystroke looks exactly like a feature that does not
  work: a snap-back-to-selection check "failed" twice this way before
  the input path was suspected rather than the code.

Related, from the same debugging: `pgrep -f burl-ui-wrapped` finds
nothing even while burl is running, because the nix wrapper `exec -a`s
argv[0] to `result/bin/burl-ui` and `comm` truncates to the 15-character
`.burl-ui-wrappe`. Match `result/bin/[b]url-ui` instead.

## Gotchas this batch added

- **All three render entry points pin software GL now (#74, fixed —
  no workaround needed).** `softwareGlPreamble` used to start its Xvfb
  only when `DISPLAY` was unset, so the hermetic check rasterised
  through llvmpipe while both `nix run` apps used whatever GL the host
  had. On this desktop that is **256 pixels of every frame**, one of
  which landed in the undeclared gutter and failed a rule on all 91
  scenarios. The false alarm was the mild half: `update-render-golden`
  would have recorded 91 subtly different PNGs encoding one machine's
  driver, silently. `verify-render` keeps `BURL_RENDER_HOST_GL=1` to ask
  the host-driver question deliberately; `update-render-golden` has no
  opt-out, because what it writes is compared byte-for-byte elsewhere.
  **ADR-0013's "byte identical across drivers" claim was false** and is
  corrected in place there — exact-pixel goldens are honest because the
  rasteriser is pinned, not because hardware agrees with llvmpipe.
- **Agent worktree base commits are not predictable.** In this session
  the two wave-1 worktrees were cut from current `master` and the wave-2
  worktree from the session-start HEAD, three commits stale — same tool,
  same flags. Brief *every* worktree agent to `git reset --hard master`
  first, and for delete-heavy work name a commit subject it must see in
  `git log` before starting, so a wrong base fails loudly. An agent
  deleting "dead" code from a stale base looks entirely correct and is
  wrong.

## Still open from here

All three tickets this batch created — #73, #74, #75 — are closed. What
came out of closing them:

- **#76 — the render harness prints each scenario's rules block under
  the *previous* scenario's name**, because `$RENDER_RULES` writes its
  verdict to stdout before the harness echoes `ok`/`FAIL`. With 92
  scenarios and one failure this is actively misleading, and the wrong
  reading looks perfectly self-consistent — `grep -A` makes it worse.
  It cost one wrong diagnosis during #73.
- **`Scrollbar#offset_for_thumb_position` still has no consumer** — no
  thumb drag is wired anywhere. Not a ticket, because nothing is
  pending; but whoever adds one should note that a drag wants `#scroll`'s
  treatment (it stops the view following) and not `#scroll_to`'s, and
  `#scroll_to`'s comment now says so.

The three occlusion/manifest scenarios are worth understanding before
touching the render rules: occlusion's effect is to **remove** checks,
so a missing `modal_overlay_bounds` arm makes the rules go quiet rather
than go red. That is how #73 survived unnoticed, and it is why
`row N rendered_as occluded` now exists — it turns "these checks were
skipped" into a claim that can be wrong.

---

# Handoff — 2026-08-15 (bounded contexts, docs only)

The repo's bounded contexts are now drawn:
[`docs/design/0004-bounded-contexts.md`](docs/design/0004-bounded-contexts.md)
plus four C4-PlantUML diagrams under `docs/design/c4/` (render with
`nix run nixpkgs#plantuml -- -tsvg docs/design/c4/*.puml` — verified, the
bundled C4 stdlib, no network includes). **Nothing was extracted or
moved**; the doc's stance is boundaries-documented-until-a-second-consumer
-exists, and it names the trigger for each seam worth cutting (the
container/domain split inside `database.cr`, the spec-held
`RichSpans`/`RichText` duplication). It also holds the outline for the
separate future UI-composition project — the spec-driven layer over
`raylib-widgets` and the `build_actions` verb table — which lives there
as C4 diagrams until it earns a repo. Purity claims in its inventory
table were verified against `require` lines this session, not inherited
from comments.

---

# Handoff — 2026-08-15 (wave 3: blocks)

## A block is a line, and that is what made part 3 affordable

ADR-0016 part 3 is built. `notes.body` is now **materialised by trigger**
from a `blocks` table, the editor persists **per block**, and #40 and #46
are both closed. Schema is at `PRAGMA user_version` **5**.

### The reframing, because it is the whole reason this was tractable

The ADR and #46 both sized per-block editing as the largest item in the
design, assuming the Logseq/Notion model — a pane of separately-edited
boxes with find, undo and selection rebuilt to span them.

**The code said otherwise.** `TextEditor` already modelled its buffer as
`@lines : Array(String)` with "no element ever contains a newline", every
mutation a whole-line assign / `insert` / `delete_at`, and undo a snapshot
of `@lines.dup`. So with **a block defined as a line**, the correspondence
is *structural, not matched*: no heuristic, no diffing across versions, and
none of #46's three hard requirements is affected, because the buffer stays
one flat buffer. The editor carries a parallel array of ids through the
same three operations it already performed.

That is why the thing the ADR called "the item that decides whether part 3
happens at all" took one agent and a day.

### The rules, and where they are enforced

- `body == blocks.map(&.text).join("\n")`, **losslessly**. A blank line is
  a block with empty text, not an absence; `""` is exactly one empty
  block. 15 awkward bodies are specced (trailing newlines, runs of blanks,
  CRLF, text mimicking the hash framing).
- Block ids are the **same generator as notes** (UUIDv7, 32 lowercase
  hex). A per-note counter was rejected: two devices appending offline
  would collide on precisely the merge blocks exist to enable.
- Block ordinals are **`Burl::SortKey`**, the same fractional index
  sibling order uses, so block order converges by the same mechanism.
- **A split keeps the id on the upper half; a join keeps the upper line's
  id.** The second is the first read backwards, so Enter-then-Backspace is
  an exact identity on ids. Deliberately not a rule that switches on
  `p.col` — a column-dependent rule is the heuristic this exists to
  delete.
- Two invariants are asserted after **every** mutation `Notes` offers:
  `Blocks#desynchronised` (a hand-edited `notes.body` no longer moves the
  hash, so it would otherwise be invisible) and `Merkle#consistent?`.

### What stock `sqlite3` actually said, since the ADR flagged the hazard

- `PRAGMA recursive_triggers` is `0`, **and it was never the load-bearing
  part**: OFF blocks only a trigger re-entering *itself*. A different
  trigger fires normally from inside one, which is why the materialising
  trigger does fire `notes_set_updated_at` and `notes_fts_au`.
- `notes_fts` stays in sync — verified with a real search after a block
  edit plus an `integrity-check`, not by reading the trigger.
- `COALESCE` is required: `group_concat` over zero rows is NULL and `body`
  is `NOT NULL`, so deleting a note's last block raised without it.
- The subquery form is used rather than `group_concat(x, y ORDER BY z)`,
  which needs SQLite **3.44 to parse** — and ADR-0011's ladder found
  Python shipping 3.37. Unparseable DDL means an unopenable `.burl`.

### Costs, measured

A one-line edit in a 1000-line note writes **one** block row, down from
1006 through the old whole-note path. **Wall clock barely moved** (13.3 ms
either way) and that is the finding: what a flush still pays is per-note
work neither path avoids — the whole-note `group_concat`, the `notes_fts`
reindex behind it (which #67 shows runs *twice*), and a Merkle rehash that
writes an `object_edges` row per block (#68). Those three are the 13 ms.
Materialisation itself took a one-line edit from 2.82 ms to 13.31 ms at
1000 lines; it rides the debounced autosave, not a keystroke.

`blocks_deferred` exists because SQLite has no statement-level trigger:
rewriting 1000 blocks materialises per row at **1757 ms** versus **4.9 ms**
inside a deferring window. Empty at rest is the safe state, so a stock
`sqlite3` edit still materialises.

### Two things that bit, worth not rediscovering

- **A first-draft trigger materialised only `NEW.note_id`**, so moving a
  line between notes left the source note's body still containing it.
  Found by the sqlite3 probe, not by a spec.
- **`EditController`'s undo had to capture blocks.** Without it a deleted
  note came back textually perfect with a *different hash* — every peer
  seeing every block deleted and recreated. `#restore` takes a `blocks:`
  argument for this, and the spec asserts `Merkle#hash_of` is identical
  across delete→undo, not just the text.

### Still open here

`rich_spans` are **still on `notes`**, whole-body. The `blocks` table has a
block-local column and the UI does not use it; moving rich text onto blocks
touches `RichText.shift`, `app_rich_text.cr` and the toolbar, and is its
own ticket. `links` block granularity is likewise unbuilt — and when it
lands, `#backlinks`/`#links_out` need `DISTINCT` or they return a note once
per mention.

### One more debugging note

Reading a live `.burl` with `immutable=1` shows **stale** data:
`wal_autocheckpoint=0` means committed pages sit in the `-wal`. Use
`mode=ro`.

---

# Handoff — 2026-08-15 (waves 1 and 2)

## Most of ADR-0016 is built now — read this before the section below it

The section immediately after this one says "the sync design is decided;
none of it is built". **That is no longer true and the paragraph is kept
only because its reasoning is still the reasoning.** Nine agents landed
parts 1, 2, 4, 5 and 8 in two waves, each in its own worktree, merged one
at a time with a full `nix flake check` after every merge.

Parts 3 and 6 — blocks-as-truth (#40) and the merge resolver — are
**deliberately still unbuilt**, and part 7's transport is unbuilt by
design. `#46` (per-block editing) is the item that decides whether part 3
happens at all, and nobody has attempted it.

> **Part 3 landed the same day** — see the wave 3 section at the top of
> this file. `#46` turned out not to be the excavation this paragraph
> expects, because a block is a line and `TextEditor` was already an array
> of lines. **Part 6 (the merge resolver) and part 7 (the transport) are
> still unbuilt**, and that half of this paragraph stands.

### What is true of the schema now, since the old section describes the old one

`PRAGMA user_version` is **4**, and `backend/src/burl/migrate.cr` is the
forward-only migration keyed on it, run from `Database.open`. The steps,
in the order they must run:

1. **v1** — `sort_key` REAL becomes a `Burl::SortKey` fractional index and
   every note gains `stable_id` (#44, #48). One table rebuild, because a
   column type change inside a `STRICT` table cannot be an `ALTER`.
2. **v2** — every resolvable `[[Title]]` gains its target's id (#43).
3. **v3** — the content-addressed object store and Merkle tree (#45).
4. **v4** — an index on `title COLLATE NOCASE` (#41).

**The v2-before-v3 order is load-bearing.** v2 rewrites body text and v3
hashes body text; building the tree first records hashes for bodies about
to change, which is wrong on every note of a file that has never synced,
and wrong silently — nothing compares a hash until a second device exists.

Three things worth not rediscovering:

- **`foreign_keys = OFF` during v1 has teeth.** `notes` is the target of
  four `ON DELETE CASCADE` keys, so the rebuild's `DROP TABLE` would take
  every link and attachment with it. Flipping that one word to `ON` fails
  five of `migrate_spec.cr`'s examples — measured, not assumed.
- **Each step is guarded by a structural check** (`stable_id_column?`,
  `table?`, `index?`) as well as by the version, because a database
  restored from `SqlExport` has the current schema and **no**
  `user_version` — the export dumps `sqlite_schema`, which carries no
  header pragma (#55 is the fix for that).
- Verified against a copy of a **real** `~/Documents/untitled.burl`, not
  only fixtures: version 0 → 4, all notes and links intact, three links
  bound, every `updated_at` byte-identical, polyglot tail rebuilt.

### The bug that only existed where two agents met

Worth reading even if you never touch sync, because it is the third time
this repo has produced one and the first time it was not a merge artifact.

#43 binds an id into every note already writing `[[that title]]` — it
rewrites **other** notes' bodies, through a raw `UPDATE` in
`#bind_link_ids!`. #45 hashes a note from that note's own mutation method.
Each is correct alone, each was specced alone, each passed `nix flake
check` alone. Together, every referring note kept a Merkle hash describing
a body it no longer had.

That is exactly the failure ADR-0016 part 5 chose hashes **in order to
avoid** — "a counter fails silently when one write path forgets to bump
it" — arriving anyway, through a write path that did not exist when either
half was written. `backend/spec/merge_intersection_spec.cr` is the guard,
and it fails both ways without the one `@merkle.touch!` in
`#bind_link_ids!`. #45's own guard spec could not have caught it: it was
written before #43 existed, so its fixtures have no wikilinks and the
check passed vacuously.

**The lesson for the next batch: a spec that asserts an invariant over
"every mutation" only covers the mutations that existed when it was
written.**

### Things that were tried and turned out to be wrong

Both were corrections to *this* document's or an ADR's stated plan, so
they are recorded rather than quietly fixed:

- **"Make `#save` atomic to an outside observer"** (ADR-0016 part 7) is
  not achievable and would not have helped. A ZIP is found by scanning
  backward from the end, so every save must rewrite the last bytes and no
  ordering leaves every intermediate state readable; write-and-rename
  swaps the inode under a live SQLite handle whose `-wal`/`-shm` are named
  from the path. And an observer copying tens of megabytes issues
  thousands of reads, so a file that changes *between* them tears even
  when every individual write was atomic. What a whole-file reader needs
  is a file that stops changing — a fresh inode. That is
  `Database#publish_copy_to`, and [ADR-0017](docs/adr/0017-atomic-publication-not-an-atomic-save.md)
  argues it. **A sync transport is pointed at a published path, never at
  the live `.burl`.**
- **"Stop letting a `Cmark::Node` outlive the walk"** does not fix #37.
  `markdown_lines` already did that and `html_export.cr` still does.
  Bounding *where* a wrapper is used says nothing about *when* it is
  collected: at the end of a walk the document and its children become
  unreachable in the same instant, which is precisely the unordered-
  finalizer case. `Markdown.parse` now returns a plain Crystal tree and
  frees the C tree inside one method under an `ensure`, so **no
  `Cmark::Node` is constructed and no finalizer is registered.** The bug
  is not rarer, it is untypeable — and parse-plus-walk got *faster*
  (2.350 ms → 0.962 ms at 60 KB), because a Boehm finalizer per AST node
  was never cheap.

### Numbers, all from committed benchmarks

Nothing here is an estimate; each has a `nix run` or a bench file behind
it.

| | before | after |
|---|---|---|
| idle CPU, 60 KB note, structural view | 121.8% of a core | 58.2% |
| text measurement, share of a 60fps frame | 19.4% | 1.2% |
| `TreeView#visible_rows`, 5000 rows | 1356 µs/frame | 0.01 µs |
| `resolve_title`, 5000 notes | 168 µs | 2 µs |
| markdown parse + walk, 60 KB | 2.350 ms | 0.962 ms |

`#35`'s cost showed up in profiles not as traversal time but as **garbage
collections triggered from inside the draw path**. And `#36`'s index needs
its collation **on the index** — an index on plain `title` is invisible to
a `= ... COLLATE NOCASE` lookup and the planner keeps scanning
(`EXPLAIN QUERY PLAN`, checked).

### Verified live, not inferred

The rule from earlier sessions still holds and earned its keep again:
`BURL_UI_SCRIPT` dispatches into `App#build_actions` and never touches
raylib's real keyboard/mouse pipeline, so scripted scenarios are
structurally blind to anything that only exists there.

Verified with real xdotool on a private Xvfb: key repeat at three hold
durations; the `[[` picker opening at the caret, its list navigated by a
held Down, and Enter creating a note and inserting a correctly bound link;
a bound link followed by mouse and by Ctrl+Enter after its target had been
renamed; atomic-token motion, whole-link Backspace and a byte-exact undo.

**Five xdotool traps, every one of which looks exactly like "the app
ignores input".** Four are new; they cost several agents real time:

- `xdotool windowfocus`/`windowactivate` on a WM-less Xvfb **silently
  stops every keystroke reaching raylib**. Leave focus alone: X input
  focus is PointerRoot, so keys go to the window under the **pointer** —
  and the window is centred, not at 0,0.
- `xdotool keydown K` and `xdotool keyup K` as **separate invocations** do
  nothing for a keysym outside the minimal keymap: xdotool binds a scratch
  keycode and unbinds it when the process exits. Use one invocation:
  `xdotool keydown K sleep 0.4 keyup K`.
- `xdotool key X` and `xdotool click 1` are **missed entirely** — raylib
  samples key and mouse state once per frame, and an instantaneous
  down-then-up falls inside one poll interval. Hold ~400 ms, or use
  `mousedown`/`sleep`/`mouseup`. This is not a burl bug and no human hand
  produces it.
- Typed *characters* arrive through raylib's queue, so `xdotool type`
  works where `xdotool key` does not.
- `xset r off` first, or X's own autorepeat is what you are measuring
  rather than burl's. **But check it took**: on this host's Xvfb it is
  accepted, returns 0, and changes nothing — `xset q` still says
  `auto repeat: on`, and `xev` still counts ~10 KeyPress events for a
  one-second XTEST hold (`xset r rate` and per-keycode `xset -r NN` are
  equally ignored). What saves the measurement anyway is that GLFW turns
  on XKB *detectable* autorepeat, so a server repeat arrives as
  `GLFW_REPEAT` and never as a fresh press — `IsKeyPressed` stays false
  through it, which is why #32's bug existed at all with autorepeat on.
  The way to prove that rather than assume it is an **A/B against a
  binary built from the pre-change tree** (`git stash` + `nix build
  .#burl-ui -o result-base`): same Xvfb, same hold, old binary moves one
  row and new moves nineteen. That is what #52 used.

One more, from the orchestrating context rather than an agent: the caret
starts at offset 0, where **Backspace has nothing behind it**. A harness
that holds Backspace without an `End` first reports zero deletions and
looks exactly like a broken feature.

### Assumed, not verified — check before relying on

- **`merkle_roots`' pinning API has no consumer.** Its shape is a
  judgement about what a fork point needs; #39/#40 are the first things
  that would validate it.
- **`icon` and attachments are outside the hash** (#60), so neither will
  ever sync. That was an omission in the field list handed to #45, not the
  implementation's.
- **`RichSpans` in `backend/` duplicates `RichText.shift`'s boundary
  rule**, because injection fires from the UI, from `burl-mcp` and from
  the migration, while `RichText` lives in `ui/`. Only a spec holds the
  two in step. If either changes, `backend/spec/rich_spans_spec.cr` is the
  thing that must change with it.
- **`demo_seed.cr` inserts with raw SQL**, so a demo-seeded database is
  Merkle-inconsistent until something touches it. `#ensure_hash` self-heals
  on first contact, so nothing breaks.
- **A fresh `.burl` is now 146.1 KB** (was ~104.8), from four object-store
  tables and two indexes. Worth knowing for "one portable file you can
  mail to somebody".

### What is still open, in the order it probably matters

`#40`/`#46` (blocks-as-truth and per-block editing) is the wave-3
question. `#56` — the CONTEXT pane's per-frame SQLite query — is now the
largest remaining frame cost, ~20 points of a core on a link-heavy note,
bigger than either cost #33/#34 removed. `#51` is a published-copy UI,
`#54` a pre-existing two-process WAL race that `VACUUM INTO` output makes
reachable, and `#59` two upstream bugs in `cr-cmark-gfm` worth reporting.

> **Superseded by wave 3**: `#40`, `#46` and `#56` all closed. `#56`'s
> figure was also wrong in a way worth carrying — the cost is driven by
> the size of the notes linked *to*, because `links_out` is `SELECT n.*`
> and materialises each linked note's whole row. 131 links to small notes
> is ~5 points, not ~20. `#51`, `#54` and `#59` are still open and still
> accurate.

---

## The sync design is decided; none of it is built

**This section is superseded by the one above** — it was written before
the implementation waves and is kept because the reasoning it records is
what the code was built from. `v0.3.0` is tagged at the MCP work below
plus [ADR-0016](docs/adr/0016-sync-stable-ids-and-content-blocks.md).

Read the ADR before touching tickets #38–#49; this section is only the
orientation around it.

### Start at #48, and understand why

**#48 (a stable note identity that is not the rowid) blocks everything
else.** `notes.id` is a rowid, so two offline devices both create a note
and both get id 42. Three tickets embed that value where it cannot be
quietly changed later: #43 writes it into **body text** as
`[[Text::id]]`, #44 needs a device identity for its ordering tiebreaker,
and #45 hashes it. Getting this wrong does not fail loudly — it puts wrong
identifiers inside durable user prose, discovered on the first sync.

Then #44 (fractional sibling ordering, small and self-contained, fixes a
problem that exists today), then #45 (the Merkle store, buildable and
testable with **no networking at all**).

### The decision in one paragraph

Palm Pilot, not Dropbox: devices usable offline, meeting on the LAN,
with Box/Drive/rsync as *transports* rather than substitutes. Links carry
a stable id in both halves (`[[Text::id]]`) so renames stop breaking them.
Blocks become the source of truth with `notes.body` materialised from them
by trigger. Change tracking is a content-addressed Merkle tree. Merge is
three-way over blocks with a resolver for genuine overlaps. **No OT** —
Google Docs' is the Jupiter model and assumes a server serialising one
linear history, which a serverless topology with week-long divergence does
not have. A text CRDT stays deferred, and blocks make adopting one cheaper
later rather than harder.

### Two positions were reversed mid-design

Both are kept in the ADR rather than deleted, because they are what the
decision was chosen against, and a future reader will otherwise re-propose
them:

1. **Per-device counters + per-peer watermarks + a tombstone table → a
   Merkle tree.** A counter fails *silently* when one write path forgets to
   bump it, and that invariant is spread across every mutation site; a
   hash is derived from content, so it lives only on the save path. The
   tombstone table went too: with a fork point, "present in base, absent in
   mine" already means deleted.
2. **Blocks derived from `body` → blocks as truth.** The objection was
   ADR-0011's recovery ladder, and it was answerable: a trigger-maintained
   `notes.body` keeps stock `sqlite3`, `notes_fts` (external-content over
   `notes(title, body)`) and every exporter working untouched. That removes
   heuristic block-matching, which was the design's worst fragility.

### Verified this session — do not re-derive

- **`nix flake check` passes** at `v0.3.0` (exit 0, all three suites).
- **`Notes#rename` does not rewrite bodies**, by explicit design — so
  renaming currently leaves every inbound `[[Old Title]]` dangling. That
  is the gap #43 closes.
- **`resolve_title`** is `WHERE title = :title COLLATE NOCASE ORDER BY id
  LIMIT 1` — an unindexed scan (schema.sql has only `notes_parent_id_idx`)
  that resolves duplicate titles to the lowest rowid, silently.
- **`WikiLinks.extract` requires a closing `]]` on the same line** and
  skips unclosed openers, so `.at`/`.on` see complete links only.
  Detecting an *open* `[[` for #41's dropdown is new parsing, not reuse.
- **`WikiLinks::Ref` already carries `start`/`size`.** Link position is
  computed and then discarded, because `links`' PK is
  `(src_id, dst_id, kind)`.
- **`#backlinks`/`#links_out` are plain `SELECT n.*`** relying on that PK
  for uniqueness — they need `DISTINCT` once links gain block granularity.
- **Two kinds of blue already ship.** `@dangling_links`, `dangling_link?`
  and the hand-cursor affordance in `app_body.cr` are the mechanism #42
  extends; it is a change of predicate, not new machinery.
- **Thirteen call sites consume body offsets, ~8 that matter** (two
  hit-tests, six `body_offset_of`, two caret; one is `demo_seed.cr`).
  Hiding the id is fiddly, not large — an earlier draft overstated it.
- **`footer.cr` already owns a transient status line** for database
  events (`Footer.drag_status`), which is where #42's "linked 3 notes"
  message belongs.
- **`settings.cr` deliberately keeps preferences out of the `.burl`** —
  "a setting should follow the person". #49 does not overturn that; it
  adds a per-key precedence chain (file > `settings.json` > default).
- **Neither attachment tier will hold an unowned blob.** `sqlar` requires
  a `note_id` and a CHECK-enforced `notes/<id>/<filename>` name;
  `files` rows are GC'd by `note_files_gc_delete` when nothing references
  them. #49's embedded fonts need their own table.
- **SQLite's session extension is available**: `nixpkgs#sqlite` 3.53.3
  reports `ENABLE_SESSION` and `ENABLE_PREUPDATE_HOOK`, and
  `backend/flake-module.nix` links `pkgs.sqlite`. `crystal-sqlite3` binds
  none of it (#47 spikes that).
- **Commit trailers now genuinely close tickets.** #28/#29/#30 closed on
  the push of `2abc476`, verified with `git log -1 --format='%(trailers)'`
  before pushing and by their disappearance from `hut todo ticket list`
  after. The hub project existing is what changed.

### Assumed, not verified — check before relying on

- **Android's `DocumentsProvider` refusing random-access writes.** This
  came from general platform knowledge and drives part of #38's argument.
  Confirm against current Android docs before building on it.
- **That per-block editing (#46) is tractable in the current body pane.**
  It is the largest item in ADR-0016 and the one that decides whether
  blocks-as-truth happens at all. Nobody has attempted it.
- **That Merkle object GC composes with ADR-0014's `#compact!`.** Named as
  a requirement, not designed.
- **That #33/#34 fall out of per-dirty-block re-parsing.** Plausible,
  unmeasured.

### A tooling note

`hut todo ticket edit <id>` opens `$EDITOR` on a "subject line, blank line,
markdown body" buffer — the same format `create` reads from stdin. To edit
a ticket non-interactively, point `EDITOR` at a script that overwrites
`"$1"`. Exiting non-zero aborts cleanly, which is how to inspect the
prefill without saving.

## An assistant can edit the notes now, while you are looking at them

Landed 2026-08-15 (tickets #28, #29, #30; ADR-0015). `burl-mcp` is a
Model Context Protocol server over the data library, so an assistant gets
real tools against a `.burl` — search, read, tree, backlinks, create,
append, rename, move, delete/restore, format — **at the same time as burl
has the file open**. Verified live, two processes on one file on a private
Xvfb, not inferred: a note created through a tool appeared as a drawn row
in the running app's manifest, and text typed into the body pane at that
same moment survived intact in SQLite.

Three things are worth knowing before touching any of it.

**The protocol half is small and the concurrency half is not.** MCP over
stdio is newline-delimited JSON-RPC — one compact object per line, *not*
LSP's `Content-Length` framing — with six methods that matter. The one
that is not obvious: **a client sends `server/discover` first** and only
falls back to the legacy `initialize` handshake when that fails to
validate, so the server must answer the probe `-32601`. Miss it and the
symptom is a server that simply never connects. Two error channels, and
conflating them is the classic bug: a *protocol* failure is a JSON-RPC
`error` the model never sees, a *tool* failure is a **successful** result
with `"isError": true`, which is the only channel whose text reaches the
model and therefore the only one it can recover from. Nothing but
messages may ever reach stdout; one stray `puts` corrupts the session.

**`wal_autocheckpoint=0` in `Database.connect` is load-bearing and
completely invisible.** ADR-0011's save is checkpoint → read `page_count`
→ truncate to `page_count * page_size` → append the tail, and the truncate
is a raw file operation on bytes SQLite has no lock on. SQLite's automatic
checkpointer fires on its own in *any* connection, so a second process
checkpointing between our `page_count` read and our truncate pushes pages
past the size we just measured and the truncate cuts committed data off
the end of the database. Turning it off makes `#save` the only thing in
either process that checkpoints, which is what the new `flock` around
`#save`/`#compact!` can then serialise. **With one writer, putting it back
changes nothing observable** — which is exactly how a future edit drops it
as dead weight and re-arms a database-eating race that only fires when two
writers meet. `backend/spec/concurrency_spec.cr` asserts the pragma value
directly for that reason; check it first if a `.burl` is ever found
truncated.

**`PRAGMA data_version` is how the UI notices, and its asymmetry is the
whole mechanism**: it moves when *another connection* commits and stays
put for the connection's own writes. So `App#detect_external_change!` can
tell "the assistant wrote" from "I wrote" without tracking its own writes
at all — the alternative needs every mutation site to remember to
re-baseline, which is the "one call site nobody remembered" bug this
repo keeps finding by hand. Measured rather than assumed: over 2000
simulated frames on the pooled handle it reported exactly one distinct
value, including across 20 of its own writes, which is why it reads
straight off `@db` instead of a pinned connection. If that ever stops
being true the symptom is a UI reloading every frame.

`App#reload_from_disk!` is a third thing next to two that already
existed and neither of which fits: `#reset_to!` re-reads everything but
deliberately destroys the user's place (it means "this is a different
file"), and `EditController#refresh` keeps the place but is one private
line that only touches the tree. The new one is same file, same place,
new contents — selection restored **by id**, because `replace_items`
clamps by index. Two rules on the body pane, both stated in ADR-0015: the
human's unflushed typing outranks the other writer (guarded on
`@body_autosaver.dirty?`, the same predicate the five existing
destructive paths use), and **the editor is never rebuilt while the caret
is in it**, because that would throw away the caret and scroll position
mid-keystroke. The invariant `#sync_body_to_selection!` documents — "in
Tree mode the pane is a read-only view that cannot have diverged from the
database" — is precisely what stops being true once a second writer
exists, and this is where it gets put back.

**The undo stack is cleared whenever a reload adopts something**, via the
new `EditController#clear_history!`. Not caution: the `Edit` closures
capture whole `Note` structs and replay through `Notes#restore`, which
reinserts *by explicit id*, so an undo taken after somebody else edited
those rows does not fail loudly — it silently writes the captured body
back over their work.

**The framing rule bit immediately, and the specs did not catch it.**
`tools/list` writes each tool's input schema through `JSON::Builder#raw`,
the schemas are indented heredocs because that is the only way they are
readable, and every newline inside one landed in the middle of the
response: **51 lines of output where there should have been 2.** The
symptom is as bad as it gets — `initialize` succeeds (it has no raw JSON
in it, so the server connects and its instructions load), then the client
reads a fragment of `tools/list`, cannot parse it, and waits forever for
the rest of a message that never comes. `claude mcp list` says
`Connected · tools fetch failed — MCP error -32001: Request timed out`,
and neither side logs anything. Fixed by round-tripping every schema
through the parser in `Tools::Definition#initialize`, which makes the rule
structural — a schema cannot be added in the wrong shape — and turns a
typo into a crash at startup rather than a corrupt stream.

The spec lesson is the more useful half. There *was* a framing spec, and
it checked a tool result carrying a body with real newlines in it, on the
reasoning that a body is the thing most likely to contain one. It missed
the only place in the codebase that writes raw JSON. **The rule belongs to
the transport, so it belongs to every message** — the spec now loops over
`initialize`/`tools/list`/`ping`/`server/discover`/a tool result/a tool
error and asserts each is one line and parses whole.

Two smaller things found on the way, both spec assumptions rather than
bugs: `Notes#ancestors` **includes the note itself** (breadcrumbs, root
first), and `wal_checkpoint(TRUNCATE)` empties the `-wal` but SQLite keeps
the file until the last connection closes — "zero bytes", not "absent",
is the real claim about a self-contained `.burl`. Also worth knowing
before writing a polyglot assertion: **Crystal's `Compress::Zip::File`
cannot read a `.burl` directly.** A ZIP's central-directory offsets are
relative to the start of the archive, and in a polyglot that is
`page_count * page_size`, not byte zero; `unzip` detects the prepended
data and rebases (that is its "attempting to process anyway" line),
Crystal's reader does not and seeks into the SQLite image. Slice the tail
off first. That is a property of readers, not of the file, and predates
all of this.

# Handoff — 2026-08-11

Written for context recovery after a `/clear`. Read this first. If this file
disagrees with an ADR or the code, trust the ADR/code. Two batches have
landed via parallel Opus subagents now — the rich-text/editor/formats batch
this file already documented, and a second one built from
`docs/design/mockups.html` rev 2 (footer chrome, settings expansion, a third
CONTEXT column, empty state, find-as-you-type, the system menu). Both are
fully merged, pushed, and `nix flake check` is green. The mockup batch's own
plan is at `~/.claude/plans/hazy-spinning-octopus.md`.

## What burl is

A personal FOSS successor to [myBase](https://www.wjjsoft.com/mybase_desktop.html)
— a tree/outline knowledge base where every node is both folder and note,
with rich attachments, cross-links, and export. Native desktop UI (raylib,
no webview), one language (Crystal), one portable `.burl` file per database.

## Where things stand

**A large batch landed this session via parallel Opus subagents, each in
its own git worktree, sequenced in dependency waves and merged back one at
a time with real verification at each merge** -- not just "the diffs
applied," a full `crystal spec` + `nix build .#burl-ui` + `nix flake check`
+ (for anything input-facing) a live `xdotool` pass after every single
merge, in this same session, by the orchestrating context, not trusted from
subagent self-reports alone. That discipline caught two real bugs that
*only* existed at the intersection of two otherwise-correct, independently-
verified worktrees -- see "Bugs only visible once separate worktrees met"
below. The plan this batch came from is still at
`~/.claude/plans/hazy-spinning-octopus.md` if the reasoning behind any of
it needs re-reading.

**Real X11 input testing is possible now, and it immediately found two
showstopper bugs no prior session could have caught** (`ibus`/XIM eating
every keystroke; Escape quitting the whole app -- both fixed, see "Verified
facts"). `nix shell nixpkgs#xdotool` (and `nixpkgs#xtrace`, an X11 protocol
decoder) work with no sudo needed on this host, superseding the earlier "no
xdotool, no python-xlib" finding -- that earlier finding was about the
plain package managers, nobody had tried nix itself. This matters because
`BURL_UI_SCRIPT` dispatches straight into `App#build_actions`/`#run_script`,
never touching raylib's actual keyboard/mouse pipeline, so every render
scenario was structurally blind to bugs that only exist in that pipeline.
Every item below that touches real input was verified live, not just
scripted -- and where it mattered, that live pass is what found the bug.

**The editor stopped being a mode you had to know about.** Selecting a note
shows its body immediately (`App#sync_body_to_selection!`, `app.cr`) --
`Mode::Tree` renders the body pane read-only, `Mode::EditBody` gives it the
caret, and that split (not "hidden vs shown") is the whole design. Clicking
into the body pane starts editing it (`App#handle_click`); clicking away or
changing the tree selection saves immediately, not just on the 1.5s
debounce. Fixed a real latent data-loss bug along the way: `Note` is an
immutable struct and `TreeView` holds a snapshot of them, so writing a body
to SQLite used to leave the tree's in-memory copy stale -- harmless while
the body was a hidden mode nobody re-entered often, live the moment
selection-driven reloading existed. `flush_body!` now re-snapshots
(`@tree.replace_items(@notes.all)`) every time.

**Text is a real antialiased TTF now** (`Burl::UI::Fonts`,
`ui/src/burl_ui/fonts.cr`) -- DejaVu Sans Regular from `pkgs.dejavu_fonts`,
referenced as a nixpkgs store path (never vendored as bytes, matching every
other native dependency here), baked into `packages.burl-ui`'s build via a
compile-time `{{ env("BURL_UI_FONT_PATH") }}` macro with a matching runtime
override for testability. Loaded once at `Settings::MAX_FONT_SIZE` (not a
bigger round number -- raylib generates no mipmaps for a font atlas, so
loading bigger and scaling down made small sizes visibly mangled; loading
at exactly the max means nothing in the app ever *magnifies* out of the
atlas) with bilinear filtering, and every draw/measure call goes through
two new private wrappers, `App#draw_text`/`#measure_text`
(`app.cr`/`app_draw.cr`), specifically so font/size/spacing can never drift
between what's drawn and what's measured again -- the exact shape of bug
that once misaligned the cursor. `TEXT_SPACING` is `0.0`, not a "nicer-
looking" nonzero value, because `DrawTextEx`/`MeasureTextEx` apply spacing
differently (`advance+spacing` per glyph vs. `sum+  (n-1)*spacing` total),
so any nonzero value makes the drawn caret and the measured width disagree
by exactly one `spacing`.

**Nuklear is vendored and has two real consumers.** `ui/src/burl_ui/
nuklear.cr` hand-writes Crystal FFI bindings (`@[Link("raylibnuklear")]`)
against a from-scratch-compiled `libraylibnuklear.a`
(`ui/flake-module.nix`'s `nuklear-lib`, the same "compile the one
translation unit a header-only C library needs" shape `raygui-lib` already
used) -- there is no nixpkgs package for Nuklear and no existing Crystal
binding shard, both confirmed, not assumed. Right-click a tree row for a
context menu (New sibling/child, Rename, Delete --
`ui/src/burl_ui/app_context_menu.cr`); F10 for a File menu (Open database…
/ Settings / Quit -- `ui/src/burl_ui/app_file_menu.cr`), whose "Open
database" leads to a real directory browser (`ui/src/burl_ui/
file_browser.cr`, pure/headless logic) that can swap `App`'s live database
out from under it (`App#open_database!`/`#reset_to!`). Both overlays
coexist with everything else here by drawing last and consuming input
first each frame -- the "consumed" boolean HANDOFF used to flag as an open
question for a future context menu, now resolved and real.

> **Superseded by ADR-0018 (2026-08-15): Nuklear is gone.** `nuklear.cr`,
> the `nuklear-lib` derivation and both GitHub pins are deleted; the
> context menu is a `RaylibWidgets::PopupMenu` (#70) and the file browser
> is burl's own drawing over a `Scrollbar` (#71). The *surfaces* this
> paragraph describes all still exist and still behave this way — what
> went is the second renderer under them, and with it the whole
> coexistence contract: the draw-last/consume-input-first sequencing, the
> per-frame "still owed a draw" bookkeeping, and the `GetCharPressed`
> drain that came free from `UpdateNuklear`. That drain is now an
> explicit loop in `#update_file_browser`, which is the one behaviour a
> reader of this paragraph would otherwise expect to have vanished with
> it.

**Notes have a `format`** — default `markdown`. **Do not write the set
out here.** `backend/db/schema.sql`'s `CHECK (format IN (...))` is the
authority and `Burl::Note::FORMATS` is its mirror in Crystal; this
paragraph used to carry a fourth-hand copy of the values, and it was
already stale (it said four, and there had been five since #160). That
copy was one of the ten ticket #170 was filed about, and prose is the
one kind of copy no spec can catch — so the fix here is to name where
the answer lives rather than to repeat a fresher wrong answer.
`backend/spec/formats_spec.cr` holds the rest of the story, including
which copies are snapshots that must *not* track the set. Markdown is real
`cr-cmark-gfm` (Crystal bindings to GitHub's own `cmark-gfm` C library,
`ui/src/burl_ui/markdown.cr`); todo.txt is a small hand-rolled parser
(`ui/src/burl_ui/todotxt.cr` -- no library exists for it, a deliberate,
justified exception to "prefer bindings," not a lapse). Viewing (not
editing) a markdown or todo.txt note draws a modest structural rendering
instead of raw source -- headings/lists/emphasis/code spans for markdown,
checkboxes/priority/projects/contexts for todo.txt -- one font face, so
"bold" is a colour, not a weight, a stated v1 limit written up as a dated
addendum in `docs/design/0001-ui-overview.md` acknowledging the deliberate,
narrow reversal of that doc's own earlier "defer rich text" call. Editing
is always over raw source through the unmodified `TextEditor` -- there is
exactly one editable representation of a note, never a second thing the
user can put a caret into.

**`TextEditor` has multi-cursor editing and markdown syntax highlighting.**
`raylib-widgets/src/raylib-widgets/text_editor.cr`'s `@cursor`/`@anchor`
became `@cursors : Array(CursorState)` (index 0 primary; every pre-existing
single-cursor caller needed zero changes). Ctrl+D
(`select_next_occurrence`) and Ctrl+click (`add_cursor_at`) both work.
Applying one edit at every cursor correctly needs *two* things, not one --
bottom-up processing order alone keeps unprocessed cursors safe, but
already-processed ones still have to be shifted by each later edit
(`EditSpan` + `#shift_pos`); disabling just the shift-correction half fails
8 of the ~30 new specs, which is the actual proof both halves are load-
bearing. `raylib-widgets/src/raylib-widgets/syntax_highlighter.cr` is a
separate, zero-dependency, per-line tokenizer (headings/emphasis/code/
fenced blocks) colouring the *raw source* while editing -- deliberately
independent of `cr-cmark-gfm`, and a different, complementary thing from
the structural view above, not a duplicate of it.

**A `"richtext"` note has its own styling model, held beside the body, not
inside it.** `notes.rich_spans` (`backend/db/schema.sql`) is a nullable
JSON column of `{from, to, bold, italic, color}` runs over `body`'s plain
text — deliberately not inline markers, so `notes_fts` keeps indexing words
and a plain-text export keeps working, with formatting silently dropped on
export as an accepted v1 gap. `ui/src/burl_ui/rich_text.cr` is the pure,
raylib-free core (`RichText.parse`/`serialize`/`shift`/`apply`/`normalize`/
`slice`/`runs`/`diff`, ~70 specs) that owns every rule; `App` never touches
a span offset directly. The one genuinely hard part — keeping spans in step
with live edits — has no help from `TextEditor`, whose edit descriptor is
private and multi-cursor-only, so `RichText.diff` recovers
`(edit_start, removed_len, inserted_len)` by comparing the buffer
before/after each edit (`App#sync_rich_spans!`, hung off the same
before/after compare the autosaver already made, so "the text changed" and
"the spans were re-mapped" can never drift apart — undo/redo included).
Multi-cursor edits to a richtext note are a known, stated v1 gap: two
disjoint edits collapse to one covering region and formatting inside it is
lost, not corrupted. A small hand-rolled toolbar (B/I/two colour swatches,
`ui/src/burl_ui/app_rich_text.cr`) appears only while editing a richtext
note, dispatched through `@actions` like everything else; both the editing
view and the read-only structural view colour spans, because with no
markers in the text an unstyled editing view would make the toolbar look
broken. Found only by clicking into the running app, not by any scenario:
reserving the toolbar's row *only while drawn* moved the body pane 22px at
the instant a click entered edit mode, and a held mouse button re-resolves
the pointer every following frame — so the click landed right and the very
next frame dragged the caret one line above it. Fixed by never moving the
layout; the row is reserved for any richtext note in either mode, and only
the strip's *contents* toggle with edit mode.

**A second three-agent batch landed the same day** (tickets #17, #16,
#11), same discipline — own worktree each, merged one at a time, every
merge re-verified by the orchestrating context including its own live
`xdotool` pass.

- **#17 — clicking a `[[link]]` follows it**, under one rule both
  renderers obey: **a click follows in the read-only body pane and
  places the caret in the editable one.** Not a modifier, because that
  is the same condition `#draw_body_pane` already branches on
  (`@mode != Mode::EditBody`) — the frame that draws a body you cannot
  type into is exactly the frame where blue text is a button, and the
  caret already tells the user which rule applies. A dangling link is
  deliberately *not* consumed: the click falls through and lands the
  caret in the typo. `WikiLinks` gained `#covers?`/`.on` — half-open,
  the click-shaped counterpart to `#contains?`/`.at`'s caret-shaped
  inclusiveness — because `visual_column_for_pixel` clamps every pixel
  past a line's end to its last column, so a line *ending* in a link
  would otherwise answer "yes, this link" for a click anywhere in the
  blank half of the pane beside it.
- **#17 also found a real pre-existing bug**: `run_script` dispatched
  every step against layout numbers **no frame ever had** —
  `@visible_rows` (0) and `@body_wrap_columns` (48) sat at their
  declaration defaults until the first `#update`, so a scripted body
  click resolved against a one-row pane wrapped at 48 columns while the
  frame it photographed drew nineteen rows wrapped at twenty-seven.
  Every earlier scripted body click was placing its caret on the wrong
  character, silently, because nothing asserted which character.
  `#recompute_layout!` is extracted and now runs per script step too.
- **#16 — Ctrl+V reaches the rename and find fields.** The ticket's
  premise was stale and the agent said so: the rename row stopped being
  a raygui text box when double-click rename landed, so both fields were
  already hand-drawn buffers and this was one branch each. Multi-line
  clipboard text pastes **its first line only** into a one-line field —
  a trailing newline is the dominant real case, and both "join with
  spaces" and "strip newlines" mangle exactly that. The `clipboard:text`
  script step writes through the *real* clipboard rather than installing
  a fake provider, so a scenario still exercises the `Char*`→`UInt8*`
  cast #8 recorded as its own bug.
- **#11 — "Open recent"**, a bounded list on `Settings` (per-person, not
  per-document — the same rule that decides what lives in the `.burl`),
  recorded at the single choke point `#reset_to!` that every open/create
  path already funnels through. Missing paths are **filtered on read and
  pruned only on a confirmed failure to open**, because a `.burl` on an
  unmounted volume is missing, not gone. That work exposed a second
  latent bug: `db_on_disk?` reads `@db_file_size`, refreshed once per
  frame, and every `reset_to!` runs *between* frames — so it was
  answering about the database just closed.

**The merge of #17 is the one to learn from.** It split `#update` into
`#recompute_layout!` + `#update_after_layout`, and #11 had added the
footer refresh at exactly the line the split falls on. Git produced one
conflict there — and *also* auto-merged, with no marker at all, a stale
copy of the old inline footer-refresh into `#update` itself, so the
merged file would have refreshed the footer twice per frame and bypassed
#11's extracted `#refresh_db_file_size` on one of them. It compiled.
This is the third time in this repo that a clean-looking auto-merge has
produced a stale duplicate next to a structural extraction (see the two
above), and it was caught the same way each time: **read the whole
merged method after the markers are gone, not just far enough to make
the diff look plausible.**

**A three-agent parallel batch landed 2026-08-14** (tickets #9, #6, #2),
each in its own git worktree, merged one at a time with a full re-verify
by the orchestrating context at every merge — specs, `nix build`,
`nix flake check`, and an independent live `xdotool` pass for the two
input-facing ones, not trusted from the agents' own reports.

- **#9 — Home/End follow the visual row.** The subtlety worth keeping:
  wrapped segments *tile* a logical row exactly, so the column one past
  a segment's last character **is** the next segment's first, and
  `#visual_index_of` resolves that shared column to the *later* row. A
  naive End would therefore draw the caret at the start of the row
  below — indistinguishable from Home. `#visual_end_col` clamps strictly
  below the next `start_col` and drops the space the wrap absorbed. An
  unwrapped line keeps its old behaviour *by construction* (its only
  segment is its last), which is why no golden moved. **The same
  off-by-one still exists in `#move_visual` (Up/Down) — ticket #18.**
- **#6 — HTML export** (`backend/src/burl/html_export.cr`): `index.html`
  plus `notes/<id>-<title>.html`, stylesheet inlined per *file*, and
  D7's `[[wikilinks]]` rewritten into real `<a href>`s **in the markdown
  source before parsing**, not by editing the cmark AST — which is also
  how it structurally avoids the `Cmark::Node` GC hazard: no node ever
  crosses the module boundary. An unmatched `[[Target]]` is left as
  literal text by CommonMark for free, which is exactly the
  dangling-stays-plain requirement. Link resolution is *within the
  export*, so a subtree export does not emit `href`s to pages it did not
  write. **PDF is a deliberate non-goal** (ticket #19): it means either a
  font-embedding pagination engine or shelling out to
  wkhtmltopdf/weasyprint — a runtime dependency on the far side of a
  `Process.run`, the one dependency shape this project has never taken.
  Subtree export works in the backend but has no UI yet (ticket #20).
- **#2 — format switching** in the tree's right-click menu (`Format:`
  then `[x] todotxt` / `[ ] plain` / ...), four zero-argument actions in
  `@actions`, no new raygui call site — which is what made it unblocked
  rather than waiting on #12. `rich_spans` is **kept in both
  directions**: spans are offsets over `body`, a format switch rewrites
  no body text, so the styling still describes the note exactly and
  "switch to plain to read the source, switch back" is lossless. That
  forced a real latent fix: `flush_body!` wrote `rich_spans` only under
  `"richtext"`, but `#sync_rich_spans!` re-maps offsets on *every* edit
  regardless of format — so dormant spans were being shifted in memory
  and never persisted, and a note edited as markdown and switched back
  would have come back styled over the wrong words.

Two things the batch taught about running agents in parallel here, both
worth carrying forward: **the session scratchpad is not private between
agents** (one agent deleted and recreated a path another was mid-way
through using; it re-ran its whole live pass in a privately-named
directory), and **`git add -A` during a merge stages the agents'
worktrees as embedded git repos** — which also silently changes what the
nix flake sees. `.claude/worktrees/` is in `.gitignore` now.

**D7 landed: `[[wikilinks]]` are real** (tickets #1 and #10, closed
2026-08-11). `links` rows of kind `ref` are **derived from body text**,
not stored independently — that one sentence is the design, and every
consequence below follows from it. `Burl::WikiLinks`
(`backend/src/burl/wiki_links.cr`) is the pure scanner: `[[Target]]` and
`[[Target|label]]`, whitespace trimmed, empty targets ignored, and — the
rule that matters — **a link never spans a newline**, because an
unclosed `[[` is a normal thing to have while typing and a scanner that
ran to the next `]]` anywhere below would swallow paragraphs into one
"target" and light them up. It returns character (not byte) offsets, and
it is the *only* implementation of the rule: `Notes#sync_links!` writes
rows from it, the editor's highlighter colours from it (merged into
`SyntaxHighlighter`'s tokens in `app_body.cr#with_link_tokens`, not
reimplemented inside the widget shard, which cannot depend on
`burl-backend`), the structural view splits text spans with it, and
Ctrl+Enter follows what it finds. Per-line highlighting is safe
*because* of the no-newline rule — the two agree by construction.

Two directions have to stay true and they fire on different events:
`#sync_links!` (from `set_body`/`create`/`restore`) re-extracts a note's
own links; `#resync_referrers!` (from `create`/`rename`/`restore`) is a
`LIKE '%[[title%'` scan that re-resolves everyone who was writing
`[[Ideas]]` before a note called Ideas existed — which is the order
people actually write in, mention it then make it. Resolution is
case-insensitive with ties broken by lowest id (the oldest note wins,
deterministic so a save can't silently repoint a link); self-links are
dropped rather than raising against schema.sql's
`CHECK (src_id <> dst_id)`; reconciliation is a *diff*, so an unchanged
body writes nothing and `links.created_at` survives every autosave.
**#10 (links-aware undo) fell out for free and is closed with this**: a
restored note re-derives its own links from its restored body and
everyone else's links to its title, so nothing has to be captured at
delete time — and the incoming half, which lives in *other* notes'
bodies, is the half a captured-rows fix would have missed.

In the UI: LINKS OUT is real (resolved links, then **dangling ones,
dimmed with a `(new)` suffix** — a typo'd `[[Stroage engine]]` is
otherwise invisible everywhere in the app); both link sections are
clickable and navigate; Ctrl+Enter follows the link at the caret;
Alt+Left unwinds a bounded history (no forward — see `#navigate_back!`).
The resolved list is a per-frame indexed query while the dangling list
is recomputed only on selection change and body flush, because the
latter has to *scan the body text* and doing that at 60fps would
allocate per line per frame; `#links_out_rows` filters the second
against the first every frame so a target that resolved in between can
never be drawn twice. Colouring is deliberately **lexical** — every
`[[...]]` is blue whether or not it resolves, and the column is what
says which are real; a per-frame database lookup per link to colour text
would be the wrong trade.

The demo seed's two hand-inserted `links` rows are gone: it writes real
`[[Getting started]]` text now and calls `sync_links!`, because a
hand-written row became *wrong* rather than merely artificial — the
first flush of that note would have deleted it. That moved 76 goldens
(two demo bodies gained a line, so every footer's file size moved 0.1
KB); all re-recorded, all reviewed. Known cosmetic gap, deliberate: the
**todo.txt structural view doesn't colour wikilinks**, because it
colours whole space-separated tokens and a two-word `[[...]]` isn't one.
**Clicking the blue text follows it as of ticket #17** (2026-08-14),
under one rule that both renderers obey: *a click follows a link in
the read-only body pane and places the caret in the editable one* —
the same `@mode != Mode::EditBody` condition that already decides
which renderer draws, so the caret's presence is the whole of what
tells a user which a click will do. A dangling link is deliberately
not consumed (it falls through to the ordinary click, caret in the
typo), and the pointer says so first: a hand over a link that
resolves, the arrow over one that does not. That work also found and
fixed a silent one: **`run_script` dispatched every step against
layout numbers no frame ever had** — `@visible_rows` 0 and
`@body_wrap_columns` 48 until the first `#update` — so every scripted
body click resolved a caret against a differently-wrapped buffer than
the frame it was photographing. `App#recompute_layout!` is now called
per step as well as per frame; the only visible consequence was two
richtext scenarios whose scripted drag had been selecting a whole
logical line through a pane that draws it wrapped. Ctrl+Enter, the
CONTEXT column, and every arm of the click rule were verified live
with xdotool on a private Xvfb, keyboard *and* real mouse press.

**A `.burl` gives space back now** (ticket #15, closed 2026-08-11,
ADR-0014). Found by using the app, not by reading it: an attachment added
and then removed left its bytes in the file forever. `#save` truncates to
`page_count * page_size` and `page_count` *counts freelist pages*, so the
truncate reclaimed exactly none of what a removal freed — a 40 MB
attachment added and removed left a 40 MB `.burl`, however many times it
saved. `Database#compact!` is a full `VACUUM` followed by the ordinary
`#save`, gated on `#needs_compaction?` (both a 1 MiB floor and a 25%
share of the file, from `freelist_count * page_size` — two header
PRAGMAs, no scan). The `#save` afterwards is load-bearing, not tidiness:
`VACUUM` reshapes the database, which invalidates the lean tail, and in
WAL mode the file does not shrink at all until something checkpoints. A
bare `VACUUM` leaves a `.burl` that is no longer a polyglot. `VACUUM`
rather than `auto_vacuum = INCREMENTAL` because those are not
alternatives: `auto_vacuum` can only be set before a database's first
table exists, so every `.burl` already on disk can adopt it only by being
fully vacuumed first — the full vacuum is the prerequisite, and the only
one of the two that helps an existing file. In the UI it rides the
*announced* autosave write (`App#save_or_compact!`, already showing
`writing N.N MB...` a frame early) and `#shutdown!` when `save_on_close`
allows a write; Ctrl+S stays a plain save, documented as immediate, and
loses nothing by it because the trigger measures the file's state rather
than reacting to the removal — a missed chance compacts on the next
autosave, this session or a later one. Measured, not assumed
(`backend/db/compact_perf_bench.cr`): 40 MB given back in 37.8 ms, versus
3.7 ms for the plain save that gave back nothing — and 28.9 ms for a
compaction with nothing to reclaim, which is what `#needs_compaction?`
refuses to pay on every autosave. Verified end to end through the real
binary on Xvfb (`attach:`/`remove-attachment:0` scripted, 20 MB → 103 KB,
back to the byte-exact baseline) on both triggers: a long run where the
autosave compacts mid-session, and a 30-frame run where shutdown does it.

**Copy/cut/paste cross the process boundary now** (ticket #8, closed
2026-08-11). `RaylibWidgets::Clipboard` (`raylib-widgets/src/raylib-
widgets/clipboard.cr`) is a module-level singleton with a pluggable
provider; `Burl::UI::Clipboard#install!` (`ui/src/burl_ui/clipboard.cr`)
hands it raylib's `GetClipboardText`/`SetClipboardText` from `ui.cr`,
right after the font, for the same reason the font is there — both need
a live window, since raylib forwards these to GLFW, which owns this
process's X11 selection. The shard keeps its zero dependencies:
`TextEditor` still only ever sees `String`s, and with no provider (every
spec in the shard) the old in-process buffer is the fallback. Three
decisions worth not re-litigating: it is *not* a field on `TextEditor`,
because burl throws that instance away and builds a new one on every
tree-selection change, and a per-instance clipboard would lose the copy
in exactly the "copy here, paste there" gesture the feature exists for;
the provider's read returns `String?`, where `nil` (raylib's NULL — a
selection owner offering no text target) falls back to this process's
last copy while `""` is a legitimately empty clipboard that pastes
nothing; and `#copy`/`#cut` with an empty selection are now no-ops
rather than a write of `""`, because with a real clipboard that write is
destructive across applications. Line endings are normalized on the way
in (`\r\n`/`\r` → `\n`) — `TextEditor`'s model has no `\r` in it, and a
stray one would sit invisibly inside a line shifting every column
measurement after it. Verified live and cross-process, not just by spec:
a private Xvfb, `xclip` as the other process, `xdotool` for the real
chords — text pasted in from `xclip` landed in the note body in SQLite,
a selection copied out came back through `xclip -o`, Ctrl-C on an empty
selection left the clipboard intact, and a CRLF clipboard arrived as
`\n` bytes in the database. The scripts are in this session's scratchpad
shape and easy to rebuild; the recipe is under "Verified facts" below.

**`raylib-widgets/` is a top-level shard**, pulled out of `ui/` because
`TreeView`/`TextEditor`/`Splitter`/`Scrollbar`/`PopupMenu`/
`SyntaxHighlighter` all turned out to have zero burl-specific code in them
-- pure state machines over plain values, zero dependencies including on
raylib-cr itself, testable with bare `crystal spec`, no nix, no GPU, no
display. `PopupMenu` now has two live consumers (Settings, the File menu);
`TreeView`/`TextEditor` back the whole tree and body pane. A full migration
of these widgets onto Nuklear was explicitly scoped OUT of this session's
work -- Nuklear is used only for the two *new* overlays above.

> **Superseded by ADR-0018 (2026-08-15).** The migration went the other
> way: both overlays came off Nuklear and Nuklear was removed. `PopupMenu`
> now has three live consumers (Settings, the File menu, the context
> menu). The half of this claim that held is that `raylib-widgets` stayed
> as it was — nothing in it was rewritten to make either port land.

**Storage and process model are settled and shipped.** ADR-0011 (SQLite +
lean-tail ZIP polyglot) through ADR-0013 (GL vendor-path fix + headless
render verification) are all written, accepted, and on `master`. `Burl::Database`
opens/creates/saves a real `.burl` file; `Burl::Notes` is the full traversal +
CRUD surface (create/rename/move/delete/restore, search, backlinks, tags —
`backend/src/burl/notes.cr`); `Burl::UI::EditController`
(`ui/src/burl_ui/edit_controller.cr`) wraps mutations with the multi-level
undo/redo docs/design/0003-ui-patterns.md calls non-negotiable. Autosave is a
two-tier debounce (`Burl::UI::Autosaver`): a short one flushes edited note
bodies to SQLite (cheap, WAL-protected instantly), a longer one drives the
full `Database#save` lean-tail rebuild (measured — see
`backend/db/save_perf_bench.cr` — at 3.6ms/1.1ms for a realistic 500-note/
40MB `.burl`, not a bottleneck at any plausible scale).

**The UI has a real mouse now, and it's been genuinely run and used, not
just built.** `packages.burl-ui` opens on a real display with hardware GL
(Intel Iris Xe here), resizes, and responds to both keyboard and mouse:
click-to-select/expand in the tree, a draggable pane divider, wheel
scrolling on both panes, click/drag text selection in the body editor,
**drag-to-reparent** — press a row, move past a small pixel threshold to
start a real drag, release to drop — and (this session) an adjustable font
size via Ctrl+,. `checks.burl-ui-render` (ADR-0013) renders 21 scenarios
headlessly under llvmpipe with no GPU and no display and diffs them
pixel-exact against committed goldens. `nix run .#verify-render` does the
same against whatever real display is available.

**Settings/fonts** landed this session: `Burl::UI::Settings`
(`ui/src/burl_ui/settings.cr`) is a small mutable class holding
`font_size`, JSON-serialized to an XDG-style config file (`XDG_CONFIG_HOME`
or `~/.config`, joined with `burl/settings.json`) — deliberately outside
the `.burl` file, since font size isn't document data. `BURL_UI_SETTINGS`
overrides the path, the same testability pattern `BURL_UI_SCREENSHOT`/
`MANIFEST`/`SCRIPT` already use. Ctrl+, opens a small panel built on
`RaylibWidgets::PopupMenu` — decrease/increase/close, all reachable as
named actions (`"settings"`/`"font-increase"`/`"font-decrease"`) through
the same `@actions` table keyboard bindings and `BURL_UI_SCRIPT` dispatch
through, so nothing about the panel is a scripted-only back door. Also
closed the last flat font-metric guess HANDOFF used to call out:
`body_wrap_columns` now measures a representative sample string with
`Raylib.measure_text` at the real font size instead of assuming
`pane_width / 10`.

**Drag-to-reparent** (mockup #3) landed this session:
`RaylibWidgets::TreeView#drop_target` (`raylib-widgets/src/raylib-
widgets/tree_view.cr`) is the pure geometry — given a flattened-row
insertion gap and a desired depth read from the pointer's x position, it
excludes the dragged item's own subtree from candidacy first (so a row can
never become its own parent) and returns the actual parent/prev-sibling/
next-sibling/depth/insertion-line-row, fully covered by plain-value specs,
no GPU needed. `App#handle_tree_mouse` (`ui/src/burl_ui/app.cr`) is the
mouse-down/drag/up state machine on top of it; release commits through
`EditController#move_selected_to` — the same reparent path keyboard indent/
outdent already used. Two new `BURL_UI_SCRIPT` primitives back the render
scenarios: `"drag:x1:y1:x2:y2"` (commits, for checking the result) and
`"drag-hover:x1:y1:x2:y2"` (leaves the drag in progress — the only way to
render the live insertion-line/outline visual, since every other scripted
mutation captures the frame *after* it lands). See the "hardware vs.
llvmpipe" verified fact below before re-recording goldens for anything
that draws thin lines/outlines the way this does.

Found and fixed by that work, not by reading the code:
`EditController#move_selected_to` never reselected the moved item by id
after a reorder, unlike `indent_selected`/`outdent_selected`.
`TreeView#replace_items` clamps `@selected` by *index*, not identity, so an
arbitrary drag that changed the dragged item's row index left the wrong
row highlighted afterward — caught by looking at the `drag-promoted-to-
root` golden image and noticing the wrong row was blue. Fixed and locked
in with a regression spec (`ui/spec/edit_controller_spec.cr`).

**Current file map**, since it's grown a lot across sessions —
`ui/src/ui.cr` stays a thin entrypoint (env vars, window setup, the frame
loop's own `begin_drawing`/`end_drawing` bracket); everything else is
`Burl::UI::App` (`ui/src/burl_ui/app.cr`) and the files that reopen it,
split apart specifically because Crystal does not share top-level local
variables across `require`d files, only `def`s/classes/constants, checked
early on rather than assumed:

- `app.cr` — state (every ivar declaration lives here, in `initialize` —
  Crystal rejects indirect initialization), the `build_actions`/`@actions`
  table every keyboard binding and `BURL_UI_SCRIPT` step dispatches
  through, `#update`'s mode dispatch, and the tree's own input handling.
- `app_draw.cr` — `#draw`'s top-level composition: the tree rows and
  their `DrawnRow` ground truth, overlay dispatch/occlusion bookkeeping,
  the shared `PopupMenu` drawing.
- `app_body.cr` — the body editor: `#update_edit_body`, the pixel <->
  character caret/click math, `#draw_body_pane`.
- `app_structured_view.cr` — the read-only markdown/todo.txt structural
  rendering (`StyledLine` layout, word wrap, `#draw_structured`).
- `app_settings.cr` — the settings panel: layout constants, the `set_*!`
  committing methods, `#update_settings`, the raygui form drawing.
- `app_footer.cr` — the footer bar: `#content_h`/`#footer_y` (the
  geometry every pane stops at), the three text zones' per-frame
  decisions, `#draw_footer`. (Its raylib-free string logic is
  `footer.cr`.)
- `app_context_pane.cr` — the CONTEXT column: its geometry, the
  per-frame backlinks query, the three sections' drawing.
- `app_empty_state.cr` — the no-notes-at-all screen, both panes.
- `app_find.cr` — find-as-you-type's raylib half: geometry,
  `#update_find`, the query field/chips/results drawing. (Its
  raylib-free query model is `find.cr`.)
- `app_manifest.cr` — `#write_manifest` (ADR-0013's `BURL_UI_MANIFEST`).
- `app_context_menu.cr` / `app_file_menu.cr` — the two modal overlays;
  `app_file_menu.cr`'s system menu now has eight entries and its file
  browser serves five `BrowsePurpose`s, not just "open."
- `app_rich_text.cr` — the rich-text toolbar and span <-> editor
  plumbing.
- `settings.cr`, `fonts.cr`, `clipboard.cr`, `autosaver.cr`, `edit_controller.cr`,
  `markdown.cr`, `todotxt.cr`, `file_browser.cr`, `footer.cr`, `find.cr`,
  `rich_text.cr` — each a self-contained concern `app.cr` composes rather
  than owns directly.

Backend gained one file this batch: `backend/src/burl/sql_export.cr`
(`Burl::SqlExport`, the "Export SQL..." writer — a real `sqlite3 .dump`
equivalent, not the shell's own, see "The mockup batch" above for why).

`raylib-widgets/` (a top-level shard, pulled out of `ui/` because none of
this turned out to be burl-specific) holds `TreeView`, `TextEditor`,
`Splitter`, `Scrollbar`, `PopupMenu`, `SyntaxHighlighter`, and
`Clipboard`. All pure Crystal, **zero dependencies including on
raylib-cr itself**, testable with bare `crystal spec`, no nix, no GPU, no
display. `PopupMenu` now has two live consumers (Settings, the File menu).

## The mockup batch: footer, settings, a third column, empty state, find, menu

A second parallel-subagent batch, built from `docs/design/mockups.html` rev
2 — which was sitting **uncommitted** in the working tree the whole time the
first batch shipped (committed history only had rev 1, five sections, no
footer/settings/find content at all). Found and fixed while reviewing the
first worktree's report; every agent before that fix was building blind to
the real mockup, working only from the plan's paraphrase. Committed now
(`c37be93`, `8cc6c54`) — check it's still there before trusting a future
"the mockup doesn't have this section" claim.

**A 20px footer bar is now the app's one chrome surface**
(`ui/src/burl_ui/app_footer.cr`, pure string decisions in `footer.cr`):
`content_h`/`footer_y` are what every pane's height is computed from now,
not `@window_h` directly. Four save states (`saved HH:MM` / `unsaved -
autosave in Ns` / `writing N.N MB...` / `unsaved -- never written`), mode
chips (`nav`/`src`/`move`/`find`), and the system menu's `☰` trigger — a
real `Raygui.button`, relocated from its old top-left spot, opening the
same `PopupMenu` *upward* now. `writing N.N MB...` and `unsaved -- never
written` were **not reachable through the running app at the time they
were built** (`Database#save` was synchronous and every database was
on-disk) — specced directly rather than only through a scenario, and both
became reachable for real once empty-state landed (below).

**The settings panel gained three real rows, and they're raygui controls,
not hand-drawn text** (`ui/src/burl_ui/app_settings.cr`): autosave
interval (`Raygui.spinner`), save-on-close (`Raygui.check_box`), wrap-at
window-vs-fixed-columns (`Raygui.dropdown_box` — burl's first dropdown;
it takes one `;`-separated string plus an index, not an array, and
remembers no state of its own between frames, unlike a checkbox or
spinner). Prompted by the user noticing raygui was already a live
dependency (the rename textbox) and asking why new form-heavy surfaces
weren't using it — a good catch, applied narrowly: raygui is for new
form-control surfaces, not a retroactive migration of `TreeView`/
`PopupMenu`/anything already shipped.

**A third CONTEXT column, fixed-width off the right edge**
(`ui/src/burl_ui/app_context_pane.cr`): BACKLINKS is wired for real
(`Notes#backlinks`, already existed); ATTACHMENTS and LINKS OUT render as
visibly-present, explicitly-empty `(none)` sections — not hidden, not
fake data — because neither has a backend yet (D5 attachments, D7 links
write-path, both still open). Forced two real fixes to the body pane it
now bounds: a scissor-mode clip (the wrap-column estimate is an *average*
glyph width, so an unusually wide line could measure past
`@body_pane_width` and, with a column to its right now, paint over a
backlink) and an upper bound on `#in_body_pane?`'s hit test (previously
open-ended since nothing was ever past it — a click on a backlink was
landing in the editor as a caret move).

**The empty-state screen is real now, and getting there surfaced a
genuine hidden behavior**: burl was **silently demo-seeding on every
launch with no `.burl` argument**, so a first-time user's very first
launch showed six notes about burl instead of their own empty database —
and there was no way to reach "no file, in-memory, never written" at all,
which is exactly the state the footer's fourth save-state variant needed.
Fixed with `Burl::Database.in_memory` (backend/src/burl/database.cr): a
real, schema-applied SQLite `:memory:` database whose connection pool is
pinned to exactly one connection (`:memory:` is per-*connection* in
SQLite — a second pooled connection would silently be a second, empty
database) and whose `path` still names where it *would* save. `Database#save`
now raises `NotFoundError` for a database with nothing at `path` rather
than failing on a raw errno mid-checkpoint. `ui/src/burl_ui/app_empty_state.cr`
draws both panes' placeholders, ASCII-only like everything else here.

**Find-as-you-type (Ctrl-K)** (`ui/src/burl_ui/find.cr` — pure query
model, `app_find.cr` — the raylib half): three scope chips, `all`
(`Notes#search`, FTS5), `.re` (`Notes#search_regexp`), `tree`
(new `Notes#search_titles_like`, titles only — a *second* query rather
than filtering `#search_like`'s results, because that method's `LIMIT`
is applied before any filter could look at them). Query field is a
hand-drawn caret-and-buffer, deliberately not `Raygui.text_box`: raygui's
box owns its own keyboard reads from inside the draw call, which
`BURL_UI_SCRIPT` (steps run before the first frame) can never reach —
Item G's "use raygui for form controls" call still holds where a scripted
test doesn't need to type into the thing live. `App#type_char` became a
real router (`Mode::EditBody`/`Mode::Find`/nothing) rather than a
single-destination guard, so `"type:"` reaches the query field for free.
Selecting a result calls the new `TreeView#reveal` (expand every ancestor
of an id, then select it — `select_item` alone is a documented no-op on
a row inside a collapsed parent, which a bare search hit usually is).

**The system menu grew to eight entries, and the "Open database" browser
became one panel serving five purposes**
(`ui/src/burl_ui/app_file_menu.cr`'s `BrowsePurpose` enum): New database,
Open database, Save, Save a copy, Settings, Export SQL, Export Markdown,
Quit. `Mode::OpenDatabase` renamed to `Mode::FileBrowser` to match. Real
new backend surface, not stubs:
- `Database#save_copy_to` uses `VACUUM INTO` — writes a fresh copy from
  a read transaction on the *live* connection, sees committed WAL content
  with no checkpoint needed, and leaves `@path`/the pool/the running app
  completely untouched. The alternative (close, copy bytes, reopen) would
  have put the app through an open/close cycle just to make a backup.
- `Database#export_sql` (`backend/src/burl/sql_export.cr`) is a real
  `sqlite3 .dump` equivalent, deliberately **not** the shell's own
  `.dump` — that requires `SQLITE_DBCONFIG_DEFENSIVE` disabled and dumps
  FTS5's shadow tables as raw blobs (checked by running it, not assumed).
  Emits ordinary `CREATE VIRTUAL TABLE` plus one documented
  `INSERT INTO notes_fts(notes_fts) VALUES('rebuild')` after the data,
  with every trigger deferred until after the last row (`schema.sql`'s
  `notes_set_updated_at` would otherwise rewrite the very timestamps the
  export is trying to preserve).
- `Database#export_markdown` writes from the *same* `#notes_as_markdown`
  hash `#save`'s ZIP tail already builds — not a second export path —
  with a path-traversal guard for a note titled e.g. `../../etc` (a
  legal ZIP entry name, an escape as a filesystem path).
- `EditController#reorder_selected` (Alt-Up/Alt-Down): only the moved
  note's `sort_key` changes, computed as the midpoint of the gap beyond
  the neighbour it's passing — one `UPDATE`, no two-note swap that could
  half-fail.

No filename field anywhere in the browser (there is no text-input widget
in burl's own kit yet, and a raygui field reads raylib's input from
inside its own draw call, which makes it unscriptable) — the four
write-somewhere purposes are directory pickers with a burl-derived,
uniquified name (`untitled.burl`, `untitled-2.burl`, ...) shown in the
hint line and written on confirm.

Also fixed while wiring the menu, found by reading rather than by a
crash: `#open_database!` and `#shutdown!` both gated `flush_body!` on
`@mode == Mode::EditBody`, a condition **neither call site could ever
observe** — both always run from a different mode (`FileBrowser`,
`FileMenu`) several steps past the editor. Ctrl+E, type, F10, Quit
silently dropped the last edit unless the 1.5s autosave debounce beat it
there first. Fixed by asking `@body_autosaver.dirty?` instead of the mode.

**`app.cr`/`app_draw.cr` were split again**, same reopened-class pattern
as `app_context_menu.cr` before them, prompted by the user noticing the
per-agent token cost of reading two ~2000-line files before every item:
`app_body.cr` (editor input, caret/click pixel math), `app_structured_view.cr`
(the `StyledLine` markdown/todo.txt layout engine), `app_settings.cr`,
`app_footer.cr`, and — added by later items in the same batch —
`app_context_pane.cr`, `app_empty_state.cr`, `app_find.cr`. Verified as a
pure move the sharpest way available: re-recorded every golden and
confirmed the diff was empty (`git diff --stat -- ui/spec/render/golden/`
showed nothing), not just that the app still built. `app.cr` is down to
~1360 lines, `app_draw.cr` to under 300.

## Two real bugs found by actually using the app, both fixed and merged

Both were invisible to `checks.burl-ui-render`'s 16 scenarios at the time —
worth remembering that "the harness is green" and "a human looked at it"
are different claims, and both bugs live exactly in that gap:

1. **CPU pin — ~100% of one core continuously**, `set_target_fps(60)`
   notwithstanding. Root-caused with real tools, not guessed: `strace -c`
   (launched fresh under strace — `ptrace_scope` blocks *attaching* to a
   running process but not launching one *under* a tracer, worth
   remembering) showed zero `nanosleep` calls; `gdb` stack samples landed
   in `EndDrawing → WaitTime → glfwGetTime` every time; disassembling
   nixpkgs' `libraylib.so` confirmed `WaitTime` compiles to a pure spin
   because nixpkgs builds raylib with `-DINCLUDE_EVERYTHING=TRUE`, which
   enables `SUPPORT_BUSY_WAIT_LOOP`. `Raylib::ConfigFlags::VSyncHint` was
   tried first and measured to do nothing (vsync was never the issue).
   Real fix: a raylib overlay in `flake.nix` forcing
   `-DSUPPORT_BUSY_WAIT_LOOP:BOOL=FALSE`. Verified independently twice —
   0.0–6.7% of one core after, against ~100% before.
2. **Body editor cursor visually misaligned with the real text.** Cursor
   position (rendering, and mapping a click back to a character) used a
   flat "10 pixels per character" guess in `app_draw.cr`/`app.cr`; raylib's
   default font is proportional, so it drifted a full character or more
   within one short line. Fixed both directions with `Raylib.measure_text`
   against the real line text instead. A new `BURL_UI_SCRIPT` primitive,
   `"type:text"` (calls `TextEditor#insert_char` per character), made this
   reproducible without real X11 input, which isn't available in this
   sandbox (no sudo for `xdotool`, no pip for `python-xlib`) — added
   specifically because nothing had exercised typed text end-to-end
   before. New scenario `typed-text` locks in the fix.

Both landed via the same pattern: found/fixed on a separate git worktree,
rebased onto the latest `master`, verified independently (rebuild, run the
checks, measure the actual claim myself) before a fast-forward merge — same
discipline `raylib-gl` (the GL/render-harness work) used earlier. Worktrees
are cleaned up after merging; don't expect to find them still around.

## Bugs only visible once separate worktrees met

The parallel-subagent batch (see "Where things stand") produced several
worktrees that each passed their own full verification — specs, hermetic
render check, live `xdotool` pass — in isolation, and two of them still
disagreed the moment they actually landed next to each other. Neither
agent could plausibly have caught either bug; both were only ever visible
to the merge step, which is exactly why that step ran a full re-verify
every time rather than trusting a green worktree at face value:

1. **Two files reopening the same class silently shared one instance
   variable.** `app_context_menu.cr` (the right-click menu) and
   `app_file_menu.cr` (the File menu/database browser) each independently
   declared their own "was a Nuklear frame built this pass, pending draw"
   flag, and both happened to name it `@nk_frame_built`. Crystal shares
   instance variables across every file that reopens a class regardless of
   which one declares them — so this was one field, not two, and whichever
   overlay's draw method ran first each frame consumed the flag the other
   had just set. The file browser's Nuklear frame got built and then
   silently never drawn, and the next frame's `nk_begin` on the same
   still-open window tripped Nuklear's own `NK_ASSERT(win->seq !=
   ctx->seq)` re-entrancy check. Caught by the render harness itself: the
   `open-database-browser` scenario, recorded and passing in its own
   worktree, rendered a blank view once merged next to the context menu.
   Root-caused by replaying the exact `BURL_UI_SCRIPT` sequence outside
   the harness and reading stderr (`NUKLEAR: Initialized GUI` printed
   twice, then three repeated assertion failures). Fixed by renaming one
   copy to `@open_database_nk_frame_built` — **worth remembering for any
   future file that reopens `App`: an ivar name is class-wide, not file-
   scoped, and Crystal enforces nothing here.**

   > **The machinery is gone, the rule is not** (ADR-0018, 2026-08-15).
   > Neither overlay has a frame lifecycle any more, so neither flag
   > exists. The shared-ivar trap that made this a bug is unchanged, and
   > `app_file_menu.cr` carries the lesson at the field that replaced
   > them.
2. **A mode-gated `case` didn't know about modes added after it was
   written.** The markdown/todo.txt structural-view branch in
   `app_draw.cr#draw_body_pane` checked `@mode == Mode::Tree` — correct
   when written, since `Tree` was every non-editing mode that existed yet.
   The context menu, File menu, and "Open database" browser all landed
   afterward, none of which put a caret in the body, and none of which
   the `== Mode::Tree` check knew to include. Caught the same way: the
   `context-menu-open` scenario (right-click selects a row, same as
   always) started showing raw todo.txt source behind the menu instead of
   checkboxes, once the todo.txt fixture note and the context menu
   existed in the same tree. Fixed by testing `!= Mode::EditBody` instead
   — "not actively editing" was the real condition all along; `==
   Mode::Tree` just couldn't know that yet. **Worth remembering: a
   condition enumerating "every mode where X" is a trap the moment modes
   are added elsewhere — prefer excluding the one or two modes where X
   definitely doesn't apply, so new modes default to correct.**

Both fixes are small (one rename, one operator), and both are proof the
per-merge re-verification is pulling real weight, not ceremony — a
plausible-looking merge with all the individual pieces "already tested"
would have shipped either one silently.

## More bugs only visible once separate worktrees met (the mockup batch)

The mockup batch's four Wave-1 items (CONTEXT column, find-as-you-type,
empty state, system menu) all forked from the same commit and each
independently touched `app.cr`'s `Mode` enum and `app_draw.cr`'s `#draw`.
Two of the four merges needed real hand-reconstruction, not just conflict-
marker removal — worth reading before assuming a clean `git merge` exit
means the result is correct:

1. **A structural extraction (splitting `#draw` into a dispatch plus
   `draw_tree_column`) collided with two branches that never saw the
   split.** Find-as-you-type's own branch did the extraction; the
   CONTEXT-column and system-menu branches had each been written against
   the older, unsplit `#draw` and both still ended with a full copy of
   the tail (divider/overlays/body/footer/browser draw calls). Git's
   line-based merge auto-resolved the *textual* insertion cleanly both
   times, which produced a real bug silently: a stale, incomplete
   duplicate of the tail sitting inside `draw_tree_column` (missing
   whichever of the CONTEXT column/empty-state/scissor-clip additions
   postdated the branch that duplicate came from), with the *correct*
   tail sitting unreachable above it in the real `#draw`. `nix build`
   compiled it — two copies of straight-line drawing code is completely
   valid Crystal — so this needed to be read and understood, not just
   built, to catch. Happened twice (merging find, then merging the
   system menu), fixed the same way both times: delete the stale
   duplicate, leave `draw_tree_column` ending cleanly after the drag-
   target draw.
2. **A guard added for one database state didn't know about a second
   state added after it.** `Database#save` was changed (empty-state item)
   to raise for a database with nothing at `path`; `save_now!` (Ctrl+S,
   the system-menu item) called `@db.save` unconditionally, with no
   rescue between the keypress and the call — unlike the file browser's
   four write-somewhere verbs, which already ran inside a broad `rescue`.
   Both were independently correct against the world each branch was
   written against; only true simultaneously did Ctrl+S on the empty-
   state screen become a real, uncaught crash. Same shape as the
   `== Mode::Tree` bug above: a condition (or absence of one) written
   before a later state existed, silently wrong the moment that state
   landed. Fixed with a `db_on_disk?` guard, found by reading the diff
   during merge review, confirmed live (`Ctrl+S` on the empty-state
   screen, process survives, footer text unchanged) rather than assumed
   fixed from the code alone.

Neither would have been caught by a green `nix build` — both compiled;
two duplicate copies of straight-line drawing code and a missing runtime
guard are both completely valid Crystal. And neither is caught by
"resolve until the `<<<<<<<` markers are gone," on its own: bug #1's
duplicate tail *did* sit inside real conflict markers each time, but the
git-supplied "combine both sides" instinct is exactly what produces a
stale duplicate when one side is a structural extraction the other
branch never saw — the fix needs understanding what changed, not just
picking or merging text. Bug #2 wasn't a text conflict at all; `app.cr`
auto-merged clean there. The discipline that caught both: read every
hand-merged method in full after the markers are gone, not just far
enough to make the diff look plausible, and re-run the *live* app for
anything a compiler can't check.

## Next

**Open work lives on the sr.ht tracker now, not in this file.** As of
2026-08-11 the backlog this section used to carry is
[todo.sr.ht/~ninjapanzer/burl](https://todo.sr.ht/~ninjapanzer/burl),
driven with `hut todo ticket list -t burl`. See README's "Where work is
tracked" for the convention. This file keeps *how things came to be the
way they are*; the tracker keeps *what is left*. When they disagree about
what's next, the tracker wins.

The backlog, roughly in priority order — ticket numbers are stable, the
order isn't. Since burl is meant to be *used* now, the ordering is what
blocks daily driving, not what is architecturally interesting:

- **#18 Up/Down can land the caret a row low** (#9 fixed the same
  off-by-one for End) and **#22 two same-named databases draw identical
  "Open recent" rows** — small friction, both left by the batch that
  fixed their neighbours.
- **#12 raygui → Nuklear for the settings form**, then the surfaces that
  build on it: **#3 rich-text polish**, **#4 a real menu-bar row**,
  **#5 a theme system**.

  > **#12 is closed won't-fix** (ADR-0018, 2026-08-15). It asked for the
  > same three-toolkits-is-two-too-many consolidation pointed the other
  > way; the direction that landed removes Nuklear instead, so the
  > settings form stays on raygui. #3, #4 and #5 are still open, and #5
  > got easier for it — a theme no longer has to make two toolkits agree
  > on a colour.
- **#19 PDF export** and **#20 an "Export subtree..." surface** — both
  fell out of #6 (HTML export) rather than being part of it.

**D5 — attachments is done** (merged 2026-08-11, commits `40e1055`
through `d5e18f1`): `Burl::Attachments` over all three storage shapes,
the settings threshold row, the CONTEXT column's real list, and add/open/
remove interaction in `ui/src/burl_ui/app_attachments.cr`. It is not a
ticket because it never became one — it landed the session this tracker
was created.

**Import of myBase `.nyf` is decided against, not deferred** (2026-08-11
— ticket #7 closed as won't-fix, and
`docs/design/0001-ui-overview.md` §7's open question resolved with the
reasoning). A clean-room parser for a proprietary binary format is its
own multi-week initiative, and the case for it assumed there is no other
route across; myBase exports HTML and plain text, which is a tractable
import against a documented format if one is ever wanted. Reopen only
with evidence that the export route is genuinely lossy for a real
database. `app_file_menu.cr` still has no greyed-out entry for it, now
permanently.

Also deliberately *not* ticketed, because a ticket would imply it is
pending: **a full `raylib-widgets` → Nuklear migration remains explicitly
out of scope.** `TreeView`/`TextEditor`/`Splitter`/`Scrollbar`/`PopupMenu`
all stay as they are; Nuklear backs the context menu and the file browser
only. Every Nuklear surface is still a modal overlay and every
`raylib-widgets` one is still the persistent tree/body/chrome, so the
boundary remains natural — revisit only if that stops being true.

> **That is exactly the boundary ADR-0018 revisited** (2026-08-15), and it
> is quoted there. It held architecturally and never held *visually*: two
> renderers meant two fonts and two palettes, and every panel built after
> Nuklear landed declined to use it. Nuklear is now removed and the
> paragraph resolves the other way — there is no migration onto anything,
> because there are two toolkits left and both were already in the build.
> `raylib-widgets` still stays as it is, and ADR-0018 states the bar any
> future C toolkit has to clear before this question is reopened.

## Verified facts to carry forward (don't re-derive)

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
- **`Fonts.load` rasterises only ~95 glyphs (raylib's default ASCII set)**
  — `LoadFontEx` is called with a null codepoint list. Any UI text using a
  Unicode symbol (a real bullet •, a real checkbox ☐/☑, etc.) falls back to
  the atlas's tofu glyph. Confirmed by actually rendering one and looking,
  not assumed — checkboxes/bullets in the markdown/todo.txt structural
  view use plain ASCII (`"[x] "`, `"- "`) for exactly this reason.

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

## #160's highlighting half landed; its schema half is a sequencing call

A fenced block is coloured by its **tag** now, and a `.cr`/`.sql`/`.nix`/
`.sh`/`.py` profile is what the tag resolves to
(`SyntaxHighlighter::LANGUAGES`). A tag nothing recognises, and a bare
fence, both resolve to `SHARED` — which is byte-for-byte the rules
`tokenize_code` had before it took a language at all, so an unknown
extension degrades to the old behaviour rather than to no highlighting.
That is asserted, not assumed: `code-block-highlighted`'s golden did not
move a pixel, and the spec has an example comparing a `"wombat"` tag
against the no-argument call directly.

**What did not land is `code` as a fifth `notes.format`, the extension
column, and the CONTEXT pane control — and the reason is a version
number, not the work.** The `format` column's `CHECK` names four values,
so a fifth is a table rebuild, a `Burl::Migrate` step and a
`PRAGMA user_version` bump. `master` is at 6 and
`~/repos/burl-shaders` (`adr-0023-shaders-local`, unpushed) is at 7 with
a `shaders` table — verified by reading both trees, not assumed.

The trap that decided it is not the one the ticket names. Taking 8 here
does not merely annoy #149/#153: it **strands the shader branch's 7**.
`Migrate.run` is `version < N` per step, so a file this migrated to 8
would skip a v7 step that arrives afterwards and never grow its
`shaders` table — silently, since the probe beside it
(`table?(conn, "shaders")`) is short-circuited by the version test it
sits behind. Numbers are allocated by *landing order*, and 7 is already
allocated by code that exists.

So the sequencing, in the order it has to happen:

1. Merge the shader branch, which takes **7**.
2. Then #160's schema half takes **8** — one migration carrying both the
   widened `CHECK` and an `extension TEXT` column appended **last** on
   `notes` (the table is read positionally; `format`, `rich_spans` and
   `stable_id` each say so where they were appended).
3. #149 and #153 take 9 and up. Renumbering a step that has not landed
   and whose owners have not agreed what a `merkle_roots` row means is
   free; renumbering a 42-commit branch's is not.

The extension goes in a **column**, not in the title. A title is what
`[[Wiki links]]` resolve against and what `#resolve_title` indexes
`COLLATE NOCASE`, so an extension in the title becomes part of every
link to the note, and changing a note's language would rename it and
break every inbound link — a data change wearing a display decision's
clothes.

**#157 is merged into this branch**, and both views read the tag. That
merge is the interesting part of the change, because #157 had asserted
the premise this ticket overturns: its spec compared a tagged fence's
tokens against an untagged one's and required them equal, on the
grounds that the reading view never consulted `Markdown.code_language`.
It does now. The example still passes and is now an assertion about
*degradation* — `ruby` is not in `LANGUAGES`, so it resolves to
`SHARED` — and its comment says which of the two things it is pinning.
Three examples were added for the direction that used to be
inexpressible, including two fences in one buffer resolving separately
so the second cannot inherit the first's language.

The two views get the tag by different routes on purpose. The reading
view has cmark's `fence_info`; a buffer being typed into has no parse
tree, so `BodyTokens` takes it off the fence *line* with
`SyntaxHighlighter.fence_language`. Both hand the string to
`SyntaxHighlighter.language`, so there is one table and one
normalisation — the shape #156's two URL scanners established, for the
same reason: neither scanner is authoritative over the other, and the
answer they funnel into is single.

Cost, measured on this host with `ui/bench/body_frame_bench.cr`
(#157's permanent section) rather than reasoned about: a ~60 KB
all-fence note tokenises in **1.01–1.05 ms** per cache miss with the
profiles, against **1.02–1.06 ms** on #157's tree with the language-less
call — the same number three runs each way. Reading a profile out of a
record and scanning a two-element marker list is nothing next to running
the code tokenizer at all, which is the cost #157 already priced (0.43
ms for prose of the same size).
