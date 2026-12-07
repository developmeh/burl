# 0023. Icons are shaders the `.burl` carries, and the default is not one

## Status

**Amended -- 2026-12-06 (Paul, REVIEW 2247): a signature from a key this
machine chose to trust is a second way in, and trust is per shader.**
Section 5 argued that "a file that certifies itself is not a trust
decision", and that still holds. A signature from a key *this machine*
chose to trust is not a file vouching for itself: the decision was made
here, in the Identity dialog, about a person, and the file only carries
proof of who wrote the code. So a shader whose exact source is signed
("burl shader v1", over the source's hash, in the `shader_writes` table,
notebook format 41) by this machine, a machine linked with it, or a
person trusted at *trusted* draws without the strip (slice SHADER-TRUST,
plan 411). A person at *verified* is named and does not count, an agent
alias never counts, and an ended key never counts. Paul's answers:

- **Per shader (item 1 A).** Each shader is decided alone. A shader signed
  by someone you trust draws, and the strip asks only about the others;
  Enable allows each waiting source by its own hash, so a later edit by
  someone else stops only the shader it changed. The whole-set digest is
  still written, so an older burl reads the same answer, and a digest
  trusted before this change still counts.
- **The strip names the writer (item 2 A)** when a signature checks out
  against a key the file holds, and names no one otherwise.
- **Turn off beats trust (item 3 A).** Settings' Turn off stops a file's
  shaders whoever signed them, with a per-file mark in this machine's
  config directory, never the file; Enable is the way back.
- **A first-draw mark (item 4 A).** Skipping the question is what makes a
  repeated freeze possible, so before a source draws for the first time
  on this machine burl writes a mark, and clears it once the frame is
  done. A mark left at the next start means burl died drawing that
  shader: it stays off, and the strip says which one. It cannot catch a
  shader that hangs only after it has drawn once.
- **Agents ask (item 5 A).** An agent's shader always asks, whatever its
  "its guidance counts" tick says.

Everything else in section 5 stands: opening a file never grants
anything, and what this person decided lives in the config directory,
not the file. **The risk this accepts:** a person you trust at *trusted*
can now put GPU code on your screen without a question, once per source;
the first-draw mark bounds a broken one to one crash.

**Amended -- 2026-12-01 (Paul): Settings' shader row can turn a file's
shaders on.** Paul, 2026-12-01: *"be able to turn shaders on in the
setting and that counts as accepted"* (review 2045, item 2 A). Until now
the gold strip was the only place trust was granted (#128); Settings'
row could only bring the strip back ("Show offer"). The row now says
"N shaders, not enabled" with an Enable button and the line "Code from
the file's maker; it runs on your GPU." under it, whether the strip is
up or was waved away. Enable is the strip's own action, `trust-shaders`:
it records trust for this file's path and shader digest, the strip
closes, and it stays closed until the shaders change or Turn off revokes
it. Nothing else in section 5 changes. Trust is still per file and keyed
on the digest, opening a file never grants it, and Turn off still takes
it back. **The risk this accepts:** a yes can now be given with one
click in a preferences panel, away from the strip that names the code
and the GPU. The strip puts "Not now" where the confirming click lands
by reflex; the row has one button, so that ordering argument does not
hold there.

**Proposed — 2026-08-19.** Nothing is built. Filed as six landable
units: **#120** (the marker becomes a slot — changes no pixels, and
everything else waits on it), **#121** (schema v7 and the compile
cache), **#122** (the uniform contract and the diamond), **#123** (the
icon UI, which finally writes `notes.icon`), **#124** (a `.burl` must
not run its shaders just because it has them) and **#125** (the bench
before any of it becomes a default).

*That paragraph is dated and is history. All six of those units landed,
and five more with them; the current status is the last paragraph of
this section.*

**Amended — 2026-09-02: every schema number below is wrong, and the
mechanism that made them wrong is the reason it does not matter.** This
document says "schema v7" in four places. The step is `#to_v13` and
`CURRENT_VERSION` is 13 as of the merge that brought this branch level
with master's v1.27.0. It was 7 when written, 12 after the August merge
(master had taken 7 through 11 while the branch sat), and 13 after this
one (master shipped ADR-0022's `dictionary` at 12 in between). The
prose is left as written because the number was never the decision --
ADR-0025 and ticket #162 removed `user_version` from every migration
guard, so `#to_v13` runs off `table?(conn, "shaders")` and would run
correctly if the constant read 7, 12, 13 or 40. Read "schema v7" below
as "the schema version that adds `shaders`", which is what it always
meant.

The prototype this leans on (`shader-frame-effects`, `fe5b3af`) is a
whole-frame post-process and answers none of the per-icon questions; it
is prior art for *how raylib compiles a shader*, not for this feature.

**Accepted — 2026-09-03, and it ships dormant. Everything below is
built and none of it is reachable.**

Eleven units landed, not six: the six above, plus **#128** (the settings
panel says what a file's shaders may do), **#129** (a shader arriving
under a live session), **#130** (the icon picker's context-menu row),
**#132**/**#134** (the tree's left gutter, which is what gives a slot a
cell to live in) and **#133** (`burl-mcp` writing the `shaders` table).
The `shaders` table is created by `#to_v13` and ships with them, so a
`.burl` written by this build carries it whether or not anything ever
puts a row in it.

**"Nothing is built" stood at the top of this section while five of
those units were in the tree, and `checks.burl-adr-status` was green the
whole time.** That is not a fault in the check: it asks whether
`docs/adr/README.md`'s Status column agrees with this file, and the two
agreed. Both were wrong together, which is the one failure a
two-place consistency check cannot see, and it is worth knowing that
green there means *consistent* rather than *true*.

Dormant means three things, and they are asserted rather than described
— `ui/src/burl_ui/shader_feature.cr` holds the switch and names the
seams, and each of the two spec files that cover them ends with an
"ADR-0023 is dormant" block that takes the defaults and nothing else:

- **No shader runs.** `ShaderInventory.by_name` answers "nothing",
  above the `BURL_UI_SHADER_SOURCES` branch rather than below it. No
  sources means no digest, which is what §5's gate refuses on, so
  `App#icon_shader` is nil and the app's single
  `Raylib.begin_shader_mode` is unreachable.
- **Nothing asks to be trusted.** The same nil digest is what §5's
  offer refuses on, so the strip never latches, `#shader_offer_h` stays
  0, and every pane is laid out exactly as it is without this branch.
  The trust boundary is *built* — resolved path plus a digest over the
  sources, with the length-prefix argument in §5 — and it has no
  question to ask.
- **No surface offers one.** The icon picker lists neither the file's
  shaders nor `IconShaders::LIBRARY`, and the settings panel has no
  ninth row. The library is the one that needed saying: it is compiled
  into the binary, so it would have gone on offering to install itself
  into any `.burl` at all.

The reason is the owner's, recorded as given: not for now, and no trust
window. Dormant rather than deleted because the decision is about the
surface and not about the work — §2's uniform contract, §5's boundary
and #125's per-row batch-flush measurement are what would have to be
rediscovered rather than retyped.

**Two things to re-check before turning it on**, both of which arrived
after this document was written — one of them retired since, and struck
through below rather than deleted, because a list that quietly shortens
reads as a list nobody kept:

- **#324 idles the window and reuses a composited frame**, and §2's
  diamond spins on `u_time`, whatever clock that is — see the item
  below. `Composite` is `BURL_UI_COMPOSITE=1`
  and reports the window permanently active when unset, so nothing is
  broken today — but an animated icon and a composited window are a
  design question rather than a merge. `App#repaint_hint?` is the only
  seam an "something is moving" answer could use, and a hint that is
  true every frame an animation runs is compositing switched off for the
  duration.
- ~~**An animated icon cannot be photographed off the frame clock.**~~
  **Retired 2026-09-06 by #268.** It was true as written: §2's `u_time`
  came from `Raylib.get_time`, so a golden carrying an animated icon
  would have been a photograph of a wall clock, and this item named
  `TODAY_OVERRIDE` as the precedent for what to do about it.
  `App#elapsed` is that precedent applied — `get_frame_time`
  accumulated, which `BURL_UI_FRAME_TIME` pins — and
  `#draw_queued_icons` pushes `u_time` from it. A frame carrying a
  spinning diamond is a function of the frame count now, which is a
  thing a golden is allowed to be. The item above is untouched: pinning
  a clock says nothing about whether `Composite` should redraw.

**Amended — 2026-09-03: the icon cell is no longer reserved on a row
that has no icon (#328).** §4 below spends every row's title x on the
gutter and says so plainly; what it did not price is that the icon half
of that gutter is paid by *every note in every file* for a feature whose
default is "no icon" and whose only writer is a picker most people will
never open. The owner reported it from use, which is the only place it
could have come from — no golden can fail for being uniformly 18px too
far right when the goldens were re-recorded to say so.

So `App#icon_cell_w` takes the row: `font_size` where `notes.icon` is
set, zero where it is not. Two things §4's argument for the constant got
wrong, and the second is the interesting one:

- The alternative it rejected — "rows with icons would get a different
  title x from rows without" — is real and is **not** a misalignment
  worth 18px on every row that will never have one. A title that starts
  further right because there is a glyph in front of it is where the
  glyph put it.
- The **chevron** column was never at risk either way. The gutter is
  `[indent][chevron][icon][title]` and the chevron is left of the icon,
  so `#gutter_pen_x` is `TEXT_X` plus the indent and depends on nothing
  else. Ragged disclosure markers — the outcome a per-sibling-group or
  per-tree answer would have been buying insurance against, and the
  open question #328 was filed with — are not a shape this layout can
  produce. Measured rather than argued: the two frames are
  `icon-mixed-tree` and `icon-on-collapsed-parent`, and a per-tree
  variant built for the comparison moved five icon-less rows to align
  one icon-bearing one, which is the reported bug with an extra step.

What the constant *was* right about survives untouched: an icon that
draws still draws into a font-size square, so `resolution` is still
square and still independent of the marker (#134); the chevron still
has a cell of its own so a collapsed parent wearing a built-in still
says it has children (#132); and a note wearing a shader this file has
lost, or GLSL that will not compile, still keeps its square and empties
it rather than moving a column — the predicate is "wears an icon", not
"painted one", so indentation never depends on GL or on the §5 trust
gate.

The re-record is §4's own discipline a second time, at 228 of 255
goldens plus the two new frames. The 27 that did not move are exactly
the scenarios that draw no tree row — find mode, the tasks and
dictionary panels, the empty state, and the three the file browser
covers — and every diff bounding box in the other 228 starts at x 27,
the gutter, which is the containment claim stated before the goldens
moved rather than after.

## Context

The ask: a UI to set a note's icon, where an icon can be a **shader**, so
the tree's expansion chevron can be a spinning three-dimensional diamond
that spins faster when the row is open.

Three questions decide what that costs — where the source lives, what
compiles it, and what a shader is allowed to know. Four pieces of
existing structure constrain the answers more than they look like they
should.

**There is no icon to replace.** The chevron is not drawn; it is
*spelled*. `app_draw.cr:187` builds `marker = row.has_children ?
(row.expanded ? "v " : "> ") : "  "`, concatenates it with the indent and
the title, and hands the whole thing to one `DrawTextEx`. So the first
piece of work is not a shader at all — it is making the marker into a
thing that has a rectangle. Everything else waits on that.

**`notes.icon` already exists and nothing writes it.** It is `TEXT` in
`schema.sql:65`, it is on `Note`, `merkle_diff` compares it, and the
`notes_au` trigger lists it among the columns that dirty a note's hash.
A column with a reader, a hash contract, and no writer anywhere in
`ui/src`. The icon UI has a field waiting for it, and anything stored
there is already part of what a note hashes to — which is correct, since
two notes that differ only by icon are genuinely different notes.

**The goldens stay on the default.** The default marker is text and stays
text; a shader icon is opt-in customisation. So the 111 render scenarios
do not move, no golden is re-recorded, and the thing that has to be
asserted about the marker is **where you can click it**, not what it
looks like. That is a much cheaper contract to hold, and it is the reason
this feature does not drag the render harness behind it.

**A GL shader has no compiled artifact worth keeping.** This one killed
the original framing of the feature, and §1 is about it.

## Decision

### 1. The `.burl` is the only home, and the config directory gets nothing

Shaders live in the `.burl`, in a new `shaders` table under schema v7.
Nothing goes in `~/.config/burl`.

The feature was first described as shaders living in the config directory
*and* in the `.burl`, with the config directory holding compiled output.
**There is no compiled output to hold.** raylib compiles GLSL at runtime
through `LoadShaderFromMemory`, and the binding exposes no program-binary
call of any kind — no `glGetProgramBinary`, no SPIR-V, checked across
`raylib-cr` and found absent. Even where a driver offers one, a GL
program binary is specific to that vendor, driver and version, and is
explicitly not portable. A cache of them could never travel inside a
`.burl`, which is the one property ADR-0010 exists to protect.

So the choice is not "where to cache" but "cache what": a sub-millisecond
GLSL compile that happens once per icon per process. Caching it would buy
nothing measurable and would introduce an invalidation problem
(source changed? driver upgraded? theme colours changed?) in exchange.

The corollary is that authoring happens through burl — a shader is a row
in the database, not a file you point an editor at. `burl-mcp` (ADR-0015)
already gives an assistant tools against an open `.burl`, and a shader
is text, so "have Claude write me a diamond" is a `burl_note_set_body`
shaped problem that mostly already works. A shader editor inside burl is
a separate ticket and not a blocker: burl is a text editor.

### 2. What compiles it, and what happens when it does not compile

`LoadShaderFromMemory(nil, source)` — fragment shader only, with raylib's
default vertex shader, exactly as the frame-effects prototype does it.
In Crystal that null is `Pointer(UInt8).null`, not `nil`; the binding's
parameter is `LibC::Char*` and will not coerce. On failure the slot falls
back to the text marker and **nothing is fatal**. A `.burl` whose author
had a newer driver must still open.

Compilation is once per distinct source per process, keyed by a content
hash, not once per row and not once per frame. Twenty visible rows using
one icon is one compiled program.

**`IsShaderValid` is not sufficient on its own, and this section said it
was.** It checks `(shader.id > 0) && (shader.locs != NULL)`, which catches
a GLSL *compile* error — `id` stays 0 — but not a *link* error, where
`rlLoadShaderProgram` substitutes raylib's own default program id and the
gate passes on a shader that is not yours. The icon then paints a default
quad with no error state, which is precisely the silent-wrong-picture the
fallback exists to prevent. So the gate is both conditions:

    require "raylib-cr/rlgl"
    ok = Raylib.shader_valid?(shader) && shader.id != RLGL.get_shader_id_default

(`RLGL`, not `Raylib` — `get_shader_id_default` is in the separate
`lib RLGL` at `raylib-cr/rlgl.cr:194` and needs its own `require`. An
earlier revision of this paragraph spelled it `Raylib.` and would not
have compiled.)

The frame-effects prototype has this hole, and its comment shows the
author believed it did not — so anyone copying that guard inherits the
bug.

**Link failure is a live case for fragment-only icons, but not for the
reason this section first gave.** It claimed that declaring an `in` the
default vertex shader does not emit would link-fail. It does not: on Mesa
25.2.6 an unmatched fragment input links cleanly and is simply left
undefined, which #121 found by writing one rather than reasoning about
it. What reliably link-fails is **redeclaring an input the vertex stage
*does* emit with a different type** — `in vec3 fragTexCoord` against
raylib's `vec2`. That is also the likelier authoring mistake, since it is
what someone writes when adapting a shader from a different vertex
contract, so the case survives; only the example was wrong.

**The compile log cannot be surfaced beside the shader, and this section
originally required it.** raylib reads the log with `glGetShaderInfoLog`,
hands it to `TRACELOG`, and frees the buffer on the next line; no accessor
exists. The one interception point, `SetTraceLogCallback`, is not bound by
`raylib-cr` at all — and would not be worth binding, because `TraceLog`
truncates every message to 256 bytes minus its level prefix, so a GLSL
compile log routinely exceeds that and would arrive clipped mid-line.
Capturing fd 1 around the compile call would work, for the same clipped
result plus global process state for the duration.

So the icon UI shows a compile **failure**, not a compiler message: which
shader failed, and whether it failed to compile or failed to link — the
latter being the more useful of the two, since it names the mistake the
gate above exists to catch.

The session's failures also go to a logfile, because the UI shows one
shader at a time and "did three of my icons break, or one" is the question
an author actually has. One file per process, appended, under
`${XDG_STATE_HOME:-~/.local/state}/burl/`, named with the date and the pid
so two burl sessions cannot interleave into one file. That is a third base
directory alongside the `XDG_CONFIG_HOME` `Settings` uses and the
`XDG_CACHE_HOME` `Database`'s lock uses, and it is the right one: the XDG
spec names state for logs. **This does not contradict §1** — §1 keeps
shader *sources and compiled artifacts* out of the config directory, and a
regenerable diagnostic log is neither. Failing to write the log is itself
never fatal.

### 3. The uniform contract — the "upload it to the app" half

A fixed set, so an icon is portable between notebooks and between burl
versions. Beyond raylib's own `texture0`/`colDiffuse`/`fragTexCoord`/
`finalColor`:

| uniform | type | what it is |
|---|---|---|
| `frame` | `float` | frames since launch — deterministic, survives a scripted capture |
| `time` | `float` | seconds — smooth across frame-rate changes, *not* reproducible |
| `resolution` | `vec2` | the icon's own rect in pixels, not the window's |
| `open` | `float` | 0 collapsed → 1 expanded, **smoothed, not boolean** |
| `phase` | `float` | per-row seed |
| `fg`, `bg`, `accent` | `vec4` | theme colours, so an icon can belong to the theme |

Two of those carry the actual request. **`open` is what makes the diamond
spin faster**, and it is a ramp rather than a flag on purpose: a boolean
makes the spin rate snap the instant a row expands, which reads as a
glitch, where a value easing 0→1 over a few frames reads as the thing
speeding up. **`phase`** exists because without it every diamond in a
twenty-row tree spins in perfect lockstep, which looks like a screensaver
rather than a set of independent objects.

**And `open` and `phase` being per-row is what makes this the expensive
case, which #125 measured after this section was written.** Uniforms are
not per-draw state on rlgl's side: `SetShaderValue` issues its `glUniform`
immediately, while the quads sit in a CPU-side buffer until something
flushes them. So wrapping twenty rows in one `BeginShaderMode` does not
give twenty rows their own uniforms — it gives all twenty the *twentieth*
row's, and the naive grouping is wrong rather than merely suboptimal.
Twenty rows that share an icon *and its uniform state* are free,
indistinguishable from the text marker at every row count; twenty rows
that each need their own `open` and `phase` are twenty flushes.

That is the exact shape this ADR asked for. The diamond that spins faster
when its row is open is the costly configuration, not the cheap one, and
it is worth saying plainly rather than discovering it in a frame budget.
It is still affordable — the correct grouping (`rlDrawRenderBatchActive`
per quad) measures 2.1x better than interleaving the icons with the row
text, so grouping by program is right from the first commit — but it does
not buy what "twenty rows, one program, one bind" makes it sound like it
buys.

Both `frame` and `time` are offered rather than one, because the
prototype's reasoning for `frame` — reproducibility under
`BURL_UI_SCREENSHOT_FRAMES` — no longer binds now that the default is not
a shader. `frame` stays the recommended one for anything that might ever
be captured; `time` is correct for anything that should look the same at
30fps and 60.

### 4. The marker becomes a slot, and the slot's rectangle is the contract

Split the marker out of the row string so the row draws as `[slot][title]`
with the title's x unchanged. The slot has a rect whether it paints two
characters of text or a rotating solid.

`app_manifest.cr` then records the slot's rect and its icon id beside the
`marker` string it already records, and the `.rules` files assert those.
That is the whole test story for this feature: **the hit region is
asserted, the picture is not.** Seventeen `.rules` files currently assert
`row N marker >`; they keep passing unchanged, because the default keeps
spelling the marker exactly the way it does today.

#### The title's x does move after all — once, deliberately, for the gutter

"With the title's x unchanged" was the right constraint for #120 and is
the wrong one permanently, and the difference is worth being precise
about. #120's job was to give the marker a rectangle **while changing
zero pixels**, because that is what made 111 untouched goldens a proof
that the split was sound. It was a constraint on that ticket, not an
architectural commitment. Three things then showed up on the other side
of it, and all three are the same fact:

- **#134**: the slot runs from the marker's first glyph to the title's
  first, and the marker is `"v "` on a parent and `"  "` on a leaf. Those
  are not the same width in a proportional font — 13-14px against 9px at
  the default size — so an icon's `resolution`, and its size on screen,
  depends on whether a note happens to have children.
- **#132**: an icon is drawn *instead of* the marker, so a collapsed
  parent wearing a static built-in becomes indistinguishable from a leaf.
  A shader escapes this because `open` carries the fact the chevron
  carried; a glyph has nowhere to put it.
- The titles were **already** misaligned by those same 4px, long before
  icons existed. Nobody noticed because two spaces of indent look like
  alignment until something with an edge is drawn in them.

So the gutter becomes a fixed width that does not depend on the marker,
with the chevron keeping a cell of its own beside the icon's. One change
answers all three, and it answers the third one properly rather than
preserving a misalignment out of respect for a constraint that has done
its job.

*(Amended by #328 — see the Status section. The chevron cell stays a
constant, which is what all three of those bullets actually need; the
**icon** cell is now reserved by an icon rather than for one, so a note
with no icon pays for the chevron cell and nothing more. Everything
below about the hit region and the re-record still holds, and the
re-record happened a second time for the same stated reason.)*

**This costs re-recording all 111 goldens, and that is the point of
saying it here.** Every row in every scenario moves horizontally. It is
the largest golden movement this project has taken, and it is affordable
for exactly one reason: it is a *deliberate* geometry change with a
stated expected diff, so "every row moved right by the same amount" is a
verifiable claim rather than a shrug. Anything moving that is **not** a
horizontal shift of the tree column is a bug, and the re-record has to
prove that rather than assume it. The discipline is `16661a2`'s and
`7f50ce1`'s: update the `.rules` first, because the harness silently
skips a scenario whose rules already fail while still exiting 0.

The hit region stays the contract, and it gets easier rather than harder:
`#title_pen_x` already derives the click boundary from the same pen walk
that draws the row (#126, where an "~8px/char" estimate against a real
9px indent meant clicking the chevron did nothing and clicking the
padding toggled). A gutter whose width is a constant rather than a
measured string is one fewer place for the picture and the hit test to
disagree.

### 5. A shader inside a document is executable content, and this is the uncomfortable part

Opening a `.burl` someone sent you would otherwise compile and run their
GLSL on your GPU. GLSL cannot read your files or reach the network, so
this is not the usual macro-virus shape — but a fragment shader with an
unbounded loop can hang the GPU, and the modern outcome of that is the
driver resetting and taking the compositor (every window on the desktop)
with it. That is a denial of service delivered by a note file.

So: **a `.burl` does not run its shaders because it has them.** Shader
icons render for a file the user has trusted, and an untrusted file draws
the default text markers with a visible, dismissible offer to enable
them. Trust is per file and explicit. This is deliberately stricter than
"warn once", because the failure mode takes out the whole session and the
user cannot inspect GLSL to make an informed choice anyway.

The offer has a second door since 2026-12-01: Settings' shader row
offers Enable, with a shortened form of the strip's warning on the line
under it, in every state where the strip could offer it (see the
amendment at the top of Status). Both doors grant the same trust, per
file and keyed on the digest.

Since 2026-12-06 there is a third way in, a signature from a key this
machine trusts, and trust is per shader; see the 2026-12-06 amendment at
the top of Status.

### 6. What syncs, when sync exists — a shader is a shared resource, not part of a note

No user can reach this today; sync is not shipped. It is decided here
because the *shape* was fixed the moment #121 chose how to store a
shader, and a decision already made implicitly is better made out loud
(ticket #127).

**A note's hash must not depend on its shader's bytes.** `notes.icon` is
already inside the note hash — it is in `notes_au`'s column list and
`MerkleDiff` compares it — so two notebooks whose notes differ only by
icon compare as different, which §4 says is correct. Going one step
further and folding the *shader source* into the hash of every note
wearing it would mean retyping one line of GLSL rewrites fifty notes,
which surfaces on the next sync as fifty edits nobody made. That is the
same failure `#121` rejected a foreign key to avoid, and it is why a
shader is a **shared resource** the way a font is, not a part of a note's
content. The note references a name; the name is what travels in the
note.

So shaders travel as their own exchange rather than inside the note
objects, and `burl-shader-v1` is a natural object tag when someone builds
it: a shader is already content-addressed (`Shader#content_hash`, derived
rather than stored — see #121 for why), which is exactly the property the
object store wants.

**Shaders are easier to sync than attachments, and that is not obvious.**
`Merkle`'s own comment explains why attachments stayed out of the tree and
why ticket #60 is still open for them: `sqlar` is keyed on the local
rowid, so what identifies an attachment across devices is genuinely
unsettled. **A shader has no such problem** — #121 made `name` the primary
key precisely so that `notes.icon` would carry "something meaningful to
`sqlite3` and to any file it is copied into". The identity is already
portable. Whoever ships #60 should not assume shaders inherit its
blocker; they do not.

**A received shader is untrusted, and nothing new has to be built to make
that true.** A shader arriving from a peer is executable content from
someone else, which is precisely what §5 exists for — and the trust model
#124 landed already answers it *automatically*, because trust is keyed on
`(realpath, SHA-256 over the file's shader sources)`. New sources mean a
digest that is not the one that was agreed to, so `#trusted?` answers no
and the offer strip returns. #129 made that fire under a live session
rather than only at open. **Sync therefore needs no trust machinery of its
own**, and adding any would be a second answer to a question already
answered. The one thing to preserve: whatever applies a sync must go
through the same `#adopt_shader_sources!` path an external write does, or
it will bypass the mechanism that makes this true.

**An unresolved icon stays a text marker in the tree, and says so in the
picker.** A note whose `shader:` names something this file does not carry
— a deleted shader, or one that never travelled — draws the default
marker, which is the same fallback §2 lands compile failure and untrusted
files on, and it is right: a row is not the place to report a missing
resource, and a broken-icon glyph on every affected row is noise in the
one column the user reads most. The picker is the place, and #123 already
does it, listing the orphan as `shader:gone — not in this file` rather
than putting the checkmark on "None" and quietly lying about what the
column holds.

## Consequences

**A per-row shader is a state change per row.** `BeginShaderMode` per
visible row is twenty binds and twenty quads a frame where there is
currently one `DrawTextEx` per row. That is almost certainly fine and it
is exactly the kind of "almost certainly fine" this project has been
wrong about twice this month (#65's blob walk, the frame pacer's residual
spin). It gets a bench under `ui/bench/` before it gets a default, and
the number goes in the ticket.

It is worse than a bind, and by a knowable amount: `BeginShaderMode` is
`rlSetShader`, which **flushes the entire pending render batch whenever
the program id changes**, and `EndShaderMode` flushes again restoring the
default. So N distinct icons on screen is 2N batch flushes a frame, not
2N cheap state sets. The saving grace is that `rlSetShader` early-outs
when the id is unchanged, so rows sharing an icon and drawn *consecutively*
cost one flush pair between them — and a text row drawn in the middle
breaks that. Grouping the shader-icon draws by program id is therefore a
free optimisation, and the difference between the grouped and interleaved
orderings is an axis the bench has to carry, alongside the row count and
the distinct-icon count.

**#125 measured it.** A batch flush costs 2-4 us of CPU and 18-25 us of
frame time, and that one number predicts every arm. Per-row
`BeginShaderMode` interleaved with the row text, against today's text
marker: +2.2% of a 60fps budget at 10 rows, +5.3% at 20, **+14.5% at 46**
(a maximised 1080p window) and +31.5% at 100. Grouping by program wins
2.1-2.4x. It is the flush and not the bind — pushing §3's eight uniforms
or pushing none is within noise.

So: affordable as opt-in customisation, not affordable as a naive default
at a large window, which is what this ADR already decided on other
grounds and now has a number behind. See §3 for the sting in the tail —
the per-row uniforms that make the diamond spin are what force the
flushes, so the feature's own headline example is its expensive case.

**Schema v7 costs every existing file a save.** Same as v6 did — an
additive migration still rebuilds ADR-0011's lean tail, so the first open
after upgrading writes the whole file. Two consecutive releases doing
that is worth noticing, and is an argument for landing any other pending
schema change in the same version rather than a third one after it.

**`notes.icon` becomes hashed state that a user edits.** It always was
hashed; nothing wrote it. Once the UI does, changing an icon dirties the
note, syncs as a change, and shows up in `merkle_diff` — which is right,
and worth saying out loud because "it's just chrome" is exactly the
reasoning that would justify excluding it, and excluding it would make
two notebooks that look different compare equal.

**The default path must stay reachable forever.** Every fallback in §2
lands on the text marker, so the text marker is not a legacy path to be
cleaned up later — it is the failure mode for compile errors, untrusted
files, missing GL features and headless runs, and it is what the 111
goldens photograph.

## More information

- Prior art: `shader-frame-effects` (`fe5b3af`) — `ui/src/burl_ui/shaders.cr`,
  458 lines, raylib GL 3.3, `#version 330`, and the frame-count clock.
  It is a whole-frame post-process and shares no per-icon machinery, but
  it is a working answer to "does raylib compile a shader from a string
  and can we drive uniforms into it", which is not a question this ADR
  needs to re-open. Read it for the mechanics and *not* for its validity
  gate, which §2 above corrects. Its two most transferable scars: the
  render target is y-flipped, found by rendering it rather than reasoning
  about it ("the first version had every flame pouring down from the
  ceiling") — which matters for any icon that is not vertically
  symmetric, a chevron above all — and app text must never be run through
  a texture-sampling shader, because a shader's own texture fetch softens
  glyphs and this app is mostly small text. The icon slot is a shaded
  quad *beside* the title, never a pass over the row.
- The corrections in §2 and in the per-row cost above come from raylib
  6.0's own source (`rlgl.h`, `rcore.c`) and from the `raylib-cr` binding
  as pinned in `ui/shard.yml`, not from the prototype. Two facts that
  version pins rather than negotiates: the build is `GRAPHICS_API_OPENGL_33`,
  so **`#version 330` is the contract** and must be the first line of every
  icon source (raylib prepends nothing); and a uniform the shader does not
  declare — or that GLSL optimised away as unused — resolves to location
  -1, which `SetShaderValue` skips silently. So §3's fixed set can be
  pushed at every icon unconditionally, and an icon using two of the eight
  costs six no-ops rather than six errors.
- ADR-0010 (single portable file) is what forces §1.
- ADR-0011 (the lean tail) is what makes §"schema v7 costs a save" true.
- ADR-0015 (`burl-mcp`) is what makes authoring-inside-the-`.burl`
  tolerable rather than hostile.
