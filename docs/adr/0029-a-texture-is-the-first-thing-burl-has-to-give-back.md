# 0029. A texture is the first thing burl has to give back

## Status

Accepted — 2026-08-25.

Follows the house format of the ADRs either side of it rather than the
MADR frontmatter form the global template offers, so the set stays
readable as one document.

Implements the resource half of
[#87](https://todo.sr.ht/~ninjapanzer/burl/87). Takes over the "textures
have a lifetime" section of
[0019](0019-a-window-layer-inside-one-window.md), which was **rejected**
the day it was proposed: the viewer window it was written for does not
exist and will not, but the resource rules it wrote down survived the
decision that killed it — which is why that ADR was kept. This is those
rules, built, plus the two questions 0019 left open (where the cache
lives, and what the drawing does about layout).

## Context

`![alt](outline.png)` in a markdown note rendered as blue alt text.
`#append_inline` matched `child.type.link?` and `child.type.image?`
together and coloured both `MD_LINK`, so the one thing in a note body
that is not text was drawn as text.

Fixing that is not a new branch in a `case`. `grep -rn
"load_texture\|Texture2D\|LoadTexture" ui/src` returned **nothing**
before this ticket: burl had never put a texture on the GPU. Its two
font atlases are loaded once by `Fonts.load` and never freed, which is
right for two objects wanted on every frame and is not a policy that
generalises to "one per image per note the user visits".

Three facts shape everything below, and each was measured rather than
read.

### Crystal's collector does not know what a texture is

Every cache in this repo so far is a memo — `RaylibWidgets::BodyMemo`,
`ContextMemo`, and the dozen `@*_memo` fields they instantiate. They can
be as simple as they are because the value they drop is an ordinary
Crystal object: the collector takes it and nothing has to be told.

A `Raylib::Texture2D` is a handle into the driver's memory. Dropping the
Crystal-side struct frees four ints. So a texture cache is not a memo
with a different value type; it is the first cache in this project that
has to say *when it stops holding* something and hand it back then. That
one difference is the whole of this ADR's shape.

### `UnloadTexture` after `close_window` is a call into nothing

`ui.cr`'s teardown reads `app.shutdown!` then `Raylib.close_window`, and
a comment there said that order was "a habit worth keeping rather than a
constraint" — true at the time, because ADR-0018 had removed the last
toolkit context holding GL objects and what remained was a database
flush. It is a constraint again. Freeing a texture after the window that
owns the GL context is gone does not fail loudly; it corrupts or crashes
on the way out, occasionally, which is the worst available failure mode.
This is the trap `app_context_menu.cr` documented for `UnloadNuklear`
before 0018 deleted the toolkit that needed it.

It also rules out a finalizer. `finalize` runs when the collector feels
like it, which is precisely the guarantee that cannot be made about the
window.

### The formats are raylib's, and they were read out of the library

PNG, JPG, GIF, BMP, QOI, TGA, PSD and HDR decode in-process on the
pinned raylib. **No SVG** — `libraylib.so` exports zero symbols matching
`svg`, checked against the built library rather than the docs. An SVG
needs a rasteriser burl does not have and a decision about what size to
rasterise *at*, which raster images never have to make. It is out of
scope here and filed separately; everything below is what it would reuse
if it lands.

## Decision

**Decode once, resize once, upload once, scale at draw — into an
LRU cache under a byte budget whose evictions unload, owned by `App`,
emptied on every database swap and again before the window closes.**

And, for the drawing: **an inline image is a `SpanBox` with a texture in
it.** No new line kind, no variable row heights, no second placement
pass.

### Three files, and the seam between them is testability

- `inline_images.cr` — raylib-free. Which attachment a destination
  names, the cache key, and the fitting arithmetic.
- `lru_budget.cr` — raylib-free. The policy: LRU, a cost budget, and
  eviction that releases.
- `texture_cache.cr` — the raylib part, and deliberately three short
  methods of it: `cost`, `release`, and the decode.

That split is not tidiness. `checks.burl-ui-spec` builds `ui/spec/`
**without raylib on purpose** — it "covers the tree logic without a
GPU", in its own words — so anything written inside the raylib half is
something no `crystal spec` can reach. And "which entry did it evict,
and did it hand it back" is invisible from outside and unphotographable
by a render golden: an LRU that keeps the wrong entry and one that
forgets to unload look identical from every angle except a spec. Putting
the policy where a spec can reach it is the difference between that
being asserted and being hoped.

`LruBudget` is also the shape [#244](https://todo.sr.ht/~ninjapanzer/burl/244)
(inline audio) needs unchanged. A `Music` stream is a second resource
with a lifetime and a different cost, and the only two things it would
have to say about itself are `#cost` and `#release`.

### The key is what makes an attachment change

`(note_id, filename, size, created_at)`, which is 0019's key and is kept
for 0019's reason: remove `outline.png`, attach a different
`outline.png`, and the note and the name have not moved while the bytes
have. `created_at` alone would cover the two embedded tiers; `size` is
carried because a `shortcut` names a file burl does not own, and neither
of the other fields moves when that file is edited in place. A dangling
shortcut keys on `-1`, which is a perfectly good identity for "there
were no bytes here either".

It is deliberately **not** a content hash. Hashing means reading every
referenced attachment's whole blob on every body rebuild, which is
exactly the cost `#refresh_attachments` spent #65 removing from this
path.

### The budget is bytes, and eviction unloads

32 MiB, counted as four bytes a texel at the *uploaded* size. A byte
budget rather than an entry count because the resource being spent is
memory and an entry is not a fixed amount of it: `TEXTURE_MAX_DIM`
bounds one entry at 512×512×4 = 1 MiB, and a note full of thin banners
costs a fraction of that each with no reason to be evicted at the same
count.

A cached **failure** costs zero and is therefore never the reason
anything is evicted — but it still occupies a slot in the order, which
is what stops a note full of broken references from growing the cache
without bound.

### Teardown happens twice, and both are `#clear`

- `App#reset_to!`, which every database swap goes through — File > Open,
  New database, and `#initialize`. The key's `note_id` means a row in *a*
  database, so an entry that survived the swap would serve one file's
  picture inside another file's note.
- `App#shutdown!`, last, after `@db.close` — and `ui.cr` runs that
  before `Raylib.close_window`. The note in `ui.cr` now says the
  ordering is load-bearing again rather than describing a database flush
  that no longer minds.

### Layout: an image is a `SpanBox` with a texture in it

[#84](https://todo.sr.ht/~ninjapanzer/burl/84) landed `SpanBox` for
tables: a span that pins its own origin and paints a rectangle where its
glyphs would have gone, advancing the pen by its own declared width.
`StyledSpan`'s header predicted this ticket as "that block minus a
texture". So an inline image is one more optional payload on that
record, and:

- `#place_structured` is untouched except for one condition. It is still
  the one loop the drawing and the hit test both read, which is the
  sentence that method is written under.
- `#wrap_rows` learns that a span with a box is **one token**: it has no
  text to break on, so the scanner would have emitted nothing for it and
  dropped it entirely. It fits or it starts a new row, exactly as an
  unbreakable word does.
- Height is the only genuinely new thing. An image taller than
  `ROW_HEIGHT` reserves the rows under it as empty `StyledLine`s, added
  *after* the wrap because the wrap is what decides which row the image
  landed on. The grid stays fixed at `i * ROW_HEIGHT`, so virtualisation
  stays a row count rather than a running sum of variable heights.

The cost is up to 21 pixels of air under a thumbnail, which is the same
rounding a heading's larger glyphs already live with.

**Bounds, of which one is a preference and two are not.** Fit to the
pane width; never scale *up* past natural size; cap the height at eight
rows so one photograph cannot push the rest of a note off screen. The
cap is the bound the ticket calls non-negotiable and it is the one that
usually binds.

**A part-scrolled image is drawn from partway down its own texture.**
`DrawTexturePro` takes a source rectangle, so an image whose first row
has scrolled above the pane is sampled from the point where the pane
starts. The two alternatives were both wrong: drawing it whole would put
ink above `body_text_top`, which the render rules reject; refusing to
draw it at all would make a picture vanish the instant one wheel notch
moved its top row past the edge.

### A click opens the file, because burl already did that

The thumbnail carries `"open-attachment:<i>"` and `#build_actions`
resolves it, exactly as #176's checkbox carries `"todo-toggle:<i>"`. So a
click on a picture and the scripted step a render scenario has used
since D5 are one code path resolving one string in one table — and the
step stopped being a special case in `app_script.cr` on the way, because
an index-taking step and an indexed family of names are the same thing
written twice.

What it reaches is `App#open_attachment` and the `xdg-open` handoff burl
has had since attachments landed. That is 0019's replacement, argued
there: an image viewer is a solved problem on every desktop, and what
burl keeps is the link, the storage and the inline placement.

### Failure degrades to the alt text *and says what went wrong*

Four ways a reference can disappoint, all of them ordinary: nothing
attached under that name; a `shortcut` whose external file has moved; an
attachment that is not an image (a PDF, a `.mov`, every `.svg` until the
rasteriser question is answered); and a decode that yields an
implausible size.

Each renders as one run of muted text: the alt text, then the reason and
the filename in brackets — `A diagram [image not attached:
nowhere.png]`. The ticket asks for two things that pull against each
other, and this is the only shape that does both. Alt text alone is
silent: somebody who wrote `![Diagram](outline.png)` and sees the word
"Diagram" cannot tell a picture that failed from a caption they typed.
The reason alone throws away the sentence the author wrote for exactly
this case.

Muted grey and **not** `Palette.link`, which is what this arm painted
before. Blue says "this goes somewhere"; a broken image goes nowhere,
and a reader clicking it and getting nothing is a second small lie on
top of the first. ASCII brackets, a style choice rather than a font
constraint now that `Fonts::CODEPOINTS` bakes the punctuation ranges
into the atlas.

The failure run keeps the image payload even though it paints no
texture, which is what lets the manifest report *that* a reference was
unavailable and where the apology was drawn. A golden can see a picture;
it cannot tell an image that failed silently from a body with no image
in it, because both are a paragraph of prose. `body_images
nowhere.png:not attached` in a `.rules` file is that assertion, and a
built-in invariant then holds the recorded rectangle to having ink in
it — an apology drawn in the background colour would satisfy the rules
line and nothing else.

## Consequences

**Good.**

- burl can hold a GPU resource with a lifetime, which is a category of
  code it did not have. The audio sibling (#244) and the general
  attachment chip (#93) inherit the resolution path, the key, the
  budgeted LRU and the widened hit test.
- The layout model did not grow. `#place_structured` remains one loop,
  so a link inside a paragraph containing an image is clickable where it
  is drawn for free rather than by a second implementation kept in step
  by hand.
- The render harness can assert an image *failure*, which was the thing
  neither a golden nor the old manifest could say.

**Bad, and accepted.**

- The decode-bomb guard is honest about what it does not close. raylib
  decodes into memory before anything here can inspect the result, so a
  60000×60000 header is already a 14 GB allocation by the time
  `LoadImageFromMemory` returns. Refusing sources over 64 MiB and
  textures over 64 megapixels closes the ordinary version — somebody
  writing `![](video.mov)` — and does not pretend to close the crafted
  one. Closing that needs a header probe the binding does not expose.
- A thumbnail's maximum width is the pane less a fixed 16px inset rather
  than the pane less its line's `indent`, because the producer sits
  several frames of recursion below the block that knows the indent. One
  list level fits inside the inset; a deeper one is drawn slightly into
  the right margin and clipped by the body pane's scissor, which is the
  same latitude an over-wide word already has.
- An image inside a table cell reserves no rows. `#append_table` builds
  its lines by hand and owns its own heights; an image in a cell is a
  case #84 did not open and this one does not either.
- Three render scenarios now depend on decoded pixels. The fixture is a
  committed 200×400 PNG of flat colour bands, generated once and stored
  in the tree rather than produced by the harness — generating it would
  pin three goldens to whichever PNG encoder the toolchain shipped.

**Reversible.** The cache and the three files are additive; deleting
them returns the image arm to alt text. The `image` field on
`StyledSpan` is the only change to a record other things read, and it is
optional.

### Confirmation

`checks.burl-ui-spec` covers the resolution order, the fitting bounds,
the key's separations, and the eviction policy including the fact that
an evicted value is released. `checks.burl-ui-render` covers the three
scenarios: a thumbnail drawn at the height cap with eight rows reserved
under it, an unattached reference, and an attachment that is not an
image. The click and the teardown are the parts only a live pass can
prove, and that pass is `xdotool` against the real binary — a texture
freed in the wrong order does not fail a headless four-frame run.

## Amendment — 2026-08-25 (#261, #262)

Three of the sections above are now describing something that has
changed. They are left as written, because an ADR is a record of a
decision and not a description of the tree; this is the correction.

**Two of the four "bad, and accepted" bullets are closed**, and the
second of them was accepted on a premise that turned out to be wrong.

- *The fixed 16px inset* is gone. `App#image_max_width` is
  `pane − line.indent`, the same number `#wrapped_spans` wraps every
  other run on the line against. The indent reaches the producer
  through `@md_indent`, a field `#append_block` writes — the third
  shape, neither of the two [#262] weighed: it costs no parameter on
  `#append_inline` and no second fit in `#wrap_rows`, and it is what
  `@md_table_index` and `@md_source_lines` already do in that file.
  [#187]'s soft tabs are what turned this from a corner into the
  ordinary case.
- *An image in a table cell reserves its rows now*, **with this ADR's
  mechanism rather than a new one**. Both this document and [#262] said
  the fix meant deciding what a table row's height is when a cell is
  taller than `ROW_HEIGHT` — the variable-row-height question #84 and
  this ticket both refused. It does not. A table row is already
  `height` grid rows of `ROW_HEIGHT`; a cell holding an eight-row
  thumbnail simply makes the grid row it landed on into eight grid
  rows. Row *i* is still `i * ROW_HEIGHT`, virtualisation is still a row
  count, and the arithmetic is `App#image_rows_under`, split out of
  `#reserve_image_rows` so the pane wrapper and the table grid cannot
  start disagreeing about how far down a picture reaches. The one
  difference from a paragraph is that the reserved rows are **not
  empty**: they carry the column rules and the cell hit targets, because
  the rules tile per grid row into continuous vertical lines and blank
  rows would break every one of them at the picture.

Fixing the second turned up a third thing, which was never written down
because nobody had found it: `#append_table` rebuilds its first span per
cell field by field to pin its `x`, and that copy predated `image` and
`action`. A thumbnail that happened to be the *first* thing in its cell
arrived at the draw as a `SpanBox` with no texture and no name — a solid
white rectangle that could not be clicked. `#widest_word` had gone stale
the same way: this ADR taught `#wrap_rows` that a box is one unbreakable
token and left the min-content measurement scanning `span.text`, which
for a thumbnail is `""`, so an image contributed nothing to its column's
minimum and a squeezed table would cut one in half.

**"Bounds, of which one is a preference and two are not" now has the
preference** ([#261]). `Settings#image_scale_percent` (10–100, default 100)
multiplies what `#image_max_width` and `#image_max_height` return. It
cannot repeal any of the three bounds: the ceiling is 100 at both ends
of `Settings`, clamped on read as well as on write, so the eight-row cap
is still the most a photograph can take and the setting only ever buys a
smaller one. It is a draw-time number and deliberately not
`TEXTURE_MAX_DIM`, for the reason this ADR gives for keeping those two
independent. **The settings-panel row is not here**: the panel is
already 32 pixels taller than the smallest window it has to fit in
([#256]), and a ninth form row is a guess at a decision that ticket is
open to take.

**A second committed fixture**, `wide-card.png`, 400×100. The aspect
ratio is the assertion and not decoration. Which bound decides a
thumbnail's size is settled by the ratio between them — the line's width
over the eight-row height cap, roughly 1.2:1 at the default divider and
2.2:1 with the tree pane dragged narrowest — and anything squarer than
that is sized by the cap, coming out at the identical rectangle
whichever width bound is in force. `test-card.png` is 1:2, under it at
every divider position, so it cannot show a width bound moving at all;
that is exactly why the inset survived this ADR's own three scenarios.
`body_image_size <name> <w> <h>` is the new expectation keyword, and it
reads the rectangle the manifest already recorded.

Nothing about the cache, the key, the budget, the eviction or the
teardown moved, and `App#shutdown!` before `Raylib.close_window` remains
a constraint.

[#187]: https://todo.sr.ht/~ninjapanzer/burl/187
[#256]: https://todo.sr.ht/~ninjapanzer/burl/256
[#261]: https://todo.sr.ht/~ninjapanzer/burl/261
[#262]: https://todo.sr.ht/~ninjapanzer/burl/262
