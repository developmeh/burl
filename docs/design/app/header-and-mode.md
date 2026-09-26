# app.cr: the header and `enum Mode` -- the reasoning

Moved out of `ui/src/burl_ui/app.cr` on 2026-09-26 by the comment pass
of plan note 251 (*PLAN -- shrink app.cr*), region 3: the file's
header and `enum Mode`. The rule is the one accepted there and stated
in `rename-paste-clipboard.md`: history and rationale move here,
contract stays at the code. Each section is the moved text
**verbatim**, under the anchor its `# Why:` line points at.

Some of this text was already stale when it moved. Where it was, a
note *above* the verbatim text says what the code says instead,
measured at `bb64fa22`. The corrected sentence is the one at the site.

<a id="app-is-a-class"></a>
## `App`: why the frame loop's state is a class and not `ui.cr`'s locals

Everything `ui.cr`'s frame loop needs between one frame and the
next: which mode it's in, the tree/body widgets, the mouse/scroll
state, the layout numbers recomputed every frame. Pulled out of
`ui.cr` into its own class specifically because Crystal does not
share top-level local variables across `require`d files (checked,
not assumed) -- the ~15 loose locals this used to be (`mode`,
`tree`, `body_editor`, `splitter`, the autosavers, ...) had nowhere
else to go if `ui.cr` itself was ever going to shrink below one
file holding the whole app.

<a id="app-file-map"></a>
## `App`: the file map the header used to carry, and why a concern is one file

**Stale at `bb64fa22`, kept as history.** The map names 15 of the 73
`app_*.cr` files. Four of its claims no longer hold:

- The action table is `#build_actions` in `app_actions.cr`, and the
  per-mode dispatch is `#update_mode_answer` in `app_kit.cr`. Neither is
  in `app.cr`.
- 45 `app_*.cr` files declare an ivar of their own at class-body
  indentation (`^      @name :` or `=`), so `app.cr` does not hold
  "every ivar's declaration".
- `app_tasks.cr` has not occupied the outline column since #495. The
  task list is drawn in the body pane (see
  [the Tasks section](#tasks-was-a-column)).
- `ui.cr` is not "nothing else" beyond env vars, window setup and the
  drawing bracket. It is 1,397 lines, 406 of them neither comment nor
  blank.

Every `app_*.cr` file reopens this one class rather than each
owning a fragment of unrelated state -- this file is construction
(every ivar's declaration, since Crystal rejects indirect
initialization), the keyboard/mouse-model action table, `#update`'s
mode dispatch, and the tree's own input handling; `app_draw.cr` is
`#draw`'s composition plus the tree rows; `app_body.cr` is the
body editor's input and drawing; `app_structured_view.cr` is the
read-only views' layout engine, with `app_markdown.cr` and
`app_todotxt.cr` the two producers feeding it; `app_settings.cr` is the
settings panel; `app_footer.cr` is the footer bar; `app_find.cr`
is find-as-you-type; `app_tasks.cr` is the top-level task list,
which is the *other* occupant of the outline column and is written
on find's own shape for that reason (its raylib-free half is
`task_list.cr`, as `find.cr` is find's);
`app_context_pane.cr` is the CONTEXT column's frame and its two
link sections; `app_attachments.cr` is that column's ATTACHMENTS
section, whole -- its query, its rows, its hit testing and the
add/open/remove verbs a click on one can mean;
`app_manifest.cr` is the ADR-0013 render-harness support;
`app_context_menu.cr` is the tree's right-click menu;
`app_file_menu.cr` is the File menu and "Open database" browser;
`app_rich_text.cr` is the rich-text toolbar and span plumbing --
each holds one concern's state/update/draw together, since
splitting a concern by *kind* across two growing files is what
made every one of them expensive to read.
`ui.cr` itself is left as
a thin entrypoint: env vars, window setup, the frame loop's own
begin/end-drawing bracket, nothing else.

<a id="file-browser-one-panel"></a>
## `Mode::FileBrowser`: why it was renamed from `OpenDatabase`

**The count is stale at `bb64fa22`**: `BrowsePurpose`
(`app_file_menu.cr`) has 10 members, not five. The argument is
unchanged.

`FileBrowser` was `OpenDatabase` until the system menu grew
four more entries that all need a path chosen ("New
database...", "Save a copy...", and the two exports). It is one
panel serving five verbs, not five panels -- which one is being
served is `@browse_purpose` (`app_file_menu.cr`), and the mode
is named for the surface rather than for whichever verb opened
it, so that "the file browser is up" stays one fact.

<a id="tasks-was-a-column"></a>
## `Mode::Tasks`: the comment as it stood before #495 moved the list into the body pane

**Superseded, kept as history.** #495 (ADR-0041) made the task list a
virtual note: a reference, drawn in the body pane. The outline column
has three occupants: the tree, `Find` and `Dictionary`
(`#draw_tree_pane`, `app_draw.cr`). `app_tasks.cr`'s header now argues
for the pane that this text says it argued against. `"escape"` does
have a Tasks arm: `hide_reference! if @mode == Mode::Tasks`
(`app_actions_modes.cr`). The reference survives being hidden (#497),
so it is not "rebuilt on the way in".

The top-level task list (#180): every todo.txt task in the
file, and the same list filtered to one `+project` or one
`@context`. The *second* mode that is not an overlay -- it
replaces the outline column's contents exactly as `Find` does,
and for the same reason it is a mode at all rather than a row
in the tree: the tree is notes, an aggregate of task lines is
not a note, and it must never become one. `app_tasks.cr` argues
that out against the two alternatives the ticket named (a
synthetic tree root, a pane).

Its own footer chip, like `Find`'s and for the same reason:
this is a place the keyboard genuinely is, not an overlay over
the tree. `#editing_body?` gets no arm for it -- the keyboard
was never in the body -- and `"escape"` needs no cleanup arm,
because everything the panel holds is rebuilt on the way *in*
(`#open_tasks!`).

<a id="conflicts-no-menu-row"></a>
## `Mode::Conflicts`: the argument against a menu row, which #230 reversed

**Superseded, kept as history.** `#import_copy!` no longer exists. A
drain lands through the merge preview (`app_merge_preview.cr` calls
`#open_conflicts!` when the drain queued any), and #230 ("A queued
conflict is unreachable once the importing session ends") added the
File menu's `Resolve conflicts (N)` row. That row keeps this
argument's point by being absent while the queue is empty, rather than
reading zero (`app_file_menu.cr`).

Reached from `#import_copy!` and not from a menu row, which is
the wiring rather than an omission: the queue only ever exists
because a drain just made it, so the surface that shows it is
where that drain lands. A "Merge conflicts" row reading zero on
every day but two is an entry that teaches people to skip over
it. See `app_conflicts.cr`.

<a id="line-conflict-anchored"></a>
## `Mode::LineConflict`: why the panel is anchored and not centred

**One clause is stale at `bb64fa22`**: `#modal_overlay_bounds` has
no per-mode arms. It projects `#mode_answer`'s kit panels
(`app_draw.cr`, `app_kit.cr`).

An overlay like `Conflicts` and unlike `Dictionary` -- it gets
a `#modal_overlay_bounds` arm -- but it is not centred on the
window and that is the whole design. A live-write conflict
happens in the note somebody is typing in, about a line that is
on screen, so the panel is anchored under its own mark and the
surrounding text stays visible. Lifting the person out of that
into a modal would throw away the context that makes the
decision easy.

<a id="line-conflict-editing-body"></a>
## `Mode::LineConflict`: what leaving out its `#editing_body?` arm did

The site keeps why the arm exists. This is what leaving it out did.
The first line below finishes a sentence that stays at the site.

and neither has the editor's rendering. Leaving that arm out
was a real bug for one build -- the pane flipped to the
rendered view under the panel, which draws no marks, so the
panel lost the very anchor it is attached to.
