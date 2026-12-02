require "./app"
require "./app_conflict_card"
require "./app_conflict_notice"
require "./app_conflict_chip"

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
    # the text is, and clicking it unfolds a card under that line with
    # every version whole (plan 2052 S2, `app_conflict_card.cr`).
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
      # The gutter's width in pixels when it is there at all: the 3px mark
      # at its left edge, and the card's triangle in its right half.
      BODY_GUTTER_W = 16
      # The mark itself: a bar rather than a glyph, for the reason
      # `#draw_squiggle` gives about `draw_line` -- a filled rectangle
      # rasterises identically on hardware GL and llvmpipe, and the
      # render suite compares at `MAX_DIFF_PIXELS=0`.
      BODY_MARK_W = 3

      # Incoming versions a digit key can take. The card shows every
      # version with no cap (plan 2052 S2); only the keys stop here, at
      # the digits there are. Eight is far past what anybody will see: it
      # takes eight concurrent writers colliding on one line without the
      # person answering once.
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
      # The line whose card is unfolded, and the versions it is showing.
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
        note_conflict_notice!(!grouped.empty?)
        # An unfolded card on a line that has just been answered -- by
        # this app or by anything else holding the file -- is a card
        # describing nothing. Folded here rather than left to the draw
        # path to notice, because the draw path would have to decide what
        # to do about a mode with no subject.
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
      # Plan 2052 S8 took the footer's "N marked lines" away; S4's
      # conflicts chip runs this walk until the Conflicts view (S7) is
      # what it opens.
      #
      # **The footer's count is a number with nowhere to go.** Paul saw
      # "2 marked lines" on `burl.burl` and had to run SQL to find out
      # which notes they were in. The footer field's own comment said
      # the word "marked" was there to say *where to go* --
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

      # The versions the unfolded card is showing, or none.
      def visible_conflict_versions : Array(Burl::WriteConflicts::Pending)
        @mode == Mode::LineConflict ? @line_conflict_rows : [] of Burl::WriteConflicts::Pending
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
        # The card's triangle in the gutter's right half, pointing down
        # while this line's card is unfolded (plan 2052 S2, frame cl-3a).
        # It takes the place the version count had: the count is now the
        # card's first words, "2 versions of this line".
        draw_conflict_triangle(y - 2 + ROW_HEIGHT // 2, @line_conflict_block == block)
        @drawn_body_marks << DrawnMark.new(block: block, versions: rows.size,
          x: x, y: y - 2, w: BODY_GUTTER_W, h: ROW_HEIGHT)
      end

      # The block whose mark is under the pointer, or nil. Answers off
      # the marks as drawn, which is what makes a click and a hover agree
      # with the pixels.
      def body_mark_at(px : Int32, py : Int32) : String?
        @drawn_body_marks.find(&.covers?(px, py)).try(&.block)
      end

      # --- the resolver -------------------------------------------------

      # Unfolds one line's card (plan 2052 S2), which takes the keys.
      #
      # It re-reads the block's rows rather than using the grouped
      # snapshot, for the reason `#open_conflicts!` re-reads
      # `merge_conflicts`: the grouped map decides whether to *offer* a
      # mark, and this decides what the card is *showing*, and only the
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

      # Folds the card with the line still marked, which is the whole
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
          # landed, the row is still unanswered, so the card holds still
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

      # While a card is unfolded it has the keys and the presses. Escape
      # folds it; a digit takes that version, 0 for mine, only when the
      # card has it. No Enter, and that is `app_conflicts.cr`'s refusal
      # about its own two buttons: every answer here discards something
      # somebody wrote, so there is no defensible default.
      #
      # A press on a choice answers; a press elsewhere on the card does
      # nothing; a press anywhere else folds the card, the mark included,
      # so a click on the mark both opens and folds. The wheel scrolls the
      # body, because a long version can make the card taller than the
      # pane.
      private def update_line_conflict : Nil
        escaped = dispatch_keys(Keys::Chain::LineConflictCommit) do |row|
          close_line_conflict!
          traced!(row)
          true
        end
        return if escaped
        dispatch_keys(Keys::Chain::LineConflictKeys) do |row|
          next false unless row.chord.key.value - Keys::Key::Zero.value <= @line_conflict_rows.size
          fire!(row)
          true
        end
        wheel = Raylib.get_mouse_wheel_move
        @body_scroll.scroll(-(wheel * 3).to_i) unless wheel == 0
        return unless Raylib.mouse_button_pressed?(Raylib::MouseButton::Left)
        mx = Raylib.get_mouse_x
        my = Raylib.get_mouse_y
        if choice = conflict_choice_at(mx, my)
          @actions[App.line_conflict_take_action(choice.version)].call
          return
        end
        close_line_conflict! unless conflict_card_at?(mx, my)
      end

      # --- scripting ----------------------------------------------------

      # `body-conflict:N` -- unfold the card of the Nth marked line, in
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
        before = @db.db.scalar("SELECT coalesce(max(id), 0) FROM write_conflicts").as(Int64)
        @notes.merge_body(id, Burl::Blocks.join(lines), base)
        # The card prints when a version arrived, so a scenario pins it to
        # the harness's clock, as `#pinned_remark_at` pins a remark's.
        if at = pinned_remark_at
          @db.db.exec("UPDATE write_conflicts SET created_at = ? WHERE id > ?", at, before)
        end
        refresh_body_conflicts!
      end
    end
  end
end
