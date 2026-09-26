# app.cr: tree input -- the reasoning

Moved out of `ui/src/burl_ui/app.cr` on 2026-09-26 by the comment pass
of plan note 251 (*PLAN -- shrink app.cr*), region 2: `update_tree` and
the tree click and drag code. The rule is the one accepted there and
stated in `rename-paste-clipboard.md`: history and rationale move here,
contract stays at the code. Each section is the moved text **verbatim**,
under the anchor its `# Why:` line points at.

<a id="tree-click-toggle-zone"></a>
## `App#handle_tree_click`: why the toggle zone is the draw pass's own expression

Everything left of the title toggles: the indent and both
gutter cells, the chevron's and the icon's. Derived from the
same expression that *draws* the row rather than from an
"~8px/char" estimate of it -- see `#title_pen_x` for what the
estimate cost (ticket #126: at depth 0 the live region stopped
at 16px while the marker drew out to 24, so clicking the
chevron did nothing and clicking the padding at 2 toggled), and
for why the icon cell is deliberately live too (#132/#134).
**This is also #208's fix, and it supersedes it.** That ticket
found the same bug from the other side and answered it with
`TreeHit.marker_column_width`, an estimate widened to include
`TEXT_X` -- 26px at depth 0, "two pixels short of the label"
against a title that then started at 28. With the icon gutter
the title starts at 45, so that number now stops halfway
through the icon cell: right about the old layout, wrong about
this one, and wrong silently. `#title_pen_x` cannot drift that
way because it is the expression the draw pass uses. See
`tree_hit.cr`, which still holds #208's arithmetic and its
spec and is no longer what this line asks.

<a id="tree-alt-arrows"></a>
## `App#update_tree`: Alt+Left, Alt+Right, and why all four arrows repeat

Alt+Left is the mockup's "go back through followed links", and
it is real since D7 (ticket #1) -- it was left as plain
collapse until then rather than binding half of a navigation
pair. Alt+Right stays expand: there is no forward, on purpose
(see `#navigate_back!`), and binding one would be the same
half-a-pair mistake in the other direction.
All four repeat (`#key_repeated?`, ticket #32): walking a long
outline by tapping Down once per row is the complaint that
opened that ticket. Alt+Up/Alt+Down repeat too, and that is a
deliberate call rather than an oversight -- holding them drags
a note up through its siblings, which is the same "the hold is
the gesture" argument, and each step is a single undoable
reorder either way.

<a id="escape-before-the-mouse"></a>
## `App#update_tree`: why Escape is asked before the mouse arms (#325)

The tree's drag is answered by `#handle_tree_mouse` at the
bottom of this method, so an Escape block sitting above that
call was reached on every frame of a tree drag whatever the
button was doing. `#handle_matrix_mouse` is not at the bottom
-- it has to intercept the *press*, ahead of the arm that
opens the editor -- and it consumes the frame for as long as
the button is held. Left where it was, this branch was
unreachable for the whole of a quadrant drag, and Escape
cancelled nothing.
Found by driving the built binary with xdotool, which is the
only thing that could: a scripted step reaches
`#assign_matrix_task!` directly and never runs this method at
all, so no render scenario is capable of seeing it. HANDOFF
says that in general; this is the specific case.

<a id="escape-armed-archive"></a>
## `App#update_tree`: #538's armed archive, the Escape member that was missed

...and #538's armed archive, which is the sixth member and was
**missed when it was added**. The gesture landed with
`disarm_archive!` inside the `"escape"` entry, which is correct
and was unreachable: this guard is an explicit enumeration of
the states Escape may leave, and a state not named here cannot
dispatch the action that would leave it. So Escape did nothing
at all on an armed row.
Worth the paragraph because of how it stayed hidden. The
scenario written for it -- `archive-disarmed`, script
`archive,escape` -- dispatches `"escape"` straight into
`#build_actions` and **never runs this method**, so it passed
against the broken build and would pass against it forever.
That is precisely what the note at the top of this comment
says about `#assign_matrix_task!`, one member and one lane
apart, and it was read while this was being written.
This one is the most costly of the six to have missing: the
other five abandon a drag, a removal, an offer or a strip, and
this one is the only question standing in front of a step that
squashes a note's history.

<a id="tree-press-routing"></a>
## `App#update_tree`: why the press arms are `PressRoute.tree_press`'s (#510)

The three arms below used to be three hit tests written out
here; since #510 they are `PressRoute.tree_press`'s arms, for
the reason that module was built and the reason it had only
half of what it needed.
**The drawer's arm is the one that was missing, and it is why
this is a table now.** All three of these arms were pane-shaped
-- the body pane, the CONTEXT column, and `#handle_tree_mouse`,
which hit-tests the tree pane alone. The search strip is in
none of them: it sits below `#content_h`, where no pane
reaches. So a press in it reached no router at all in this
mode, and every gesture the drawer has was inert here (#510).
`Mode::Search` was never meant to be the only mode the strip is
live in. `Mode`'s own comment says a click into the tree or the
pane leaves the mode and leaves the strip up, and that "a click
back into a field takes the keys again" -- the half that was
never wired. `#update_tasks`, `#update_dictionary` and
`#update_find` each call `#handle_click` unconditionally and so
were always fine; this mode is the one that hit-tests instead,
which is exactly how it acquired a hole the others could not.

<a id="tree-wheel-body-pane"></a>
## `App#update_tree`: why the wheel asks for the body *pane* (#211, #235)

Over the body *pane*, which is narrower than the `mx >=
@body_pane_x` this used to ask (#211): that reached everything
to the right of the divider, so a wheel over the CONTEXT
column's backlink list scrolled the note underneath it.
Through `PressRoute` since #235, which is the same predicate
`#update_edit_body` now asks. These were two lines in two
files, and that is precisely why #211 fixed this one and left
the editor's copy reading an unbounded x-band until #217 found
it again.

<a id="ctrl-f-find"></a>
## `App#update_tree`: why Ctrl+F, and why Ctrl-K is not an alias (#150)

`F` rather than `K` because search is not the place to be
original: every other application the user has open binds
it here, and the cost of being wrong is that people
conclude burl has no search. "Or Cmd" needed nothing new --
`@accel_down` has meant "Ctrl on Linux, Cmd on darwin"
since it was written.
Ctrl-K is *not* kept as an alias, and that is a decision
rather than an oversight (#150 left it open). Two `elsif`
arms are free at runtime but not free in the keyboard
model, which is a document people read; and in an app whose
bodies are full of `[[wiki links]]`, `K` is the letter an
insert-link chord will want, which an alias for a verb that
already has a menu row would be squatting on. The
discoverable route #150 named as the condition for retiring
it -- the File menu's "Find" row -- landed with this change
(#151), so the condition is met rather than deferred.

<a id="ctrl-t-tasks"></a>
## `App#update_tree`: why Ctrl+T, and its discoverable route (#180)

`T` for tasks, and it was free: this app has no tabs for it
to mean what a browser means by it, and nothing else here
wanted the letter. The closing half of the binding lives in
`#update_tasks` (Ctrl+T again dismisses), which is the same
one-binding-written-twice `Ctrl+F` documents above.
The File menu's "Tasks" row is the discoverable route --
#150's own condition for a chord not being the only way to
learn a feature exists, met on the way in rather than
deferred this time.
