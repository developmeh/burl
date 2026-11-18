require "./app"

module Burl
  module UI
    # Ticket #338's surface: a **gutter in the body editor** for the
    # conflicts a concurrent write leaves behind, and a three-way for one
    # line opened in place.
    #
    # ## Why this is not `app_conflicts.cr` reused
    #
    # That file's panel is right for what it answers. A drain arrives as
    # an event, queues a batch, and the person sits down afterwards to a
    # list of decisions about a file they were not looking at -- so a
    # centred modal showing one row at a time, with a count, is the
    # honest shape: there is no "in place" to be in.
    #
    # A live-write conflict is the opposite in every one of those. It
    # happens **while somebody is typing, in the note they are typing
    # in**, and the line it is about is on screen. Lifting them out of
    # that into a modal over the whole note would throw away the only
    # context that makes the decision easy -- what the line says, what
    # surrounds it, why they wrote what they wrote. So the mark is where
    # the text is, hovering it shows both versions without committing to
    # anything, and clicking it opens a panel anchored to that line.
    #
    # ## The gutter is only there when there is something in it
    #
    # **Superseded for markdown notes, 2026-10-06 (plan 185 S2a).** Paul
    # ruled the gutter 16px "all the time" for a markdown note, in every
    # mode, so annotations' faint "+" has a home on every line: a
    # markdown note's text now always starts 16px in, and that moved
    # every frame showing one. What follows still holds for every other
    # format, and the reasoning about the mode below holds for both.
    #
    # `#body_gutter_w` is zero for a note with no unresolved rows, so a
    # body's text starts at `@body_pane_x` exactly as it always has and
    # not one pixel of any existing frame moves. That is the tree's own
    # answer one pane over (`#icon_cell_w`, #328: the cell collapses to
    # zero on a row with no icon) rather than a new idea.
    #
    # It is deliberately **not** the rich toolbar's answer
    # (`#rich_toolbar_reserved?`, which reserves its strip
    # unconditionally, in view mode as well as edit). That reservation
    # has to be unconditional because it toggles with the *mode* -- the
    # same note, one moment to the next -- and a body that shifts a row
    # under the pointer puts the caret a line out on mouse-down. This one
    # keys off the note's conflict state, which does not change between
    # looking at a note and editing it, so within a note the gutter is a
    # constant. It changes when a conflict is queued or answered, and
    # both of those are events the person caused and can see.
    #
    # ## One function owns the boundary
    #
    # `#body_text_x` is where body text starts, and the draw path, the
    # click hit-test and the wrap budget all read it. That is ticket
    # #126's rule from the tree (`#title_pen_x` is shared by
    # `#draw_rows` and `#handle_tree_click`) applied here, and it is what
    # stops a gutter from putting every click one column off.
    class App
      # The gutter's width in pixels when it is there at all. Wide enough
      # for the 3px mark and a single digit beside it at the default
      # face; the digit is the number of versions the line carries, which
      # is the one thing a mark cannot say by being present.
      BODY_GUTTER_W = 16
      # The mark itself: a bar rather than a glyph, for the reason
      # `#draw_squiggle` gives about `draw_line` -- a filled rectangle
      # rasterises identically on hardware GL and llvmpipe, and the
      # render suite compares at `MAX_DIFF_PIXELS=0`.
      BODY_MARK_W = 3

      LINE_CONFLICT_MAX_W = 420
      LINE_CONFLICT_PAD   =   8
      LINE_CONFLICT_ROW_H =  20

      private def line_conflict_border_color : Raylib::Color
        Chrome.border
      end

      # Versions listed in the panel before the list is cut off. Eight is
      # far past what anybody will see -- it takes eight concurrent
      # writers colliding on one line without the person answering once
      # -- and it is a bound rather than a guess: the panel is anchored
      # to a line, so an unbounded list would run off the bottom of the
      # pane and the decision would be off screen.
      LINE_CONFLICT_MAX_ROWS = 8

      # How many `line-conflict-take:N` actions exist. One more than
      # `LINE_CONFLICT_MAX_ROWS` because version 0 is *mine* -- the
      # body's own text, which is not a row in the table and is the
      # answer a person gives by declining every incoming version.
      MAX_LINE_CONFLICT_TAKES = LINE_CONFLICT_MAX_ROWS + 1

      # How many `body-conflict:N` actions exist: one per marked line a
      # script can reach, indexed in the order the marks were drawn down
      # the pane. The tree's `todo-toggle:N` family and its bound are the
      # model (`app_todotxt.cr`).
      MAX_BODY_CONFLICT_MARKS = 12

      # A mark as it was drawn, so the hit test answers against the
      # pixels rather than against a recomputation of them. The same
      # contract `@drawn_body_links` keeps, and for the same reason: a
      # second implementation of "where is that mark" is a second answer.
      record DrawnMark,
        block : String,
        versions : Int32,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32 do
        def covers?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      # The open note's unresolved rows, grouped by the block they are
      # anchored to. Refreshed when the buffer is (re)built and when the
      # database moves under it, never per frame: the gutter asks this of
      # every visible line and a query per line per frame is what
      # `Blocks#of` exists to make unnecessary.
      @body_conflicts = {} of String => Array(Burl::WriteConflicts::Pending)
      @drawn_body_marks = [] of DrawnMark
      # The block whose mark the pointer is over, or nil. A block id
      # rather than an index into `@drawn_body_marks`, so a frame that
      # re-lays the pane out cannot leave the hover pointing at a
      # different line.
      @body_conflict_hover : String? = nil
      # The same thing, held down by a script rather than by a pointer.
      #
      # It exists because the obvious implementation does not work and
      # fails in the quietest possible way. `body-conflict-hover:N` sets
      # `@body_conflict_hover` and `BURL_UI_SCRIPT` runs entirely before
      # the first frame -- so `#update_body_conflict_hover`, which runs
      # every frame and asks raylib where the pointer is, unset it again
      # before anything was drawn. The manifest reported `hover: false`,
      # the golden showed no popup, and nothing anywhere said why. That
      # was found by running the scenario, not by reading it.
      #
      # A pin rather than "skip the recompute when scripted" because the
      # two are different claims: this says *the pointer is on this
      # mark*, which is what the frame is a photograph of, and it leaves
      # the real hit test running underneath for every frame of a real
      # session. Nothing a person can do sets it.
      @body_conflict_hover_pinned : String? = nil
      # The line the resolver is open on, and the versions it is showing.
      # A snapshot for `app_conflicts.cr`'s reason: re-reading per frame
      # would renumber the list under the pointer the moment anything
      # landed, so "take 2" would answer a question the person never
      # read.
      @line_conflict_block : String? = nil
      @line_conflict_rows = [] of Burl::WriteConflicts::Pending
      @line_conflict_return = Mode::Tree
      # File-wide, for the footer. The gutter is the surface a person
      # acts through, but a conflict in a note nobody has open is
      # invisible to it, and #338 says out loud that a queue which nags
      # beats one that is silently permanent.
      @queued_write_conflicts = 0

      # --- geometry -----------------------------------------------------

      # Zero unless this note has something to mark, or is markdown (plan
      # 185 S2a, below). See the class
      # comment for why that is safe here and is not safe for the rich
      # toolbar.
      #
      # Plan 185 S2a adds the second tenant: a markdown note reserves the
      # gutter always (Paul, decision 1, 2026-10-06), so a remark mark and
      # the faint "+" have a home on every line and text never jumps when
      # the first remark lands. In every mode, keyed off the note's format
      # and never the mode, on this file's own rule (the class comment) --
      # see `#remark_gutter?`.
      #
      # Plan 409 slice 4 adds the third: a todo.txt list in a file with "What
      # changed" on reserves it too, for its tint and wedge (Q9, T2g (a);
      # `#seen_gutter?`). Keyed off the switch, format and view, never the
      # mode, on the same rule.
      #
      # Plan 430 slice 2 adds the fourth: a recipe note reserves it for its
      # lint bars (`#recipe_gutter?`), by format, never mode, on the same
      # rule.
      def body_gutter_w : Int32
        @body_conflicts.empty? && !remark_gutter? && !seen_gutter? && !recipe_gutter? ? 0 : BODY_GUTTER_W
      end

      # Where body text starts. The one place that answers it -- see the
      # class comment on #126's rule.
      def body_text_x : Int32
        @body_pane_x + body_gutter_w
      end

      # What the wrap may use. `@body_pane_width` minus the gutter, so
      # the right margin stays where `#body_right_margin`'s render rule
      # expects it and a marked note does not wrap a column early *and*
      # overrun.
      def body_text_width : Int32
        @body_pane_width - body_gutter_w
      end

      # --- state --------------------------------------------------------

      # Re-ask the database what this note owes.
      #
      # Called from the three places the answer can change: the buffer
      # being (re)built, an external write landing, and a flush of our
      # own that queued something. Not from `#draw`, which is the whole
      # point of it being a method.
      def refresh_body_conflicts! : Nil
        @queued_write_conflicts = @db.write_conflict_count
        grouped = {} of String => Array(Burl::WriteConflicts::Pending)
        if id = @body_note_id
          @db.write_conflicts_for_note(id).each do |row|
            (grouped[row.block_stable_id] ||= [] of Burl::WriteConflicts::Pending) << row
          end
        end
        @body_conflicts = grouped
        # A hover or an open resolver on a line that has just been
        # answered -- by this app or by anything else holding the file --
        # is a panel describing nothing. Dropped here rather than left to
        # the draw path to notice, because the draw path would have to
        # decide what to do about a mode with no subject.
        @body_conflict_hover = nil unless (b = @body_conflict_hover) && grouped.has_key?(b)
        if (b = @line_conflict_block) && !grouped.has_key?(b)
          close_line_conflict!
        end
      end

      def body_conflict_marks : Int32
        @body_conflicts.size
      end

      def queued_write_conflicts : Int32
        @queued_write_conflicts
      end

      # Where `#goto_next_marked_line!` has got to. A cursor through a
      # walk rather than a selection: it is not persisted, nothing else
      # reads it, and it wraps rather than clamping.
      @marked_walk : Int32 = 0

      # #457: go to the next marked line anywhere in the file.
      #
      # **The footer's count is a number with nowhere to go.** Paul saw
      # "2 marked lines" on `burl.burl` and had to run SQL to find out
      # which notes they were in. `Footer.marked_line_count`'s own
      # comment says the word "marked" is there to say *where to go* --
      # and the only "where" it could offer was "some note, somewhere in
      # this file". With 59 notes that is a search; with a real notebook
      # it is not findable at all.
      #
      # **A walk rather than a listing, and that is a scope decision
      # rather than a shortcut.** `Mode::Conflicts` is a *resolver* --
      # "Merge conflict N of M", one at a time -- not a list, so "list
      # them beside the merge queue" would mean building a panel that
      # does not exist. A walk answers the same question with surfaces
      # that are already here: each stop selects the note in the tree,
      # puts the caret on the line, and leaves the gutter mark and its
      # resolver one click away.
      #
      # **It walks the pending queue and nothing else.** A conflict
      # whose block was deleted is not in it, because
      # `WriteConflicts::SELECT_PENDING` inner-JOINs `blocks` and every
      # reader inherits that -- including the count that sent the person
      # here. That is #456, deliberately not answered: `#sweep!`'s own
      # comment argues a stranded row "was never pending and no count,
      # gutter or resolver has ever offered one", so surfacing one here
      # would reverse a decision that already has a reason under it.
      # #473 is the separate bug where a *note* deletion strands rows
      # without even the `'stranded'` stamp.
      #
      # Nothing is resolved, opened or written. Both answers to a write
      # conflict discard something somebody wrote -- which is why burl's
      # own resolver binds neither to `Enter` -- so this is a way to
      # *find* the decision, never a way to take it.
      def goto_next_marked_line! : Nil
        rows = @db.write_conflicts
        return if rows.empty?

        # One row per incoming *version*, so a line with three versions
        # is three rows and one decision. The walk is over lines,
        # because "2 marked lines" is what the footer counted and a walk
        # that stopped three times on one line would not match the
        # number that sent the person here.
        # `uniq!` rather than `uniq`, which `checks.burl-lint` refuses
        # (`Performance/ChainedCallWithNoBang`): `#map` has already built
        # a fresh array that nothing else holds, so deduplicating it in
        # place costs one allocation less and takes nothing away from
        # anybody. `rows` itself is untouched either way.
        blocks = rows.map(&.block_stable_id).uniq!
        @marked_walk = 0 if @marked_walk >= blocks.size
        block = blocks[@marked_walk]
        @marked_walk += 1

        return unless row = rows.find { |r| r.block_stable_id == block }
        return unless note_id = Burl::Notes.new(@db.db).resolve_stable_id(row.note_stable_id)

        navigate_to!(note_id)
        # Unconditional, for `#open_selected_task!`'s reason: a walk
        # that stays inside one note is the common case, and
        # `#navigate_to!` returns early when the pane already shows it.
        sync_body_to_selection!
        return unless @tree.selected_row

        @mode = Mode::EditBody
        index = Burl::Blocks.new(@db.db).of(note_id).index { |b| b.stable_id == block }
        if index
          line = index.clamp(0, {@body_editor.line_count - 1, 0}.max)
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(line, 0))
        end
        # **Deliberately no transient footer message, and this was
        # measured rather than reasoned.** The obvious thing was to say
        # `marked line 2 of 3 in "Getting started"` the way
        # `.copied_note_ref` acknowledges a clipboard write -- and the
        # first version of this method did. The manifest then showed
        # `footer.marked` missing from the frame: that message goes
        # through `@link_status`, which sits in `#footer_file_details`'
        # `||` chain *ahead of* `Footer.file_details`, so it replaces
        # the very count that was clicked. For 150 frames the target
        # would be gone, which is fine for a one-shot acknowledgement
        # and wrong for a **walk** -- the gesture whose whole point is
        # doing it again.
        #
        # So arrival is reported by the app rather than by a sentence:
        # the tree selects the note (which is the "which note is it in"
        # Paul actually asked), the caret sits on the line, and the
        # gutter mark is beside it. That is more durable than a message
        # that expires, and it leaves the count on screen and clickable
        # for the next step.
      end

      def body_conflict_hover : String?
        @body_conflict_hover
      end

      # The versions this frame is **showing**, whichever surface is
      # showing them: the resolver's line when it is open, the hovered
      # line when only the popup is up, and nothing when the gutter is
      # merely marked.
      #
      # One field rather than two because that is what the manifest is
      # for. A reader that had to know which of two surfaces drew a
      # version in order to find it would be describing burl's
      # implementation rather than the frame -- and the two surfaces
      # answer the same question here, since #338's hover exists
      # precisely so you can see both sides *without* entering the
      # resolver.
      def visible_conflict_versions : Array(Burl::WriteConflicts::Pending)
        return @line_conflict_rows if @mode == Mode::LineConflict
        if block = @body_conflict_hover
          return @body_conflicts[block]? || [] of Burl::WriteConflicts::Pending
        end
        [] of Burl::WriteConflicts::Pending
      end

      # --- the mark -----------------------------------------------------

      # Draws the mark for one visible row, if that row's line carries
      # one. Called from `#draw_body_pane`'s visible-line loop with the
      # row's `y`, and from `#place_structured`'s, because the two
      # renderers must not disagree about whether a line is marked.
      #
      # Only the **first** wrapped segment of a logical line is marked. A
      # paragraph that soft-wraps over four rows is one line with one
      # conflict, and four marks down the gutter would read as four.
      private def draw_body_mark(block : String?, first_segment : Bool, y : Int32) : Nil
        return unless first_segment
        return unless block
        return unless rows = @body_conflicts[block]?
        x = @body_pane_x
        ink = Palette.link_dangling
        Raylib.draw_rectangle(x, y - 2, BODY_MARK_W, ROW_HEIGHT, ink)
        # The count, not a fixed glyph. One version is the common case
        # and reads as "1"; the number is the only thing a mark cannot
        # say by being present, and it is exactly what #338 says a line
        # has to carry -- there can be more than one.
        draw_text(rows.size.to_s, x + BODY_MARK_W + 2, y, @settings.font_size, ink)
        @drawn_body_marks << DrawnMark.new(block: block, versions: rows.size,
          x: x, y: y - 2, w: BODY_GUTTER_W, h: ROW_HEIGHT)
      end

      # The block whose mark is under the pointer, or nil. Answers off
      # the marks as drawn, which is what makes a click and a hover agree
      # with the pixels.
      def body_mark_at(px : Int32, py : Int32) : String?
        @drawn_body_marks.find(&.covers?(px, py)).try(&.block)
      end

      # Per-frame hover, run from `App#update` beside
      # `#update_body_link_cursor` and for the same reason it is run
      # there: it is a property of the pointer rather than of a mode, and
      # computing it inside one mode's arm would make it wink out
      # whenever the person did anything.
      #
      # Blocked under a modal for `#update_body_link_cursor`'s reason --
      # the pointer is over a panel, not over the line the panel covers.
      # The resolver itself is deliberately *not* in that list: it is
      # anchored under the mark it belongs to, and losing the hover the
      # moment it opens would make the panel look like it replaced the
      # thing it is about.
      private def update_body_conflict_hover : Nil
        if @body_conflicts.empty? || (@mode != Mode::LineConflict && !modal_overlay_bounds.nil?)
          @body_conflict_hover = nil
          @body_conflict_hover_pinned = nil
          return
        end
        # The pin wins, and only a script can have set it. Cleared above
        # on the same terms as the hover it stands in for, so a scenario
        # that opens a modal after pinning does not photograph a popup
        # underneath it.
        if pinned = @body_conflict_hover_pinned
          @body_conflict_hover = @body_conflicts.has_key?(pinned) ? pinned : nil
          return
        end
        @body_conflict_hover = body_mark_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # --- the resolver -------------------------------------------------

      # Opens the three-way for one line.
      #
      # It re-reads the block's rows rather than using the grouped
      # snapshot, for the reason `#open_conflicts!` re-reads
      # `merge_conflicts`: the grouped map decides whether to *offer* a
      # mark, and this decides what the panel is *showing*, and only the
      # second may be stale by a frame at the moment somebody commits to
      # a decision.
      def open_line_conflict!(block : String) : Nil
        rows = Burl::WriteConflicts.pending_for_block(@db, block)
        if rows.empty?
          refresh_body_conflicts!
          return
        end
        @line_conflict_block = block
        @line_conflict_rows = rows
        @line_conflict_return = @mode == Mode::EditBody ? Mode::EditBody : Mode::Tree
        @mode = Mode::LineConflict
      end

      # Leaves the panel with the line still marked, which is the whole
      # point of the mark being durable: Escape is not an answer, and
      # nothing here binds one to it. `app_conflicts.cr` argues that for
      # the reintegration resolver -- both answers lose something
      # somebody wrote -- and it is more true here, not less, because
      # this person is mid-sentence.
      def close_line_conflict! : Nil
        @mode = @line_conflict_return if @mode == Mode::LineConflict
        @line_conflict_block = nil
        @line_conflict_rows = [] of Burl::WriteConflicts::Pending
      end

      # Answers the open line. `version` is 0 for mine -- the body's own
      # text, which is not a row -- and 1..N for the incoming versions in
      # the order they arrived.
      #
      # `flush_body!` first, on `#resolve_current!`'s reasoning exactly:
      # by the time this runs the mode is `LineConflict`, so a mode check
      # could never fire, and an unflushed block is a block this write
      # lands *beside* at its old text -- mine loses an edit silently,
      # which is the failure the whole ticket is about, reintroduced one
      # method further down.
      def resolve_line_conflict!(version : Int32) : Nil
        block = @line_conflict_block || return
        return if version < 0 || version > @line_conflict_rows.size

        begin
          flush_body! if @body_autosaver.dirty?
          if version.zero?
            @db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Mine)
          else
            @db.resolve_write_conflict!(block, Burl::WriteConflicts::Resolution::Theirs,
              version: version)
          end
        rescue ex : SQLite3::Exception
          # `#resolve_current!`'s split, and the top half of it: nothing
          # landed, the row is still unanswered, so the panel holds still
          # with the same versions on it and pressing again *is* the
          # retry. Saying so matters here for that method's reason -- a
          # button that silently does nothing is the worst answer to a
          # deliberate act.
          refuse_write!("resolve", cause: ex)
          return
        end
        retract_refusal!("resolve")

        close_line_conflict!
        # The bottom half: the resolution landed and only the view of it
        # can still fail. `#reload_from_disk!` leaves `@reload_incomplete`
        # set by itself when it raises half-way, and
        # `#detect_external_change!` re-runs the whole thing on the next
        # frame off that flag -- so there is nothing here to retry and
        # nothing to tell the person, exactly as `#reload_after_resolution!`
        # concluded for the other queue.
        begin
          @ctl.clear_history! if reload_from_disk!
        rescue SQLite3::Exception
          note_torn_read!
        end
        refresh_body_conflicts!
      end

      # Where the panel goes: under the mark it belongs to, flipped above
      # it when there is no room below, and clamped into the body pane so
      # it is never ink outside a declared region.
      #
      # Anchored to the *drawn* mark rather than recomputed from the
      # line's index, which is what keeps it under the line after a
      # scroll. Falls back to the top of the pane when the marked line
      # has scrolled out of view -- the panel still has to be somewhere,
      # and a decision that has scrolled off screen is worse than one
      # that has moved.
      def line_conflict_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {LINE_CONFLICT_MAX_W, {@body_pane_width - 4, 120}.max}.min
        rows = {@line_conflict_rows.size, LINE_CONFLICT_MAX_ROWS}.min
        # Title, the base line, mine, the versions, and the hint.
        h = LINE_CONFLICT_PAD * 2 + LINE_CONFLICT_ROW_H * (rows + 4)
        h = {h, content_h - 4}.min
        x = @body_pane_x + 2
        mark = @drawn_body_marks.find { |m| m.block == @line_conflict_block }
        y = mark ? mark.y + ROW_HEIGHT : TEXT_TOP
        y = mark.y - h if mark && y + h > content_h - 2
        y = y.clamp(2, {content_h - h - 2, 2}.max)
        {x, y, w, h}
      end

      private def update_line_conflict : Nil
        escaped = dispatch_keys(Keys::Chain::LineConflictCommit) do |row|
          close_line_conflict!
          traced!(row)
          true
        end
        return if escaped
        # Digits, `0` for mine. No Enter, and that is the same refusal
        # `app_conflicts.cr` makes about its own two buttons: every
        # answer here discards something somebody wrote, so there is no
        # defensible default and a resolver whose Enter key silently
        # picks one is the shape of affordance that gets pressed on the
        # way past. A digit takes a row only when that row exists.
        dispatch_keys(Keys::Chain::LineConflictKeys) do |row|
          next false unless row.chord.key.value - Keys::Key::Zero.value <= @line_conflict_rows.size
          fire!(row)
          true
        end
        return unless Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        if row = line_conflict_row_at(mx, my)
          @actions[App.line_conflict_take_action(row)].call
          return
        end
        x, y, w, h = line_conflict_panel_bounds
        close_line_conflict! unless mx >= x && mx < x + w && my >= y && my < y + h
      end

      # Which version row the pointer is on, or nil. Shared by the click
      # handler and the draw path's highlight, #126's rule again.
      private def line_conflict_row_at(px : Int32, py : Int32) : Int32?
        x, y, w, _ = line_conflict_panel_bounds
        return nil unless px >= x && px < x + w
        top = y + LINE_CONFLICT_PAD + LINE_CONFLICT_ROW_H * 2
        shown = {@line_conflict_rows.size, LINE_CONFLICT_MAX_ROWS}.min
        (shown + 1).times do |i|
          row_y = top + LINE_CONFLICT_ROW_H * i
          return i if py >= row_y && py < row_y + LINE_CONFLICT_ROW_H
        end
        nil
      end

      # --- drawing ------------------------------------------------------

      # The hover panel: both versions, without entering a resolver.
      #
      # #338 asks for exactly this and it is worth saying why it is not
      # just the resolver opening on hover. Reading what the other writer
      # said is the cheap half of the decision and wanting it does not
      # mean wanting to decide; a surface that made the two the same
      # thing would make a person open a modal to satisfy curiosity and
      # then have to dismiss it, every time.
      private def draw_body_conflict_hover : Nil
        return if @mode == Mode::LineConflict
        return unless block = @body_conflict_hover
        return unless rows = @body_conflicts[block]?
        return if rows.empty?
        mark = @drawn_body_marks.find { |m| m.block == block }
        return unless mark

        shown = {rows.size, LINE_CONFLICT_MAX_ROWS}.min
        w = {LINE_CONFLICT_MAX_W, {@body_pane_width - 4, 120}.max}.min
        h = LINE_CONFLICT_PAD * 2 + LINE_CONFLICT_ROW_H * (shown + 2)
        x = @body_pane_x + 2
        y = mark.y + ROW_HEIGHT
        y = mark.y - h if y + h > content_h - 2
        y = y.clamp(2, {content_h - h - 2, 2}.max)

        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, line_conflict_border_color)
        # The hover card as a region (#250): it had none, so it could be
        # neither asserted nor decorated. It sits inside the body pane, which
        # is its parent. The card is not `panel.line_conflict` -- that panel
        # draws only in `Mode::LineConflict`, and this card never does.
        # Declared by the card's kit Surface (#571 slice 4), at the point in
        # the draw it always was; the ring below is still recorded here, as
        # every panel's is by its drawer.
        each_kit_surface_region(kit_surface(HostSurface::Id::ConflictHover),
          RaylibCompose::Rect.new(x, y, w, h)) { |name, rx, ry, rw, rh| record_region(name, rx, ry, rw, rh) }
        record_thin_outline("body.conflict_hover.border", x, y, w, h)
        text_w = w - 2 * LINE_CONFLICT_PAD
        row_y = y + LINE_CONFLICT_PAD
        draw_conflict_line(x, row_y, text_w, "mine", rows[0].mine_text, Palette.text)
        row_y += LINE_CONFLICT_ROW_H
        rows.first(shown).each do |row|
          draw_conflict_line(x, row_y, text_w, "#{row.number} #{row.origin.label}",
            row.theirs_text, Palette.link_dangling)
          row_y += LINE_CONFLICT_ROW_H
        end
        draw_text("click to resolve", x + LINE_CONFLICT_PAD, row_y,
          MENU_FONT_SIZE, Palette.muted)
      end

      # The resolver. Same list the hover shows, with mine given the
      # number `0` so the four answers to a three-version line are four
      # rows of one list rather than a row and three buttons -- which is
      # the N-way part made visible. Buttons would have to be laid out
      # per version and would run out of panel at three.
      private def draw_line_conflict : Nil
        return unless block = @line_conflict_block
        rows = @line_conflict_rows
        x, y, w, h = line_conflict_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, line_conflict_border_color)
        record_thin_outline("panel.line_conflict.border", x, y, w, h)
        text_w = w - 2 * LINE_CONFLICT_PAD

        title =
          if rows.size == 1
            "1 incoming version"
          else
            "#{rows.size} incoming versions"
          end
        # Short, and truncated anyway. The panel is anchored to a line
        # rather than centred on the window, so its width is the *body
        # pane's* minus a few pixels -- about 240 at 800x450 with a tree
        # pane open. The title this replaces read "Line conflict - 2
        # incoming versions" and ran off the right edge in the first
        # frame it was ever photographed in, losing the number it exists
        # to say. What it names is obvious from where it is drawn: under
        # the mark, on the line.
        draw_text(
          Footer.truncate(title, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + LINE_CONFLICT_PAD, y + LINE_CONFLICT_PAD,
          MENU_FONT_SIZE, Palette.text)
        row_y = y + LINE_CONFLICT_PAD + LINE_CONFLICT_ROW_H
        draw_conflict_line(x, row_y, text_w, "was", rows[0].base_text || "(none)",
          Palette.muted)
        row_y += LINE_CONFLICT_ROW_H

        hovered = line_conflict_row_at(Raylib.get_mouse_x, Raylib.get_mouse_y)
        shown = {rows.size, LINE_CONFLICT_MAX_ROWS}.min
        (shown + 1).times do |i|
          if hovered == i
            Raylib.draw_rectangle(x + 1, row_y - 2, w - 2, LINE_CONFLICT_ROW_H, HIGHLIGHT)
          end
          if i.zero?
            draw_conflict_line(x, row_y, text_w, "0 mine", rows[0].mine_text, Palette.text)
          else
            # `sent` / `saved` rather than a bare "theirs" (#338's
            # attribution requirement): both are somebody else's, and
            # which of the two ways it got here is most of what makes an
            # unfamiliar line explicable instead of alarming.
            row = rows[i - 1]
            draw_conflict_line(x, row_y, text_w, "#{i} #{row.origin.label}",
              row.theirs_text, Palette.link_dangling)
          end
          row_y += LINE_CONFLICT_ROW_H
        end
        draw_text("Esc leaves the mark", x + LINE_CONFLICT_PAD, row_y,
          MENU_FONT_SIZE, Palette.muted)
        # Named so a reader of this file can see the panel is about one
        # block and not about the note; nothing else needs the value.
        _ = block
      end

      # One `label  text` row, the label in the muted ramp and the text
      # truncated to what is left. Shared by the hover and the resolver
      # so the two cannot describe the same version differently, which
      # would be the worst possible bug in a surface whose entire job is
      # showing somebody two strings.
      private def draw_conflict_line(x : Int32, y : Int32, text_w : Int32,
                                     label : String, text : String,
                                     ink : Raylib::Color) : Nil
        draw_text(label, x + LINE_CONFLICT_PAD, y, MENU_FONT_SIZE, Palette.muted)
        label_w = measure_text("0 theirs", MENU_FONT_SIZE) + 6
        draw_text(
          Footer.truncate(text, text_w - label_w) { |s| measure_text(s, MENU_FONT_SIZE) },
          x + LINE_CONFLICT_PAD + label_w, y, MENU_FONT_SIZE, ink)
      end

      # --- scripting ----------------------------------------------------

      # `body-conflict:N` -- open the resolver on the Nth marked line, in
      # the order the marks were drawn down the pane. Indexed rather than
      # named by block id because a `stable_id` is minted at run time and
      # a scenario cannot know one.
      def self.body_conflict_action(index : Int32) : String
        "body-conflict:#{index}"
      end

      # `line-conflict-take:N` -- answer the open line with version N, 0
      # being mine.
      def self.line_conflict_take_action(index : Int32) : String
        "line-conflict-take:#{index}"
      end

      # `body-conflict-hover:N` -- put the pointer's hover on the Nth
      # marked line without a pointer.
      #
      # This exists because `BURL_UI_SCRIPT` dispatches into
      # `#build_actions` and never touches raylib's mouse pipeline, so a
      # render scenario is structurally unable to hover anything. It is a
      # way to *photograph* the hover, not a way to test that hovering
      # works -- that took a real pointer, and the commit that added this
      # says what it found.
      def self.body_conflict_hover_action(index : Int32) : String
        "body-conflict-hover:#{index}"
      end

      # The block a scripted index names: the Nth marked line of the open
      # note, in reading order down the pane.
      #
      # **Off `@body_conflicts` rather than off `@drawn_body_marks`, and
      # the difference is not a preference.** `BURL_UI_SCRIPT` replays
      # its whole action list *before the first frame is drawn*, so at
      # the moment `body-conflict:0` runs nothing has been drawn and the
      # drawn list is empty -- every scripted index resolved to nil, in
      # silence, and the scenario photographed the state it was trying to
      # leave. The model is populated by `#refresh_body_conflicts!`,
      # which the step that queues the conflict has already called.
      #
      # The two orders agree by construction where both exist:
      # `WriteConflicts.pending_for_note` orders by the block's ordinal
      # and Crystal's `Hash` keeps insertion order, which is the order
      # `#draw_body_mark` walks the pane in. The model is simply the one
      # that is also there before anything has been painted.
      def marked_block(index : Int32) : String?
        @body_conflicts.keys[index]?
      end

      # `remote-write:row:text` -- a second writer rewrites one line of
      # the open note, from the version *this buffer* was loaded at.
      #
      # `app_script.cr`'s dispatch carries the argument for why a
      # scenario reaches the real `Notes#merge_body` rather than
      # inserting a row. Two details of the order here are the whole of
      # whether it produces a collision at all, and both are easy to
      # write the other way round:
      #
      # - **the base is snapshotted before the flush.** `#flush_body!`
      #   re-reads `@body_base` from the rows it just wrote, so taking it
      #   afterwards would hand the merge a base equal to the live text
      #   -- "only the buffer moved", the ordinary edit, no conflict.
      # - **the flush happens before the merge.** The collision branch
      #   needs both sides moved since base, so the person's typing has
      #   to be in `blocks` when the remote write lands.
      #
      # A row past the end of the base is a no-op rather than an error:
      # the scenario is naming a line, and a scenario that names one the
      # note does not have should fail on its `.rules` with an empty
      # gutter, not on a raise inside a frame.
      def script_remote_write!(row : Int32, text : String) : Nil
        id = @body_note_id || return
        base = @body_base.dup
        return if row < 0 || row >= base.size
        flush_body!
        lines = base.map(&.text)
        lines[row] = text
        @notes.merge_body(id, Burl::Blocks.join(lines), base)
        refresh_body_conflicts!
      end
    end
  end
end
