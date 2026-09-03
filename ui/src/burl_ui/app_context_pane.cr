require "raylib-cr"
require "raylib-widgets/context_memo"
require "raylib-widgets/body_memo"
require "raylib-widgets/button"
require "./app"
require "./footer"
require "./task_list"

module Burl
  module UI
    # The CONTEXT column: the third pane (docs/design/mockups.html rev 2,
    # frame 1), a fixed-width strip off the right edge of the window
    # carrying what is *around* the selected note rather than what is in
    # it -- its backlinks, its attachments, and the links it makes.
    #
    # One file holding the column's constants, its geometry, its
    # per-frame query and its drawing, on the pattern `app_footer.cr`
    # and `app_settings.cr` set: this is one surface nothing else owns,
    # and splitting it by *kind* across `app.cr`/`app_draw.cr` is what
    # made both of those expensive to read in the first place.
    #
    # What deliberately stays behind, and where:
    #   - `app.cr` keeps the ivars (`@context_pane_x`,
    #     `@context_pane_width`, `@backlinks`, `@drawn_backlinks`,
    #     `@attachments`, `@drawn_attachments`, `@attachment_store`) in
    #     `initialize` -- Crystal rejects indirect initialization, the
    #     same constraint every other reopened file works under -- keeps
    #     the per-frame recompute of the two geometry ivars in `#update`
    #     with the rest of the layout, and keeps the two list queries
    #     there too, immediately after `#sync_body_to_selection!` (its
    #     own comment there says why that position and not another).
    #   - `app_draw.cr` keeps the call to `#draw_context_pane`: `#draw`
    #     is the frame's composition, and where this column sits in the
    #     z-order relative to the body pane and the footer is that
    #     method's decision, not this one's.
    #   - `app_manifest.cr` keeps the `"context"` region and the drawn
    #     backlink and attachment rows, with every other region and
    #     every other piece of render-harness ground truth.
    #   - `app_attachments.cr` keeps everything about the ATTACHMENTS
    #     section except its position in the column -- see below.
    #
    # ## Two sections of text, and one that grew a whole feature
    #
    # BACKLINKS and LINKS OUT are what this file was written for: a
    # label and a list of strings, drawn by `#draw_context_section`.
    # Both are hit-tested now (D7, ticket #1) -- a row is a note and
    # clicking it goes there -- but they are still lists of strings as
    # far as the drawing is concerned, which is what has kept one
    # method serving four sections.
    #
    # ATTACHMENTS stopped being that in D5's last item and moved out to
    # `app_attachments.cr`, which now owns its query, its labels, its
    # own section drawer, its per-row bounds and the three verbs a click
    # on it can mean. `#draw_context_pane` below calls one method and
    # gets a y back; that is the entire remaining relationship, and it
    # is why this file is still about a column of text. The reasoning
    # for the split (and for the add/open/remove interaction shape,
    # which the mockup only partly specifies) is in that file's own
    # header rather than restated here.
    #
    # LINKS OUT was empty-but-drawn for two sessions, waiting for
    # something to write a `ref` row into `links`. D7 (ticket #1) is
    # that something, and it filled a section that already had a header,
    # a row grid, a count and an empty state -- exactly the way
    # ATTACHMENTS' did while it was still one of these two. It carries
    # one thing neither of the others does: rows for links that resolve
    # to *nothing*, dimmed and suffixed `(new)`, because a note's typo'd
    # `[[Stroage engine]]` is invisible everywhere else in the app.
    #
    # ## ASCII only, same constraint the footer already established
    #
    # `Burl::UI::Footer`'s own comment gives the reasoning at length:
    # `Fonts.load` calls `LoadFontEx` with a null codepoint list, which
    # rasterises raylib's default 95-glyph ASCII set and nothing else,
    # so the mockup's `↩` (backlink), `↪` (link out) and `⌄` (the column
    # header's collapse chevron) would each come out as the atlas's
    # fallback tofu box. The substitutions are stated one by one below.
    class App
      # Fixed, and off the right edge of the window -- no `Splitter`, no
      # second draggable divider (this is v1 of the column, and the plan
      # that scoped it is explicit that a resizable third pane is not
      # part of it).
      #
      # 170px is the mockup's own proportion carried over rather than
      # its literal pixels, which docs/design/mockups.html states are
      # illustrative: its column grid is 250 / 1fr / 210 inside a frame
      # about 1010px wide, so the context column is ~21% of the window,
      # which is 166px of burl's default 800 -- rounded to 170. What it
      # is *not* is 210: this app's rows, fonts and divider default
      # (`INITIAL_TREE_PANE_WIDTH = 380`) are all different numbers from
      # the mockup's, and copying one of its measurements literally into
      # a layout built from the others would be arithmetic about nothing.
      #
      # Being fixed is what makes a wider window widen the *body*, which
      # is the mockup's own `1fr` on the middle column: the two side
      # columns hold lists of short titles and gain nothing from more
      # room, and the editor gains everything.
      # One link that points at nothing: its stable id (nil when the
      # link is unbound) and its text half.
      #
      # A pair rather than the bare target string it was before ticket
      # #42, and the same pair `Notes#sync_links!` dedupes on -- after
      # `[[Text::id]]` two links that *read* the same can point at
      # different notes, and two that read differently (a stale text
      # half beside a fresh one) can point at the same. Position would
      # have been the other candidate key and is the wrong one: this
      # list is refreshed on the three events `#refresh_dangling_links!`
      # names, so an offset in it is stale for as long as the user is
      # typing, while a pair keeps naming the same link no matter what
      # moves around it.
      alias DanglingLink = {String?, String}

      # --- ticket #56: what the two link queries were computed from -----
      #
      # The CONTEXT column's two `links` queries used to run on every
      # frame by design, and the reasoning for that is still on
      # `#refresh_backlinks` below because it is still right about the
      # thing it was arguing against: a cache invalidated by hand from
      # every site that can write a note or a link is the "one call site
      # nobody remembered" bug this repo keeps finding. What changed is
      # that the cost got measured, and that there is a third option
      # neither "query every frame" nor "invalidate by hand": a key read
      # out of live state, which nothing has to remember to update.
      #
      # ## The number, and the variable ticket #56 does not name
      #
      # `Notes#links_out` is `SELECT n.*`, so what a frame pays is not
      # the indexed lookup -- it is materialising every linked note's
      # **whole row, body included**. The cost therefore scales with the
      # bytes of the notes pointed *at*, which is why "131 outbound
      # links" on its own does not predict it. Measured in the real
      # binary on a private Xvfb, timing the call itself over 1200 real
      # frames, both with 131 resolved links out of a 60 KB note:
      #
      #   linked notes ~1 KB each   0.74 ms/frame -> 0.0012 ms  (~4.5% of a core)
      #   linked notes ~20 KB each  3.48 ms/frame -> 0.0044 ms  (~21% of a core)
      #
      # The second is the ticket's own ~20 points, and 3.48 ms is a fifth
      # of a 60fps frame budget spent re-reading rows that had not
      # changed. End to end (`/proc/<pid>/stat`, 12 s, three interleaved
      # runs each) the 20 KB case goes 83.8% of a core -> 41.6% median in
      # the structural view; the 1 KB case is inside this machine's
      # run-to-run noise, which is worth knowing before anyone tries to
      # reproduce it on a small database.
      #
      # Three fields, and each one is here because dropping it makes the
      # column wrong rather than slow:
      #
      #   - `note_id` -- the selection moved, so it is a different
      #     question.
      #   - `data_version` -- **somebody else wrote to this file.**
      #     `PRAGMA data_version` moves when another *connection*
      #     commits and stays put for our own writes (see
      #     `Database#data_version`), which is exactly the `burl-mcp`
      #     case ADR-0015 exists for: an assistant adding a link while
      #     burl has the same `.burl` open. `App#detect_external_change!`
      #     already reads it once a frame and stores it here, *before*
      #     this column is refreshed, so naming it in the key costs
      #     nothing and closes the one hole a cache would otherwise have
      #     had. It is also the only field that catches an external write
      #     which changes `links` without changing any row this app is
      #     showing -- where `#reload_from_disk!` returns false and never
      #     touches the tree.
      #   - `tree_rows` -- **we wrote to this file.** Every local path
      #     that can change a title, a body or a link ends in
      #     `TreeView#replace_items` (`EditController#refresh`,
      #     `App#flush_body!`, `#reload_from_disk!`, the context menu and
      #     the link picker), because the tree is a snapshot of `notes`
      #     and a path that skipped it would leave the *tree itself*
      #     drawing stale rows. `#replace_items` rebuilds the projected
      #     row array, so its identity moving is that already-existing,
      #     already-load-bearing invariant read rather than a second one
      #     invented for this cache. Expanding or collapsing a row also
      #     rebuilds it and costs one wasted query, which is the right
      #     way round to be wrong.
      #
      # What is deliberately *not* here: a `total_changes()` scalar,
      # which would catch a local write with no tree behind it at all.
      # It is per-*connection*, and crystal-db pools connections -- a
      # counter read on one connection while another did the writing goes
      # backwards, and a key that goes backwards can compare equal to a
      # stale one, which is the only kind of wrong this whole design is
      # trying to avoid. `data_version` has the same pooling caveat and
      # survives it because a spurious *change* only costs a query
      # (`Database#data_version`'s own comment says so, and
      # `#reload_from_disk!` is built on exactly that asymmetry).
      struct ContextLinksKey
        getter note_id : Int64?
        getter data_version : Int64
        getter tree_rows : RaylibWidgets::Fingerprint(RaylibWidgets::TreeView::Row(Note))

        def initialize(@note_id : Int64?, @data_version : Int64,
                       @tree_rows : RaylibWidgets::Fingerprint(RaylibWidgets::TreeView::Row(Note)))
        end

        def ==(other : ContextLinksKey) : Bool
          @note_id == other.note_id &&
            @data_version == other.data_version &&
            @tree_rows == other.tree_rows
        end
      end

      # What `#links_out_rows` was computed from: the two lists it
      # merges, by identity.
      #
      # Not the database key above, even though `@links_out` is derived
      # from it: `@dangling_links` runs on the *other* clock (selection
      # change and body flush, see `#refresh_dangling_links!`), so a key
      # that named only the database would miss a flush that turned a
      # dangling link into a resolved one. Naming both arrays keeps this
      # memo honest about the actual inputs rather than about where they
      # came from -- and both are *assigned* rather than refilled at
      # every site that produces them, which is what makes an identity
      # test meaningful. `Fingerprint` carries each array's size for the
      # one place that is not true (`App#reset_to!` clears `@links_out`
      # in place).
      struct LinksOutRowsKey
        getter links_out : RaylibWidgets::Fingerprint(Note)
        getter dangling : RaylibWidgets::Fingerprint(DanglingLink)

        def initialize(@links_out : RaylibWidgets::Fingerprint(Note),
                       @dangling : RaylibWidgets::Fingerprint(DanglingLink))
        end

        def ==(other : LinksOutRowsKey) : Bool
          @links_out == other.links_out && @dangling == other.dangling
        end
      end

      # Declared here rather than in `app.cr`'s `initialize`, where the
      # file header says this column's other ivars live: a
      # declaration-with-default is accepted from any file reopening the
      # class (`@armed_attachment` in `app_attachments.cr` is the
      # standing precedent, and states the same reasoning), these need
      # no constructor argument, and keeping them beside the keys above
      # is what stops a key and its memo drifting apart in two files.
      #
      # Nothing resets them across a database swap, and that is not an
      # oversight: `#reset_to!` builds a new `TreeView` and re-baselines
      # `@db_data_version`, so every key taken against the new database
      # differs from every key taken against the old one. A memo holding
      # the previous file's answer cannot serve it.
      @backlinks_memo = RaylibWidgets::ContextMemo(Array(Note), ContextLinksKey).new
      @links_out_memo = RaylibWidgets::ContextMemo(Array(Note), ContextLinksKey).new
      @links_out_rows_memo = RaylibWidgets::ContextMemo(Array(String), LinksOutRowsKey).new

      # #293's TASKS counts, memoised on the *buffer* rather than on the
      # database, which is why it is a `BodyMemo` and its two neighbours
      # above are not.
      #
      # `ContextLinksKey` names `@db_data_version`, and that is right for
      # a question SQLite answers: a backlink appears when something is
      # committed. A task count is a fact about the text in front of the
      # reader, which is the editor's buffer and not the row -- type
      # `x ` in front of a line and the count is wrong until the
      # autosaver gets round to it, which is a lie the column would tell
      # for up to a second every time. `BodyMemo` keys on the buffer's
      # line objects by identity (see `body_memo.cr`), so the answer
      # moves on the keystroke and costs a pointer compare per line on
      # every frame that did not.
      #
      # `K` is `{note_id, format}`: the parse dispatches on the format
      # (`Tasks.of_body`), and the id is what the counted tasks are
      # addressed by. Nothing else is read.
      @task_counts_memo = RaylibWidgets::BodyMemo({Int32, Int32}, {Int64?, String?}).new

      # The TASKS count row as it was drawn, for `#write_manifest` --
      # `""` on every frame the section is absent. A string rather than
      # the pair it came from, on `@drawn_backlinks`' contract: what the
      # manifest reports is what went into the glyphs, truncation and
      # all.
      @drawn_task_counts = ""

      # #296's filter, as it stood on the frame that drew the button --
      # `"hidden"`, `"shown"`, or `""` on every frame with no button on
      # it. `@drawn_task_counts` above is the drawn *string*; this one
      # is deliberately a state word rather than the button's label,
      # because the label names the verb (`Show done` on a note that is
      # hiding them) and an expectation file reading `task_filter Show
      # done` to mean "hidden" would be backwards on every line it
      # appears.
      @drawn_task_filter = ""

      CONTEXT_PANE_W = 170

      # Chrome, so a fixed size rather than `@settings.font_size` -- the
      # same call the footer makes (`FOOTER_FONT_SIZE`), and here it is
      # load-bearing rather than stylistic: this column's width does not
      # change with the font, so text that grew with the document's font
      # would run out of column and be truncated to nothing at the sizes
      # the settings panel can already reach.
      CONTEXT_FONT_SIZE = 14
      # Section labels (`BACKLINKS (2)`), smaller and greyer than the
      # rows under them -- the mockup's own `.sect` treatment, which is
      # 11px against its 12px rows.
      CONTEXT_SECTION_FONT_SIZE = 12
      # Horizontal padding from the column's rule to its text, and from
      # its text to the window's right edge.
      CONTEXT_PAD = 6
      # Vertical air above a section label, so a section reads as
      # starting rather than as one more row of the list above it.
      CONTEXT_SECTION_GAP = 6

      CONTEXT_LINE    = Raylib::LIGHTGRAY
      CONTEXT_HEADER  = Raylib::BLACK
      CONTEXT_SECTION = Raylib::GRAY
      CONTEXT_TEXT    = Raylib::DARKGRAY

      # `CONTEXT ⌄` in the mockup, and the chevron is deliberately not
      # substituted here the way the footer substitutes `·` for ` - `.
      #
      # A substitution is right when the glyph carries meaning the ASCII
      # can carry too; `⌄` carries an *affordance* -- "this column
      # collapses" -- and nothing collapses it yet. The tree already
      # spells that pair `v `/`> ` (app_draw.cr's row markers), so when
      # a collapse gesture lands this header gains a `v` and this
      # comment loses a paragraph. Drawing one now would be the inert
      # control the plan for this batch tells the settings panel not to
      # ship: a widget that looks clickable and is not.
      CONTEXT_HEADER_LABEL = "CONTEXT"

      # `↩` in the mockup. A backlink points *at* the selected note, so
      # the arrow points back at the reader -- the same `->`/`<-`
      # spelling `Footer::ARROW` already uses for the drag status line.
      CONTEXT_BACKLINK_MARKER = "<- "
      # `↪`. The mirror of the above, for the day D7 makes it real.
      CONTEXT_LINK_OUT_MARKER = "-> "
      # `—` in the mockup's own empty-state frame. Spelled out rather
      # than reduced to a bare `-`, which at this size reads as a
      # rendering fault rather than as a statement.
      CONTEXT_EMPTY = "(none)"

      # --- geometry -----------------------------------------------------
      #
      # Instance variables recomputed in `#update`, not methods, unlike
      # the footer's `#content_h`/`#footer_y`: those are read before the
      # first `#update` ever runs (`#build_actions` anchors the system
      # menu against `footer_y`), while these are read only by `#draw`
      # and `#write_manifest`, both of which run after `#update` on
      # every frame. That puts them with `@body_pane_x`/
      # `@body_pane_width`, which they are computed alongside and must
      # agree with.

      # Where the column starts used to be computed here, as
      # `{@window_w - CONTEXT_PANE_W, 1}.max`, and read by both of
      # `App`'s two copies of the pane arithmetic. #211 moved the whole
      # row into Clay, so `@context_pane_x` is the CONTEXT column's Clay
      # bounding box now (`Burl::UI::Layout.pane_row`) and the clamp went
      # with it -- expressed there as the left group's fixed width, which
      # is the same sentence said from the other side.
      #
      # `CONTEXT_PANE_W` stays here, because this file is what that
      # number is about, and is handed to the layout as an argument
      # rather than restated inside it. One of it, in the file that owns
      # it.

      # --- vertical geometry: where each section starts ------------------
      #
      # Pure functions of the two list sizes, not a `y` threaded from one
      # section's drawing into the next's -- which is what this was until
      # ATTACHMENTS became clickable. The difference is the same one
      # `app_find.cr`'s geometry note spells out: a threaded y only exists
      # *during* a draw, and `#run_script` hit-tests before the first
      # frame has ever run, so a scripted `click:x:y` into this column had
      # nothing to resolve against. Now the drawing and the hit test read
      # the same three numbers, and neither can be stale because neither
      # is stored.
      #
      # Nothing about the drawn output moved: in any window tall enough
      # for the sections to fit -- which is every window the committed
      # goldens were recorded at -- these compute exactly the y's the
      # threading produced.

      # One link section's total height: its label, its rows (or the one
      # `(none)` row that stands in for them), and the air under it.
      # `{rows, 1}.max` because an empty section still costs one row.
      def context_section_height(rows : Int32) : Int32
        ROW_HEIGHT + {rows, 1}.max * ROW_HEIGHT + CONTEXT_SECTION_GAP
      end

      # Under the column header and its rule.
      def context_backlinks_top : Int32
        ROW_HEIGHT + CONTEXT_SECTION_GAP
      end

      # ATTACHMENTS' own top is `app_attachments.cr`'s
      # `#context_attachments_top`, with the section it owns; LINKS OUT
      # follows both.
      def context_links_out_top : Int32
        context_attachments_top + context_attachments_height
      end

      # --- #293: the TASKS counts ----------------------------------------
      #
      # ## Scope: the note, which is what puts it in `Mode::Tree`
      #
      # This column already has a section about tasks, and it is about a
      # different thing. #178's TODO section drives *the line the caret
      # is on* -- its priority, its due date, its tags -- so it is drawn
      # only while the body is being edited, and `todotxt-view.rules`
      # asserts its absence in `Mode::Tree` with the reason: a control
      # naming a task the reader cannot see it is pointing at is one
      # click from rewriting that task.
      #
      # A count is a fact about the whole note. It names no task, offers
      # no verb, and there is nothing here to click by mistake -- so the
      # argument that gates TODO on the mode does not reach it, and this
      # draws wherever the column does. That makes it the first section
      # in the column that is about the note's *contents* rather than
      # about what points at the note or what the note points at, and
      # the distinction is the whole of why the two sections are two.
      #
      # ## Counted by `Burl::Tasks`, never here
      #
      # `Tasks.of_body` is the one answer to "what is a task in this
      # file", and it reads both grammars: todo.txt lines, and (since
      # #273) GFM `- [ ]` items in a markdown note, with `Task#done`
      # dispatching to whichever. So a markdown checklist gets counts
      # from this section with no code of its own, and -- the part that
      # matters more -- a count that disagreed with #180's tasks panel
      # is not reachable, because both ask the same reader. Counting `x `
      # prefixes here would be a second definition of a task, and the
      # first thing it would get wrong is `x` as an ordinary first word.
      #
      # The format guard is not decoration: `.of_body` dispatches
      # markdown and parses **everything else as todo.txt**, so handing
      # it a `plain` note would answer with one task per prose line.

      # The selected note's `{open, done}` task counts.
      #
      # Off the editor's buffer rather than off `notes.body`, which is
      # what makes it true mid-edit -- see `@task_counts_memo` for why
      # that decides the memo shape too. `""` for the title because
      # nothing here reads one: `Task#note_title` exists for the
      # aggregate panel, which draws a header per note.
      def task_counts : {Int32, Int32}
        @task_counts_memo.get(@body_editor, {@body_note_id, @body_format}) do |lines|
          id = @body_note_id
          format = @body_format
          if id && format &&
             (format == Burl::Tasks::FORMAT || format == Burl::Tasks::MARKDOWN_FORMAT)
            tasks = Burl::Tasks.of_body(id, "", lines.join('\n'), format)
            {tasks.count { |task| !task.done }, tasks.count(&.done)}
          else
            {0, 0}
          end
        end
      end

      # A note with no tasks draws no section at all, rather than
      # `TASKS (0)` over `0 open - 0 done`.
      #
      # ATTACHMENTS draws its `(none)` because attaching a file is
      # something you might be about to do to any note, so "nothing
      # attached" is an answer worth having. A task count on a prose
      # note is not an answer, it is the same zero on every note in the
      # file -- and this column is short enough that a permanent empty
      # section costs the sections under it real pixels.
      def tasks_section_visible? : Bool
        open, done = task_counts
        open + done > 0
      end

      # Last in the column, under whichever of REFLOW / EXTENSION / TODO
      # is showing, and that ordering is load-bearing rather than
      # aesthetic.
      #
      # Those three share one slot and each computes it independently,
      # precisely because no two of them can be visible at once. This
      # section *can* be visible at the same time as any of them -- a
      # todo.txt note being edited has both a caret on a line and tasks
      # in the file -- so it is either above them or below them, and
      # above them would move a slot twenty-odd call sites in
      # `app_todo_context.cr` compute, on every frame where the note has
      # tasks, which is every frame the TODO section is drawn at all.
      # Below them, nothing that exists moves and this section is the
      # only thing that appears.
      #
      # It also keeps the property those three were placed for from the
      # other end: this one comes and goes with the note's *content*,
      # which changes far more often than the mode does, and a section
      # that resizes on a keystroke must have nothing under it.
      #
      # `CONTEXT_SECTION_GAP` because each of the three ends flush --
      # "no trailing gap: nothing follows it" is what their own comments
      # say, and something follows one of them now.
      def context_tasks_top : Int32
        slot = context_links_out_top + context_section_height(links_out_rows.size)
        if reflow_section_visible?
          slot + context_reflow_height + CONTEXT_SECTION_GAP
        elsif extension_section_visible?
          slot + context_extension_height + CONTEXT_SECTION_GAP
        elsif todo_section_visible?
          slot + context_todo_height + CONTEXT_SECTION_GAP
        else
          slot
        end
      end

      # Its heading, its count row, and -- when either of them is there
      # -- one *lens row* under them: #296's filter when the note has
      # something to hide, and #325's Matrix/List toggle when it is a
      # todo.txt note. No trailing gap: nothing follows it, and now
      # nothing can.
      #
      # **One row for both buttons, side by side**, which is #325's
      # finding rather than a preference: a second row fits on the
      # window but not in the column, and `#draw_tasks_section` refuses
      # to draw when its own height would not fit -- so the extra row
      # did not push a button off the bottom, it took this whole section
      # with it on every frame with the TODO section above it. See
      # `#matrix_view_x`.
      #
      # Both buttons are rows of *this* section rather than sections of
      # their own, which is the call #296 made and #325 repeated. The
      # reason is `#context_tasks_top`'s last paragraph: this section
      # comes and goes with the note's content, so a section under it
      # would move on a keystroke, while a row inside it moves with it.
      def context_tasks_height : Int32
        lens = tasks_filter_visible? || matrix_view_visible?
        ROW_HEIGHT * (lens ? 3 : 2)
      end

      # --- #296: show or hide the note's completed tasks -----------------
      #
      # ## A view filter, and nothing else
      #
      # Nothing here writes, deletes, or reorders a byte. A hidden task
      # is still in the buffer, still in the note, still exported, still
      # read by `burl-mcp`, and -- the part that makes hiding safe
      # rather than lossy -- **still counted by the row directly above
      # this button**. That count is what stops a hidden task from being
      # an invisible one: `3 open - 1 done` over `Show done` says
      # exactly what is off screen and how to get it back, on the same
      # two rows.
      #
      # It is therefore the first control in this column that changes
      # only what is drawn. BACKLINKS and LINKS OUT navigate,
      # ATTACHMENTS opens and removes, REFLOW and EXTENSION and TODO all
      # rewrite the buffer. This one is a lens.
      #
      # ## Session state, per note, and neither of the other two places
      #
      # `@hidden_completed_notes` is a set of note ids that lives as
      # long as the process. Not `settings.cr`, because a `hide_done`
      # key there would be one global answer to a question that is asked
      # per note -- the release checklist wants its forty finished items
      # out of the way and the three-item shopping list does not. And
      # not a column on `notes`, because that is a fact about a *view*
      # written into the *document*: the owner's standing rule is that
      # nothing may be kept about a line that is not materialisable from
      # the text itself, and "Paul had this collapsed on Tuesday" is the
      # clearest possible violation of it. A view preference that
      # survives a restart is a real feature with a real cost, and it is
      # a separate decision from this one.
      #
      # Defaulting to *showing* is the same rule from the other end: the
      # view says what the file says until somebody asks otherwise, and
      # a filter that starts on hides content nobody asked to hide.

      # `TASKS_FILTER_BTN_W` fits `Show done` and `Hide done` at
      # `CONTEXT_SECTION_FONT_SIZE` with room either side, measured
      # rather than guessed and then rounded up; the two labels are one
      # pixel apart, so a single fixed width keeps the rectangle still
      # while the word in it changes. Height matches REFLOW's and
      # EXTENSION's buttons, which is the same `ROW_HEIGHT - 6` band.
      TASKS_FILTER_BTN_W = 62
      TASKS_FILTER_BTN_H = ROW_HEIGHT - 6
      # The action name, spelled here and registered in
      # `#build_actions`. Deliberately not in the `tasks-*` family --
      # those belong to #180's panel in the *other* column, and a
      # `tasks-filter-next` already exists there filtering by tag. Two
      # different filters over two different surfaces sharing a prefix
      # is a name collision waiting for whoever greps for one and finds
      # the other.
      TASKS_FILTER_ACTION = "toggle-completed-tasks"

      @tasks_filter_button = RaylibWidgets::Button.new(
        "", TASKS_FILTER_ACTION,
        width: TASKS_FILTER_BTN_W, height: TASKS_FILTER_BTN_H)

      # The notes whose completed tasks are hidden right now. Empty at
      # startup and never written anywhere -- see the header above.
      @hidden_completed_notes = Set(Int64).new

      # Is the selected note hiding its completed tasks?
      #
      # Read by the two body producers (`#todotxt_lines`,
      # `#append_list`) and -- the part that is not optional -- by
      # `#structured_body_lines`' memo key. A filter the memo does not
      # name is a filter that takes effect on the next unrelated
      # keystroke, which is the exact bug `BodyMemo`'s own rule about
      # unnamed reads exists to make hard.
      def hide_completed_tasks? : Bool
        (id = @body_note_id) ? @hidden_completed_notes.includes?(id) : false
      end

      # Is there a filter button on this frame?
      #
      # Only when something would actually go away. A note with four
      # open tasks and none finished gets the heading and the counts and
      # no button, because a control whose whole effect is to remove
      # nothing is a control that appears broken -- and this column
      # cannot spare a row to say so.
      #
      # Drawn in `Mode::Tree` **and** in `EditBody`, unlike REFLOW /
      # EXTENSION / TODO, and the reason is not symmetry with #293's
      # counts beside it. It is `PressRoute`: a press in this column
      # while the body is being edited is a `LeaveAndClick`, which
      # leaves `EditBody` *first* and routes the click afterwards -- so
      # a button that existed in only one of the two modes would be
      # hit-tested at a geometry it was never drawn at, because leaving
      # `EditBody` takes the TODO section above it away and moves this
      # section up by five rows. `#in_tasks_filter_controls?` is the
      # other half of that answer and `app_body.cr`'s
      # `in_context_controls` is where it is asked. The cost is a button
      # that does nothing visible until `Escape`, which its own label
      # still reports honestly; the alternative is a click that lands on
      # a control the user was not pointing at.
      def tasks_filter_visible? : Bool
        return false unless tasks_section_visible?
        task_counts[1] > 0
      end

      # Lays the button out. Called from the draw *and* from the hit
      # test, so the rectangle a click resolves against and the
      # rectangle the glyphs went into are one computation -- the call
      # `#place_reflow_buttons!` makes, for the reason its own comment
      # gives about `#run_script` replaying clicks before any frame is
      # drawn.
      private def place_tasks_filter_button! : Nil
        pad = (ROW_HEIGHT - TASKS_FILTER_BTN_H) // 2
        @tasks_filter_button.place(@context_pane_x + CONTEXT_PAD,
          context_tasks_top + ROW_HEIGHT * 2 + pad)
      end

      # The band the button occupies, for `#update_edit_body`'s
      # click-away arm -- pure geometry, deliberately not a second
      # dispatch. See `#in_reflow_controls?`, which this mirrors.
      def in_tasks_filter_controls?(px : Int32, py : Int32) : Bool
        return false unless tasks_filter_visible?
        place_tasks_filter_button!
        @tasks_filter_button.hit?(px, py)
      end

      # A left-click on the filter button: true when it landed, false
      # for anything else so the caller carries on routing.
      #
      # Dispatched through `@actions` by name like every other button in
      # this column, and the `raise` is `#handle_reflow_click`'s: a
      # button naming an action the table does not have is a build error
      # waiting to be a silent no-op.
      #
      # Named `#handle_tasks_filter_click` and not `#handle_tasks_click`
      # because that one is taken -- by #180's panel, in the other
      # column, doing something else entirely.
      def handle_tasks_filter_click(px : Int32, py : Int32) : Bool
        return false unless in_tasks_filter_controls?(px, py)
        action = @tasks_filter_button.click(px, py)
        return false unless action
        unless act = @actions[action]?
          raise "burl: tasks filter button #{action.inspect} has no matching action"
        end
        act.call
        true
      end

      # Flip the selected note's filter. The verb behind
      # `TASKS_FILTER_ACTION`.
      #
      # Gated on the button being there, which is `#build_actions`' "no
      # back door" rule and not defensive padding: a named action must
      # not be able to do what the gesture behind it cannot. Here that
      # gate is cheap and the thing it refuses is small -- setting a
      # filter on a note with nothing to filter -- but the *shape* is
      # what matters, because the same table is what a scripted step
      # reaches.
      def toggle_completed_tasks! : Nil
        return unless tasks_filter_visible?
        return unless id = @body_note_id
        if @hidden_completed_notes.includes?(id)
          @hidden_completed_notes.delete(id)
        else
          @hidden_completed_notes << id
        end
      end

      # Everything the two link queries depend on, read out of live
      # state on the frame that asks. See `ContextLinksKey` for why each
      # field is in it.
      #
      # `@tree.visible_rows` rather than `@tree.items`: the first is the
      # array `TreeView` memoises and hands back by reference (ticket
      # #35), so asking for it is free and its identity means something;
      # the second builds a fresh array on every call, which would both
      # cost a per-frame allocation and make every key trivially unequal.
      private def context_links_key : ContextLinksKey
        ContextLinksKey.new(@body_note_id, @db_data_version,
          RaylibWidgets::Fingerprint.of(@tree.visible_rows))
      end

      # The backlinks of whatever note is selected, as of this frame.
      #
      # Called once per frame from `#update`, beside the footer's
      # `@db_file_size`/`@note_count`, and answered from a memo whose key
      # is `#context_links_key` -- so the *question* is still asked every
      # frame and the SQLite round trip happens only when something it
      # depends on moved (ticket #56).
      #
      # This used to be an unconditional query, and the argument for that
      # is worth keeping because it is still the argument against the
      # obvious alternative: a cache invalidated from every place that
      # can create, delete or move a note *and* from every place that
      # could ever write a link is precisely the "one call site nobody
      # remembered" shape of bug this codebase keeps finding by hand.
      # The key does not ask anyone to remember anything; it reads the
      # two facts that were already being maintained for other reasons.
      #
      # It is deliberately *not* loaded in `#sync_body_to_selection!`
      # beside the body editor, even though both follow the selection.
      # The editor's buffer is loaded there because it is *edit state*:
      # re-deriving it per frame would throw away what the user typed.
      # A backlink list is read-only derived data with nothing to lose,
      # so it belongs with the other per-frame reads, and hanging it off
      # the sync would make the sync a second thing (a data loader) on
      # top of the one thing its own comment says it is.
      def refresh_backlinks : Nil
        key = context_links_key
        @backlinks = @backlinks_memo.get(key) do
          if id = @body_note_id
            @notes.backlinks(id)
          else
            [] of Note
          end
        end
      end

      # The selected note's *resolved* outgoing links -- the same indexed
      # lookup `#refresh_backlinks` makes, under the same key, on the
      # other end of the same table.
      #
      # Asked every frame rather than on edit, unlike its dangling
      # counterpart below, and the asymmetry is real: this list changes
      # when a *different* note is created or renamed
      # (`Notes#resync_referrers!` resolves `[[Ideas]]` here the moment a
      # note called Ideas exists anywhere), which nothing about the
      # selected note's own editing would ever notice. The key is what
      # makes "every frame" cost one comparison instead of one query --
      # and it is this method the ticket #56 measurement was about,
      # because `Notes#links_out` is `SELECT n.*` and a note with 131
      # outbound links materialised 131 whole `Note` structs, bodies and
      # all, sixty times a second (`ContextLinksKey` has the numbers).
      #
      # Nothing here assumes one row per `(src, dst)`: the memo caches
      # whatever the query returns, so the `DISTINCT` these two queries
      # need once `links` becomes block-granular changes the value and
      # not the shape.
      def refresh_links_out : Nil
        key = context_links_key
        @links_out = @links_out_memo.get(key) do
          if id = @body_note_id
            @notes.links_out(id)
          else
            [] of Note
          end
        end
      end

      # The links whose text names no note. Recomputed on the events
      # that can change it -- the selection moving, a body flush, and
      # the ADR-0015/#240 reload path (`#reload_from_disk!`, which calls
      # `#reload_body_from_tree!` directly rather than through a
      # selection change) -- rather than per frame, because unlike the
      # query above this one has to *scan the body text*, and doing that
      # sixty times a second would allocate a character array per line
      # per frame for an answer that changes when the user pauses
      # typing.
      #
      # That gives a dangling link the same latency the resolved kind
      # already has: `[[Nope]]` shows up in the column when the 1.5s
      # body autosave lands, which is exactly when `Notes#sync_links!`
      # would have made it a row if it resolved. Two lists, one clock.
      # `#resolve_ref`, not `#resolve_title` (ticket #42): a bound link
      # resolves by its id and has no title fall-back, so asking by
      # title would call a perfectly good link dangling the moment its
      # target was renamed -- the identical link that `Notes#links_out`
      # resolves correctly on the row above. It would also miss the
      # opposite case, a link whose id names a note this database does
      # not have (deleted, or written on a device that has not synced),
      # which reads as linked and goes nowhere.
      #
      # Carries `{id, target}` rather than the target alone: after
      # `[[Text::id]]` two rows that read the same can be two different
      # notes, and a row has to know which one it is to be told apart
      # from the other.
      #
      # Deduped before the query, so a note mentioning `[[Ideas]]` eight
      # times asks once -- `WikiLinks.distinct`'s job since ticket #58,
      # and one link once means once *per note named*, so two spellings
      # of one bound link are one row here instead of two saying the
      # same thing about the same note. That rule was written out twice,
      # here and in `Notes#sync_links!`; it is argued in `WikiLinks` now.
      #
      # Assigned rather than cleared-and-refilled, and that is
      # load-bearing rather than style: this array is part of
      # `@body_structured_memo`'s key (app_body.cr), which compares keys
      # with `==` -- mutating the very array the memo is holding would
      # make every comparison trivially true and leave a link's colour
      # one flush behind for as long as the note stayed selected.
      def refresh_dangling_links! : Nil
        unless @body_note_id
          @dangling_links = [] of DanglingLink
          return
        end
        found = [] of DanglingLink
        Burl::WikiLinks.distinct(body_text).each do |ref|
          found << {ref.id, ref.target} unless @notes.resolve_ref(ref)
        end
        @dangling_links = found
      end

      # --- ticket #42: saying what just got linked ----------------------
      #
      # Creating or renaming a note runs `Notes#resync_referrers!`, which
      # binds an id into every note that was already writing
      # `[[that title]]` and turns each of them into a real link. That is
      # the *most* useful thing burl does on its own and it happened
      # entirely silently: the notes that changed are other notes, and
      # the user is looking at this one.
      #
      # The footer's file zone is where it goes -- its own comment calls
      # that "the transient status line for things happening *to* the
      # database", which is exactly what this is, and `Footer.drag_status`
      # is the standing precedent for borrowing it.
      #
      # ## Counting them without a new backend return value
      #
      # `#resync_referrers!` returns nothing, and giving it a count is a
      # backend change this ticket does not need: the number of notes it
      # just linked *is* the number of backlinks the note now has.
      # Before a create there were none (nothing can link to a note that
      # does not exist -- a link to its title resolved to nothing, which
      # is the whole reason this event happens at all), and for a rename
      # the difference across the call is the same number. One indexed
      # query, on the same `links_dst_id_kind_idx` this column already
      # reads every frame.
      #
      # ## Why there is no "see what linked" panel behind it
      #
      # The ticket floats a clickable message focusing the new note's
      # backlinks. It would be redundant: both paths leave that note
      # *selected* (`EditController#create_*` calls `select_item`;
      # rename never moves the selection), so BACKLINKS in this very
      # column is already listing precisely the notes the message is
      # counting, one row each, clickable, on the same frame. The
      # cheapest honest version of "see what linked" turned out to be
      # already on screen.

      # How many notes point at the selected one right now -- the
      # "before" half of the rename measurement.
      def selected_backlink_count : Int32
        id = @tree.selected_row.try(&.item.id)
        id ? @notes.backlinks(id).size : 0
      end

      # Say so in the footer, if anything was linked.
      def announce_new_links!(note : Note?, before : Int32 = 0) : Nil
        return unless note
        gained = @notes.backlinks(note.id).size - before
        return if gained <= 0
        @link_status = Footer.linked_notes(gained, note.title)
        @link_status_frame = @frame
      end

      # --- drawing ------------------------------------------------------

      # The CONTEXT column: a rule, a header, and three sections.
      #
      # Drawn in every mode and whether or not a note is selected --
      # chrome, like the footer, and for the same reason: a column that
      # vanished when the selection moved to nothing would read as the
      # window losing a pane. With no note selected it degrades the way
      # the body pane does (`App#draw_body_pane` returns early on the
      # same `@body_note_id`), except that the header stays: the mockup's
      # own empty-state frame draws exactly that, a CONTEXT header over a
      # single `—`.
      #
      # `app_manifest.cr`'s "context" region is declared unconditionally
      # to match, and the two have to move together -- the render
      # harness fails any frame with ink outside a declared region.
      private def draw_context_pane : Nil
        @drawn_backlinks.clear
        @drawn_links_out.clear
        @drawn_attachments.clear
        # Cleared here rather than in `#draw_tasks_section`, which the
        # early return below can skip entirely: a manifest still holding
        # last frame's counts for a frame with no note selected is
        # exactly the disagreement this recording exists to prevent.
        @drawn_task_counts = ""
        @drawn_task_filter = ""
        x = @context_pane_x
        # The column's own edge, drawn like the tree/body divider and
        # stopping where that one does: the footer is one bar across the
        # whole width, and a rule running through it would cut it in two.
        Raylib.draw_line(x, 0, x, content_h, CONTEXT_LINE)

        draw_context_header(x)
        unless @body_note_id
          draw_context_row(x, context_backlinks_top, CONTEXT_EMPTY, CONTEXT_SECTION)
          return
        end

        # The two sections with a real query behind them first, and the
        # one that still has nothing to ask last. The mockup puts
        # attachments above backlinks; the order between those two is
        # arbitrary now that both are real (it was not when this column
        # was built, and the reason it was backlinks-first then no
        # longer applies), and reordering them would move rows in every
        # committed golden to settle a question the mockup itself is
        # only illustrative about. What is *not* arbitrary is LINKS OUT
        # staying at the bottom: an empty section is worth drawing, and
        # not worth putting above two full ones.
        draw_context_section(x, context_backlinks_top, "BACKLINKS",
          @backlinks.map(&.title), CONTEXT_BACKLINK_MARKER, record: @drawn_backlinks)
        # The one section that is no longer a list of strings -- it has
        # a hit-testable row grid, an armed state and a trailing
        # affordance now, so it draws itself (`app_attachments.cr`)
        # rather than being handed to the primitive below.
        draw_attachments_section(x)
        # D7, real since ticket #1. Resolved links first, then the ones
        # whose text names nothing -- drawn, not hidden, and dimmed to
        # say so (see `#links_out_rows`).
        draw_context_section(x, context_links_out_top, "LINKS OUT",
          links_out_rows, CONTEXT_LINK_OUT_MARKER,
          record: @drawn_links_out, dimmed_from: @links_out.size)
        # #158's REFLOW controls (`app_reflow.cr`), last in the column
        # and only for a markdown note being edited. Last is what lets it
        # come and go with the mode without moving a single row above it;
        # its own file for the reason the two above are in theirs.
        draw_reflow_section(x) if reflow_section_visible?
        # #160's EXTENSION control (`app_code.cr`), in the same slot and
        # never at the same time -- one wants a markdown note, the other
        # a code note. Unlike REFLOW it is *not* gated on the mode:
        # setting a file's extension is not an editing act, so this
        # section behaves like the three above it and appears whenever
        # the selected note is code. Its own file, for the reason the
        # others are in theirs.
        draw_extension_section(x) if extension_section_visible?
        # #178's TODO section (`app_todo_context.cr`), in that same slot
        # and never at the same time as either: the three are decided by
        # `@body_format`, which has one value. It is the first *per-line*
        # section in this column -- the other two are about the note --
        # and its own file says at length why that makes it mode-gated
        # like REFLOW rather than selection-gated like EXTENSION.
        draw_todo_section(x) if todo_section_visible?
        # #293's TASKS counts, under whichever of those three is
        # showing and drawn in `Mode::Tree` as well -- the one section
        # here that is about what is *in* the note. Its own gate is
        # inside it, unlike the three above, because the predicate reads
        # a memo this call is the only reader of.
        draw_tasks_section(x)
      end

      # The TASKS section: `TASKS (7)` over `3 open - 4 done`, and
      # nothing else. No rows, no hit test, no verbs.
      #
      # Counts only, deliberately. #180's panel (Ctrl/Cmd+T) is where
      # tasks are *listed*, and it draws a task the same way the body
      # pane does through one shared method; a second list here would be
      # a second answer to the same question, in 158 pixels of column,
      # with no room for the tags that make a task legible.
      #
      # Both rows or neither (`context_tasks_height`, not `ROW_HEIGHT`,
      # in the fit test). A heading alone would be a section that says
      # only that the note has tasks -- which is the one thing the
      # column can already be read for -- and every other section here
      # guards its label and its rows separately because each of its
      # rows carries its own fact.
      private def draw_tasks_section(x : Int32) : Nil
        return unless tasks_section_visible?
        top = context_tasks_top
        return if top + context_tasks_height > content_h

        open, done = task_counts
        draw_context_row(x, top, TaskList.context_header(open + done),
          CONTEXT_SECTION, CONTEXT_SECTION_FONT_SIZE)
        @drawn_task_counts = draw_context_row(x, top + ROW_HEIGHT,
          TaskList.context_counts(open, done), CONTEXT_TEXT)
        draw_tasks_filter_button if tasks_filter_visible?
        draw_matrix_view_button if matrix_view_visible?
      end

      # #296's one button, under the counts.
      #
      # A filled rectangle and a centred label, exactly as
      # `#draw_reflow_row` and `#draw_extension_row` draw theirs, and
      # reusing their colours rather than minting a third pair: this is
      # the same kind of thing they are -- a small chrome control in the
      # CONTEXT column -- and a button here in its own grey would say it
      # was a different kind of thing. `REFLOW_BUTTON_BG` is named for
      # the section that first needed it and not for the section that
      # owns it, which is a naming debt worth less than a fourth
      # `LIGHTGRAY` constant.
      #
      # Never `draw_rectangle_lines`: HANDOFF.md records that primitive
      # rasterising ~122 pixels differently between hardware GL and
      # llvmpipe, which would make this golden meaningful only on the
      # renderer it was recorded with.
      #
      # The label is drawn from `TaskList.filter_label`, not from
      # `Button#label` -- the widget's label is immutable by design and
      # this one changes with the state, which is the case its own file
      # calls out ("an empty `label` simply means the owner is drawing
      # something other than text into the bounds").
      private def draw_tasks_filter_button : Nil
        place_tasks_filter_button!
        b = @tasks_filter_button.bounds
        return if b.y + b.h > content_h
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, REFLOW_BUTTON_BG)
        label = TaskList.filter_label(hide_completed_tasks?)
        label_w = measure_text(label, CONTEXT_SECTION_FONT_SIZE)
        draw_text(label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - CONTEXT_SECTION_FONT_SIZE) // 2,
          CONTEXT_SECTION_FONT_SIZE, REFLOW_BUTTON_TEXT)
        @drawn_task_filter = hide_completed_tasks? ? "hidden" : "shown"
      end

      # The LINKS OUT rows, in the order they are drawn and hit-tested:
      # every resolved link, then every dangling one.
      #
      # A dangling link is shown rather than dropped, because dropping
      # it makes a typo indistinguishable from a working link -- the
      # note says `[[Stroage engine]]`, the column would say nothing at
      # all, and the only symptom would be a backlink that never
      # appeared somewhere else. The `(new)` suffix is the mockup's own
      # vocabulary for a target that does not exist yet, and it is what
      # makes the dimmed row a statement rather than a rendering
      # accident.
      #
      # One array rather than two sections, because they are one
      # question -- "what does this note point at" -- and the count in
      # the section heading should answer it once.
      # The dangling half is filtered against the resolved half here,
      # every frame, rather than trusted as computed: the two lists are
      # refreshed on different clocks (per frame vs. per body flush), so
      # a `[[Ideas]]` that was dangling when the body was last flushed
      # and resolves now -- because a note called Ideas was created in
      # the meantime, in this app, by this user -- would otherwise be
      # drawn twice, once as a link and once as a ghost of itself.
      # The filter is narrowed to *unbound* links since ticket #42, and
      # the narrowing is the point rather than an optimisation: a bound
      # link resolves by id, and a note created since carries a fresh
      # stable id, so a bound dangling link cannot start resolving
      # because something was created with its text. Filtering it on its
      # text would hide a real dangling link whose stale words happen to
      # match a working link's title -- which is exactly the pair
      # `[[Ideas]]` beside `[[Ideas::<dead id>]]`.
      # Memoised on the two lists it merges (ticket #56, `LinksOutRowsKey`
      # above). The filter is O(dangling x resolved) case-insensitive
      # comparisons and the merge allocates two arrays, and this is asked
      # more than once a frame -- `#draw_context_pane` draws from it and
      # `#links_out_row_at` hit-tests against it (1.8 calls per frame,
      # counted). It is the smaller half by a long way: measured beside
      # the query on the same 1200 frames, 0.035 ms/frame against the
      # query's 0.74. Memoised anyway, because it is the same key
      # discipline and because the filter is O(dangling x resolved) --
      # the half that grows fastest as a note gains links.
      def links_out_rows : Array(String)
        key = LinksOutRowsKey.new(RaylibWidgets::Fingerprint.of(@links_out),
          RaylibWidgets::Fingerprint.of(@dangling_links))
        @links_out_rows_memo.get(key) do
          dangling = @dangling_links.reject do |(id, target)|
            id.nil? && @links_out.any? { |note| note.title.compare(target, case_insensitive: true) == 0 }
          end
          # The text half, which is all a dangling link has: its id names
          # nothing here by definition, and `Ref#display` has never
          # included it.
          @links_out.map(&.title) + dangling.map { |(_, target)| "#{target} (new)" }
        end
      end

      # The column header and the rule under it (the mockup's `.hdr`,
      # which is one 22px band with a bottom border -- the same 22px
      # `ROW_HEIGHT` this app already uses, which is the one measurement
      # of the mockup's that needed no scaling at all).
      private def draw_context_header(x : Int32) : Nil
        draw_context_row(x, 0, CONTEXT_HEADER_LABEL, CONTEXT_HEADER)
        # A rectangle rather than `draw_line`, for the reason spelled
        # out at `app_footer.cr`'s matching rule (#324).
        Raylib.draw_rectangle(x, ROW_HEIGHT, @window_w - x, 1, CONTEXT_LINE)
      end

      # One section: its label, then a row per title, then an explicit
      # `(none)` when there are none. Starts at the `y` its caller
      # computed from `#context_section_height` -- it no longer hands the
      # next section a y, because a number that only exists while a draw
      # is in progress is a number the hit test cannot read (see the
      # geometry note above).
      #
      # `titles` rather than the notes themselves so that a section with
      # no backing API can be drawn by this same method instead of by a
      # second, emptier one -- when ATTACHMENTS gained a real query it
      # handed this a non-empty array and nothing else here changed, and
      # D7's LINKS OUT is the same change again. (ATTACHMENTS has since
      # outgrown this method entirely; see the file header.)
      #
      # `record` is the array a section's drawn rows are appended to, or
      # nil for a section nothing asserts: the drawn strings, after
      # truncation, on the same "the manifest cannot disagree with the
      # pixels" contract `@drawn_rows` and the footer's three zones
      # already keep. A destination array rather than the `Bool` this
      # started as, kept that way after ATTACHMENTS moved out: a flag
      # would need a second parameter (or a `case` on the label) naming
      # which recorder it meant the moment a second section wanted one,
      # and D7 gives LINKS OUT exactly that.
      # `dimmed_from` is the index at which rows stop being real notes:
      # LINKS OUT draws its dangling links after its resolved ones and
      # greys them, and passing an index rather than a second array (or
      # a colour per row) keeps this method's contract "a list of
      # strings" -- the property that has let it serve four sections
      # without becoming a switch on which one it is drawing.
      private def draw_context_section(x : Int32, y : Int32, label : String,
                                       titles : Array(String), marker : String,
                                       record : Array(String)? = nil,
                                       dimmed_from : Int32? = nil) : Nil
        # Out of column: a section whose label would land on the footer
        # is not drawn at all, rather than drawn half over it. Paired
        # with the same test inside the row loop below -- between them
        # nothing this method draws can cross `content_h`, which is what
        # a column with no scrollbar owes the surface underneath it.
        return if y + ROW_HEIGHT > content_h

        # A count only where there is something to count. The mockup
        # writes `Backlinks (3)`; `(0)` beside a `(none)` row would be
        # the same fact twice.
        heading = titles.empty? ? label : "#{label} (#{titles.size})"
        draw_context_row(x, y, heading, CONTEXT_SECTION, CONTEXT_SECTION_FONT_SIZE)
        y += ROW_HEIGHT

        if titles.empty?
          draw_context_row(x, y, CONTEXT_EMPTY, CONTEXT_SECTION) if y + ROW_HEIGHT <= content_h
          return
        end

        titles.each_with_index do |title, index|
          # No scrollbar in this column yet: a note with more backlinks
          # than the window is tall simply stops at the footer's top
          # edge rather than drawing over it (which the render harness's
          # "no ink outside the declared regions" rule would catch, but
          # only after it had already looked wrong). `Scrollbar` is
          # already the widget for this if a real database makes it
          # worth wiring.
          break if y + ROW_HEIGHT > content_h
          dimmed = dimmed_from && index >= dimmed_from
          drawn = draw_context_row(x, y, "#{marker}#{title}",
            dimmed ? CONTEXT_SECTION : CONTEXT_TEXT)
          record << drawn if record
          y += ROW_HEIGHT
        end
      end

      # --- hit tests ----------------------------------------------------
      #
      # Both link sections became navigable with D7 (ticket #1) --
      # BACKLINKS had been drawn-but-inert since the column landed, and
      # making one clickable while leaving the other a label would be a
      # distinction nothing on screen explains.
      #
      # Computed from the same pure geometry the drawing uses
      # (`#context_backlinks_top`, `#context_links_out_top`,
      # `ROW_HEIGHT`) rather than from recorded rectangles, which is the
      # call `app_attachments.cr` made differently and for a reason that
      # does not apply here: an attachment row has a trailing affordance
      # and an armed state, so *what* it drew matters to the hit test. A
      # link row is a whole row of text, and the row grid is a function
      # of two list sizes both of these methods can read directly.

      # Which BACKLINKS row is under the pointer, or nil.
      def backlink_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_backlinks_top, @backlinks.size, px, py)
      end

      # Which LINKS OUT row is under the pointer, or nil. Indexes
      # `#links_out_rows`, so an index at or past `@links_out.size` is a
      # dangling link.
      def links_out_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_links_out_top, links_out_rows.size, px, py)
      end

      private def context_list_row_at(top : Int32, count : Int32,
                                      px : Int32, py : Int32) : Int32?
        return nil if count.zero?
        # `@panes.context.contains_x?`, not `@context_pane_x` directly
        # (#217). The y band below is per-row arithmetic against `top`
        # and `count`, which a single `Rect#contains_y?` cannot express.
        return nil unless @panes.context.contains_x?(px)
        # Past the section label, which is a row of the grid and not a
        # row of the list.
        first = top + ROW_HEIGHT
        index = (py - first) // ROW_HEIGHT
        return nil if index < 0 || index >= count
        # Rows the draw loop stopped short of are not there to click:
        # the same `content_h` bound it breaks on, asked from the other
        # side so the hit test cannot resolve a row that was never
        # painted.
        return nil if first + (index + 1) * ROW_HEIGHT > content_h
        index
      end

      # One row of the column, truncated to fit. Returns what was
      # actually drawn.
      #
      # The truncation is `Footer.truncate`, the footer's own pure
      # helper, handed this column's `#measure_text` -- not a copy of
      # it. It takes a measuring block precisely because the UI font is
      # proportional, which is the same reason `App#measure_text` exists
      # at all, and a second implementation here would be a second place
      # for a width to drift from the glyphs that get drawn.
      private def draw_context_row(x : Int32, y : Int32, text : String,
                                   color : Raylib::Color,
                                   size : Int32 = CONTEXT_FONT_SIZE) : String
        max_w = @window_w - CONTEXT_PAD - (x + CONTEXT_PAD)
        drawn = Footer.truncate(text, max_w) { |s| measure_text(s, size) }
        draw_text(drawn, x + CONTEXT_PAD, y + (ROW_HEIGHT - size) // 2, size, color)
        drawn
      end
    end
  end
end
