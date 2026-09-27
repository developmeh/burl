# app.cr: `#initialize` and `#reset_to!` -- the reasoning

Moved out of `ui/src/burl_ui/app.cr` on 2026-09-26 by the comment pass
of plan note 251 (*PLAN -- shrink app.cr*): the region holding
`#initialize` and `#reset_to!`. The rule is the one accepted there and
stated in `rename-paste-clipboard.md`: history and rationale move here,
contract stays at the code. Each section is the moved text
**verbatim**, under the anchor its `# Why:` line points at.

Where the moved text was already stale, a note *above* it says what the
code says instead, measured at `5ddc80d4`. The sentence at the site is
the current one.

<a id="placeholders"></a>
## The placeholders: why `#initialize` assigns what `#reset_to!` builds

**Stale at `5ddc80d4`:** `#open_database!` is not the only other
caller. `#reset_to!` is called from `#initialize`, `#open_database!`,
`#new_database!`, `app_actions_file.cr` (a new in-memory database) and
`app_merge_preview.cr` (after a merge).

Everything derived from a `Notes`+`Database` pair is built by
`#reset_to!`, which `#open_database!` calls again when the user
opens a different file. It would be assigned *only* there if
Crystal allowed it, but it does not: assigning an instance
variable inside a method `initialize` calls is rejected outright
("instance variable '@tree' ... was not initialized directly in
all of the 'initialize' methods ... Indirect initialization is
not supported" -- checked against the compiler, not assumed).

<a id="notes-changed-seam"></a>
## `on_notes_changed`: the saved-view band and the tree, one seam (#507)

#507: the saved-view band is the second projection of the query
the tree is the first projection of, so every verb that changes
the set of notes rebuilds both. `EditController#refresh` is the
one place all of them funnel through -- undo and redo included,
which is how this stopped being a pair of special cases in the
action table.

<a id="archive-undone"></a>
## `on_archive_undone`: why it is wired at both construction sites (#538)

This text stood at both sites, `#initialize` and `#reset_to!`, word for
word.

#538: an undo of the archive gesture acknowledges itself --
`un-archived "Foo"` -- so a person knows the key landed. It
carried a count of versions the undo could not restore until
that premise was refuted (`EditController#archive_selected`);
it restores everything a delete undo restores. Wired at BOTH
construction sites, here and in
`#reset_to!`, because a reporter set in one of them is a
sentence that goes missing after opening a second database and
nowhere else, which is the shape of bug that gets found by a
person and never by a spec.

<a id="drag-target-drawn"></a>
## The drawn drop target, not the resolved one (#508)

**Stale at `5ddc80d4`:** `matrix_drag`'s note is at the manifest field
in `app_manifest_body.cr` and at `#matrix_drag_summary` in
`app_matrix.cr`, not in `app_manifest.cr`.

`#insertion_index_for` was right about the row throughout #508
and the drawing was a band-height above it, so a field
reporting what the app *meant* would have read identically
before and after the fix and asserted nothing. `matrix_drag`
one pane over is deliberately the other way round, because
there it is the hit test that goes wrong -- see its own note in
`app_manifest.cr`.

<a id="toolbar-press"></a>
## `@body_toolbar_press`: the bug the latch fixed (#98)

...and did it land on the rich-text toolbar (#98)? The same
latch one gesture over, and here for the same declaration
reason. A press on the strip is answered and returned in
`#update_edit_body`'s routing block, but a real click stays
down for several frames after it, and those frames reach the
caret block with the pointer over a strip `#in_body_pane?`
says yes to -- so the drag path moved the selection's active
end to wherever the pointer had got to, and `B` then `I`
styled different characters.

<a id="palette"></a>
## `Palette`: why module state, and why `#settings_theme` is a method (#164, #166)

**Stale at `5ddc80d4`:** a custom theme has 17 slots
(`Theme::SLOT_COUNT`, theme.cr), not sixteen.

The text palette, before anything can draw with it (#164).
`Palette` is module state rather than something `App` holds,
because everything that draws a glyph reaches it directly and
threading a `Theme` through eleven call sites would be a
parameter nobody could forget to pass *and* nobody could see.
An id `Theme.find?` does not know -- a scheme removed since
this `settings.json` was written, or one a newer burl added --
falls back to burl's own rather than raising, matching what
`Settings#theme_index` shows in the dropdown for it. Since
#166 that resolution also has to rebuild `"custom"` out of
sixteen stored hex strings, which is why it is a method
(`#settings_theme`, app_theme_editor.cr) rather than the one
expression it used to be.

<a id="splitter-first-frame"></a>
## `@splitter`: how the mouse widgets arrived pixel-identical

Mouse widgets (raylib-widgets): the divider drag, and the
tree/body panes' scroll position. Both start life owning
exactly the fixed values `ui.cr` used to hardcode (380, and
the keep-selection-visible arithmetic that used to be inlined
in the draw loop), so a default run's first frame is pixel-
identical to before either widget existed -- verified by the
unchanged golden images, not assumed.

<a id="two-tier-autosave"></a>
## Two-tier autosave, and which tier the preference sets

Two-tier autosave (HANDOFF.md's previously-open question): a
short debounce flushes the in-memory `TextEditor` buffer into
`Notes#set_body` -- a single cheap `UPDATE`, WAL-protected the
instant it runs -- so an in-progress edit doesn't sit undurable
in memory for minutes just because the user hasn't pressed
Escape yet. A longer debounce drives the actual `Database#save`
(WAL checkpoint + lean-tail ZIP rebuild), which is O(every
note) and not worth paying on every keystroke now that WAL
(not `#save`) is what makes committed writes crash-safe --
`#save`'s remaining job is keeping the derived tail fresh and
bounding WAL file growth.

The tail autosaver's ceiling is the one the user can now see
and set (`Settings#autosave_interval_seconds`, default 30s,
replacing the 60 that was hardcoded here). That tier and not
the body one, because `Database#save` is what "autosave" means
to someone watching a file: the body flush is a sub-second
detail of not losing a half-typed sentence, has its own 1.5s
debounce, and is not something a preference should be able to
push out to ten minutes.

<a id="pane-geometry"></a>
## The pane geometry before the first frame, and #211's single layout

The pane geometry, given real values here rather than left at
the getters' zeros until the first `#update`, because
`#in_body_pane?` has an upper bound and `#run_script`
hit-tests against it *before* any frame has run: a zero-width
body pane made every scripted click into the editor land in
the tree instead. Found by the render harness, which failed
`body-click-to-edit` and `body-two-carets-typed` the moment
the bound went in.

The five formulas that used to stand here -- byte-identical to
the five in `#recompute_layout!` except for reading
`INITIAL_TREE_PANE_WIDTH` where that one reads
`@splitter.position` -- are gone (#211). The divider's starting
position is still the only difference between the two calls,
but it is now an *argument* to one layout rather than the first
line of a second copy of it.

<a id="accel-history"></a>
## The accelerator: `@ctrl_down`, and the GLFW evidence (#118)

It was `@ctrl_down` and hardcoded to Control alone, which made
every one of burl's twelve chords reachable on a Mac only by
pressing a key no Mac user's hands go to. The rename is not
cosmetic: the name is what a reader trusts about which physical
key this is, and "ctrl" stopped being the answer here.

No character can leak past this. GLFW only fires its character
callback when the keypress is "plain", and both backends
exclude exactly these modifiers -- `!(mods & GLFW_MOD_SUPER)`
in `cocoa_window.m`, `!(mods & (GLFW_MOD_CONTROL |
GLFW_MOD_ALT))` in `x11_window.c`, with `input.c` gating the
callback on it. So the `else` branches that drain
`GetCharPressed` cannot receive a chord's letter and no
defensive drain is needed here. Read out of the GLFW raylib
bundles, not assumed -- it was the open question on #118.

<a id="armed-archive-enumeration"></a>
## `disarm_archive!` in `#reset_to!`: an omission from a complete enumeration (#538)

**Stale at `5ddc80d4`:** `#disarm_attachment!` is about fifty lines
below it, not twenty.

The named method rather than a bare assignment, matching
`#disarm_attachment!` twenty lines down -- this file already
cleared BOTH other arms here, which is what makes this an
omission from a complete enumeration rather than a gap in an
incomplete one.
