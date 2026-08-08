# Design: UI patterns and the reasoning behind the mockups

Status: draft — 2026-08-08
Companion to [`0001-ui-overview.md`](0001-ui-overview.md) and
[`mockups.html`](mockups.html).

[0001](0001-ui-overview.md) documented what myBase was and argued for fewer,
better-composed primitives. This document grounds that argument in established
interaction-design literature rather than taste, and records which patterns
burl is adopting.

## Sources

- **[Designing Interfaces, 3rd Edition](https://learning.oreilly.com/library/view/-/9781492051954/)**
  — Tidwell, Brewer & Valencia (O'Reilly, 2019). The pattern language this
  design borrows from; the relevant chapters are the ones on organising
  content, lists of things, actions and commands, and showing complex data.
- **[Information Architecture, 4th Edition](https://learning.oreilly.com/library/view/-/9781491913529/)**
  — Rosenfeld, Morville & Arango (O'Reilly, 2015). Used for the organisation
  systems vocabulary below.
- **[Designing Information Architecture](https://learning.oreilly.com/library/view/-/9781838827199/)**
  — Gabriel-Petit (Packt, 2025), as a more recent cross-check.

## The IA diagnosis of myBase

Information Architecture separates three *organisation structures*: the
**hierarchy** (a taxonomy — one place per thing), the **hypertext** structure
(associative links, no single parent), and the **database** model (records
with metadata, queried rather than browsed).

Read through that lens, myBase's five mechanisms are not five ideas:

| myBase mechanism | IA structure |
|---|---|
| Outline tree | hierarchy |
| `[Outline - Link info item]` → Related items | hypertext |
| `[Outline - Symbolic link]` | hierarchy, faked with hypertext |
| Labels tab | database model, as a second hierarchy |
| Calendar linking | database model, one hard-coded attribute |
| Bookmarks | intra-document anchors |

Three structures wearing five costumes, each with its own menu, its own pane,
and no shared query model. IA's guidance is to be explicit about which
structure is primary and let the others be *views* over it rather than
parallel systems.

**Burl's position:** hierarchy is primary (it is what people loved), hypertext
is the second structure, and the database model is expressed as attributes on
notes rather than as a separate tree. Labels become links to tag-notes;
symbolic links become links with a display hint; calendar linking becomes a
date attribute. Two mechanisms, three structures, one query interface — the
traversal interface in [ADR 0006](../adr/0006-graph-traversal.md).

## Patterns adopted

**Two-Panel Selector.** Selection list and detail side by side, both always
visible, selection driving the detail pane. This is the correct pattern when
users move rapidly between many items and need to keep their place — exactly
the outliner workflow. Burl extends it with a third context column; the panel
count is the only liberty taken with the pattern.

**Cascading/indented list with a virtualised viewport.** The tree renders only
visible rows from a flattened list. Not a stylistic choice: raygui has no tree
widget, and a knowledge base is expected to hold tens of thousands of notes,
so the first implementation has to be the scalable one.

**Dynamic Queries.** Results update per keystroke, in place, with no modal
dialog. This replaces all three of myBase's search facilities; regex becomes a
toggle and scope becomes a chip, so there is one query model with options
rather than three features. Mockup 2.

**Multi-Level Undo.** Non-negotiable here rather than a nicety. The tree
supports drag-to-re-parent, and an accidental subtree move is both easy to
perform and hard to reverse manually. Undo must cover tree structure changes,
not only text edits.

**Progressive Disclosure and Escape Hatch.** The context column is collapsible;
search results replace the tree in place and `Esc` always returns to the tree
with the previous selection intact. There is exactly one way back from every
state.

**Row Striping is rejected.** At 26 px rows with an indent guide already
carrying the eye, striping adds visual noise and fights the selection
highlight. Indentation is the structure cue.

## Patterns deliberately not adopted

**MDI / multiple document windows.** myBase opened a child window per item.
Modern practice is a single window with panes; side-by-side comparison, if it
proves necessary, is better served by splitting the editor column than by
free-floating windows — and floating windows in an immediate-mode GUI mean
hand-writing a window manager.

**A separate Labels tab.** Per the IA argument above, this becomes a saved
query over links rather than a parallel tree with its own menu.

**Ribbon or deep menu bars.** The command surface is a command palette plus
keyboard bindings. raygui gives no menu bar for free, so building one is a
deliberate cost, and outliner users work from the keyboard anyway.

## What the mockups encode

`mockups.html` is drawn using only what raygui can actually render: flat
fills, 1 px borders, one monospace face, fixed-height rows, no shadows,
gradients, rounded corners, animation, or proportional text. Colours are
raygui's stock `default` style, unmodified.

That constraint is the point. A mockup rendered with CSS conveniences —
soft shadows, variable line heights, proportional type — would set an
expectation the toolkit cannot meet, and the gap would only surface after the
widget work was underway. Everything in those frames is buildable as drawn.

Five frames: the main window, find-as-you-type, drag-to-re-parent, the
first-launch empty state, and the keyboard model. The empty state is included
because it is the only place the embedded-Postgres decision from
[ADR 0005](../adr/0005-embedding-postgres.md) is ever allowed to be visible to
a user — the status bar says "starting database…" on first run, and nothing in
the application mentions a database again.

## Open questions these mockups raise

- **Indent guides or plain indentation?** The mockups use whitespace only.
  Guides help at depth 6+, which a freeform tree reaches quickly, but they are
  more rows of drawing per frame.
- **Does the context column earn its width?** At 210 px it costs a fifth of
  the window. An alternative is a collapsed strip that expands on demand.
- **Icon set.** The mockups use emoji as placeholders. myBase used 16×16
  bitmaps; burl needs a real icon strategy, and in raylib that means a texture
  atlas, not a font.
- **How does the editor show a link target?** `[[Storage engine]]` is drawn as
  styled text, but a plain-text editor showing styled runs already requires the
  beginnings of a text layout pass — the thin end of the rich-text wedge
  [0001](0001-ui-overview.md) argues for deferring.
