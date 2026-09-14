# Design overview: the UI, starting from myBase

Status: draft — 2026-08-08. **Two addenda at the end, dated
2026-08-10 and 2026-08-11, narrow §4's "defer rich text" call**; §4
carries a pointer at the sentence they supersede. Read them before
citing §4 on rich text — the code stopped matching it a month before
they were written.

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

> **Partly superseded — see the two addenda at the end of this
> document.** Rich rendering arrived: structure became showable on
> 2026-08-10 and rich text became a feature on 2026-08-11, one day
> apart. "A research project, not a feature" no longer describes the
> code. What survived is narrower than this section and is still held
> exactly: **structure may be shown, only source may be edited.**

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

One 20 px footer bar carries all application chrome — a menu button, the
open file's details, mode chips, and save state — so no menu bar, no ribbon,
and no toolbar competes for vertical space. raygui provides none of those for
free, and a single popup menu is one widget rather than a menu system.

Single window, three columns, no MDI. Left column switches between the
outline and search results in place — search results are a tree too, so the
same widget renders both. The right column is one stack of context panels
rather than myBase's scattered panes: attachments and backlinks, both
about "what else is attached to this note."

Keyboard first, since that is what heavy outliner users want: arrows and
`Tab`/`Shift-Tab` for navigation and re-parenting, `Enter` for a sibling, and
a single find-as-you-type box that always focuses with one chord.

**There is no edit mode.** myBase gated editing behind `F2`; burl's editor is
live whenever a note is selected. That drops one of myBase's bindings and the
whole "why isn't my typing appearing" class of confusion with it — but it
moves the burden onto *focus*: with no mode, the only thing distinguishing
`Enter` creating a sibling from `Enter` inserting a newline is which pane has
focus, so the tree needs a focus indicator visibly distinct from selection.
`Ctrl-E` moves focus between tree and editor.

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
- ~~Is there an import path from real `.nyf` files?~~ Resolved 2026-08-11:
  **no.** Decided against rather than deferred — a clean-room parser for a
  proprietary binary format is its own multi-week initiative, and the
  argument for it ("migrating one's own myBase data is the difference
  between a project and a replacement") turned out to assume there is no
  other way across. There is: myBase exports HTML and plain text, and burl
  already imports neither — but *that* is a tractable feature against a
  documented format, where `.nyf` is not. If the export route proves
  genuinely lossy for a real database, reopen this with that evidence
  rather than on principle. `app_file_menu.cr` deliberately has no greyed-
  out "Import myBase .nyf..." entry, and now permanently: a disabled row
  promising this would be a claim burl does not intend to keep.

---

## Addendum, 2026-08-10: structure may be shown, only source may be edited

The reversal note `ui/src/burl_ui/app_body.cr` has cited by this date
since the day it landed. It was promised in the commit that made the
change and never written here, which is ticket
[#79](https://todo.sr.ht/~ninjapanzer/burl/79); this is that note,
written a month late and against the commit rather than from memory.

> **Provenance, because these two addenda were written a month after the
> decisions they record.** Everything in this addendum and the next is
> **transcribed** from `cccc6237` and `a8693f68` — their own commit
> messages, quoted where it matters. The closing section, *What this
> addendum is a precedent for*, is **inferred**: a reading of #325's
> matrix against the line these two decisions drew, which no commit
> states. It is marked again where it begins. Do not let the two acquire
> the same authority.

**What changed.** `cccc6237`, 2026-08-10: a note that is *selected but
not being edited* draws structurally. A `markdown` body draws with
larger, darker headings, indented bullets and coloured emphasis; a
`todotxt` body draws checkboxes, priority tags and `+project`/`@context`
tokens. Editing anything falls through to the wrapped-source path
untouched.

**Why it is a scoped reversal rather than a drift**, in that commit's own
words:

> §4 argued rich text was a research project and the editor should stay
> Markdown *source* … Both were right about the thing they were refusing,
> and neither was an argument against showing a heading as a heading in a
> pane nobody can type into.

§4 refused a document engine — RTF, tables, embedded images, a text
shaping stack. It did not refuse drawing what the parser already knows
into a read-only pane. The two are separable, and separating them is the
whole of this decision.

**The line to hold, and it is the sentence the citation exists to
supply: structure may be shown, only source may be edited.** There is
exactly one editable representation of a note — its source, through
`TextEditor` — and a structural view is drawn *from* that same buffer,
never a second thing a caret can enter. Anything that would put a caret
into a rendered representation is outside this addendum and needs its own
decision.

## Addendum, 2026-08-11: rich text is a feature, and the line above held

One day later, `a8693f68` added burl's own minimal rich text: bold,
italic and colour over a note's plain body, a toolbar, and a `richtext`
entry in `Note::FORMATS`. So §4's "**rich text is a research project, not
a feature**" stopped describing the code the day after the addendum above
was earned, and this document said neither thing for a month.

**It did not breach the line, and the mechanism is why.** The runs live
in their own `notes.rich_spans` column as JSON character offsets, not as
markers inside `body`:

> Keeping `body` plain means search and export keep working untouched …
> The price is that every edit has to re-map those offsets

`body` stays the plain text the editor edits. The toolbar is "a strip
that is part of the body pane while a richtext note is edited, **caret
staying in the text**". So formatting is applied *to* the one editable
representation rather than being a second one — which is exactly what the
2026-08-10 line permits, and it is the reason that line is worth
restating rather than replacing.

**What is genuinely out of scope, still.** `.rtf` the file format, and
the commit says so citing this section. Losing formatting on a plain-text
export is an accepted v1 gap.

**Widened since, in what is drawn and not in what is edited** --
transcribed from the commits named, like the rest of this addendum. On
2026-09-13, bold and emphasis became real font faces in every format
rather than a recolouring (#95, #96), and a lit toolbar button became
able to clear a run, with a press at an empty caret starting a sticky one
(#101, #102). Each widens the *painting* of the single buffer. None of
them adds a representation.

### What this addendum is a precedent for, and what it is not

**This section is inferred, not transcribed.** The two addenda above
quote the commits that took the decisions. Nothing below quotes a
decision about #325, because none was taken: it is a lane's reading of
the code as it stands on 2026-09-13, written down so the next person
argues with a stated position rather than re-deriving one. If it is
wrong it costs a paragraph, where a wrong sentence above would cost a
premise.

Ticket #79 said two open tickets were waiting on this note. Both have
since closed, and what happened to each is more useful than the waiting
was:

- **[#64](https://todo.sr.ht/~ninjapanzer/burl/64)** — a bold face for
  headings — **shipped without the precedent existing**, as commit
  `7532890`. It is squarely *inside* what both addenda permit: it changes
  how the one buffer is painted. Its own comment had already noticed the
  hole this note fills — "`docs/design/0001-ui-overview.md` has **no**
  dated addendum about one font face — that citation is repo-wide drift,
  filed separately."
- **[#27](https://todo.sr.ht/~ninjapanzer/burl/27)** — a second edit mode
  for todo.txt — was closed as superseded by
  [#325](https://todo.sr.ht/~ninjapanzer/burl/325). Its comment named the
  cost correctly and is the reason this document was wanted: *"this
  reverses a stated invariant … That wants an ADR or a design-doc
  addendum, not just a diff."*

**The live case is #325's views, and they do not breach the line.** The
Eisenhower matrix is drawn from the note and has no caret in it —
`app_matrix.cr` says so outright, "there is no caret in a quadrant to
chase" — and assignment happens caret-scoped in the CONTEXT column's TODO
section, in the *source*. Its drag rewrites a todo.txt line.

That forces a boundary neither addendum above had to state, so it is
stated here rather than left for the next reader to derive:

> **The line is about what the coordinate system is, not about where a
> caret may go.** A gesture in a rendered view that rewrites the source —
> a drag between quadrants, a checkbox click — is inside this precedent:
> it produces an ordinary edit to the one buffer, and search, export and
> `rich_spans`' offsets all see it as one edit.

**Two things this section got wrong, corrected against the code rather
than left standing.**

An earlier draft said a caret inside a rendered representation is outside
the precedent and that no decision supports it. **[#42](https://todo.sr.ht/~ninjapanzer/burl/42)
is that decision**, and it shipped: link ids are in the file and never on
screen, so the body is drawn from a **second `TextEditor`** holding the
id-hidden lines, the caret's motions are computed against *that* editor,
and `#display_pos`/`#buffer_pos` convert at the boundary. The rule it
holds to is stated there in one sentence — *"the buffer is still the
coordinate system"* — and that, not the absence of a caret, is what the
line actually is. A caret may cross a projection; what may not happen is
a second thing for offsets to count in.

And that same draft said undo sees such an edit as one. **It did not,
and saying so is what fixed it.** A checkbox toggle went through
`#replace_body_row!` as `move_to`, N `delete_backward`, one
`insert_text`; `TextEditor` coalesces consecutive deletes into one
snapshot and `insert_text` always pushes its own, so a toggle was **two**
undo steps and the first left the row **empty** — the deletion ran to
the old line's length, so it took the whole line rather than a prefix.
Three keystrokes reached it: tick in the structural view, `E` into the
editor, Ctrl-Z.

It is one step now. `TextEditor#replace_line` writes the row inside a
single snapshot, both grammars reach it through the same
`#replace_body_row!`, and the depth is asserted rather than the text.
That was [#79](https://todo.sr.ht/~ninjapanzer/burl/79)'s own
requirement rather than somebody else's: **the defect was found by
checking this section's inferred sentence**, so the ticket that produced
it owns it.
