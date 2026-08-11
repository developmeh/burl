# Design overview: the UI, starting from myBase

Status: draft — 2026-08-08

Burl is a successor to myBase, so the first question for the UI is what
myBase's UI actually *was*. This document records that, separates the parts
worth keeping from the parts worth leaving behind, and translates the result
into something buildable on raylib + raygui
([ADR 0003](../adr/0003-ui-crystal-raylib.md)).

Sources are Wjjsoft's [product page](https://www.wjjsoft.com/mybase_desktop.html)
and the [myBase Desktop v6 user manual](http://wjjsoft.com/mybase_v6_docs.html),
plus one long-form [user review](https://nerdbusiness.com/blog/mybase-review-superior-onenote-alternative/)
for the parts a manual never tells you.

---

## 1. What myBase actually looked like

### Window layout

A multi-pane desktop window. Organisational panes on the left, content on
the right. Left-hand panes are tabbed — the **Outline** tab and the
**Labels** tab occupy the same space. The content side is MDI: myBase can
open "multiple child windows for each item at a time," so two notes can sit
side by side for reference.

Below or beside the editor sit the **Attachments** pane and a **Related
items** pane. A **Query Results** window appears when a search runs, and
supports multi-selection so operations can be applied in batch.

```
┌───────────────┬───────────────────────────────────────┐
│ [Outline]     │                                       │
│ [Labels]      │            RTF editor                 │
│               │        (MDI — several at once)        │
│  tree of      │                                       │
│  info items   ├───────────────────────────────────────┤
│               │ Attachments        │ Related items    │
└───────────────┴────────────────────┴──────────────────┘
```

### The outline tree

The heart of the application, and the thing every reviewer singles out.
"A tree structured free form database" with unlimited depth, where — and
this is the important part — **every node is both a folder and a note**.
There is no distinction between a container and a leaf; any item at any
depth can hold text, attachments, and children simultaneously. That single
property is most of why people preferred it to OneNote's fixed
notebook/section/page hierarchy.

Operations from the manual: `[Outline - New child item]` and
`[New sibling...]`; `[Outline - Move item ...]` to reorganise vertically
(reorder) or horizontally (re-parent); `[Outline - Sort child items]` by
title or date modified, ascending or descending. Items carry a 16×16 icon
in front of the title for visual categorisation.

Three cross-cutting mechanisms live on the tree:

- **`[Outline - Link info item]`** — an explicit link between two items,
  surfaced in the **Related items** pane. This is burl's note graph.
- **`[Outline - Symbolic link]`** — a virtual reference that makes one item
  appear in a second place in the tree without duplicating it.
- **`[Outline - Label info item]`** — attaches a hierarchical label,
  opening a `[Browse label tree]` picker.

### The editor

An RTF editor. Click an item, edit its text; `F2` or `[Edit - Toggle edit
mode]` switches between reading and editing. Formatting, fonts, colours,
hyperlinks (right-click → "Edit hyperlink..."), tables, and templates via
`[Capture - Import text from template]`. Later versions added HTML,
Markdown with MathJax/KaTeX, and syntax highlighting for 100+ languages.

### Attachments

Two distinct mechanisms, and the distinction matters:

- **Attachments** — `[Attachments - Add attachments]` copies the whole file
  *into* the `.nyf` database. Self-contained and portable; files over 2 GB
  are supported.
- **Shortcuts** — `[Attachments - Add shortcuts]` stores only a link to a
  file on disk.

Drag-and-drop from the file manager adds attachments; Alt-drag adds
shortcuts instead.

### Labels

A second hierarchical tree, on its own tab. Labels are managed with
`[Labels - Add child items]` / `[Add sibling...]` / `[Sort child items]`,
and clicking a label "lists out all info items associated with the label" —
so labels are a saved cross-cutting view over a tree that is otherwise
strictly hierarchical.

### Search

Three separate facilities, which is itself a finding:

- **Find as you type** — a toolbar box; results list instantly.
- **`[Search - Advanced search]`** — parameters for labels, calendar date,
  date modified, occurrence, and scope; supports searching within previous
  results.
- **`[Search - Search with RegExp]`** — scanning-based, no index required.

### Capture and Share

Two menus that define myBase's real personality. **Capture** ingests:
directory trees, MS Office documents and outlines, Outlook items, MindMap
files, OPML, webpages via a browser add-on, files by URL, delimited text,
and a clipboard monitor (`F8`) that files whatever you copy. **Share**
exports: HTML documents and tree structures, MS Word outlines, spider
diagrams as images, directory trees, ePub, CHM, MS Excel, and standalone
`.exe` databases.

### Other bits

**Bookmarks** mark positions inside RTF text and can serve as hyperlink
destinations. **`[Outline - Link calendar]`** associates items with dates
and shows calendar info in front of titles in the tree.

---

## 2. What was good, what was not

The tree is the product. Unlimited depth, every node both folder and note,
fast to navigate, no imposed structure — that is what people stayed for, and
burl must not compromise it.

Capture breadth mattered more than it looks. A clipboard monitor and
drag-a-folder-in import are what turn a note app into the place everything
actually lands.

What fell short, per the review: labels and bookmarks were "a basic
implementation... but unfortunately it is just that: basic," so the only
strong organising axis was the hierarchy itself. Performance degraded with
media — with images, "navigation tends to get jumpy," and large databases
were slow to open and save. And the interface was, unmistakably, a Windows
application of its era.

Reading the manual, the deeper structural criticism is **feature sprawl
without composition**. Three search facilities that don't share a query
model. Links, symbolic links, labels, bookmarks, and calendar links as five
separate mechanisms, each with its own menu, that between them express maybe
two underlying ideas. Burl's opportunity is not more features — it is fewer,
better-composed ones.

---

## 3. What burl should build

### Keep

The tree, with unlimited depth and every node both container and note.
Attachments stored *in* the database by default, with by-reference as an
explicit alternative. Explicit note-to-note links surfaced as backlinks.
Instant find-as-you-type. Export that produces a real document, not a data
dump.

### Collapse

Five organising mechanisms become two. **Hierarchy** — where a note lives.
**Links** — how notes relate, with labels/tags modelled as links to
tag-notes rather than a parallel system, which makes symbolic links,
"related items," and labels the same query at different angles. This is
where [ADR 0006](../adr/0006-graph-traversal.md)'s traversal interface earns
its place: backlinks, tag membership, and neighbourhood are one recursive
CTE with different starting points.

Likewise one search, not three: a single query model where find-as-you-type
is the same search with an implicit scope, and regex is a flag rather than a
separate window.

### Defer

Calendar linking, spider diagrams, ePub/CHM/Word export, and the standalone
`.exe` database. Also — see below — rich text.

---

## 4. The raylib reality check

[ADR 0003](../adr/0003-ui-crystal-raylib.md) accepted that raygui is
bare-bones and the outline view and rich content would be hand-built. This
is where that bill comes due, and it should be sized honestly before the
first line of UI code:

- **There is no tree widget.** The outline — the single most important
  element — is hand-built: virtualised scrolling over a flattened
  visible-node list, expand/collapse state, keyboard navigation, drag to
  re-parent and reorder, inline rename, multi-select.
- **There is no text editor.** raygui's text box is a single-line-ish input,
  not an editor. A usable note editor means hand-rolling cursor movement,
  selection, word wrap, scrolling, undo/redo, clipboard, and mouse hit
  testing over wrapped lines.
- **Rich text is a research project, not a feature.** myBase's RTF editor
  with tables, embedded images, and syntax highlighting represents decades
  of Windows richedit. Reimplementing it on an immediate-mode renderer with
  no text-shaping stack is not a sprint.
- **Text rendering is bitmap-font-per-size.** Sharp text at multiple sizes
  and DPIs means managing font atlases deliberately; raylib will not do it
  for you.

The honest conclusion is not "raylib was the wrong call" — it is that
**the editor should start as plain text/Markdown source, not rich text.**
Markdown gives the formatting myBase's RTF gave, in a form that is a
hand-rollable line editor rather than a document engine, and it renders to
HTML/PDF for export for free. Rich rendering can arrive later, or never, and
the app is still the thing people wanted.

A webview editor pane is explicitly not the escape hatch here: [ADR
0003](../adr/0003-ui-crystal-raylib.md) chose native raylib over a webview
deliberately, and burl is a single-toolchain Crystal application. If the
editor work turns out to dominate, the answer is to narrow what the editor
does — plain text for longer, formatting later — not to bring a browser
engine back in.

---

## 5. Proposed layout

```
┌──────────────────┬──────────────────────────────────┬───────────────┐
│ search box       │  breadcrumb / title              │ Attachments   │
├──────────────────┼──────────────────────────────────┤               │
│                  │                                  ├───────────────┤
│  outline tree    │        note editor               │ Backlinks     │
│  (virtualised)   │        (markdown source)         │               │
│                  │                                  │               │
│                  │                                  │               │
└──────────────────┴──────────────────────────────────┴───────────────┘
```

Single window, three columns, no MDI. Left column switches between the
outline and search results in place — search results are a tree too, so the
same widget renders both. The right column is one stack of context panels
rather than myBase's scattered panes: attachments and backlinks, both
about "what else is attached to this note."

Keyboard first, since that is what heavy outliner users want: arrows and
`Tab`/`Shift-Tab` for navigation and re-parenting, `Enter` for a sibling,
`F2` for edit mode (myBase's binding, worth keeping), and a single
find-as-you-type box that always focuses with one chord.

---

## 6. Build order

1. **Outline tree, read-only, against real data.** Virtualised, keyboard
   navigable, backed by the notes table. This proves the hardest widget and
   the DB layer at once.
2. **Tree editing** — create, rename, move, delete, with the moves hitting
   Postgres.
3. **Plain-text editor pane** with the note body persisting.
4. **Attachments panel** — add, list, open, remove; stored in the DB per
   [ADR 0005](../adr/0005-embedding-postgres.md).
5. **Search** — one query model, find-as-you-type over `tsvector`.
6. **Links and backlinks**, over the traversal interface from
   [ADR 0006](../adr/0006-graph-traversal.md).
7. **Markdown rendering**, then export.

Step 1 is the real risk and should be spiked before anything else is
promised. Note also that no windowed raylib app has been run yet at all
(see `HANDOFF.md`) — confirming a window opens is a prerequisite to step 1,
not part of it.

---

## 7. Open questions

- Does the backend stay a separate process with an HTTP or socket API, or
  does the UI link the data layer directly as a Crystal library? For a
  single-user desktop app, in-process is simpler and removes the framework
  question in `HANDOFF.md` entirely. This needs its own ADR.
- ~~Are attachments streamed from Postgres large objects, or read into
  memory?~~ Resolved: large objects — see
  [0002](0002-schema.md#attachments--embedded-by-default-shortcuts-as-the-alternative).
- ~~How is tree order stored?~~ Resolved: `parent_id` + a `numeric`
  `sort_key` — see [0002](0002-schema.md#notes--every-node-is-both-folder-and-note).
- Is there an import path from real `.nyf` files? Migrating one's own myBase
  data is the difference between a project and a replacement. Clean-room
  format work only.

---

## Addendum — 2026-08-10: a narrow, deliberate reversal on structural rendering

§4 above says rich text is a research project, not a feature, and that "the
editor should start as plain text/Markdown source, not rich text."
[0003](0003-ui-patterns.md)'s open questions call styled runs in the editor
"the thin end of the rich-text wedge." **A read-only structural view of two
formats has now shipped anyway, and this note is the record that it was a
choice, not a drift.**

What shipped: when a note is *selected but not being edited*, a
`format = "markdown"` body draws with its headings larger and darker, its
list items bulleted and indented, its emphasis and inline code in distinct
colours; a `format = "todotxt"` body draws each task with an ASCII checkbox,
its priority tag, and its `+project`/`@context` tokens coloured in place.
`ui/src/burl_ui/app_draw.cr` (`#markdown_lines`, `#todotxt_lines`,
`#draw_structured`) is the whole of it.

Why this is not the thing §4 warned off, kept narrow on purpose:

- **View only.** Editing is always over raw source, through the same
  unmodified `TextEditor`. There is exactly one editable representation of a
  note, and it is the text a user typed. The `markdown-view` /
  `body-open-nested` scenario pair in `ui/spec/render/scenarios.tsv` is the
  same note in the two modes, and exists to keep that true.
- **One font face.** No bold or italic face is loaded, and none is
  synthesised. "Bold" is a colour. Anyone tempted to fix that is back in the
  font-atlas-management work §4 costed, and should read this note first.
- **Two formats, both already parsed.** `Burl::UI::Markdown` (cmark-gfm) and
  `Burl::UI::Todotxt` landed as parsers with no renderer; this is a modest
  consumer of ASTs that already existed, not new grammar work.
- **No layout engine.** One greedy word-wrap pass on the plain path's own
  fixed 22px row grid, measuring with the same `App#measure_text` everything
  else uses. No tables, no images, no embedded anything.

What §4 got right and this does not touch: burl still has no text-shaping
stack, no rich-text *editing*, no RTF, and no webview. Build-order step 7
("Markdown rendering, then export") is only partly discharged — export is
untouched, and `richtext` remains a schema value nothing renders.

The line to hold: **structure may be shown, but only source may be edited.**
The moment a caret has to land inside rendered structure, this is the
research project again, and it needs its own ADR rather than another
addendum.
