# 0024. Decoration binds a shader to a named region, and the names already exist

## Status

**Proposed — 2026-08-20.** Nothing is built. Extends ADR-0023, which put
shaders in the `.burl` and drew exactly one of them, in one place, bound
to one column.

Filed as seven landable units: **#140** (the region namespace becomes
public — everything waits on it), **#141** (the binding table, schema v8,
and the layered uniform contract), **#142** (decorate mode: click a
region to bind it), **#143** (the editor, and the compile log it
finally needs), **#144** (trust gains an author), **#145** (themes:
export, import, and the MCP tool) and **#146** (the bench, before any of
it is a default).

## Context

The ask, in the user's words: a UI to add shaders; the ability to click
most elements to open that UI; theme import; and `burl-mcp` retained and
able to extract a theme.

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

**Every promoted region gets golden coverage for free**, which is the
happy half of §1: the same edit that makes an element decoratable makes
it assertable.

**#138 stops being a nice-to-have.** No render scenario carries a shader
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

**Schema v8 costs every existing file a save**, the same way v6 and v7
did, because ADR-0011's lean tail is rebuilt on the first open. That is a
third consecutive release doing it, which is an argument for landing any
other pending schema change in the same version.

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
- **ADR-0011** — the lean tail, which is why schema v8 costs a save.
- **ADR-0015** — `burl-mcp`, which already has shader tools (#133) and
  gains theme extraction in #145.
- `ui/bench/shader_icon_bench.cr` and ticket #125's comment carry the
  measured cost of a flush, which is the input to §6.
- `RaylibWidgets::TextEditor` and `RaylibWidgets::SyntaxHighlighter`
  already exist. The highlighter is markdown-oriented, but its
  `tokenize_code` path is keyword-set driven and is the obvious starting
  point for GLSL in #143 — burl is a text editor, and a shader is text.
