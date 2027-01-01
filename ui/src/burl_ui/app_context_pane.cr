require "raylib-cr"
require "raylib-widgets/context_memo"
require "raylib-widgets/body_memo"
require "raylib-widgets/button"
require "./app"
require "./context_section"
require "./footer"
require "./regions"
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
    # to *nothing*, dimmed and suffixed `(new)` -- or `(note missing)`
    # for a bound link whose note is gone (O3) -- because a note's typo'd
    # `[[Stroage engine]]` is invisible everywhere else in the app.
    #
    # ## ASCII only, same constraint the footer already established
    #
    # `Burl::UI::Footer`'s own comment gives the reasoning at length:
    # the atlas bakes only `Fonts::CODEPOINTS`, and the mockup's `↩`
    # (backlink), `↪` (link out) and `⌄` (the column header's collapse
    # chevron) are not in it, so each would draw as `?`. The
    # substitutions are stated one by one below.
    @[Part("window")]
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
      #
      # **And whether it is an embed** (#586, folded into plan 188). An
      # embed's id names a LINE; a link's names a NOTE. So `![[X::<note
      # id>]]` -- an embed whose id names a note, storable from before #575
      # -- is dangling (no block carries that id) while `[[X::<note id>]]`
      # beside it is live, and the two carry the same pair. Keyed on the
      # pair alone, the embed's entry made every such link draw dangling
      # although its note exists. One list with a flag rather than two
      # lists: it is one memo key (`StructuredKey`) and one fingerprint,
      # and every reader already walks it once.
      alias DanglingLink = {String?, String, Bool}

      # One embed, `![[Title::<line id>]]` (plan note 188, slice 1), as
      # LINKS OUT lists it: the line it names, the title as written, and
      # the note holding that line -- nil when the line is gone, which
      # the column says as `(line missing)` rather than `(new)`, because
      # nothing about the note is new (frame T4).
      #
      # For the column only. `Notes#sync_links!` still makes no `ref` row
      # for an embed, and backlinks and `DISTINCT` are slice 2's; the
      # frames draw this list, so slice 1 takes its UI half.
      record EmbedLink, line_id : String, target : String, source : Note?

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
      #
      # `embeds` is the third input since plan note 188: a missing line's
      # `(line missing)` row comes from it, on the dangling list's clock.
      struct LinksOutRowsKey
        getter links_out : RaylibWidgets::Fingerprint(Note)
        getter dangling : RaylibWidgets::Fingerprint(DanglingLink)
        getter embeds : RaylibWidgets::Fingerprint(EmbedLink)

        def initialize(@links_out : RaylibWidgets::Fingerprint(Note),
                       @dangling : RaylibWidgets::Fingerprint(DanglingLink),
                       @embeds : RaylibWidgets::Fingerprint(EmbedLink))
        end

        def ==(other : LinksOutRowsKey) : Bool
          @links_out == other.links_out && @dangling == other.dangling && @embeds == other.embeds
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
      @links_out_rows_memo = RaylibWidgets::ContextMemo(Array({String, String}), LinksOutRowsKey).new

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

      private def context_line_color : Raylib::Color
        Chrome.rule
      end

      private def context_header_color : Raylib::Color
        Chrome.ink
      end

      private def context_section_color : Raylib::Color
        Chrome.hint
      end

      private def context_text_color : Raylib::Color
        Chrome.text
      end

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
      # `CONTEXT_PANE_W` used to stay here, because this file is what
      # that number is about. #451 made the column resizable and the
      # number stopped being a constant: the width is
      # `Settings#context_pane_width` now, defaulting to 220, and the
      # frame's own value comes from `App#effective_context_pane_w`,
      # which puts the stored width through
      # `Layout.context_pane_width`'s window clamp. The bounds moved to
      # `settings.cr` with it, for the reason `MIN_WINDOW_WIDTH` lives
      # there: they are what a hand-edited file is clamped against.
      #
      # `Settings::MIN_CONTEXT_PANE_W` is 170 -- this file's old
      # constant, kept as the floor rather than retired, because every
      # committed golden and #441's lens row were fitted to the 158px it
      # leaves inside.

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

      # `#context_section_height(rows)` used to live here: a section's
      # label, its rows (or the one `(none)` row standing in for them),
      # **and the air under it**. #493 removed it, and the reason is that
      # last clause.
      #
      # It made a section's height include the gap that follows it, while
      # `#context_reflow_height`, `#context_extension_height`,
      # `#context_todo_height` and `#context_tasks_height` all excluded
      # it and said so ("no trailing gap: nothing follows it"). Two
      # conventions in one column, and `#context_tasks_top` had to add a
      # `CONTEXT_SECTION_GAP` back by hand for exactly the sections that
      # used the second one. `ContextSection#height` is now the single
      # answer and it never includes the gap; every `*_top` below adds
      # one explicitly, which is the same chain written once instead of
      # twice with a correction between them.

      # --- #493: the sections themselves ---------------------------------
      #
      # `ContextSection` (`context_section.cr`) is the shape; these are
      # the seven of them this column has, and this is the only place
      # that knows which. Note 81 §13's "the refactor's first cut" is
      # exactly this: four files each knowing how tall a section is,
      # replaced by one list and a chain over it.
      #
      # **One struct per accessor, not one array per query.** Every
      # `#context_*_top` below reads the section above it, and those are
      # called many times a frame by drawing and hit tests alike -- so
      # building the whole list to answer "where does ATTACHMENTS start"
      # would turn a cheap chain into a quadratic one. `#context_sections`
      # builds the array once, for the two callers that genuinely want
      # all of them: the draw and the region emission.
      #
      # They stay pure functions of retained state rather than an ivar
      # computed in `#update`, which is the call this file's geometry
      # note argues at length: `#run_script` replays `click:x:y` before
      # the first frame exists, so a rectangle a draw wrote down is a
      # rectangle a scripted click has nothing to resolve against.

      # The bound a given CONTEXT list is drawn at, or nil for all of it.
      #
      # #493 shipped this as a constant 5 while note 81 §3 said only that
      # every CONTEXT list *is* bounded and never what the bound was.
      # #494 makes it the setting §14 Q5 asks for: **one value, two ways
      # in** -- the section header's right-click and a row in the settings
      # panel -- keyed by region id rather than by position, for #492's
      # reason.
      #
      # The default is still 5 and still stated in one place; that place
      # is `Settings::DEFAULT_CONTEXT_SECTION_ROWS` now. `nil` is `all`,
      # which `ContextSection` already reads as "not a bounded list" --
      # so choosing `all` for a list makes it behave exactly like REFLOW:
      # no count, no overflow row, every row drawn.
      def context_row_bound(id : String) : Int32?
        @settings.context_section_rows_for(id)
      end

      # Which sections the reader has closed, and which have had their
      # overflow row clicked. Region ids, so they survive a section
      # changing length, a note changing, and everything except the
      # process ending.
      #
      # **Session-only, and that is a decision rather than a default.**
      # `#hide_completed_tasks?` argues the same question for #296's
      # filter a few hundred lines down, and two of its three answers
      # apply here unchanged: not `settings.cr`, and *certainly* not a
      # column on `notes`, because a collapse is a fact about a view and
      # writing it into the document is the clearest violation of the
      # owner's standing rule there is. Where this differs from #296 is
      # the middle answer -- a collapse is per *section*, not per note,
      # so "I never use LINKS OUT" is a stable preference about the
      # column and a `Settings` key would be defensible. #494 is already
      # keying a per-section setting by these same ids, so promoting
      # this is one field beside it if Paul wants persistence. Raised,
      # not assumed.
      @collapsed_sections = Set(String).new
      @expanded_sections = Set(String).new

      # Every section this frame has, in drawing order.
      #
      # The REFLOW / EXTENSION / TODO slot contributes at most one, which
      # is not a rule imposed here: the three are decided by
      # `@body_format`, which has one value. Written as an `if/elsif`
      # rather than three appends precisely so that reading this method
      # tells you they are exclusive.
      def context_sections : Array(ContextSection)
        list = [] of ContextSection
        # #497 first, and `app_searches.cr` argues the position: every
        # other section here is about the selected note, this one is
        # about the session, and it is the one whose purpose is to be
        # found again after you have gone somewhere else.
        list << searches_section if searches_section_visible?
        list << filters_section if filters_section_visible?
        list << guidance_context_section
        list << backlinks_section
        list << attachments_section
        list << links_out_section
        list << annotations_section if annotations_section_visible?
        list << citations_section if citations_section_visible?
        if reflow_section_visible?
          list << reflow_section
        elsif extension_section_visible?
          list << extension_section
        elsif todo_section_visible?
          list << todo_section
        end
        list << tasks_section if tasks_section_visible?
        # Plan 430, VERBLINKS: CALLS and USED BY at the end of the column
        # (Paul, 2026-10-15: "it goes at the end"), or a fence's own CALLS
        # while the caret is in it (app_verb_links.cr).
        if calls_sections_visible?
          list << calls_section << used_by_section
        elsif fence_calls_visible?
          list << fence_calls_section
        end
        list
      end

      # One section, with this frame's collapse and expansion state read
      # off the two sets above. Every builder below goes through it, so
      # that "where does collapse state come from" has one answer.
      private def context_section(id : String, label : String, total : Int32,
                                  bound : Int32? = nil, trailing_rows : Int32 = 0,
                                  count : Int32? = nil) : ContextSection
        ContextSection.new(id, label, total, bound,
          @collapsed_sections.includes?(id), @expanded_sections.includes?(id),
          trailing_rows, count)
      end

      def backlinks_section : ContextSection
        context_section("context.backlinks", "BACKLINKS", @backlinks.size,
          bound: context_row_bound("context.backlinks"))
      end

      # --- #525's CONTEXT GUIDANCE section ---------------------------

      # Plan 412's fork-opened frame, mark 3: the row above the button
      # on a fork's top note, whose guidance is home's and read-only.
      GUIDANCE_FROM_HOME_MARK = "from home, read-only"

      # The section's own rows: on a fork's top note the from-home mark
      # first, then the `[ show ]` / `[ hide ]` button, then -- when the
      # selected note has guided ancestors -- a `from above:` label and
      # one row per ancestor.
      #
      # **Outermost first**, which is `#ancestors`' own order and the
      # order the rules would apply in. Paul's amendment: the UI may
      # say WHICH notes above you carry rules and let you jump to
      # them, not what those rules say.
      def guidance_context_titles : Array(String)
        # **No note open, no section.** `#draw_context_pane` and
        # `#context_section_regions` both take `@body_note_id` as "is
        # there anything to describe", and this has to agree with them:
        # the empty state opens a database whose schema is not there
        # yet, so ASKING is the failure. `empty-state-first-note`
        # crashed with `no such table: notes` when this queried
        # unguarded -- during LAYOUT, because `#context_backlinks_top`
        # chains off this section's height, so it ran before anything
        # drew and took the whole binary with it.
        return [] of String unless @body_note_id
        rows = guidance_from_home? ? [GUIDANCE_FROM_HOME_MARK] : [] of String
        rows << (guidance_shown? ? "[ hide ]" : "[ show ]")
        ancestors = guidance_ancestors
        return rows if ancestors.empty?
        rows << "from above:"
        ancestors.each { |(_, title, _)| rows << title }
        rows
      end

      # Which of those rows is a link, and to which note. Nil for the
      # mark, the button and the label.
      #
      # One list, built the same way as the titles, so the row a click
      # resolves to and the row that was drawn cannot disagree -- the
      # rule `#body_text_top` enforces for the body pane, applied to a
      # list.
      def guidance_context_targets : Array(Int64?)
        targets = [nil.as(Int64?)] * (guidance_button_row + 1)
        ancestors = guidance_ancestors
        return targets if ancestors.empty?
        targets << nil
        ancestors.each { |(id, _, _)| targets << id }
        targets
      end

      # The `[ show ]` / `[ hide ]` row's index: under the from-home
      # mark when there is one.
      def guidance_button_row : Int32
        guidance_from_home? ? 1 : 0
      end

      def guidance_context_section : ContextSection
        context_section("context.guidance", "GUIDANCE",
          guidance_context_titles.size)
      end

      # Where the section starts. First in the column, above BACKLINKS,
      # per the approved frame.
      def context_guidance_top : Int32
        return context_filters_top unless filters_section_visible?
        context_filters_top + filters_section.height(ROW_HEIGHT) + CONTEXT_SECTION_GAP
      end

      # Is this point on one of the section's rows, and which?
      # Only the rows drawn: a folded section has none (BUG FOLDEDROWS).
      def guidance_context_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_guidance_top, guidance_context_section.shown_rows, px, py)
      end

      # A press: the button toggles, a link jumps.
      #
      # **A jump SELECTS the ancestor**, which is what makes the links
      # an answer rather than a display: its own rules are then one
      # `[ show ]` away, on its own note, where accepting them is the
      # ordinary gesture. This note's view still never shows that
      # note's text.
      def handle_guidance_context_click(px : Int32, py : Int32) : Bool
        row = guidance_context_row_at(px, py)
        return false unless row
        if row == guidance_button_row
          toggle_guidance_box!
          return true
        end
        target = guidance_context_targets[row]?
        return true unless target
        @tree.select_item(target)
        # The box does not travel: `@guidance_shown_note` is compared
        # against the selection, so arriving at the ancestor arrives
        # with its box hidden. That is the no-memory rule doing its
        # job rather than a special case for jumps.
        true
      end

      # `trailing_rows: 1` is `+ add file`, which is an offer rather than
      # an attachment: drawn whether the list is empty or not, never
      # counted by the header, and hidden with everything else under a
      # closed chevron.
      def attachments_section : ContextSection
        bound = context_row_bound("context.attachments")
        plain = context_section("context.attachments", "ATTACHMENTS",
          @attachments.size, bound: bound, trailing_rows: 1)
        # Slice 1b's "+ copy its N pictures" rows (frame 1b-3) sit under
        # their SVGs, inside the list, but the header counts attachments,
        # so they are added to the section's height as rows of their own:
        # one for each SVG among the rows shown. `shown_rows` does not
        # depend on the trailing count, which is what lets it be asked
        # first.
        reoffers = @svg_reoffers.count { |r| (@attachments.index(r.svg) || Int32::MAX) < plain.shown_rows }
        return plain if reoffers.zero?
        context_section("context.attachments", "ATTACHMENTS",
          @attachments.size, bound: bound, trailing_rows: 1 + reoffers)
      end

      # Bounded on `#links_out_rows` rather than on `@links_out`: the
      # dangling links are drawn too, dimmed, so they are rows the bound
      # has to count.
      def links_out_section : ContextSection
        context_section("context.links_out", "LINKS OUT",
          links_out_rows.size, bound: context_row_bound("context.links_out"))
      end

      # The three unbounded ones. `bound: nil` is not "unlimited" -- it
      # is `ContextSection`'s way of saying this is not a list, which is
      # what makes §11 item 2's "a count only where the list is bounded"
      # fall out rather than being enforced. REFLOW is a `-`/`+` row and
      # a verbs row; EXTENSION is two button rows; TODO is its five
      # control rows, `TODO_ROWS` less the label that is now the header.
      def reflow_section : ContextSection
        context_section("context.reflow", REFLOW_LABEL, 2)
      end

      def extension_section : ContextSection
        context_section("context.extension", EXTENSION_LABEL, 2)
      end

      def todo_section : ContextSection
        context_section("context.todo", TODO_LABEL, TODO_ROWS - 1)
      end

      # The one section that passes its own count, and
      # `ContextSection#count` argues why at length: `TASKS (7)` counts
      # tasks in the note while the section has one or two rows whatever
      # the number says. The string this produces is `TaskList
      # .context_header`'s with a chevron in front, which
      # `context_section_spec.cr` pins rather than leaves to inspection.
      def tasks_section : ContextSection
        open, done = task_counts
        lens = tasks_filter_visible? || matrix_view_visible?
        context_section("context.tasks", "TASKS", lens ? 2 : 1,
          count: open + done)
      end

      # --- #327: the column scrolls, as one surface ----------------------
      #
      # ## Why one scrolling surface and not one per section
      #
      # Every section top in this column is a pure function of the one
      # above it, chained off `#context_backlinks_top` -- attachments off
      # backlinks, links out off attachments, the REFLOW/EXTENSION/TODO
      # slot off links out, TASKS off that. And the hit tests read those
      # same functions rather than rectangles a draw wrote down, which is
      # the call `app_attachments.cr`'s geometry note argues at length
      # (`#run_script` replays `click:x:y` before the first frame exists,
      # so a recorded rectangle is nothing a scripted click can resolve
      # against).
      #
      # Both halves of that make the offset nearly free: spend it **once,
      # here, at the origin of the chain**, and every section moves --
      # the drawing and the hit testing together, because they are
      # reading the same arithmetic. There is no second subtraction
      # anywhere in this column, which is the bug #296 had one pane over
      # and the shape #332 chose deliberately for the matrix.
      #
      # Per-section scrolling would cost exactly that property. Each
      # section would need an origin independent of the one above it,
      # which is the chain deleted; it would want four thumbs in a 170px
      # column; and it would be answering a question this surface does
      # not ask. #332's four quadrants scroll independently because they
      # *are* four independent lists side by side. These sections are one
      # vertical flow -- BACKLINKS above ATTACHMENTS above LINKS OUT is a
      # reading order, not four panes.
      #
      # ## Pixels, not rows
      #
      # `RaylibWidgets::Scrollbar` is unit-agnostic integer arithmetic --
      # "N items, M visible, an offset" over whatever unit the caller
      # counts in. Counting `ROW_HEIGHT`s here would have been the
      # obvious reading of "items", and it is the wrong one: this column
      # is not a row grid. `CONTEXT_SECTION_GAP` puts 6px between
      # sections, so the content height is never a whole number of rows,
      # and a row-counted `max_offset` rounds *up* -- leaving up to 21px
      # of dead space under the last section that the reader can scroll
      # into and that says nothing.
      #
      # In pixels `max_offset` is exact, `#thumb` and
      # `#offset_for_thumb_position` are exact against a pixel track, and
      # the scissor in `#draw_context_pane` is what makes a partial row
      # at either edge look like a partial row instead of a missing one.
      # The wheel still moves in rows (`CONTEXT_WHEEL_ROWS * ROW_HEIGHT`)
      # because that is a gesture, not a coordinate.

      # The first pixel below the header's rule -- `#draw_context_header`
      # draws that rule 1px tall at `ROW_HEIGHT` -- and so the top of
      # everything that scrolls. The header itself does not: it names the
      # column, and a heading that scrolled away would leave the column
      # unlabelled exactly when it is longest.
      def context_view_top : Int32
        ROW_HEIGHT + 1
      end

      # The scrolling viewport's height: header rule to footer.
      def context_view_h : Int32
        {content_h - context_view_top, 0}.max
      end

      # Where the first section sits when nothing is scrolled. The
      # offset is subtracted from this and from nothing else.
      CONTEXT_ORIGIN_Y = ROW_HEIGHT + CONTEXT_SECTION_GAP

      # Every pixel the column wants, measured from `#context_view_top`.
      #
      # Read off the *last* section's bottom rather than by summing the
      # sections, so that a section added later is counted without this
      # method being told: `#context_tasks_top` already knows what is
      # above it, which is the same chain the drawing walks.
      #
      # The subtraction is what makes this offset-independent -- both
      # tops carry the same `-offset`, so it cancels, and this method can
      # be called from inside the `Scrollbar#update` that is about to
      # clamp that offset without the one feeding back into the other.
      # (#332 makes the same idempotency argument for calling `#update`
      # from inside a layout pass.)
      def context_content_h : Int32
        # The HISTORY side has a height of its own (plan 285 HV2).
        return (CONTEXT_ORIGIN_Y - context_view_top) + history_content_h if history_side?
        # From `#context_searches_top`, the column's origin, rather than
        # from BACKLINKS -- which stopped being the origin when #497 put
        # SEARCHES above it. Measuring from BACKLINKS would leave the two
        # sections above it out of the scrollable height entirely, so the
        # bottom of a long column would be unreachable by exactly their
        # height.
        below_origin = context_tasks_top - context_searches_top
        below_origin += context_tasks_height if tasks_section_visible?
        # CALLS and USED BY, or a fence's CALLS, sit under TASKS (app_verb_links.cr).
        if bottom = context_calls_bottom
          below_origin = bottom - context_searches_top
        end
        (CONTEXT_ORIGIN_Y - context_view_top) + below_origin
      end

      # Whether there is anything to scroll -- and therefore whether a
      # thumb is drawn and whether a wheel over this column is ours.
      def context_scrolls? : Bool
        @context_scroll.max_offset > 0
      end

      # Does a band `h` tall starting at `top` reach the viewport at all?
      #
      # The one predicate that replaced this column's five copies of
      # `return if y + ROW_HEIGHT > content_h`. Those were truncation --
      # a row that would cross the footer was simply not there, and a
      # section that would cross it took its whole self with it, which is
      # the all-or-nothing #325 paid for and #327 was filed on. With a
      # scissor over the viewport there is nothing to refuse: a band that
      # overlaps the viewport is drawn and clipped, and one that does not
      # is skipped as pure economy rather than as a rule about ink.
      #
      # Deliberately an *overlap* test rather than a containment one, so
      # a half-visible row at either edge is drawn half. The callers that
      # want containment instead say so themselves and say why -- see
      # `#todo_section_drawn?`.
      def context_band_visible?(top : Int32, h : Int32) : Bool
        top < content_h && top + h > context_view_top
      end

      # The containment half of the pair, for the things that must not be
      # drawn in part: **every hit-testable control in this column.**
      #
      # The split is the one distinction #327 had to make, and it is
      # about hit tests rather than about looks. A clipped *row* is fine
      # -- it is text, and `#context_list_row_at` resolves a click
      # against the same band the draw used, so half a row is half a
      # target and the halves agree. A clipped *control* is not:
      # `Button#hit?` answers for its rectangle and knows nothing about
      # the scissor, so its invisible half would still take clicks. Worse
      # for the one raygui control left in the column -- PRIORITY's
      # `Raygui.dropdown_box` reads the mouse itself, from inside raygui,
      # where neither the scissor nor `#handle_context_click`'s guard can
      # reach it.
      #
      # So REFLOW, EXTENSION, TODO and the two TASKS buttons appear only
      # when they fit whole. They are still *reachable* -- that is what
      # the scroll bought, and it is the entire complaint #327 was filed
      # on -- they simply arrive in one piece.
      def context_band_inside?(top : Int32, h : Int32) : Bool
        top >= context_view_top && top + h <= content_h
      end

      # Under whatever #497 put above it, and under the column header and
      # its rule when it put nothing.
      #
      # **This is no longer where the offset is spent.**
      # `#context_searches_top` is the column's origin now and carries
      # the subtraction; every expression below it inherits the offset
      # through the chain rather than subtracting a second time, which is
      # #327's one-subtraction rule intact and moved up two sections.
      #
      # The two arms are the two sections that can precede it, and
      # `#context_filters_top` is deliberately doing double duty: it is
      # where FILTERS goes *and* where the column resumes when FILTERS is
      # absent. One expression rather than two that would have to be kept
      # equal.
      def context_backlinks_top : Int32
        # **Chained off #525's GUIDANCE section**, which the approved
        # frame puts first in the column. The section is drawn on every
        # note -- it carries the `[ show ]` button whether or not there
        # is anything above -- so unlike SEARCHES and FILTERS there is
        # no absent case to short-circuit.
        context_guidance_top + guidance_context_section.height(ROW_HEIGHT) +
          CONTEXT_SECTION_GAP
      end

      # ATTACHMENTS' own top is `app_attachments.cr`'s
      # `#context_attachments_top`, with the section it owns; LINKS OUT
      # follows both.
      def context_links_out_top : Int32
        context_attachments_top + context_attachments_height + CONTEXT_SECTION_GAP
      end

      # --- #492: the sections, as named rectangles -----------------------
      #
      # ADR-0024 §1 binds a decoration to a region *name*, and note 81 §5
      # is the reason that has to be settled before #250 unblocks: a
      # binding must survive a restart and still name the same thing. So
      # every section in this column gets an identity that is its **kind**
      # -- `context.backlinks`, not `context.section_3` -- and the
      # positional reading is the one thing that must not exist. Insert a
      # section above BACKLINKS tomorrow and every binding still lands
      # where its author put it.
      #
      # These live here rather than in `app_regions.cr` for the reason the
      # whole file exists: this is where the column's geometry is, and
      # `#context_backlinks_top` and its chain are what a rectangle here
      # has to agree with. `#layout_regions` calls this in one line, which
      # keeps the *when* of a region -- retained state, recomputable after
      # `Raylib.close_window` -- with the other layout regions, where
      # `app_regions.cr` argues it belongs. Everything read below is a
      # pure function of retained state, so this satisfies that contract.

      # Every CONTEXT section this frame declares, clipped to the
      # scrolling viewport.
      #
      # **Clipped, not declared at full height**, which is the one call in
      # here worth arguing. A section scrolled half under the column
      # header still inks only the half below `#context_view_top` -- the
      # scissor in `#draw_context_pane` sees to that -- so a region
      # claiming the other half would claim pixels that belong to the
      # header. The union is unaffected either way (`context` already
      # covers the column from y=0), so the "no ink outside" rule cannot
      # catch the difference; what *would* catch it is a shader, once
      # #141's binding table exists, painting `context.backlinks` over
      # the word CONTEXT. That is exactly the class of bug this ticket is
      # ordered first to prevent, so the honest rectangle is the one
      # worth the arithmetic now rather than the one discovered later.
      #
      # The trailing `CONTEXT_SECTION_GAP` comes off the three sections
      # that carry one, for the same reason: the gap is air between
      # sections, nothing is drawn in it, and a region that owned it
      # would let a decoration tint the seam. REFLOW, EXTENSION, TODO and
      # TASKS say "no trailing gap: nothing follows" in their own files
      # and get their heights unmodified.
      #
      # Deliberately *not* covering what a section opens past itself:
      # `#todo_calendar_bounds` and the two panels beside it overhang
      # downwards, are budgeted by `Overlay::Budget` rather than by this
      # column, and are their own surfaces the way `body.caret` is not
      # `body`. They stay inside `context`, which is what the ink rule
      # asks of them.
      def context_section_regions : Array(Regions::Region)
        # `sections` rather than `#layout_regions`' `out`, which would be
        # the consistent name and does not survive a `return`. `out` is a
        # Crystal keyword -- the C-binding out-parameter -- so
        # `out = [] of ...` parses fine and `return out unless x` does
        # not, and it fails as `unexpected token: "@body_note_id"`,
        # naming the token *after* the one that is wrong. Worth a
        # sentence rather than a rediscovery.
        sections = [] of Regions::Region
        # `#draw_context_pane` returns after a single `(none)` row when
        # nothing is selected, and every section below is what these
        # name. Declaring one on a frame that drew no section is the
        # manifest disagreeing with the pixels -- the failure the whole
        # region contract exists to prevent, and the reason `body` is
        # declared on `@body_note_id` rather than unconditionally.
        return sections unless @body_note_id

        # The column's own band. `#context_pane_x` and
        # `#context_pane_width` are the Clay box (`Layout.pane_row`), so
        # this is the same rectangle `context` declares less the pixel it
        # spends on the vertical rule at its left edge -- which belongs
        # to the column, not to any section in it.
        x = @context_pane_x
        w = @context_pane_width

        # Emits the intersection of a section's band with the viewport,
        # or nothing when they do not meet. That emptiness test is
        # `#context_band_visible?` said in coordinates: a band reaches
        # the viewport exactly when the clip is non-empty, so the
        # sections that clip per row need no separate guard and the ones
        # that do not are guarded by their callers below.
        emit = ->(name : String, top : Int32, h : Int32) do
          y = {top, context_view_top}.max
          bottom = {top + h, content_h}.min
          sections << Regions::Region.new(name, x, y, w, bottom - y) if bottom > y
          nil
        end

        # **One walk of `#context_sections`**, rather than the seven
        # hand-written pairs this was when #492 wrote it. That version
        # restated each section's top and height beside its name, which
        # made this the fifth place in the column that knew how tall a
        # section is -- exactly the duplication #493 exists to remove.
        # A section added to `#context_sections` now gets a region
        # without this method being told.
        #
        # The two clipping rules are the sections' own, not this
        # method's. A **list** section clips per row, so it is declared
        # whenever any part of it reaches the viewport -- which the
        # `emit` lambda's own emptiness test already answers. A section
        # of **controls** is all-or-nothing on `#context_band_inside?`,
        # because a `Button#hit?` answers for its rectangle and knows
        # nothing about the scissor, so half a button would still take
        # clicks through its clipped half. `#draw_reflow_section` and
        # `#draw_extension_section` say so at their guards and
        # `#todo_section_drawn?` is that predicate already named; here
        # the distinction is `#bounded?`, which is the same fact the
        # sections already carry rather than a `case` on which one it is.
        context_sections.each do |section|
          top = context_section_top(section.id)
          next unless top
          h = section.height(ROW_HEIGHT)
          next if !section.bounded? && !context_band_inside?(top, h)
          emit.call(section.id, top, h)
        end

        # FILTERS' rows get a region each (#497) -- the one place in this
        # column where #492's names go three segments deep.
        #
        # Everywhere else a section's row area is one rectangle, and
        # `regions.cr` argues why: N backlinks are N rows of one region,
        # so a binding survives the list changing length. FILTERS is the
        # exception because its rows are not a list, they are **named
        # fields**, which is why note 81 §11 item 10 names them
        # individually. `context.filters.scope` is one thing a
        # decoration might tint and `context.filters.kinds` a different
        # one; the same claim about two backlinks would be nonsense.
        #
        # Each declares itself only on a frame that draws it, which is
        # why `context.filters.kinds` is still in `RESERVED`: nothing
        # produces a kinds row until `Source#kind_labels` lands.
        if filters_section_visible? && (ftop = context_section_top("context.filters"))
          filters_rows.each_with_index do |row, index|
            emit.call(row[0], ftop + (index + 1) * ROW_HEIGHT, ROW_HEIGHT)
          end
        end

        sections
      end

      # --- #493: the chevron and the overflow row, as gestures ----------
      #
      # Both are ordinary rows of this column's grid, so both are
      # resolved the way every other row here is -- from the same pure
      # geometry the draw reads, never from a rectangle a draw wrote
      # down. `app_attachments.cr`'s geometry note is the argument:
      # `#run_script` replays `click:x:y` before the first frame exists.
      #
      # A section is returned rather than an id, because every caller
      # wants the section anyway and returning the id would make the
      # caller look it up a second time -- which is a second walk of the
      # chain and a second chance for the two to disagree.

      # Which section's header row is under the pointer, or nil. Row 0 of
      # every section, open or closed -- a collapsed section is nothing
      # *but* its header, which is what makes reopening it possible.
      def context_section_header_at(px : Int32, py : Int32) : ContextSection?
        context_row_hit(px, py) { |_| 0 }
      end

      # Which section's `... N more` row is under the pointer, or nil.
      # Only ever one: a section with no overflow row offers no row here.
      def context_overflow_row_at(px : Int32, py : Int32) : ContextSection?
        context_row_hit(px, py) { |section| section.overflow_row }
      end

      # The shared half of the two above: walk this frame's sections and
      # ask each for one row offset, then test that row's band.
      #
      # The band test is `#context_band_visible?`, the same predicate the
      # draw uses, asked from the other side -- so a click can never
      # resolve to a row that was scrolled out of the viewport and never
      # painted. That is the rule `#context_list_row_at` already keeps
      # and the reason it is repeated here rather than assumed.
      private def context_row_hit(px : Int32, py : Int32,
                                  &offset : ContextSection -> Int32?) : ContextSection?
        return nil unless @panes.context.contains_x?(px)
        context_sections.each do |section|
          row = offset.call(section)
          next unless row
          next unless top = context_section_top(section.id)
          y = top + row * ROW_HEIGHT
          next unless context_band_visible?(y, ROW_HEIGHT)
          return section if py >= y && py < y + ROW_HEIGHT
        end
        nil
      end

      # The chevron: open a closed section, close an open one.
      #
      # Clears the expansion either way, which is
      # `ContextSection#toggle_collapsed`'s rule and the reason there is
      # no "show less" row -- see that method. The two sets are kept in
      # step here rather than inside the struct because the struct is a
      # value and these are the session's memory of it.
      def toggle_context_section!(section : ContextSection) : Nil
        id = section.id
        if @collapsed_sections.includes?(id)
          @collapsed_sections.delete(id)
        else
          @collapsed_sections << id
        end
        @expanded_sections.delete(id)
        # The column just got shorter or taller, so the offset may now be
        # past the end of it. `Scrollbar#update` re-clamps, and not
        # calling this would leave the reader scrolled into blank space
        # under a section they just closed.
        update_context_scroll!
      end

      # `... N more`, which expands in place and never collapses: the
      # chevron above it is the way back.
      def expand_context_section!(section : ContextSection) : Nil
        @expanded_sections << section.id
        update_context_scroll!
      end

      # Where a section starts, by id, or nil if this frame has no such
      # section.
      #
      # Reads the existing per-section accessors rather than re-walking
      # the chain, so that a top asked for here and a top asked for by a
      # hit test are the same expression -- `app_attachments.cr`'s
      # geometry note is the argument, and it is the reason none of these
      # is a rectangle a draw wrote down.
      def context_section_top(id : String) : Int32?
        case id
        when "context.searches"    then searches_section_visible? ? context_searches_top : nil
        when "context.filters"     then filters_section_visible? ? context_filters_top : nil
        when "context.guidance"    then context_guidance_top
        when "context.backlinks"   then context_backlinks_top
        when "context.attachments" then context_attachments_top
        when "context.links_out"   then context_links_out_top
        when "context.annotations" then annotations_section_visible? ? context_annotations_top : nil
        when "context.citations"   then citations_section_visible? ? context_citations_top : nil
        when "context.reflow"      then reflow_section_visible? ? context_reflow_top : nil
        when "context.extension"   then extension_section_visible? ? context_extension_top : nil
        when "context.todo"        then todo_section_visible? ? context_todo_top : nil
        when "context.tasks"       then tasks_section_visible? ? context_tasks_top : nil
        when "context.calls"       then calls_sections_visible? ? context_calls_top : nil
        when "context.used_by"     then calls_sections_visible? ? context_used_by_top : nil
        when "context.fence_calls" then fence_calls_visible? ? context_fence_calls_top : nil
        end
      end

      # --- #327: the scroll's state, its gestures and its thumb ----------

      # One bar for the whole column, in pixels (see the note above).
      #
      # A default here rather than in `App#initialize`, the way
      # `@matrix_scroll` is declared in `app_matrix.cr`: Crystal rejects
      # indirect initialization, but a reopened file may still give an
      # ivar a default, and this one belongs with the geometry it moves.
      @context_scroll : RaylibWidgets::Scrollbar = RaylibWidgets::Scrollbar.new

      # Where in the thumb the pointer grabbed it, or nil for no drag.
      @context_scroll_grab : Int32? = nil

      # Three rows a notch, which is what the tree, the body and the
      # task list all turn.
      CONTEXT_WHEEL_ROWS = 3

      # 4px of thumb and 1px of margin -- **and no reserved width**,
      # which is the measurement that kept this change small.
      #
      # Every element in this column bounds itself at `@window_w -
      # CONTEXT_PAD`: `#draw_context_row`'s truncation, `#todo_label_w`,
      # `#todo_control_bounds`, the three floating TODO panels, and the
      # REFLOW / EXTENSION / filter / matrix buttons, which are placed
      # from the left at fixed widths. So the column's last 6 pixels are
      # empty by construction, a 5px track sits entirely inside them, and
      # **no row narrows and no control moves when the thumb appears**.
      # A track wide enough to need its own gutter would have re-truncated
      # every row in the column the moment a note grew a scrollbar, which
      # is a golden moving for a reason that has nothing to do with what
      # the note says.
      CONTEXT_SCROLLBAR_W      = 4
      CONTEXT_SCROLLBAR_MARGIN = 1

      # Re-clamped every frame from `App#update`, before anything reads a
      # section top.
      #
      # `#update` rather than `#scroll_to(0)` on a selection change, which
      # is `Scrollbar`'s own distinction: an edit should not knock the
      # view back to the top. What *does* reset it is the content
      # shrinking under it, and `#update`'s clamp is exactly that.
      def update_context_scroll! : Nil
        @context_scroll.update(context_content_h, context_view_h)
        follow_context_todo!
      end

      # A y in the column's own scrolled coordinates, restated in the
      # unscrolled ones `Scrollbar` counts in.
      #
      # `Scrollbar`'s `total`/`visible`/`offset` are all measured from
      # `#context_view_top` with nothing scrolled, so anything handed to
      # `#follow` or `#ensure_visible` has to be too. Adding the offset
      # back is the inverse of `#context_backlinks_top` subtracting it,
      # and it is the only place in this file that undoes that -- which
      # is what keeps "spent once" true.
      private def context_track_y(top : Int32) : Int32
        top + @context_scroll.offset - context_view_top
      end

      # The caret's task line, as last observed, and whether it has ever
      # been observed at all. See `#follow_context_todo!`.
      @context_followed_todo_row : Int32? = nil
      @context_follow_observed : Bool = false

      # Keep the TODO form on screen when the caret moves onto a task.
      #
      # ## Why this is `#follow!` and `#ensure_visible` rather than
      # ## `#follow`
      #
      # `Scrollbar#follow(index)` does both halves at once -- re-arm when
      # the index changed, then scroll that index into view -- and it is
      # the right shape wherever the thing that moves *is* the thing to
      # show. In this column it is not. What moves is the **caret's line
      # number**; what has to be brought on screen is the **TODO
      # section's pixels**, which sit at the same place no matter which
      # task the caret is on. Handing `#follow` either one would be
      # wrong: the line number is not a pixel, and the pixels never
      # change, so a `#follow` keyed on them could re-arm exactly once in
      # a session and then never again.
      #
      # So the two halves are asked separately, each for its own job:
      # `#follow!` re-arms on the event ("the caret moved to a different
      # task"), and `#ensure_visible` does the geometry. That is the
      # same "the mouse looks, the arrows choose" split `#follow`'s own
      # comment argues for -- a wheel drops following, and a moved
      # selection picks it back up -- said in two calls because the
      # selection and the target are two different quantities here.
      #
      # ## The first observation deliberately does not re-arm
      #
      # `Scrollbar` starts life following, so the opening frame already
      # shows the form without anyone asking. Treating the first sight of
      # a row as a *change* would therefore buy nothing and cost the one
      # thing that has to work: `#run_script` replays its steps **before
      # the first frame exists**, so a scripted `context-wheel:` has
      # already turned following off by the time this method runs for the
      # first time. Re-arming here would undo it, and the scenario would
      # photograph a column that had scrolled and snapped back -- which
      # is #75's bug (the wheel undone by the follow in the same frame,
      # before anything is presented) arriving one surface later by a
      # different route. It was found exactly that way: two goldens
      # recorded identical when the wheel steps differed by seven
      # notches.
      #
      # Only the TODO section, and only while it is showing. The other
      # sections are read, not operated: nothing in BACKLINKS or LINKS
      # OUT moves under the keyboard, so there is no selection for a view
      # to chase, and a column that scrolled itself when an attachment
      # list grew would be moving under the reader's hands for a reason
      # they did not cause.
      private def follow_context_todo! : Nil
        row = todo_section_visible? ? todo_selected_row : nil
        if !@context_follow_observed
          @context_follow_observed = true
        elsif row != @context_followed_todo_row
          @context_scroll.follow!
        end
        @context_followed_todo_row = row
        return unless row
        return unless @context_scroll.following?
        # Bottom first, then top, which is the minimal move that fits the
        # band and prefers the top when the band is taller than the
        # viewport.
        top = context_track_y(context_todo_top)
        @context_scroll.ensure_visible(top + context_todo_height - 1)
        @context_scroll.ensure_visible(top)
      end

      # A wheel over this column, and true when it was ours.
      #
      # False when there is nothing to scroll, so that the caller falls
      # through exactly as it did before this existed -- which, over this
      # column, is to scroll nothing at all (#211 narrowed the body's
      # band off this column for precisely that reason). Turning a wheel
      # over a column that does not scroll has never done anything here
      # and still does not.
      #
      # `#scroll` rather than `#scroll_to`: a wheel is a human moving the
      # view, so it drops following, which is the whole of `#75`'s fix
      # and the reason `#follow_context_todo!` above can be called every
      # frame without pinning the column.
      def handle_context_wheel(mx : Int32, my : Int32, wheel : Float32) : Bool
        return false if wheel == 0
        return false unless context_scrolls?
        return false unless @panes.context.contains?(mx, my)
        @context_scroll.scroll(-(wheel * CONTEXT_WHEEL_ROWS * ROW_HEIGHT).to_i)
        true
      end

      # The track, or nothing when the column fits.
      def context_scrollbar_bounds : Tuple(Int32, Int32, Int32, Int32)?
        return nil unless context_scrolls?
        {@window_w - CONTEXT_SCROLLBAR_W - CONTEXT_SCROLLBAR_MARGIN,
         context_view_top + CONTEXT_SCROLLBAR_MARGIN,
         CONTEXT_SCROLLBAR_W,
         {context_view_h - 2 * CONTEXT_SCROLLBAR_MARGIN, 0}.max}
      end

      # Is this point on the track? Asked by `#handle_context_click`,
      # which has to let the drag have it.
      #
      # Without this, a press on the thumb would *also* be routed as an
      # ordinary click on the column -- and because `#context_list_row_at`
      # bands its x through `@panes.context.contains_x?`, which the track
      # is inside, grabbing the thumb over a backlink row would navigate
      # away from the note before the drag began.
      def on_context_scrollbar?(px : Int32, py : Int32) : Bool
        return false unless @context_bar_shown
        return false unless track = context_scrollbar_bounds
        bx, by, bw, bh = track
        px >= bx && px < bx + bw && py >= by && py < by + bh
      end

      # Thumb drag and click-to-jump, in one path with one rounding rule
      # -- `Scrollbar#offset_for_thumb_position`, which is `#thumb`'s
      # stated inverse. A press on the bare track centres the thumb under
      # the pointer and continues as a drag from there.
      #
      # Modelled on `#update_settings_scroll_drag`, whose comment argues
      # the shape; the difference is that this one moves through
      # `#scroll` rather than an absolute setter, because
      # `Scrollbar#scroll_to`'s own comment says a thumb drag "is the
      # other kind and wants `#scroll`'s treatment" -- it is a human
      # moving the view, so it must drop following the same way the wheel
      # does. Expressed as a delta for that reason alone.
      def update_context_scroll_drag : Nil
        # Decorate mode (plan 186 slice 9): a press on the track picks it.
        return if decorating? && @context_scroll_grab.nil?
        track = @context_bar_shown || @context_scroll_grab ? context_scrollbar_bounds : nil
        unless track
          @context_scroll_grab = nil
          return
        end
        bx, by, bw, bh = track
        thumb_y, thumb_h = @context_scroll.thumb(bh)

        if Raylib::MouseButton::Left.pressed?
          mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
          return unless mx >= bx && mx < bx + bw && my >= by && my < by + bh
          local = my - by
          if local >= thumb_y && local < thumb_y + thumb_h
            @context_scroll_grab = local - thumb_y
          else
            @context_scroll_grab = thumb_h // 2
            scroll_context_to!(bh, local - thumb_h // 2)
          end
        elsif Raylib::MouseButton::Left.down?
          if grab = @context_scroll_grab
            scroll_context_to!(bh, Raylib.get_mouse_y - by - grab)
          end
        else
          @context_scroll_grab = nil
        end
      end

      private def scroll_context_to!(track_h : Int32, thumb_coord : Int32) : Nil
        target = @context_scroll.offset_for_thumb_position(track_h, thumb_coord)
        @context_scroll.scroll(target - @context_scroll.offset)
      end

      # The offset, for the manifest and for the specs.
      def context_scroll_offset : Int32
        @context_scroll.offset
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
      # The `CONTEXT_SECTION_GAP`s used to be the odd ones out here --
      # added by hand for exactly the three sections whose heights
      # excluded the gap, while the two above them carried it inside
      # `#context_section_height`. Since #493 every section's height
      # excludes it and every step of the chain adds one, so this `if` is
      # about *which* section is in the slot rather than about which
      # convention its height happened to be written in.
      def context_tasks_top : Int32
        # Under CITATIONS when it is drawn (plan note 188, app_citations.cr).
        slot = context_after_citations_top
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
      # todo.txt note. No trailing gap of its own: the sections that can
      # follow it, CALLS and USED BY or a fence's CALLS, add one
      # (`#context_after_tasks_top`, app_verb_links.cr).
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
        tasks_section.height(ROW_HEIGHT)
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

      # TASKCARET (Paul, 2026-11-18: "the tasks item in a note should also
      # carry the cursor to the first todo that needs attention when you
      # click on the open lable or nubmer in the context like annotations
      # do"): the counts row's `N open`, its number and its word, goes to
      # the first open task. Only that text: `- M done` beside it has no
      # task to go to. A zero count is not a target (burl-coordinator,
      # 2026-11-18).
      #
      # A text row, so it is a target on `#context_band_visible?`'s terms,
      # as the list rows are, and the rectangle is computed from the same
      # numbers `#draw_tasks_section` draws at, never recorded by it.
      def tasks_open_rect : {Int32, Int32, Int32, Int32}?
        return nil unless tasks_section_visible?
        return nil if tasks_section.collapsed?
        open, _ = task_counts
        return nil if open.zero?
        y = context_tasks_top + ROW_HEIGHT
        return nil unless context_band_visible?(y, ROW_HEIGHT)
        w = measure_text(TaskList.context_open(open), CONTEXT_FONT_SIZE)
        {@context_pane_x + CONTEXT_PAD, y, w, ROW_HEIGHT}
      end

      # Every CONTEXT control a press in the editor is answered by without
      # leaving the editor (`#update_edit_body`'s routing). One predicate,
      # out of that method, so adding a control here does not add a branch
      # there (TASKCARET's `N open` took it past ameba's complexity bound).
      def in_context_controls?(px : Int32, py : Int32) : Bool
        in_reflow_controls?(px, py) ||
          in_extension_controls?(px, py) ||
          in_todo_controls?(px, py) ||
          in_tasks_filter_controls?(px, py) ||
          in_tasks_open_controls?(px, py) ||
          in_matrix_view_controls?(px, py) ||
          in_view_menu_button_controls?(px, py) ||
          in_annotations_controls?(px, py)
      end

      def in_tasks_open_controls?(px : Int32, py : Int32) : Bool
        return false unless rect = tasks_open_rect
        x, y, w, h = rect
        px >= x && px < x + w && py >= y && py < y + h
      end

      # A click on `N open`: true when it landed. The first open task in
      # the note's order -- the same tasks `#task_counts` counts, nested
      # ones included where they stand -- gets the caret
      # (`#land_caret_on_line!`).
      def handle_tasks_open_click(px : Int32, py : Int32) : Bool
        return false unless in_tasks_open_controls?(px, py)
        go_to_first_open_task!
        true
      end

      # The click's verb, apart from where the click landed: its target is
      # measured text, which a headless spec cannot measure (no font), so
      # the spec drives this and the render scenarios drive the click.
      #
      # Where the view cannot show the task (a calendar, a matrix, a line
      # drawn nowhere), the footer names it instead (burl-coordinator,
      # 2026-11-18, one rule with NEXTACTION: `#announce_unseen_target`).
      def go_to_first_open_task! : Nil
        return unless task = first_open_task
        land_caret_on_line!(task.line)
        announce_unseen_target(task.line, task.text)
      end

      private def first_open_task : Burl::Tasks::Task?
        id = @body_note_id || return nil
        format = @body_format || return nil
        lines = (0...@body_editor.line_count).map { |r| @body_editor.line(r) }
        Burl::Tasks.of_body(id, "", lines.join('\n'), format).reject(&.done).min_by?(&.line)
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
        linked = @links_out_memo.get(key) do
          if id = @body_note_id
            @notes.links_out(id)
          else
            [] of Note
          end
        end
        # A recipe fence's links are not LINKS OUT's (plan 430, ruling C).
        @links_out = without_fence_only_links(with_embed_sources(linked))
      end

      # `linked` plus every note an embed draws a line from and the query
      # did not already name (plan note 188, slice 1: frame T2's
      # `-> A nested note`). Resolved rows, so a click goes to the note.
      #
      # **Since slice 2 this adds nothing, almost always.** An embed whose
      # line exists is a `ref` row (`Notes#sync_links!`), so its source is
      # in `linked` already and the `any?` below skips it. It still adds a
      # row in one case the rows miss: a line id that *reappears* in its
      # source (an undo restoring a deleted line) leaves the host without
      # a row until the host's next write -- `Notes#resync_embedders!`
      # says why -- and this, reading the line live, lists it meanwhile.
      # Kept for that and because it costs one identity test when idle.
      #
      # `linked` itself when there is nothing to add, which is almost
      # always, so `LinksOutRowsKey`'s identity test stays as cheap as it
      # was. Otherwise composed once per change of either input and
      # handed back by identity, for the same reason.
      @links_out_linked = [] of Note
      @links_out_embeds = [] of EmbedLink
      @links_out_composed = [] of Note

      private def with_embed_sources(linked : Array(Note)) : Array(Note)
        return linked if @embed_links.none?(&.source)
        unless linked.same?(@links_out_linked) && @embed_links.same?(@links_out_embeds)
          composed = linked.dup
          @embed_links.each do |embed|
            next unless source = embed.source
            composed << source unless composed.any? { |note| note.id == source.id }
          end
          @links_out_linked = linked
          @links_out_embeds = @embed_links
          @links_out_composed = composed
        end
        @links_out_composed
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
      # of one bound link are one query. That rule was written out twice,
      # here and in `Notes#sync_links!`; it is argued in `WikiLinks` now.
      # They are still one ROW in LINKS OUT, but two entries here (P3):
      # each spelling has to be found by `#dangling_link?`, which colours
      # the body and matches the text as well as the id.
      #
      # Assigned rather than cleared-and-refilled, and that is
      # load-bearing rather than style: this array is part of
      # `@body_structured_memo`'s key (app_body.cr), which compares keys
      # with `==` -- mutating the very array the memo is holding would
      # make every comparison trivially true and leave a link's colour
      # one flush behind for as long as the note stayed selected.
      #
      # `@embed_links` is computed in the same pass and on the same clock
      # (plan note 188). An embed's id is a line id, which `#resolve_ref`
      # would look up as a note and miss, so an embed is judged by its
      # line instead: it is in `@dangling_links` exactly when the line is
      # gone. That list colours the body, so the source view draws a live
      # embed in `Palette.link` and a missing one greyed, as T3 and T4
      # do, and an embed inside a sentence is coloured by the same rule.
      # `#links_out_rows` keeps a missing one out of the `(new)` rows.
      def refresh_dangling_links! : Nil
        unless @body_note_id
          @dangling_links = [] of DanglingLink
          @links_out_dangling = [] of DanglingLink
          @embed_links = [] of EmbedLink
          @embed_dangling = {} of Int64 => Array(DanglingLink)
          forget_citation_rows!
          return
        end
        text = body_text
        embeds = [] of EmbedLink
        # Only an embed that draws as a card goes in `@embed_links`: the
        # renderer's own predicate, over a parse of this body, and only a
        # markdown note draws cards at all. That once decided all of LINKS
        # OUT (the coordinator's ruling on ba186c62); since slice 2 it
        # decides only the `(line missing)` rows and `#with_embed_sources`,
        # because every live embed -- card, inside a sentence, in any
        # format -- is a `ref` row and listed from `@links_out` (the
        # coordinator, 2026-09-26, superseding that ruling).
        cards = @body_format == "markdown" ? card_embed_ids(text) : Set(String).new
        # A citation is listed as a card is, missing or not (frame C2), and
        # CITATIONS is refreshed on this clock from the same body (C4).
        if @body_format == "markdown"
          refresh_citation_rows!(text)
          @citation_rows.each { |row| cards << row.line_id }
        else
          forget_citation_rows!
        end
        # A card colours its own links against its SOURCE note's dangling
        # set (plan 188's backlog), so each note an embed quotes is judged
        # here too, by the same rule and on the same clock. Every embed,
        # not only the cards: a citation's foot card is one too, and a
        # source quoted twice is judged once.
        embedded = {} of Int64 => Array(DanglingLink)
        Burl::WikiLinks.extract(text).group_by(&.identity).each_value do |group|
          ref = group.first
          next unless ref.transclude && (line_id = ref.id)
          source = embed_source(line_id)
          embeds << EmbedLink.new(line_id, ref.target, source) if cards.includes?(line_id)
          embedded[source.id] ||= dangling_of(embed_source_text(source)) if source
        end
        @dangling_links = dangling_of(text)
        # LINKS OUT leaves out a dangling link only a recipe fence names
        # (plan 430, ruling C); the body still draws that link dangling.
        @links_out_dangling = dangling_of(text_outside_fences(text))
        @embed_links = embeds
        @embed_dangling = embedded
      end

      # Each quoted note's dangling set, by note id: what a card's links
      # are coloured against while it is laid out (`@card_dangling`,
      # app_embed.cr). Assigned whole, for `@dangling_links`' reason --
      # it is part of `StructuredKey`.
      @embed_dangling = {} of Int64 => Array(DanglingLink)

      # The links in `text` that point at nothing, one entry per spelling:
      # the list `#dangling_link?` reads, for the open note's body and
      # for each note a card quotes, so the two cannot be judged by two
      # rules.
      #
      # `WikiLinks.distinct`'s grouping, one query per link, but keeping
      # every SPELLING of a bound link (P3, plan 188's backlog). A bound
      # link resolves by its id alone, so `[[Foo::D]]` and `[[Bar::D]]`
      # with D dead are one missing note and both dangle -- yet the
      # distinct ref carried only `Foo`, and `#dangling_link?` matches
      # the text as well as the id, so `Bar` drew live. One entry per
      # spelling keeps that matcher as it is (and burl-ff's P1 with it);
      # `#links_out_rows` still lists the id once.
      private def dangling_of(text : String) : Array(DanglingLink)
        found = [] of DanglingLink
        Burl::WikiLinks.extract(text).group_by(&.identity).each_value do |group|
          ref = group.first
          spellings = group.map(&.target).uniq!
          if ref.transclude && (line_id = ref.id)
            # Dangling exactly when its line is gone: `#resolve_ref` looks
            # the id up as a note and would call every embed dangling.
            # This colours the body, card or not.
            spellings.each { |target| found << {ref.id, target, true} } unless embed_source(line_id)
            next
          end
          spellings.each { |target| found << {ref.id, target, false} } unless @notes.resolve_ref(ref)
        end
        found
      end

      # The note holding line `line_id`, or nil when the line is gone.
      private def embed_source(line_id : String) : Burl::Note?
        @notes.blocks.find(line_id).try { |block| @notes.find(block.note_id) }
      end

      # A quoted note's text as its cards read it: its lines joined, as
      # `BodyBlocks.load` builds a buffer, and the body column only for a
      # note with no lines.
      private def embed_source_text(source : Burl::Note) : String
        blocks = @notes.blocks.of(source.id)
        blocks.empty? ? source.body : blocks.join('\n', &.text)
      end

      @embed_links = [] of EmbedLink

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
        # A reaching edge band's part in this column, behind its text
        # (REVIEW 1947 B).
        paint_ground_in("context", reach_panes[:context]) # its ground first (plan 1857 G2)
        paint_reach_bands_in(reach_panes[:context])
        @drawn_backlinks.clear
        @drawn_searches.clear
        @drawn_filters.clear
        @drawn_links_out.clear
        forget_drawn_calls!
        @drawn_guidance_rows.clear
        @drawn_attachments.clear
        # Cleared here rather than in `#draw_tasks_section`, which the
        # early return below can skip entirely: a manifest still holding
        # last frame's counts for a frame with no note selected is
        # exactly the disagreement this recording exists to prevent.
        @drawn_task_counts = ""
        @drawn_task_filter = ""
        @drawn_history.clear
        x = @context_pane_x
        # The column's own edge, drawn like the tree/body divider and
        # stopping where that one does: the footer is one bar across the
        # whole width, and a rule running through it would cut it in two.
        draw_vrule(x, 0, content_h, context_line_color)
        # The rule as a region (#250, ADR-0024 §10 D2): the column
        # `#draw_vrule` fills (at `x - 1`), from the same arguments and
        # through the same `ThinLines` arithmetic, zero-height guard included.
        record_vrule("context.rule", x, 0, content_h)

        draw_context_header(x)
        unless @body_note_id
          draw_context_row(x, context_backlinks_top, CONTEXT_EMPTY, context_section_color)
          return
        end

        # #327: everything below the header scrolls, and the scissor is
        # what makes a partial row at either edge legible instead of
        # missing. It replaces five copies of "refuse to draw anything
        # that would cross `content_h`" -- see `#context_band_visible?`
        # for what those were protecting and why nothing needs protecting
        # any more.
        #
        # The rule and the header are drawn *above* this deliberately:
        # the vrule spans the whole `content_h` and the header does not
        # scroll, so neither belongs inside the viewport band.
        #
        # **The three floating TODO panels need no hoisting out of it**,
        # which is the measurement that let this be one scissor rather
        # than a scissor with exceptions. `#todo_calendar_bounds`,
        # `#todo_tag_panel_bounds` and `#todo_pairs_panel_bounds` all
        # start at `@context_pane_x + CONTEXT_PAD` and are as wide as the
        # column's inner width -- they overhang *downwards*, never left --
        # so this rectangle contains them, and clipping them at the
        # header when their own row has scrolled under it is right rather
        # than a compromise.
        #
        # Scissors do not nest in raylib (`clay_render.cr` states that
        # contract at length), and this one does not need to: `#draw`
        # ends the body pane's before it calls this method.
        Raylib.begin_scissor_mode(x, context_view_top,
          {@window_w - x, 0}.max, context_view_h)

        # The HISTORY side instead of the sections (plan 285 HV2).
        if history_side?
          draw_history_side(x)
          Raylib.end_scissor_mode
          draw_context_scrollbar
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
        # #497 first, in the order `#context_sections` lists them.
        draw_searches_section(x)
        draw_filters_section(x)
        draw_guidance_context_section(x)
        draw_context_section(x, context_backlinks_top, backlinks_section,
          @backlinks.map(&.title), CONTEXT_BACKLINK_MARKER, record: @drawn_backlinks)
        # The one section that is no longer a list of strings -- it has
        # a hit-testable row grid, an armed state and a trailing
        # affordance now, so it draws itself (`app_attachments.cr`)
        # rather than being handed to the primitive below.
        draw_attachments_section(x)
        # D7, real since ticket #1. Resolved links first, then the ones
        # whose text names nothing -- drawn, not hidden, and dimmed to
        # say so (see `#links_out_rows`).
        parts = links_out_row_parts
        draw_context_section(x, context_links_out_top, links_out_section,
          parts.map(&.[0]), CONTEXT_LINK_OUT_MARKER,
          record: @drawn_links_out, dimmed_from: @links_out.size,
          suffixes: parts.map(&.[1]))
        # Plan 185 slice 3 (frames A7, C6): the note's margin as a list.
        draw_annotations_section(x)
        # Plan note 188, slice 6 (frame C4): the citations, by number.
        draw_citations_section(x)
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
        draw_calls_sections(x)
        Raylib.end_scissor_mode
        # Outside the scissor, because the track is chrome about the
        # viewport rather than something inside it -- and because it is
        # drawn at the viewport's own edges, where a scissor's boundary
        # is the least comfortable place to be.
        draw_context_scrollbar
      end

      # The thumb, or nothing at all when the whole column is on screen
      # (the same rule `#draw_settings_scrollbar` keeps since #330).
      #
      # Drawn rather than hit-tested here: the press that moves it is
      # read in `#update_context_scroll_drag`, before the frame is drawn,
      # which is what keeps the offset one fact for the whole frame.
      #
      # `#draw_thin_outline` rather than `Raylib.draw_rectangle_lines`,
      # which is the rule `app_draw.cr` has owned since #326 -- raylib
      # draws that primitive as four line segments on pixel centres and
      # OpenGL resolves the shared corner by the framebuffer's y
      # orientation, so a compositing build and a direct one disagree by
      # one pixel and the golden means only what the renderer that
      # recorded it meant.
      # The CONTEXT bar hides by the theme's flag (`Theme::Behaviour`), like the
      # tree's; whether it was drawn last frame is what a press may hit.
      @context_bar_reveal = TreeBarReveal.new
      @context_bar_shown = false

      # Called with the other bars' forgetting, at the top of `#draw`.
      def forget_context_scrollbar! : Nil
        @context_bar_shown = false
      end

      private def draw_context_scrollbar : Nil
        @context_bar_reveal.advance(frame_seconds)
        @context_bar_shown = @context_bar_reveal.update(@context_scroll.offset, bar_pointer_over?(@panes.context),
          !@context_scroll_grab.nil?, always: !Palette.current.behaviour.autohide_context)
        return unless @context_bar_shown
        return unless track = context_scrollbar_bounds
        x, y, w, h = track
        draw_panel_scrollbar(x, y, w, h, @context_scroll.thumb(h))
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
      # **This section is the reason #327 exists**, and the guard it used
      # to carry is the thing that was wrong.
      #
      # It read `return if top + context_tasks_height > content_h` --
      # both rows or neither -- and the argument for that was real: a
      # heading alone would say only that the note has tasks, which is
      # the one thing the column can already be read for. What made it
      # costly is that it was the *last* section in the column, so it was
      # the first to run out of room, and its all-or-nothing refusal took
      # the counts away entirely rather than pushing them half off. #325
      # measured exactly that on `todo-controls` and `todo-pairs-row`:
      # adding one control row above emptied `task_counts` on both.
      #
      # Per row now, on `#context_band_visible?`, because the reader can
      # scroll: a heading alone at the bottom edge is no longer a section
      # that says nothing, it is a section with more of itself below the
      # fold and a thumb beside it saying so. The two rows are recorded
      # independently for the same reason -- the manifest may only claim
      # what the frame actually inked.
      private def draw_tasks_section(x : Int32) : Nil
        return unless tasks_section_visible?
        top = context_tasks_top
        return unless context_band_visible?(top, context_tasks_height)

        section = tasks_section
        open, done = task_counts
        if context_band_visible?(top, ROW_HEIGHT)
          draw_context_row(x, top, section.header_text,
            context_section_color, CONTEXT_SECTION_FONT_SIZE)
        end
        # A closed chevron takes the counts row and all three lens
        # buttons with it, and `@drawn_task_counts` is left as
        # `#draw_context_pane` cleared it -- the manifest may only claim
        # what the frame inked, which is the rule this method's own
        # header states about the two rows being recorded separately.
        #
        # The count survives on the header (`v TASKS (7)` becomes
        # `> TASKS (7)`), so collapsing this section hides the
        # open/done split and not the fact that the note has tasks.
        return if section.collapsed?
        counts_y = top + ROW_HEIGHT
        if context_band_visible?(counts_y, ROW_HEIGHT)
          @drawn_task_counts = draw_context_row(x, counts_y,
            TaskList.context_counts(open, done), context_text_color)
        end
        draw_tasks_filter_button if tasks_filter_visible?
        draw_matrix_view_button if matrix_view_visible?
        draw_view_menu_button if matrix_view_visible?
      end

      # #296's one button, under the counts.
      #
      # A filled rectangle and a centred label, exactly as
      # `#draw_reflow_row` and `#draw_extension_row` draw theirs, and
      # reusing their colours rather than minting a third pair: this is
      # the same kind of thing they are -- a small chrome control in the
      # CONTEXT column -- and a button here in its own grey would say it
      # was a different kind of thing. `reflow_button_bg_color` is named for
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
        # Wholly inside, not merely overlapping, and this is the rule
        # every *control* in this column keeps while the lists clip per
        # row. A button is a hit target: half of one is a target whose
        # visible half no longer says where the other half is, and
        # `Button#hit?` answers for the rectangle rather than for the
        # pixels, so a clipped one would still take a click aimed at
        # whatever the scissor let through underneath it. The reader
        # scrolls a row further and gets the whole button.
        return unless context_band_inside?(b.y, b.h)
        Raylib.draw_rectangle(b.x, b.y, b.w, b.h, reflow_button_bg_color)
        label = TaskList.filter_label(hide_completed_tasks?)
        label_w = measure_text(label, CONTEXT_SECTION_FONT_SIZE)
        draw_text(label, b.x + (b.w - label_w) // 2,
          b.y + (b.h - CONTEXT_SECTION_FONT_SIZE) // 2,
          CONTEXT_SECTION_FONT_SIZE, reflow_button_text_color)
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
        parts = links_out_row_parts
        return @links_out_rows_joined if parts.same?(@links_out_rows_joined_from)
        @links_out_rows_joined_from = parts
        @links_out_rows_joined = parts.map { |(title, suffix)| title + suffix }
      end

      # `#links_out_rows`, each as the title and the suffix that says what
      # kind of missing it is -- `""` for a resolved link, then
      # ` (new)`, ` (note missing)` or ` (line missing)`. Kept apart for
      # the draw (plan 188's backlog, Obs 2, burl-ff on lane-o3): the
      # column truncates a row to fit, and cutting the WHOLE string ate
      # the suffix first, so in a narrow pane `(new)` and `(note
      # missing)` -- the distinction O3 exists to draw -- read the same.
      # The title is the part that gives, as a filename does in
      # ATTACHMENTS (#343, `Footer.truncate_keeping`).
      @links_out_rows_joined = [] of String
      @links_out_rows_joined_from = [] of {String, String}

      # LINKS OUT's dangling rows: `@dangling_links` less the ones only a
      # recipe fence names (plan 430, ruling C). Separate, because the body
      # colours a dangling link from `@dangling_links` wherever it stands.
      # Written only in this file (burl-seams); `App#reset_to!` empties it
      # through `#forget_links_out_dangling!`.
      @links_out_dangling = [] of DanglingLink

      def forget_links_out_dangling! : Nil
        @links_out_dangling = [] of DanglingLink
      end

      def links_out_row_parts : Array({String, String})
        key = LinksOutRowsKey.new(RaylibWidgets::Fingerprint.of(@links_out),
          RaylibWidgets::Fingerprint.of(@links_out_dangling),
          RaylibWidgets::Fingerprint.of(@embed_links))
        @links_out_rows_memo.get(key) do
          # A link that has started resolving since the last flush, judged
          # by resolution's own rule (#395): under a Unicode fold a
          # resolved `École` hid a dangling `école` that never resolves.
          dangling = @links_out_dangling.reject do |(id, target, _)|
            id.nil? && @links_out.any? { |note| Burl::LinkIdentity.same_target?(note.title, target) }
          end
          # One row per missing target (plan 188's P4): `[[Ghost]]` and
          # `[[ghost]]` share a resolution key, so they name one virtual
          # note (ADR-0030's derived id), and are listed once, as the
          # spelling written first. And one row per dead BOUND id (P3): a
          # bound link's identity is its id, so `[[Foo::D]]` and
          # `[[Bar::D]]` are one missing note, listed as `Foo (note missing)` --
          # `#refresh_dangling_links!` now carries both spellings, which
          # colour the body, and this is where they become one row.
          dangling = dangling.uniq do |(id, target, embed)|
            {id, id ? nil : Burl::LinkIdentity.resolution_key(target), embed}
          end
          # A missing embed is in `@dangling_links` (it colours the body);
          # it is listed from `@embed_links` instead (plan note 188), and a
          # missing line says so rather than `(new)` (frame T4). A live
          # one is among `@links_out` already.
          # Every missing embed, card or not, by its flag (#586): an embed
          # that draws as a `!` and a link is listed nowhere, rather than
          # as a note that does not exist, and a plain link that merely
          # shares an embed's id is no longer hidden with it.
          dangling = dangling.reject { |(_, _, embed)| embed }
          missing = @embed_links.compact_map { |e| {e.target, " (line missing)"} unless e.source }
          # The text half, which is all a dangling link has: its id names
          # nothing here by definition, and `Ref#display` has never
          # included it.
          #
          # **And what would fix it** (O3, Paul's ruling on plan 188,
          # 2026-10-06: "Bar (note missing)"). An unbound `[[Bar]]`
          # resolves by its title, so a new note called Bar fixes it:
          # `(new)`. A bound `[[Bar::D]]` resolves by D alone
          # (`Notes#resolve_ref`), so no note made now can: `(note
          # missing)`, as a dead embed's line says `(line missing)`. Without
          # it the two read as one row written twice.
          @links_out.map { |note| {note.title, ""} } +
            dangling.map { |(id, target, _)| {target, id ? " (note missing)" : " (new)"} } + missing
        end
      end

      # The column header and the rule under it (the mockup's `.hdr`,
      # which is one 22px band with a bottom border -- the same 22px
      # `ROW_HEIGHT` this app already uses, which is the one measurement
      # of the mockup's that needed no scaling at all).
      private def draw_context_header(x : Int32) : Nil
        # `CONTEXT | HISTORY`, the column's two sides (plan 285 HV2,
        # REVIEW 2138 item 1, frame 1), `app_history_pane.cr`.
        draw_context_switch(x)
        # A rectangle rather than `draw_line`, for the reason spelled
        # out at `App#draw_hrule` (#324, #329).
        draw_hrule(x, ROW_HEIGHT, @window_w - x, context_line_color)
        # The header's underline as a region (#250, ADR-0024 §10 D2: edges
        # first), from the same arguments as the draw call above.
        record_hrule("context.header_rule", x, ROW_HEIGHT, @window_w - x)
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
      # `section` carries what used to be the `label` parameter and three
      # things this method used to decide for itself (#493): the count in
      # the heading, whether the chevron is open, and how many of
      # `titles` are drawn. The heading string is
      # `ContextSection#header_text` rather than built here, so the two
      # sections that go through this method and the five that do not all
      # spell a header the same way.

      # #525's GUIDANCE section, first in the column.
      #
      # Drawn through `#draw_context_section` -- the same primitive
      # BACKLINKS and LINKS OUT use -- so the rows, their spacing and
      # their band clipping are one implementation rather than a second
      # that has to be kept in step. The marks are painted afterwards,
      # in the room `#guidance_context_rows` leaves for them, because
      # that primitive draws text and this is the only section with a
      # glyph per row.
      private def draw_guidance_context_section(x : Int32) : Nil
        top = context_guidance_top
        rows = guidance_context_rows
        draw_context_section(x, top, guidance_context_section, rows.map(&.[0]), "",
          record: @drawn_guidance_rows, indents: rows.map(&.[1]))
        guidance_context_marks.each do |(y, accepted)|
          next unless context_band_visible?(y, ROW_HEIGHT)
          draw_guidance_state_mark(x + CONTEXT_PAD, y, accepted)
        end
      end

      # Each row as it is drawn, and how far in its text starts. A note
      # above starts one mark cell in, as its title does in the tree, and
      # its mark is in that cell, where an arrow used to be under it
      # (Paul, 2026-12-22, note 2874, choice A). The from-home mark and the
      # `from above:` label lead nowhere and have no arrow.
      def guidance_context_rows : Array({String, Int32})
        button = guidance_button_row
        guidance_context_titles.map_with_index do |title, i|
          next {"->#{title}", 0} if i == button
          {title, i > button + 1 ? @settings.font_size : 0}
        end
      end

      # The two shapes from the tree gutter, per ancestor row: where each
      # goes and whether it is the accepted one. None in a folded section,
      # which draws no row to put them on (BUG FOLDEDROWS).
      #
      # **The same two shapes, drawn by the same helper**, because a
      # person should learn one vocabulary: a small filled square is
      # accepted, a tall thin bar is not. They differ by shape and
      # size rather than by colour, which is #522's rule, and neither
      # is dimmed -- unaccepted guidance is entirely real.
      def guidance_context_marks : Array({Int32, Bool})
        return [] of {Int32, Bool} if guidance_context_section.collapsed?
        # The button, then `from above:`, so the first ancestor is two
        # rows under the button and the header is one row above the
        # section's first row. Built from the same list the titles are,
        # so a row added to one cannot fall out of step with the other.
        first = context_guidance_top + ROW_HEIGHT * (3 + guidance_button_row)
        guidance_ancestors.map_with_index { |(_, _, accepted), i| {first + i * ROW_HEIGHT, accepted} }
      end

      private def draw_context_section(x : Int32, y : Int32,
                                       section : ContextSection,
                                       titles : Array(String), marker : String,
                                       record : Array(String)? = nil,
                                       dimmed_from : Int32? = nil,
                                       suffixes : Array(String)? = nil,
                                       row_inks : Array(Raylib::Color?)? = nil,
                                       indents : Array(Int32)? = nil) : Nil
        # **Clipped per row now, at both edges** (#327). This used to
        # return outright when the label would land on the footer, and
        # that was right for a column that could not scroll: the label
        # being off the bottom meant every row under it was too. With a
        # scroll offset the label can be off the *top* while its rows are
        # perfectly visible, so a `return` here would delete a section
        # the reader had scrolled to. Each band is asked for itself, and
        # `#draw_context_pane`'s scissor is what keeps the half-rows at
        # either edge inside the column.
        if context_band_visible?(y, ROW_HEIGHT)
          draw_context_row(x, y, section.header_text, context_section_color,
            CONTEXT_SECTION_FONT_SIZE)
        end
        y += ROW_HEIGHT

        # A closed chevron is the header and nothing else. The `record`
        # array is left as the caller cleared it, which is the honest
        # answer on the same terms the per-row clipping below keeps: the
        # manifest may only claim rows the frame actually inked, and a
        # collapsed section inked none.
        return if section.collapsed?

        if titles.empty?
          draw_context_row(x, y, CONTEXT_EMPTY, context_section_color) if context_band_visible?(y, ROW_HEIGHT)
          return
        end

        # `#shown_rows`, not `titles.size` -- the bound is applied here
        # and nowhere else, so the rows drawn and the rows
        # `#context_list_row_at` will resolve a click against are one
        # number from one place.
        titles.first(section.shown_rows).each_with_index do |title, index|
          # Off the bottom: nothing after this row can be visible either,
          # so this one stays a `break`. Off the *top* is a `next`, which
          # is the whole difference a scroll offset makes.
          break if y >= content_h
          if context_band_visible?(y, ROW_HEIGHT)
            dimmed = dimmed_from && index >= dimmed_from
            # Moving the origin also narrows the row: both the pen and
            # `#context_row_width` count from it.
            row_x = x + (indents.try(&.[index]?) || 0)
            # A row with a suffix keeps it whole and gives up the title
            # instead (LINKS OUT's `(new)` / `(note missing)`, plan 188
            # Obs 2), fitted against the width `#draw_context_row` would
            # cut at -- #343's shape for ATTACHMENTS. Without one, the
            # row is the plain string it always was.
            suffix = suffixes.try(&.[index]?) || ""
            text = if suffix.empty?
                     "#{marker}#{title}"
                   else
                     Footer.truncate_keeping(marker, title, suffix, context_row_width(row_x)) do |s|
                       measure_text(s, CONTEXT_FONT_SIZE)
                     end
                   end
            # A row's own ink, where the caller gives one: CALLS draws a
            # verb note in the verb ink and a built-in dimmed (plan 430,
            # VERBLINKS, frame VL-A).
            ink = row_inks.try(&.[index]?) || (dimmed ? context_section_color : context_text_color)
            drawn = draw_context_row(row_x, y, text, ink)
            # `record` therefore holds the rows that were *drawn*, which
            # is what it has always promised and now means something
            # narrower: the visible window, not the whole list. That is
            # the honest reading -- the manifest may not claim ink the
            # frame does not have -- and it is what lets a scrolled
            # scenario assert which rows are on screen.
            record << drawn if record
          end
          y += ROW_HEIGHT
        end

        draw_context_overflow_row(x, y, section)
      end

      # `... N more`, under the bound and above whatever follows.
      #
      # Drawn in the section face rather than the row face, which is the
      # one styling call here worth stating: it is chrome about the list
      # rather than a member of it, the same way the heading above it is,
      # and a row in `context_text_color` would read as a note called "... 7
      # more". `CONTEXT_EMPTY`'s `(none)` already makes that distinction
      # in this column and this follows it.
      private def draw_context_overflow_row(x : Int32, y : Int32,
                                            section : ContextSection) : Nil
        return unless text = section.overflow_text
        return unless context_band_visible?(y, ROW_HEIGHT)
        draw_context_row(x, y, text, context_section_color, CONTEXT_SECTION_FONT_SIZE)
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
        context_list_row_at(context_backlinks_top, backlinks_section.shown_rows, px, py)
      end

      # Which LINKS OUT row is under the pointer, or nil. Indexes
      # `#links_out_rows`, so an index at or past `@links_out.size` is a
      # dangling link.
      def links_out_row_at(px : Int32, py : Int32) : Int32?
        context_list_row_at(context_links_out_top, links_out_section.shown_rows, px, py)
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
        # Rows the draw loop skipped are not there to click: the same
        # `#context_band_visible?` it draws on, asked from the other side
        # so the hit test cannot resolve a row that was never painted.
        #
        # **Both edges since #327**, and `first` already carries the
        # offset -- it is computed from `top`, which came from
        # `#context_backlinks_top`. That is the whole of "the hit tests
        # follow the scroll": nothing here was told about an offset, and
        # nothing here subtracts one.
        return nil unless context_band_visible?(first + index * ROW_HEIGHT, ROW_HEIGHT)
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
        drawn = Footer.truncate(text, context_row_width(x)) { |s| measure_text(s, size) }
        draw_text(drawn, x + CONTEXT_PAD, y + (ROW_HEIGHT - size) // 2, size, color)
        drawn
      end

      # How much room a row of this column gives its text, at the column
      # origin `x` the caller is drawing at.
      #
      # Extracted from `#draw_context_row` above for #343, and the
      # extraction is the whole reason that ticket does not introduce a
      # second copy of this arithmetic. The attachment rows have to
      # *build* their text against this width -- the filename is the
      # elastic part of `outline.md (1.2 KB absent)` and only the caller
      # knows which part that is -- so they need the number before
      # `#draw_context_row` would have computed it. The alternative was
      # `app_attachments.cr` restating `@window_w - CONTEXT_PAD - (x +
      # CONTEXT_PAD)`, which is exactly the shape that drifts: the row
      # would still be drawn by the method below, still be truncated by
      # it, and would silently start being cut twice the day one of the
      # two copies changed.
      private def context_row_width(x : Int32) : Int32
        @window_w - CONTEXT_PAD - (x + CONTEXT_PAD)
      end
    end
  end
end

# The history panel, the column's other side (plan 285 HV2).
require "./app_history_pane"
require "./app_history_version"
require "./app_history_script"
