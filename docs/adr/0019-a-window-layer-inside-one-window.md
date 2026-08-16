# 0019. A window layer, inside the one window burl is allowed

## Status

**Rejected — 2026-08-16**, the same day it was proposed, and never built.
Kept because the two findings below outlast the decision, and because the
reason it was rejected is worth more than the design was.

**What replaced it: the OS opens the file.** An attachment referenced in
a note body is a clickable link; clicking it hands the file to the
system's default handler, and an image additionally gets an optional
inline thumbnail. There is no viewer window, so there is no window layer,
no z-order, no focus, and no footer window list. #88, #89 and #90 are
closed won't-fix; #87 keeps the thumbnail half.

**The decisive fact is that burl already does this.**
`App#open_attachment` (`ui/src/burl_ui/app_attachments.cr:501`) has been
handing attachments to `xdg-open` since attachments landed — extracting a
`sqlar` or chunked blob to a temp file first, and launching a `shortcut`
directly from its own path so the user can edit the real file in place
rather than a detached copy. So the mechanism this feature needs is built,
documented, and has a stated platform position ("Linux only, stated rather
than detected").

That turns this ADR's premise inside out. It opened by treating "several
viewers open at once" as a requirement and asked what burl must grow to
satisfy it. The better question was whether burl should be the thing
showing the image at all — and it should not. An image viewer is a solved
problem on every desktop, the user already has one they prefer, and
theirs supports panning, zooming, rotating and printing that burl would
have spent this whole ADR not implementing.

What burl keeps is what only burl can do: **the link, the storage, and
the optional inline placement.**

The one thing genuinely lost is that an external viewer cannot show an
image *beside* the note the way an in-app panel could. Accepted: a
window that cannot be moved or resized (this ADR's own v1) was a weak
version of that anyway, and the OS's window manager does it properly.

The rest of this document is left as written.

## Context

Inline images (#87) arrived with a requirement attached: a thumbnail in a
note opens an image viewer, several viewers can be open at once, they are
independent of each other, and the footer offers a list of what is open
so any of them can be closed from there. A task manager, in other words.

Two things about burl make that more than a drawing exercise, and both
were verified rather than assumed.

### There can only be one OS window

The pinned raylib 6.0 exports exactly `InitWindow` and `CloseWindow`
(`nm -D --defined-only libraylib.so.600`). There is no multi-window API;
rlgl's state is global to a single context, and while GLFW is statically
linked inside raylib, none of its window-creation surface is reachable
through raylib's own.

A second OS window would therefore mean a second **process**. That
collides with [0012](0012-single-process-data-library.md) (one process,
the data layer as a library, no wire protocol) and with
[0015](0015-mcp-server-and-two-writer-burl.md), whose `flock` and
`wal_autocheckpoint=0` exist to make *two* writers safe — a third, opened
casually to show a picture, is not a cost this project should take on for
a viewer.

**So these are panels burl draws inside its own window.** Not a
concession: burl already draws every panel it has, and after
[0018](0018-remove-nuklear-two-toolkits-not-three.md) it does so with one
renderer and one font pipeline.

### burl has no z-order, and that was on purpose

This is the real cost. Every surface today is a *mode*: `Mode` is an enum
of mutually exclusive states, `App#update` dispatches to exactly one
`update_*` per frame, and `#modal_overlay_bounds` returns exactly **one**
rectangle. The philosophy was written down while Nuklear was still here,
in `burl_ui/nuklear.cr`:

> burl has no event-propagation system and doesn't want one: every widget
> is a flat, independent state machine that `App` routes to by hand.

That held because every overlay so far has been modal. A context menu, the
file browser, the settings panel and the system menu are all *one at a
time*, and "which surface gets this click" is answered by reading `@mode`.

Several viewers open at once breaks that answer. It needs:

- **z-order**, because panels can overlap and the top one gets the click;
- **focus**, because Escape has to close *a* viewer rather than all of
  them or the wrong one;
- **N dynamic manifest regions** rather than one, since ADR-0013's render
  rules fail any ink outside a declared region, and a viewer's rectangle
  is not known until it opens;
- a **hit test that runs before mode dispatch**, which is the "consumed
  boolean checked in z-order" that HANDOFF has flagged as an open question
  since the first context menu and has never actually needed until now.

## Decision

**Add a window layer: a list of independent, non-modal panels that burl
owns, draws last, and hit-tests in z-order before the mode dispatch
runs.**

Deliberately *beside* `Mode` rather than inside it. A mode is "what the
whole app is doing"; a window is "a thing that is open". Making viewers a
mode would mean a mode per open window, which is where this design would
become a maze.

Shape:

- One `WindowLayer` owning an ordered list of open windows, topmost last.
  It answers exactly one question to the rest of the app: **did a window
  consume this frame's input?** If yes, `App#update`'s mode dispatch does
  not run — the same "consumed" boolean the coexistence contract always
  called for, now with a real z-order behind it.
- A window is a rectangle, a title, a close box, and a payload. The
  payload is what varies; the chrome is drawn once, in one place.
- `#modal_overlay_bounds` grows from one rectangle to the layer's list,
  and `app_manifest.cr` emits one region per open window so the render
  rules keep meaning something.
- The footer's window list is an ordinary `PopupMenu` with dynamic
  entries — the same shape "Open recent" already is, and a fourth
  consumer of a widget that has three.

### Fixed size, for now, and said out loud

Viewers do not move and do not resize in v1. They cascade from a fixed
origin, click-to-raise, and close by their own close box or from the
footer list.

This is a scope decision rather than a design one, and the extension point
is named so it stays cheap: a window carries its own rectangle from the
start, so dragging is "the rectangle changes when the title bar is
dragged" and resizing is "the rectangle changes when a corner is", with no
other part of the layer needing to know. What must **not** be assumed
anywhere is that a window's rectangle is constant for its lifetime.

### Textures have a lifetime, which nothing in burl has had

An image viewer implies decoded images on the GPU, and `grep -rn
"LoadTexture\|Texture2D" ui/src` currently returns nothing — burl has
never put a texture on the GPU, and its one font atlas is loaded by
`Fonts.load` and never freed. So this ADR also settles the resource rule:

- Decode once, resize on the CPU to a capped bound, upload once, free the
  CPU copy immediately, and scale at draw. Resizing to the exact drawn
  size instead would re-upload on every window resize and font-size
  change.
- The cache key includes what makes an attachment *change*, not only what
  identifies it — `(note_id, filename, size, created_at)` — so removing
  and re-attaching the same filename cannot serve a stale texture.
- Eviction is LRU under a budget and **unloads**, which no existing memo
  in this repo does; `BodyMemo` and `ContextMemo` recompute values that
  the GC then owns.
- `UnloadTexture` after `Raylib.close_window` is unsafe. This is the exact
  trap `app_context_menu.cr` documented for `UnloadNuklear` before 0018
  deleted it: eviction while the app runs is safe because the GL context
  is alive; teardown must either happen before `close_window` or
  deliberately not at all, and whichever is chosen gets written down where
  it happens.
- Attachment bytes are arbitrary user input. Undecodable bytes, an
  unsupported format, a `shortcut` attachment whose external file is gone,
  and a decode bomb all degrade to the alt text. None of them is a crash
  and none of them is a blank.

## Consequences

**Good.**

- The "consumed boolean in z-order" that HANDOFF has carried as an open
  question since the first context menu finally exists, in one place,
  rather than being approximated by mode dispatch a fifth time.
- Non-modal surfaces become possible generally. A viewer is the first
  consumer; a second document pane or a detached find panel would be the
  same layer.
- The footer list makes open windows discoverable, which matters more when
  windows cannot be moved: a viewer hidden behind another has a way back.

**Bad, and accepted.**

- burl gains a small window manager, which is a category of code this
  project has so far been able to not have. The mitigation is that it is
  small on purpose — no dragging, no resizing, no minimise, no tiling.
- The input path gains a step that runs before every mode dispatch. That
  is one more thing between a keypress and the thing it acts on, and it
  has to be cheap.
- Render scenarios get harder: a golden that contains a decoded image
  depends on those bytes, so fixtures must be small and committed rather
  than photographed from real files.

**Reversible**, unevenly. The layer is additive and could be deleted with
its consumers. The texture cache is the part that would be missed, and it
is the part worth building carefully.

### Confirmation

A viewer opens over the tree without the tree losing its selection; two
viewers overlap and the top one takes the click; Escape closes the focused
one and leaves the other; the footer list closes either; every open
window's rectangle appears in the manifest, so `nix flake check`'s region
rules still fail on ink outside a declared region rather than being
quietly disabled for this feature.

## More information

- [0012](0012-single-process-data-library.md) — one process, which is why
  a second OS window is not on the table.
- [0013](0013-gl-vendor-path-and-headless-render-verification.md) — the
  manifest regions this has to keep honest.
- [0018](0018-remove-nuklear-two-toolkits-not-three.md) — the one-renderer
  rule this builds on, and the `UnloadNuklear` teardown trap.
- Tickets: #87 (thumbnails), and the layer/viewer/footer-list/richtext
  tickets filed alongside this ADR.
