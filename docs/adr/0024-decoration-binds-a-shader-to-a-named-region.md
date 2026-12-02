# 0024. Decoration binds a shader to a named region, and the names already exist

## Status

**Proposed — 2026-08-20.** Nothing is built. Extends ADR-0023, which put
shaders in the `.burl` and drew exactly one of them, in one place, bound
to one column.

*That sentence is dated and is history: §1 landed. The current status is
the last paragraph of this section that opens with a status word, and it
is Accepted as of 2026-09-25.*

It was filed as seven landable units, and **as of 2026-09-25 only one
of them is still a ticket.** **#140** (the region namespace becomes
public) is `RESOLVED IMPLEMENTED`. The other six are `RESOLVED
DUPLICATE`, folded into the epic **#250** by Paul on 2026-09-13. Their
bodies are still the design, and they are scheduled as actions under
#250 rather than on their own:
- **#141**: the binding table, one schema step whose number is taken
  on the day it is written (see the amendment directly below), and the
  layered uniform contract.
- **#142**: Decorate mode, where you click a region to bind it.
- **#143**: the editor, and the compile log it finally needs.
- **#144**: trust gains an author.
- **#145**: themes, meaning export, import and the MCP tool.
- **#146**: the bench, run before any of it is a default.

Read any "#14x" below as "that action under #250".

**Amended — 2026-09-02: "schema v8" below names a number that is taken,
and #141 is unbuilt, so this one is a live trap rather than stale
prose.** 8 was allocated by the history lineage's `merkle_roots.kind`
step and is stamped into `.burl` files in use; 13 is `shaders`
(ADR-0023, this branch); the next free number when #141 is written is 14
and will very likely be something else by the time anyone reads this.
Whoever builds the binding table should take whatever `CURRENT_VERSION`
plus one is on the day, and guard the step with a probe for the table it
creates rather than with the number -- ADR-0025 and ticket #162 are the
ruling, and ADR-0023's amendment is the same paragraph from the other
end.

**Amended — 2026-08-20, after review, and the amendments widen it rather
than correct it.** Four asks arrived that the document as written does
not cover: the finer regions §1 deferred, the **caret** and the
text-entry fields (§1's amendment below), a shader over a **run of
text** (§7), and a shader **inserted into prose the way an emoji is**
(§8).

Two of the seven tickets are deliberately **not in the first cut**:
**#143** (the editor) and **#144** (trust gains an author). They fall
out together rather than separately, which is the point — §3's problem
exists only once a human is saving GLSL from inside burl, so with no
editor the existing trust gate is the whole of the story and there is
nothing to retrofit. **#138** (golden coverage for the shader path) is
out by the same review, and §9 records what that costs.

The title now understates the document: after §7 and §8 a decoration
binds to a named region, *or* to a run of text, *or* to a position
inside prose. The filename is left alone because other documents link to
it.

**Proposed — 2026-09-03, still, and §1 has landed anyway.**

`#140` is in the tree: `regions.cr`'s `PROMISED` list, `app_regions.cr`,
and the manifest field the render harness already reads. It landed as a
plain refactor and it is judged as one. Naming the rectangles a frame
draws into is worth doing whether or not anything is ever bound to
those names — the render rules were already asking "did ink land outside
a declared region", and a namespace they can appeal to by name is the
thing that question was missing.

**Nothing else here is accepted, and §1 landing must not be read as the
document landing.** The binding table (#141), decorate mode (#142), the
editor (#143), trust gaining an author (#144), themes (#145) and the
bench (#146) are all unbuilt, and the *decision* they implement — that
decoration is a binding from a region name to a shader — has not been
made. ADR-0023, which this extends, ships **dormant** as of the same
day: the layer this document builds on is switched off, so a decision
about how to layer on it would be a decision about nothing.

The direction has also moved since this was written, and moved away from
the title. What the owner asked for is *character* rather than colour --
grain, ink pooling, an edge that is not perfectly straight -- and stamps
bound to places rather than a scheme applied to a window. Whether that
is this document's binding table with different content, or a different
model entirely, is open. So is whether a stamp animates once on
placement or perpetually; those are different products rather than
different settings, and the perpetual one has the render harness's
determinism problem written all over it (see ADR-0023's Status).

**Proposed — 2026-09-25, still, and amended against master `8291a485`.**
Paul answered the five questions the phased plan put to him on
2026-09-07 (note 82 §10 in the repo's `burl.burl`, *"250 -- decoratable
everywhere and the UI refactor it needs"*). On 2026-09-25 he chose this
document's regions as the next shader work, ahead of switching on
ADR-0023's dormant icons. Neither of those accepts it. §10 below folds
in his five answers and the state of the tree, measured rather than
recalled. It also retracts one claim in Consequences that the code does
not support.

The tickets have also moved (see the list of seven units above): six
were folded into #250 on 2026-09-13 by Paul's ruling that the shader
block leaves the oldest-first queue, which defers the work rather than
rejecting it. #138 is `WONT_FIX` (see §9).

**Accepted — 2026-09-25, by Paul, with nothing yet built beyond §1.**
He accepted it once every design question in §10 was ruled, and before
the first code slice, choosing that over accepting it when that slice
lands. Accepting it decides the model: decoration is a binding from a
region name to a shader, stored in the `.burl` only, and Decorate mode
with the rulings §10 records. It does not mean the model is built.
`ShaderFeature::ENABLED` is still `false`, and the order of the work is
note 82's phases and #250's acceptance criteria. The next slice is code:
the `panel.<name>` renames (before any binding exists), the edge regions
and `footer.mode`, and the first-match fix that §10 says #250 owes.
(2026-09-26: that slice merged as `9344573c`, with the renames, the
edges and the first-match fix (`38c8a687`), but not `footer.mode`, which
no source under `ui/src` emits yet.)

## Context

The ask, in the user's words: a UI to add shaders; the ability to click
most elements to open that UI; theme import; and `burl-mcp` retained and
able to extract a theme.

**The rest of the ask, added on review**, and it is the half that pushed
past a rectangle: decorate the **text** and the **cursor** and the
**text entry**, "so animate typing for example" — and be able to
**insert them in the text like emoji**. The first three are targets that
already have rectangles and are covered by §1's amendment. The last one
is not a rectangle at all, and §8 is about it.

ADR-0023 shipped a shader that is bound to a note's icon and drawn in the
tree's gutter. Everything about the *rendering* generalises — the queue
groups by GL program, takes a rect and a uniform set, and knows nothing
about trees. Almost nothing about the *addressing* does. Four pieces of
existing structure decide how much of this is new work.

**There is exactly one binding, and it is a column on `notes`.**
`notes.icon` holds `shader:<name>`, parsed in `icon.cr`. The footer is
not a note. Neither is a pane border, a scrollbar, or the caret, so
nothing else in the app has anywhere to name a shader from.

**There are exactly two call sites.** `#paint_slot` in the row loop and
`#draw_queued_icons` at its tail, both in `app_draw.cr`. The machinery
underneath is surface-agnostic already; it is reached only from the tree.

**The render manifest already names regions.** This is the finding that
decides the shape of the whole feature, and §1 is about it.

**The trust model assumes shaders arrive from somewhere else.** #124 keys
trust on `(realpath, SHA-256 over the file's shader sources)` and #129
made a moved digest drop trust under a live session. That is exactly
right for a peer or for `burl-mcp`, and exactly wrong for a person typing
GLSL into burl itself. §3 is about it, and it is the decision most
expensive to retrofit.

## Decision

### 1. Target ids are ADR-0013's manifest region names, not a new namespace

`app_manifest.cr` already emits, at draw time, a list of named regions
with rectangles: `tree`, `body`, `context`, `divider`, `footer`,
`empty_state`, `file_browser`, `shader_offer`. A decoration binds a
shader to one of those names.

Reused rather than invented, for three reasons and the third is the one
that matters:

- It is **populated at draw time**, from the same values the frame was
  drawn with, so a target's rectangle cannot disagree with the pixels
  about where it is. That is ADR-0013's whole contract and it is the
  contract a click-to-decorate hit test needs.
- **The render rules already assert those names**, across 111 scenarios.
  Every id is already covered, and every id added later gets coverage in
  the same edit that adds it.
- **A second namespace would drift from the first.** Two lists of names
  for the same rectangles, one for tests and one for decoration, is the
  shape of thing that is consistent for one release.

**The granularity is wrong today and that is additive work, not a
redesign.** Eight regions name whole panes; "most elements" wants the
footer's three zones, the buttons, the scrollbars, the divider's grab
area. Those all already compute rectangles internally — promoting one to
a named region is a few lines, and it makes that element assertable by
the render rules at the same time. #140 does the promotion and is the
blocker for everything else.

**An unknown target id is ignored and draws the default.** A `.burl`
decorated by a newer burl, naming a region this build does not have, must
open. Same non-fatal rule every failure path in ADR-0023 §2 follows.

The cost, stated plainly because it is a real one: **the region names
stop being test vocabulary and become a compatibility surface.** Renaming
`context` to `sidebar` is currently a two-file edit; after this it breaks
every notebook decorated against it. Names get the same care the uniform
contract gets.

#### A target id names a *set* of rectangles, because the caret is two of them

§1 said the granularity was wrong and that promoting an element was a
few lines. That holds for the footer's zones, the buttons, the
scrollbars and the divider's grab area. Two of the elements now being
asked for do not fit quite so quietly, and it is better to widen the
rule once than to discover it three times.

**The caret is already a rectangle.** `app_body.cr:1511` draws it as
`draw_rectangle(caret_x, y - 2, 2, ROW_HEIGHT, BLACK)`, computed at draw
time from caret arithmetic the editor already owns. Promoting it is
naming a rect that exists — the same trade §1 made for everything else,
and it is what makes an animated typing cursor a *binding* rather than a
feature.

**But there can be several of them at once.** burl has multi-cursor:
Ctrl+click drops an additional caret and each draws its own rectangle.
No existing region works that way — eight names, eight rectangles, one
apiece.

So rather than special-case it: **a target id resolves to a set of
rectangles.** The shader draws once per rectangle, with identical
uniforms except `resolution`, which is always that rectangle's own. A
pane is simply the case where the set has one member.

Worth the generalisation because it is not one case, it is three, and
the other two are already built or already specified:

- **The tree's rows.** One binding in `notes.icon`, N rows on screen —
  which is exactly what `#draw_queued_icons` already groups and flushes.
  The existing feature is a set-of-rectangles binding that nobody called
  one.
- **The caret**, above.
- **§7's text runs**, where a decorated run that wraps across lines is
  one span and several rectangles.

Writing "one name, one rectangle" into #140 would mean meeting all three
afterwards, with the namespace already public.

### 2. The uniform contract layers: universal, then per-kind

ADR-0023 §3 defined one flat set — `frame`, `time`, `resolution`, `open`,
`phase`, `fg`, `bg`, `accent`. Two of those are tree-row concepts. A
footer has no "open" and no per-row seed, and an author writing a footer
shader should not have to wonder what burl will put in them.

So:

- **Universal**, pushed at every decorated region: `frame`, `time`,
  `resolution` (the region's own rect), `fg`, `bg`, `accent`.
- **Per kind**, pushed only where they mean something: a tree row keeps
  `open` and `phase`, exactly as ADR-0023 §3 specifies. Other kinds
  declare their own and document them.

Mechanically this costs nothing — `GetShaderLocation` returns -1 for a
uniform a shader does not declare and `SetShaderValue` skips it silently,
so a flat push would also "work". The layering is a **documentation**
decision, and it is worth making because the alternative is authors
reverse-engineering which uniforms are live for which surface by trying
them.

### 3. Trust gains an author, or the editor is unusable

This is the sharp edge, and it is a consequence of moving authoring
*into* burl that did not exist while shaders arrived pre-made.

Trust is `(realpath, SHA-256 over the file's shader sources)`,
length-prefixed and sorted, and #129 re-checks it whenever the shader set
changes under a live session. Every save from a shader editor moves that
digest. Under the current rule, **writing a shader would revoke your own
trust and re-prompt you, on every save.** That is not a papercut; it
makes the editor unusable, and it would push people to disable the
boundary rather than answer it.

So a change reaching the `shaders` table through **burl's own editor,
with a human at it, in this session** is *authored*: it updates the
stored digest in place instead of revoking. Anything else — `burl-mcp`, a
sync, an external `sqlite3`, a theme import — is *received*, and keeps
today's behaviour exactly.

**This is not "trust everything after the first yes."** The distinction
is provenance, not time: the same bytes arriving from the editor and from
a peer get different answers, which is the correct reading of ADR-0023 §5
("a `.burl` does not run its shaders because it has them" is about code
*you did not write*).

The risk to name, because it is the way this goes wrong: if the
authored-update path is reachable by anything other than the editor, it
is a trust bypass with a friendly name. It must be a single narrow call
on the edit-commit path, not a flag that other code can set.

### 4. The compile log becomes necessary, which reverses ADR-0023 §2

ADR-0023 §2 settled for reporting *which kind* of failure — compile
versus link — with no compiler message, because raylib hands the log to
`TRACELOG` and frees it, `raylib-cr` does not bind `SetTraceLogCallback`,
and `TraceLog` truncates to 256 bytes minus its prefix anyway. That was
the right answer **for installing a shader somebody else had already
made work.**

It is the wrong answer when burl is the authoring tool. Writing GLSL
against "did not compile", with no line number and no message, is not a
feature.

So the fd-1 capture that §2 rejected is adopted: `dup` stdout, `pipe`,
`dup2` around the compile call, restore, read. It works because raylib
`fflush`es every trace line. It is global process state for the duration
of one compile, on one thread, which is tolerable for a call the editor
makes deliberately and not once per frame.

The message will arrive **truncated** at ~244 bytes, and the log is still
not stored — this buys the *first* error, usually with a line number,
which is the difference between iterating and guessing. Say so in the UI
rather than implying the compiler said only that.

Recorded because reversing a decision quietly is worse than reversing it:
§2's reasoning was not wrong, its premise changed.

### 5. A theme is a bundle that dissolves into the `.burl`

A theme is **bindings plus the sources those bindings name**. Two
operations:

- **Export** produces a standalone artifact — JSON, sources inline —
  that can be shared, versioned, or mailed. `burl-mcp` gains a tool that
  returns exactly this, which is the "extract a theme" half of the ask
  and is a read, so it needs no new trust machinery.
- **Import** writes the sources into the `shaders` table and the bindings
  into the binding table, and then **there is no theme object left.** It
  dissolved. Afterwards the `.burl` is decorated and self-contained, and
  ADR-0010 holds: the notebook is still one portable file that carries
  everything it needs.

That asymmetry is deliberate. A theme is a *transport*, not a thing burl
stores; storing it would mean two sources of truth about what is bound,
and the file would have to say which one wins.

Two consequences worth building for rather than discovering:

**Import is one trust decision covering N shaders that paint the
chrome.** The digest moves once, so the existing mechanism gives exactly
one prompt — which is right. But the prompt must say *how many* shaders
and that they paint the interface, because "this file wants to run a
shader" is an honest sentence for an icon and a misleading one for a
theme.

**A name collision on import is a conflict, not an overwrite.** A theme's
`diamond` and your `diamond` are different code under one name, and
`notes.icon` references shaders *by name* — so silently overwriting would
repoint every note already wearing yours, with no edit to any note and no
hash moving on the notes themselves. The import has to surface the
collision and let the user choose. This is the same class of failure
#121 avoided when it refused a foreign key from `notes.icon`.

### 6. It gets a bench before it gets a default

#125 priced the primitive: a batch flush costs 2–4 µs of CPU and 18–25 µs
of frame time, `BeginShaderMode` flushes whenever the program id changes,
and N distinct programs on screen is ~2N flushes. Grouping by program
recovers 2.1–2.4×, but **only when programs repeat** — and decorating
every surface with a different shader is precisely the case where they do
not.

So #146 extends `ui/bench/shader_icon_bench.cr` to chrome-plus-rows, and
the number goes in the ticket before decoration is anything's default.
The same shape as #125: alternating arms, a null arm, min/median/max, and
a section pointing the timer at something known to be slow — and reported
on **both** a CPU timer and a frame timer, because #125 found a
400-iteration fragment shader that moved the CPU timer by 0.03 ms and the
frame timer by 8.4 ms.

### 7. A run of text is a target, and `rich_spans` already addresses it

"Decorate text" is not a region binding, and the difference is not
cosmetic. A region is a rectangle on the screen. A decorated word is a
range of *characters* that moves when you type in front of it.

burl already owns the machine for that. `notes.rich_spans` is an
offset-range-to-style map, and `rich_text.cr` carries `shift`, `diff`,
`apply` and `normalize` — the arithmetic that keeps those ranges glued
to their words through every edit. A shader over a run of text is a span
style, and it inherits every bit of that for free.

**Where it lives follows from #141's distinction rather than restating
it.** A chrome binding is a property of the notebook's *appearance* and
belongs in the binding table. A decorated run is a property of the
*note*: it should travel when the note moves, and it should be gone when
the note is. That is the same argument that keeps `notes.icon` a column
on `notes` instead of a row in the binding table, and it lands the same
way — text-run decoration is a span style, not a binding.

The rectangles come from arithmetic already written. A decorated run is
laid out the way a selection band (`RaylibWidgets::BodySelection.band`,
drawn from `app_body.cr:3138`) and a spelling squiggle (`#draw_squiggle`,
`app_body.cr:3364`) already are, and a run that wraps across
lines is several rectangles — §1's set rule arriving a second time, from
a different direction and without being planned for.

Its uniform kind is `text_run`: the universal set and nothing else for
now. Declining to invent `char_index` and `run_length` before an author
has asked for them is the same restraint §2 is about.

### 8. An inline shader is a character in the text

The last ask, and the only one that fits nothing already here: a shader
**inserted into prose the way an emoji is** — not decorating a word, but
sitting between two of them as a thing in its own right.

**It is a literal token in the body markdown**, spelled with the scheme
`notes.icon` already uses and wrapped in delimiters so it reads as one
thing in running text:

    A note about the build :shader:diamond: and what it cost.

The alternative — a zero-width anchor in `rich_spans`, invisible to the
markdown — was considered and rejected. It keeps prose clean, and it
loses the decoration the moment the text leaves burl: copy it into a
mail, export it to HTML, read it back over `burl-mcp`, and the shader is
simply gone with nothing left to say it was ever there. ADR-0010 makes
the `.burl` a portable file that carries everything it needs; a body
whose text no longer describes its own contents is that same failure one
layer down.

**The scheme is reused, not invented.** `icon.cr` already parses
`shader:<name>` and `marker:<id>` out of `notes.icon`, and spends thirty
lines on why a bare name would have been wrong there: a flat namespace
makes a built-in and a shader collide, and makes "not in this file"
indistinguishable from "not in this version". Every one of those reasons
applies here unchanged, so the token *contains* the identical string the
column stores. One way to name a drawable thing, wrapped in colons when
it appears in prose.

Four rules, and the second is load-bearing:

- **An unknown name renders as the literal token.** The same non-fatal
  fallback every path in ADR-0023 §2 lands on — and here it is strictly
  better than a blank, because the text tells the reader what was meant.
- **An untrusted file renders the literal token too.** A note body is
  not a way around ADR-0023 §5's gate, and this is where that matters
  most: bodies arrive by sync and by `burl-mcp`, which is precisely the
  "code you did not write" the gate is about. Nothing new is required —
  it is the existing gate — and it is stated here because a reader will
  want to know the question was asked rather than missed.
- **One token to the caret**, on #42's precedent: a bound wiki link is
  already atomic to the caret rather than a run of characters, so the
  arithmetic exists and has been debugged once.
- **The advance box is square, at the line's height, and is reserved by
  the layout without compiling anything.** Wrapping runs on frames where
  the shader may be uncompiled, untrusted, or missing entirely, and a
  paragraph that rewraps depending on whether a GL program linked would
  be a genuinely awful bug to be handed.

Two consequences worth naming now rather than meeting later.

**This is #146's bad case, exactly.** #125 measured that grouping by
program recovers 2.1–2.4× *when programs repeat*, and a paragraph
carrying six different inline shaders is precisely where they do not.
#146's axes should include inline atoms per body.

**And it extends §5's collision hazard into prose.** §5 argues that a
theme's `diamond` colliding with yours must be a conflict rather than an
overwrite, because `notes.icon` names shaders by name and an overwrite
silently repoints every note wearing one. Inline tokens name them the
same way, so an overwrite now also repoints every `:shader:diamond:`
inside every note *body* — no edit to any note, no hash moved, the text
identical and the picture different. That moves §5's "surface the
collision" from good manners to a requirement.

### 9. The shader path ships without golden coverage, deliberately

This document as first written promoted **#138** to a blocker: no render
scenario carries a shader, so the entire path is verified only by a
human driving the binary under Xvfb, and that was argued to be
intolerable once shaders paint the chrome.

**That call was reversed on review, and it is recorded rather than
quietly dropped.** The reasoning above is not wrong; it is outranked.
Photographing a shader means photographing something *animated*, so it
needs `BURL_UI_SCREENSHOT_FRAMES` to pin a frame, a scenario that
installs through the picker, and #137's `BURL_UI_SHADER_LOG` gap in
`harness.sh` closed first so that a scenario cannot write into a real
`~/.local/state/burl/`. That is a substantial piece of work standing in
front of a feature whose whole point is to be looked at.

What it costs, stated plainly so that nobody has to rediscover it: **the
uncovered paths are the fallback paths, and the fallback paths are the
ones this document leans on.** "Untrusted draws the literal token", "an
unknown name draws the marker", "a compile failure falls back to the
text" — each is invoked repeatedly above as the thing that makes a
failure non-fatal, and each is currently believed rather than tested.
The specs cover the model side; the pixels are unwitnessed.

If a fallback regresses silently, this is the paragraph that predicted
it.

### 10. Amended 2026-09-25: Paul's five decisions, and the tree they land on

Every claim below was measured against master `8291a485` and is cited
by file and line. Line numbers are facts about the world, so re-measure
one before relying on it.

#### What "done" means: #250's acceptance criteria

Paul approved them on 2026-09-25, and they are posted as a comment on
<https://todo.sr.ht/~ninjapanzer/burl/250>. They govern "are we done",
and the scope can change underneath them. The ticket comment is the
source, and this is a quotation of it:

1. From the menu I enter Decorate mode, hover any region (including a
   2px edge) and see its name, pick it, and bind a shader the file
   carries. Esc leaves and changes no pixels.
2. A bound edge (the divider, the footer rule, the CONTEXT rule, a panel
   border) visibly carries character: it is not perfectly straight and
   has grain.
3. I close and reopen the file and every decoration is still there.
   Nothing decoration-related is in settings.json.
4. A decorated copy opened on another machine asks once, naming how many
   shaders paint it, before any runs. Declining shows it undecorated.
5. Binding "none" returns that region to exactly its undecorated pixels.
6. A stamp I place stays with its block when I edit above it, and
   animates once or keeps animating, as I chose.
7. An undecorated notebook costs nothing extra, and the bench number for
   a perpetually animating stamp is recorded on this ticket.
8. Every region a decoration can bind is asserted by the render tests on
   ALL of its rectangles.

AC 2 needs `footer.rule`, `context.rule` and `panel.<mode>.border` to
be promised, and the wider paint band (D2 below). AC 8 is the fix the
first-match gap owes (below).

#### D1: a decoration lives in the `.burl` and nowhere else

Bindings, stamps and shaders are properties of the notebook and travel
with it. Nothing decoration-shaped goes in `settings.json`. Column
width, font size and scheme are preferences and stay where they are.

For this document, that makes §5's dissolve-on-import the only way a
decoration persists. §5's arrival prompt ("N shaders paint the chrome")
is therefore what every decorated notebook meets on another machine,
not an edge case. §7's runs (`rich_spans`) and §8's atoms (body text)
were in the file already and do not change. The per-user file is
recorded under *Alternatives considered*.

#### D2: edges carry character first

The first things decorated are the divider, the panel borders, the
footer rule and the CONTEXT rule. The page ground comes after them, and
stamps after that. The binding table's first real target is therefore
an edge, not a pane. The tree today:

- **Only one of the four edges is a promised name.** `divider` is in
  `PROMISED` (`ui/src/burl_ui/regions.cr:229`) and is emitted
  unconditionally as a 2px column (`app_regions.cr:112`). `footer.rule`,
  `context.rule` and every panel border are not promised. They exist
  only as pixels inside larger regions.
- **All four already go through one of three helpers, so the draw seam
  for edges exists before phase 3 does.** #329 gave every thin line one
  spelling: `draw_hrule` (`app_draw.cr:106`, 18 call sites), `draw_vrule`
  (`:125`, 2) and `draw_thin_outline` (`:59`, 36 call sites across 21
  files, and not all of them are panel borders). The divider is
  `app_draw.cr:426`. The footer rule is `app_footer.cr:568`. The CONTEXT
  rule is `app_context_pane.cr:1799`, with its header underline at
  `:2082`. Panel borders go through `draw_thin_outline`, for example
  `app_help.cr:102` and `app_conflicts.cr:508`.
- **Their colours are pigments, not roles.** The divider is
  `Raylib::LIGHTGRAY` at its call site. `FOOTER_LINE`
  (`app_footer.cr:525`) and `CONTEXT_LINE` (`app_context_pane.cr:304`)
  are the same constant under other names. §2's `fg`/`bg`/`accent`
  therefore have nothing true to hand an edge shader until the chrome
  role set exists (note 82 §4; #171's scope, now an action under #250).
- **An edge with character is wider than its line.** "An edge that is
  not perfectly straight" has to put ink beside a 1px line, but the
  divider's region is 2px wide and `resolution` is the region's own
  rectangle (§1). **Ruled by Paul on 2026-09-25: an edge's paint band may
  be wider than the drawn line**, with a draw-order rule so that it
  cannot overpaint text in the neighbouring panes. **The rule, also
  ruled on 2026-09-25:** the band paints after each pane's fill and
  before that pane's text, and a floating panel is drawn after the band
  and covers it. The option he
  declined was keeping the shader inside the 2px, which would reduce
  "character" to what fits in two columns. The band is a paint rectangle
  only. The recorded and asserted region stays the drawn line. The separate question of *which* divider is
  picked, the drawn rule or the splitter's grab area, is settled by the
  minimum pick target below: the rule is picked, and no `divider.grab`
  exists.
- **The panels are renamed to `panel.<mode>`, ruled by Paul on
  2026-09-25.** Note 82 §3 proposed `panel.<mode>` and
  `panel.<mode>.border`. No `panel.` name exists. Instead, thirteen
  panels are already promised under bare names (`regions.cr:240` and
  `:242-253`; `:241` is `empty_state`, which is not a panel). Paul chose
  the rename over keeping the names, because **a rename is free only
  while no binding exists.** Once the binding table has a row, renaming
  a region breaks every notebook decorated against the old name (§1's
  compatibility cost). Borders then sit at `panel.<mode>.border`. The
  rename is **not done in this amendment**. It lands, with its goldens'
  `.rules`, before the first binding is written.

  The old and new names, with each `<mode>` taken from `App::Mode`
  (`app.cr:94`) in snake case. The `.rules` column lists the scenarios
  whose `region` directive names the panel, measured at `8291a485`:

  | old | new | `region` directives in |
  |---|---|---|
  | `help_panel` | `panel.help` | help-over-markdown-note |
  | `file_browser` | `panel.file_browser` | attach-browser-folder, import-nothing-to-drain, import-pick-browse, import-refusal-wrapped |
  | `settings_panel` | `panel.settings` | 16 `settings-*` scenarios: attachment-threshold, autosave-interval, composite-off, font-increased, idle-fps, narrow-tree, narrow-tree-dropdown-open, open, pinned-for-file, save-on-close-off, small-window, small-window-scrolled, tab-size, theme-dropdown-open, wrap-at-60, wrap-dropdown-open |
  | `theme_editor` | `panel.theme_editor` | theme-editor-narrow-tree |
  | `conflict_panel` | `panel.conflicts` | none |
  | `merge_editor_panel` | `panel.merge_editor` | merge-editor-open |
  | `line_conflict_panel` | `panel.line_conflict` | write-conflict-resolver, write-conflict-two-versions |
  | `merge_preview` | `panel.merge_preview` | import-preview-occludes |
  | `serve_panel` | `panel.serve` | none |
  | `import_pick` | `panel.import_pick` | import-pick-browse-back, import-pick-recent |
  | `tracing_panel` | `panel.tracing` | tracing-ca-missing, tracing-enabled, tracing-field-focused, tracing-panel-open |
  | `shader_offer` | `panel.shader_offer` | none (drawn by no frame, see below) |
  | `guidance_offer` | `panel.guidance_offer` | guidance-accept-offer, guidance-accept-offer-open |

  No `App::Mode` draws the last two. Paul ruled on 2026-09-25 that they
  take the prefix anyway, because they are decoratable panels like the
  rest, so `panel.` names a decoratable panel and not strictly a mode.

  The code the rename also touches: the emits in `app_regions.cr`
  (`:193-321`), `guidance_offer` at `app_guidance.cr:596`, `PROMISED`
  itself, and the `shader_offer` row at `ui/region-drawn-check.sh:127`.
  Three same-spelled strings in `rules.cr` must *not* move with it:
  `:765` and `:856` read the manifest's top-level `merge_preview` and
  `file_browser` picker blocks, and `:3759` is a `.rules` directive
  keyword. The literal strings in
  `app_draw.cr:1347-1442` are **`App#modal_overlay`'s labels** under
  the manifest's `overlay` key, and **they move with the regions.** This
  amendment first said the labels were a separate decision because
  nothing binds to them. That is true, and they have another reader:
  `ui/region-drawn-check.sh` fails a frame whose overlay label differs
  from the panel region it draws, with the message "draws the $panel
  panel and names its overlay '$overlay_name'. Two covering panels in
  one frame, or the wrong one named." `app_draw.cr` states the same
  equality on purpose: "a `.rules` file naming `settings_panel` and a
  failure naming `settings_panel` are talking about the same box." So
  the 11 `modal_overlay` arms and the 7 `overlay` directives are renamed
  in the same commit.

  **`panel` is itself a region, and binding it decorates every panel**
  (Paul, 2026-09-25). `regions_spec.cr`'s parent rule requires every
  dotted name's parent to be promised: "`footer.file` without `footer`
  would mean a decoration could bind to a zone whose containing pane is
  not itself a target". So `panel` is emitted with the same rectangle
  as whichever panel is up, *after* `panel.<mode>`, so that the specific
  name wins the area tie in Decorate mode's hit test. Reaching the
  general name from Decorate mode needs a second way in (a list, for
  example). That is Decorate mode's problem and not the rename's, and it
  is on Open under #250.

  **A panel's border is `panel.<mode>.border`, and it is four
  rectangles.** It is the ring `draw_thin_outline` draws, recorded as its
  four 1px edges under one name by `record_thin_outline`, which mirrors
  the draw's arithmetic. One bounding box would be smaller than the panel
  region around it, so the hit test would answer the border for every
  point inside the panel. `panel.shader_offer` and `panel.guidance_offer`
  have **no** border region: their outlines are per button
  (`app_shader_offer.cr:566`, `app_guidance.cr:607`), not around the
  strip. The line-conflict hover card (`app_write_conflicts.cr:562`)
  draws the same outline but is not `panel.line_conflict`: it draws only
  outside that mode, and it has no region name yet.

#### D3: stamp animation is chosen per stamp, transient or perpetual

The stamp itself is outside this document, which binds to regions. A
stamp binds to a position a person chose, and its table, its
`animation` column and its anchor to a block's stable id belong to its
own ADR. What does belong here is the clock both kinds read, because
every region shader reads the same `time` uniform (§2).

The frame-effects prototype (`fe5b3afd`, 2026-08-14, on branch
`shader-frame-effects` only) settled the clock's shape: **the clock is
a frame counter, not a wall clock**, because a `GetTime()` uniform puts
every effect out of the render harness's reach. Its other two
decisions carry over too. The app does not know it moved: a window
effect is drawn around an inset offscreen target and the mouse offset
is shifted to match. And the app is blitted, not resampled: the effect
is an alpha layer over the content, never a texture fetch through it,
because text fetched through a texture is visibly softer at 14px. The
clock is therefore an injectable seam, landed before the first shader
that reads `time`, in the shape of `TODAY_OVERRIDE`.

#### D4: the seams phase extracts the UI-composition shard

This decision reverses note 82's recommendation. Phase 3 produces a
shard holding the Surface protocol, the panel protocol, the action
table and a renderer adapter. The adapter is the only layer allowed to
name a raylib type, and burl is the shard's first consumer. For this
document, that places `BeginShaderMode` and #125's grouping-by-program
in the adapter, which is where a binding wraps a fill. Nothing has been
extracted yet. `ui/shard.yml` has no such dependency.
`docs/design/0004-bounded-contexts.md` was last changed on 2026-08-23
(`f3f381b5`), before D4, and still says "Until a second consumer exists, a boundary documented is
worth more than a shard published" (`:18-19`), without the override D4
asked it to record. #502, the
open ticket for "the refactor proper", describes the work in place
(every `app_*.cr` names its region, and `Overlay::Budget` is the one
authority). It does not describe an extraction.

#### D5: the dormant switch flips last, as its own commit

`ShaderFeature::ENABLED = false` (`ui/src/burl_ui/shader_feature.cr:104`).
It flips after the binding table, Decorate mode, authored trust (§3)
and the bench (§6) have landed, in a commit that changes nothing else.

#### Decorate mode, as ruled by Paul on 2026-09-25

- **Entry is a "Decorate..." item in the menu.** A chord may be added
  later. The mode repurposes every click, so entering it by accident is
  the failure to design against.
- **Only the region under the pointer is outlined**, with a tag naming
  it. Regions nest, so outlining all of them at once (65 promised
  names at `6f512514`) would draw overlapping outlines.
- **Every region has a minimum pick target of about 8px.** A region
  thinner than that in either dimension is hit-tested on a strip padded
  out to 8px around it. Where padded strips overlap, the smallest area
  wins, **measured on the padded rectangle**, which is what the pointer
  hit (ruled 2026-09-25). This is `Regions.innermost`'s existing rule
  (its strict `r.area < best.area`, `regions.cr:376` at `6f512514`)
  applied to the padded rectangles. This one rule settles the 2px divider and the 2px
  caret (`body.caret` is 2x22 at `[400,8]` in `body-open`), so there is
  no `divider.grab` and no special case. It applies to the Decorate-mode
  hit test only. What is *recorded* and *asserted* stays the drawn
  rectangle.
- **The mode line is a new region, `footer.mode`** (ruled 2026-09-25).
  While Decorate mode is up, the line runs from the right edge of
  `footer.menu` to the left edge of `footer.chips`. In `body-open` that
  is x=72 to 657, where `footer.file` today is `[72,432,187x16]`. The
  file details are hidden while the mode is up. `footer.file` is not
  emitted on those frames, and `footer.mode` is emitted in its place,
  so a decoration bound to `footer.file` never paints the mode line.
  The name is decided and nothing draws it yet. Under `regions.cr`'s
  rules it enters `RESERVED`, or goes straight into `PROMISED`, in the
  same commit that draws it, together with the `.rules` line that
  asserts it.
- **A general region is reached by climbing, with `]` and `[`**
  (ruled 2026-09-25). A name that the pointer can never win, such as
  `footer` behind its zones, `panel` behind `panel.<mode>` (the two tie
  on area), or `tree` behind `tree.guidance_mark`, is reached with `]`,
  which climbs from the innermost region to its parent. `[` steps back
  down. `footer.mode` shows the chain under the pointer, innermost first
  ("footer.menu < footer"), and names the current one. Moving the
  pointer resets to the innermost region. The rejected alternative was a
  right-click list of the regions under the pointer, which was declined
  because it is one more floating surface that would itself need a
  name, a `modal_overlay` arm and a Budget placement.
- **You pick what you see** (ruled 2026-09-25). A region is not hit
  where a floating region drawn after it covers it. Under the bare
  area rule, the pointer at (190,340) in `search-filter-open-wraps-a-row`
  would pick `drawer.filter` rectangle 1 (1254 px) *through*
  `drawer.picker` (23040 px), which covers it completely. That would
  outline a button nobody can see, over the picker's text. The hit test
  therefore needs draw order as well as area, and a covered region stays
  reachable by closing what covers it or by climbing.
- **Panels are decorated from a `panels >` list** (ruled 2026-09-25).
  `App` has one `@mode` (`app.cr:94`), every panel is a mode, and
  Decorate mode is a mode too. So a panel is never open while Decorate
  mode is up, and "enter Decorate mode with a panel open" cannot happen.
  Instead the mode line carries `panels >`, which lists the thirteen
  `panel.*` names. Choosing one opens that panel **frozen**: drawn, with
  only its regions live to the pick. This is the only mechanism that
  reaches every panel. A "Decorate this panel..." row in a panel's own
  menu would reach settings alone, since it is the only panel with a
  menu. Note that the climb keys and this list are two different ways
  in, by choice.
- **With no shaders in the file, the bind panel still opens**
  (ruled 2026-09-25). It lists only "none" (undecorated), says in one
  line how a shader arrives (`burl-mcp` or a theme, and the editor
  later), and greys out Bind. The mode behaves the same whether or not
  the file carries shaders yet.
- **A floating panel covers a bound band, and that follows from the
  draw-order rule rather than being a new ruling.** In
  `settings-narrow-tree` the tree ends at x=200, so the divider is at
  x=199, and `panel.settings` spans x=39..341 and y=-1..431. A band bound
  to the divider is therefore entirely hidden while settings is up, and
  it reappears unchanged when the panel closes. The decoration visible
  on that edge is the panel's own (`panel.settings.border`), if one is
  bound.

#### A target that names a set of rectangles is not covered for free

**Fixed in `38c8a687`** (merged as `9344573c`): the `region` directive
now asserts every rectangle a name emits, in emission order, and a file
stating fewer lines than the name emits fails. What follows is the gap
as it stood, kept as the argument for the fix.

§1's amendment makes a target id a set of rectangles, and Consequences
says that "every promoted region gets golden coverage for free". **For
a name with more than one rectangle, that is false, and it is retracted
here.**

- `body.caret` is recorded once per caret, inside
  `@body_editor.cursors.each_with_index` (`app_body.cr:3150-3182`).
- `record_region` appends with no uniqueness check
  (`app_regions.cr:52-53`).
- The `.rules` `region` directive takes the first match only:
  `@manifest.regions.find { |r| r.name == want_name }`
  (`ui/spec/render/rules.cr:2043`).

So a name with N rectangles has its first rectangle witnessed and the
other N-1 unwitnessed. **This is already live, not waiting for
decoration.** The render check's manifests for this tree
(`checks.burl-ui-render`, all 500) show 282 that emit at least one name
more than once. The names are `tree.guidance_mark` (271 manifests, once
per marked row), `drawer.filter` (10, once per wrapped row) and
`body.caret` (3, once per caret). Six scenarios assert a `region` on a
name that their own manifest emits more than once: `guidance-marks` on
`tree.guidance_mark`, and `search-filter-open-wraps-a-row`,
`search-group-empty`, `search-groups-all`, `search-groups-all-clicked`
and `search-groups-two` on `drawer.filter`. Each of those checks one
rectangle and passes over the rest. No scenario asserts `body.caret`.

This is a different gap from §9's. §9 is "no scenario installs a
shader", and this gap survives after one does. **#250 owes the fix**:
it is not a separate bug, by Paul's ruling of 2026-09-25. The reader
it needs already exists, `Regions.all_named` (`regions.cr:344`), and a
`region` assertion on a set-valued name either asserts every member
through it or asserts the count. It has to be decided before
the caret, the tree's rows or a wrapped text run is bound.

"Covered" also claimed more than the tree does for single rectangles.
What a promised name is guaranteed is that some golden *draws* it,
because `region-drawn-check` refuses a promised name that no frame
draws (the rule is argued at `regions.cr:180-191`). There is one
exception, and it is the one that matters here. `shader_offer` is
promised and drawn by none of the 500 frames. `ui/region-drawn-check.sh:127`
exempts it, because `ShaderFeature::ENABLED` is false. 51 names are
promised and 50 are drawn. A rectangle that is
*asserted* needs a `region` directive or a built-in invariant. The
divider has the invariant (`rules.cr:1643`). `footer.menu`,
`footer.file`, `footer.chips` and `footer.marked` have neither.

#### Facts in this document that have expired

- **§1's "eight regions", said to be emitted by `app_manifest.cr`.**
  There are 51 promised names (`regions.cr:202-254`), 50 of them drawn,
  and `RESERVED` is empty (`:302`). `context.filters` alone has seven
  children, where note 82 planned three. The pane-level
  regions are emitted by `App#layout_regions` (`app_regions.cr:84`),
  and the finer regions come through `record_region`.
- **"111 scenarios".** The corpus is 500 goldens with 500 `.rules`.
- **The caret at `app_body.cr:1511`.** It is at `:3182` now, once per
  caret. §7's `:1484` and `:1645` had expired too, and were re-measured
  on 2026-09-26: at the accepted commit `3d8d754a` neither line was a
  band or a squiggle any more. §7 now names the two by method, with
  today's lines beside them. The names outlive the lines.
- **The schema number.** `CURRENT_VERSION` is 25
  (`backend/src/burl/migrate.cr:239`), and that is a number about the
  world too. The 2026-09-02 rule stands exactly: take
  `CURRENT_VERSION` plus one on the day, and guard the step with a
  probe for the table it creates, never with the number (ADR-0025).

  **Settled 2026-09-26, and the amendment did its job.** The table
  landed as `bindings` at schema **26**, taken as `CURRENT_VERSION`
  plus one on the day and guarded by `table?(conn, "bindings")` with
  no version gate beside it — `Migrate.to_v26`, with the DDL written
  out literally beside every other step's. The "schema v8" the
  document was filed with was wrong by eighteen numbers by the time
  anybody built it, which is the whole argument for the probe rather
  than an embarrassment. `migrate_spec.cr` holds all three cases: a
  file stamped 25 with no table, a file stamped past 26 with no table
  (the one a number alone would skip in silence), and idempotence at
  that foreign number.

  What the table is, for a reader who does not want to open
  schema.sql: `region TEXT PRIMARY KEY`, `shader TEXT NOT NULL`,
  `created_at`, `updated_at`, and a trigger. No CHECK on the region
  and no foreign key to `shaders`, both for §1's reason — resolution
  is a lookup, not a constraint. **Not in the merkle tree**, so a
  decoration does not ride a drain; §5's theme bundle is the
  transport, and schema.sql carries the argument beside the table.
  Until Decorate mode exists, bindings are written through
  `burl_binding_set` / `_delete` / `_list`, by Paul's ruling of the
  same day.
- **Consequences' "#138 should land before #142".** This contradicts
  §9, and #138 is `WONT_FIX`. Note 82's phase 4 plan closes the gap
  more narrowly: once the clock is pinned, one scenario per fallback
  path (untrusted draws the token, an unknown name draws the marker, a
  compile failure draws the text).

#### What a shader says about itself: `// burl:` lines, and edge reach (amended 2026-12-01)

A shader can say things about itself that a picker or a painter needs
before it compiles anything. It says each in a GLSL comment on a line
of its own, `// burl: <word> ...`, so the source compiles whether or
not a given burl reads the line, and an older burl skips a line it does
not know. Stickers were first, with `// burl: duration N` (ADR-0062).
`ShaderPragmas` (`ui/src/burl_ui/shader_pragmas.cr`) reads them.

**`// burl: for <use>[, <use>...]` says what the shader is made for**
(review 2045 item 3 B, Paul, 2026-12-01: *"whatever stamps i have can
also be used as borders whihc is odd"*). Before it, the `shaders` table
held a name and a source and nothing else, so every picker offered
every shader: burl's stickers as borders, `drift` as a sticker.

- **It is an open vocabulary, not a choice between two.** A shader
  names one use or several (`for edges, stickers`), by comma or blank,
  and more than one `for` line adds to the set. Today's uses are
  `edges` (an edge's bind panel) and `stickers` (the sticker panel).
  **A new use is added by name**, beside these, when a new kind of
  picker needs one: pane backgrounds and text effects are expected
  next (review 1946), and none is added until Paul confirms its scope.
- **A use word this burl does not know is kept and ignored.** It is not
  an error, so a shader written for a newer burl still loads in an
  older one, and is offered to no picker whose word it does not name.
- **Each picker offers the shaders that name its own use, and the
  shaders that name none.** A shader written without the line, which
  is every shader written before it, is offered everywhere, as before.
  That is the cost Paul accepted: such a shader still shows in both
  panels until its author adds the line.
- burl's own shaders carry it: the four stickers say `for stickers`,
  `drift` and the shader editor's starter say `for edges`. A file
  holding a copy of a sticker from before the line lists it in both
  panels (and the sticker panel shows it as an edited copy, under
  STARTER-VANISHES) until it is replaced.
- An edge's bind panel keeps listing the shader the edge is bound to
  now, whatever it declares, so a binding made before the line is
  shown rather than read as "none". A region that is not an edge has
  no use word yet and is offered every shader.
- An edge in a file whose only shaders are stickers lists none of
  them: its panel shows "none", chosen, then the starter `drift` under
  STARTERS, then "+ new shader", as review 2045 drew it.

**`// burl: reach N` lets an edge paint past its line** (REVIEW 1947 B,
Paul, 2026-11-28: *"its all too thin I need these to go outside their
drawn borders"*). It supersedes REVIEW 1727 Q1's 3 px for a shader
that declares it, and only for one that does.

- N is pixels, clamped to 0..96. The band grows N px on both sides of
  its line, so the line stays at the middle of the shader's canvas:
  reach 64 on the divider is a 131 px wide quad, on the footer rule a
  131 px tall one. Without the line, or at 0, the band is today's 3 px
  and nothing about the frame changes.
- **The order: each pane draws its fill, then every band that reaches
  into it, clipped to that pane, then its text.** So the reach lies
  behind the tree's rows, the breadcrumb, the CONTEXT column and the
  footer's words, never over them. The band's own 3 px core is still
  painted where the edge is drawn, as before. The panes tile the
  window (the tree, body and CONTEXT columns, the strips above the
  footer, the footer), and each piece has the core cut out, so no pixel
  is painted twice; every piece draws the whole quad under a scissor,
  so the pieces meet as one picture. Floating panels are drawn after
  the panes and still cover the bands, and so does a strip that fills
  itself, such as the shader offer.
- Reach is for the four layout edges: the divider, the footer rule, the
  CONTEXT rule and its header rule. A panel's border keeps its 3 px
  band whatever its shader declares; whether a floating panel's border
  may reach outside the panel is undecided (plan 1857's backlog).
- Reach is decided in one place (`App#reach_for`), so a binding that
  overrides a shader's reach, if Paul rules one, changes no draw pass.
- What it costs is the bench's "reach 64" arms
  (`ui/bench/shader_icon_bench.cr`): one quad per edge (the order this
  rejects), and per pane (the order it rules), whose pieces must stitch
  back to the one quad pixel for pixel.

## Consequences

**The region namespace becomes a compatibility surface.** It was test
vocabulary, changeable in one commit. After #140 a renamed region breaks
every notebook decorated against it, so the names need the deliberation
the uniform contract already gets — and #140 should say out loud which
names it is promising.

**Trust grows a second path, and that path is the attack surface.** §3's
authored-update is correct and is also the one place where a bug means
"executable content from a stranger silently keeps its grant". It wants
the narrowest possible implementation and a spec that asserts a
`burl-mcp` write does *not* take it.

**Every promoted region can be asserted, on every rectangle it
records.** This sentence used to say every promoted region "gets golden
coverage for free". §10 retracts that: a promised name is guaranteed to
be *drawn* by some golden, not *asserted*. It then said the `region`
directive read only the first rectangle a name records. That stopped
being true in `38c8a687` (merged as `9344573c`). The Nth `region` line
now asserts the Nth rectangle (`ui/spec/render/rules.cr:2063-2071`), and
a file that states a different number of lines from the rectangles the
name emits fails (`:3979-3986`). That count covers only names the file
mentions: a name no `.rules` mentions is still asserted by nobody. The
happy half of §1 is still real. The same
edit that makes an element decoratable makes it assertable, and
somebody has to write the assertion.

**#138 was argued here to stop being a nice-to-have, and §9 and §10
overrule that: #138 is `WONT_FIX`, and the narrower replacement is the
three fallback scenarios §10 names. The rest of this paragraph is the
original argument, kept as history.** No render scenario carries a shader
at all today, so the entire shader path has no golden coverage and the
live passes were the only check. That was tolerable for a 17px icon in a
feature nothing defaults to. It is not tolerable when shaders paint the
chrome, and #138 should land before #142 rather than after.

**burl becomes a place people share executable content.** Icons were
opt-in decoration authored by the notebook's owner; a theme is something
you download because it looks nice. Nothing in §5 makes that unsafe on
its own — the trust boundary is unchanged and GLSL still cannot read
files or reach the network — but the *social* surface is new, and the
"unbounded loop hangs the GPU and takes the compositor" failure mode from
ADR-0023 §5 now has a distribution channel. Worth watching rather than
worth blocking.

**The binding table's schema step will cost every existing file a
save.** When this was written, v6 and v7 each did, because ADR-0011's
lean tail is rebuilt on the first open. That is an argument for landing
any other pending schema change in the same step. Re-read on
2026-09-26, and still true. `Database.open` saves whenever
`Migrate.run` reports a write (`backend/src/burl/database.cr:380-383`).
A `CREATE TABLE` step must report one, because it grows the file
although it writes no row. That is asserted by
`backend/spec/migrate_spec.cr:2299` for `to_v13`, on a fixture with no
ZIP tail, so the save is proved rather than restated. The one exception
is a checkpoint made busy by another reader, which leaves the tail stale
until the session's first save (`database.cr:384-396`). The binding
table's step is the same shape as `to_v13`, so it inherits the save. The step's number is whatever `CURRENT_VERSION` plus
one is on that day (see Status).

**Decoration ends up with three homes, and that is right rather than
sloppy.** The binding table holds chrome (§1), `rich_spans` holds a
note's decorated runs (§7), and the body text itself holds inline atoms
(§8). The temptation is to unify them; the reason not to is that they
have three different lifetimes and three different travel rules. Chrome
belongs to the notebook and stays when a note is deleted. A run belongs
to the note and moves with it. An atom belongs to the *text* and
survives leaving burl altogether, which is the entire argument of §8. A
single table would have to encode all three anyway, in a column saying
which kind it was.

**Renaming or deleting a shader now reaches into prose.** ADR-0023 was
careful that deleting a shader rewrites no note and moves no hash — the
icon simply falls back to its marker, and restoring the shader brings it
back. §8 keeps that property (the token stays, and renders as itself)
but widens its blast radius: a name is now referenced from `notes.icon`,
from the binding table, from `rich_spans`, and from arbitrary positions
inside note bodies. Nothing about that is unsafe, and all of it argues
that shader names deserve the deliberation §1 gives region names.

## Alternatives considered

**A new target-id namespace, independent of the manifest.** Rejected in
§1. It buys freedom to name things for users rather than for tests, and
costs two lists of names for the same rectangles — with the test list
being the one that is actually verified. If a region's test name is ever
genuinely wrong as a user-facing name, the answer is to rename it in both
places, not to fork the namespace.

**A theme as a stored object inside the `.burl`.** Rejected in §5:
storing the bundle *and* the bindings means two sources of truth about
what is bound, and the file has to say which wins. Dissolving on import
keeps one.

**Keeping trust digest-only and asking the editor to suppress the
prompt.** Rejected in §3 — a suppression flag is reachable by anything
that can set it, where a narrow authored-commit path is reachable by one
call site. Same effect, very different blast radius when it is wrong.

**An inline shader as a zero-width anchor in `rich_spans`**, invisible
to the markdown. Rejected in §8. It is the tidier of the two — prose
stays clean, and the offset machinery that carries §7's runs would carry
these unchanged, so it is arguably *less* work. It loses on exactly one
property: the decoration vanishes silently the moment the text leaves
burl, and silence is the objection rather than the loss. A literal token
degrades to something a reader can see and a different editor can show.

**Decorations in a per-user `settings.json`**, which travel with the
person rather than with the file and never raise a trust question.
Declined by Paul on 2026-09-07 (D1, §10). It would have made a mailed
notebook arrive plain and skipped §5's prompt entirely. It also breaks
ADR-0010: a notebook's appearance would stop being part of the one
portable file. The line drawn instead is that a decoration belongs to
the notebook and a preference belongs to the person.

**Shipping decoration without the compile log** (§4's status quo).
Rejected: it is the difference between an editor and a guessing game, and
the fd-1 capture is a contained cost paid once per deliberate compile.

## More information

- **ADR-0023** — icons are shaders the `.burl` carries. This ADR extends
  it; §2 above supersedes ADR-0023 §2's "no compile log" and §3 above
  layers ADR-0023 §3's flat uniform set. Neither reverses the trust
  boundary in ADR-0023 §5; §3 here refines *whose* code it applies to.
- **ADR-0013** — the render manifest and its regions, which §1 turns from
  a test fixture into the feature's addressing scheme.
- **ADR-0010** — one database is one portable file, which is what §5's
  dissolve-on-import protects.
- **ADR-0011** — the lean tail, which is why a schema step costs a
  save.
- **Note 82 in `burl.burl`**, *"250 -- decoratable everywhere and the UI
  refactor it needs, the phased plan (2026-09-07)"*. §10 there records
  D1–D5 with the recommendations they overruled, and §10 here is what
  they change in this document.
- **`fe5b3afd`** on `shader-frame-effects`, which is not on master. It
  is the prototype behind D3's clock and the draw-over-not-through rule.
  Citing it depends on that branch existing, and the three decisions
  are quoted in §10 so that the argument survives without it.
- **ADR-0015** — `burl-mcp`, which already has shader tools (#133) and
  gains theme extraction in #145.
- `ui/bench/shader_icon_bench.cr` and ticket #125's comment carry the
  measured cost of a flush, which is the input to §6.
- `rich_text.cr` — the span model §7 builds on, and specifically
  `shift`/`diff`/`apply`/`normalize`, which are why a decorated run
  survives editing without anything new being written.
- `icon.cr` — the `<scheme>:<name>` namespace §8 reuses, and the thirty
  lines arguing why a bare name would have been wrong. That argument is
  the reason §8 does not invent its own spelling.
- **Ticket #42** — a bound wiki link is one token to the caret, which is
  the precedent §8's inline atoms follow rather than re-derive.
- `app_body.cr:1484` and `:1645` (selection bands and spelling
  squiggles) — the per-run rectangle arithmetic §7 reuses; `:1511` is
  the caret rect §1's amendment promotes.
- `RaylibWidgets::TextEditor` and `RaylibWidgets::SyntaxHighlighter`
  already exist. The highlighter is markdown-oriented, but its
  `tokenize_code` path is keyword-set driven and is the obvious starting
  point for GLSL in #143 — burl is a text editor, and a shader is text.
