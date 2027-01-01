require "./app"
# The footer bell, which `#refresh_seen!` counts for (plan 369 slice 2).
require "./app_bell"

module Burl
  module UI
    # "What changed since you looked" (plan 409 slice 4, ADR-0053).
    #
    # Leaving a note counts as looking at it (Paul, 2026-10-14, Q1), so the
    # selection moving off a note records it, through `Burl::Seen#mark!`,
    # which writes nothing unless the file's `changes_enable` switch is on.
    # Off is the default, and with it off every frame is today's (S1).
    #
    # What is drawn, each to an approved frame on note 409:
    #
    # - **F1 option b / F7**: a note with unseen changes has its tree title
    #   in bold, until you leave it (`app_draw.cr`).
    # - **F2g (c)**: in the source view, an added or changed line's gutter
    #   is tinted green behind its marks; **F2g-removed (c)**: a red wedge
    #   left of the gutter, pointing in, where lines were removed.
    # - **F4a / F4b**: reading, a "changes" chip left of nav and src
    #   switches on the changes view, read-only, removed lines in place
    #   (`app_seen_view.cr`).
    # - The footer counts them, after any remark count.
    #
    # **Line marks are for markdown and todo.txt's plain list** (Paul,
    # 2026-10-14: the ruling via the coordinator, then Q9 approving the list
    # frames T2g (a), T4a and T4b). Every other format and view -- the
    # matrix, the calendar, richtext, code -- shows only that the note
    # changed: the bold title and the footer count, and no chip. In a file
    # with the switch on, a todo.txt list reserves markdown's 16 px gutter
    # whether or not the note changed (`#seen_gutter?`), so its text does
    # not move from one note to the next.
    @[Part("window")]
    class App
      # The switch, read back on every refresh rather than per frame.
      @seen_on = false
      # Every note with unseen changes, for the tree's bold titles.
      @seen_unseen = Set(Int64).new
      # The open note's changes, or nil for "draw no marks"
      # (`Seen#changes`' three reasons).
      @seen_changes : Array(Burl::Seen::Change)? = nil
      # F4b: the changes view is on. Only ever true while the chip is
      # offered (`#changes_chip?`).
      @changes_view = false
      # Bumped by a refresh that changed what the open note's marks draw
      # from -- the switch, its changes, the view -- so the reading view's
      # memo can name it. Not by every refresh: one runs for each outside
      # write, and a bump re-lays out the whole note (BUG REPARSE, note
      # 815). `@seen_unseen` is left out: it bolds tree titles, and a
      # first write to another note adds that note to it.
      @seen_generation = 0
      # The diffs, kept by the two versions they compare (`Seen::Memo`), so a
      # refresh re-diffs only notes whose hash moved since the last one.
      @seen_memo = Burl::Seen::Memo.new
      # How long the open note has been open, so a leave counts as a look
      # only after Paul's dwell (`SeenDwell`).
      @seen_dwell = SeenDwell.new
      # `footer.changes` as drawn, for the click (`#in_footer_changes?`).
      @footer_changes_bounds : Tuple(Int32, Int32, Int32, Int32)? = nil
      # The tree titles this frame drew bold, for the manifest (`app_draw.cr`).
      @drawn_unseen_titles = [] of String

      # Re-asks the file. Called wherever `#refresh_body_remarks!` is --
      # the buffer being (re)built, which is also the leave, an external
      # write landing, and a flush of our own -- and after the switch is
      # flipped. Never from `#draw`: it diffs.
      #
      # A refused read keeps the last answer: the marks are a hint, and a
      # frame that dropped them for one locked read would flicker.
      def refresh_seen! : Nil
        # A write can bring rows the author card has to read again.
        forget_author_card!
        before = {@seen_on, @seen_changes, @changes_view}
        seen = Burl::Seen.new(@db.db, @notes, memo: @seen_memo)
        @seen_on = seen.enabled?
        if @seen_on
          adopt_seen_switch!(seen)
          catch_up_seen!(seen)
          unseen = seen.unseen_ids
          @seen_unseen = unseen.to_set
          @seen_changes = @body_note_id.try { |id| seen.changes(id) }
          # Before the sweep, so the diffs the bell's rows ask for are kept.
          refresh_bell!(seen, unseen)
          @seen_memo.sweep!
        else
          @seen_unseen = Set(Int64).new
          @seen_changes = nil
          refresh_bell!(seen, nil)
        end
        @changes_view = false unless changes_chip?
        @seen_generation += 1 if before != {@seen_on, @seen_changes, @changes_view}
      rescue SQLite3::Exception
      end

      # A switch that arrived on by a drain, an import or a checkout is
      # adopted before anything is diffed (Paul's Q11 (b)). Never waits for
      # the lock, as `#record_note_seen!` does not: a busy file is adopted
      # at the next refresh, and this one reads on.
      private def adopt_seen_switch!(seen : Burl::Seen) : Nil
        Burl::WriteTransaction.with_busy_timeout(0) { seen.adopt! }
      rescue SQLite3::Exception
      end

      # Whether the tree draws this note's title bold (F1 option b).
      def unseen_note?(id : Int64) : Bool
        @seen_unseen.includes?(id)
      end

      # Whether this note's lines are marked, rather than only the fact
      # that it changed (see the class comment).
      def seen_line_marks? : Bool
        @body_format == "markdown" || todo_list_marks?
      end

      # A todo.txt note drawn as its plain list -- not the matrix or the
      # calendar, which Q9 left without line marks.
      private def todo_list_marks? : Bool
        @body_format == Burl::Tasks::FORMAT && !matrix_view? && !calendar_view?
      end

      # T2g (a): with the switch on, a todo.txt list reserves the gutter
      # markdown always has, changed or not. Markdown's own is
      # `#remark_gutter?`'s.
      def seen_gutter? : Bool
        @seen_on && todo_list_marks?
      end

      def seen_change_count : Int32
        @seen_changes.try(&.size) || 0
      end

      # F4a: the chip is offered on a note with unseen changes, while
      # reading it, and only where lines are marked. Not over a shown
      # reference or the Updates view, neither of which is this note's body.
      def changes_chip? : Bool
        seen_line_marks? && !editing_body? && @shown.nil? && !updates_shown? && !to_accept_page_shown? && seen_change_count > 0
      end

      # On, and only while the chip is offered: entering the source view,
      # or anything else that withdraws the chip, turns the view off rather
      # than leaving it to come back on its own (F4b: "typing, or src,
      # turns it off").
      def changes_view? : Bool
        @changes_view = false unless changes_chip?
        @changes_view
      end

      # The chip, clicked, or the `toggle-changes` action. Off wherever
      # the chip is not offered, so a key cannot turn on a view nothing
      # on screen would explain.
      def toggle_changes_view! : Nil
        @changes_view = changes_chip? && !@changes_view
      end

      # On, where the chip is offered: a note opened from the bell's popup
      # opens with its changes shown (plan 369 slice 2, U4).
      def show_changes_view! : Nil
        @changes_view = changes_chip?
      end

      # The footer's clause, or nil for none (F2g, F4a, F4b). In the source
      # view of a marked note it says what the marks say, "2 changed - 1
      # removed"; reading, it counts lines, as the chip shows them. A note
      # whose lines are not marked counts the way reading does.
      def seen_footer_text : String?
        # Not over plan 369 slice 3's Updates view (U6): the note is hidden.
        return nil if updates_shown? || to_accept_page_shown?
        changes = @seen_changes || return nil
        return nil if changes.empty?
        if editing_body? && seen_line_marks?
          removed = changes.count(&.kind.removed?)
          changed = changes.size - removed
          parts = [] of String
          parts << "#{changed} changed" if changed > 0
          parts << "#{removed} removed" if removed > 0
          "#{parts.join(Footer::SEPARATOR)} since you looked"
        else
          count = changes.size == 1 ? "1 change" : "#{changes.size} changes"
          "#{changes_view? ? "showing " : ""}#{count} since you looked"
        end
      end

      def footer_changes_drawn(rect : RaylibCompose::Rect?) : Nil
        @footer_changes_bounds = rect.try(&.to_tuple)
      end

      def in_footer_changes?(px : Int32, py : Int32) : Bool
        return false unless b = @footer_changes_bounds
        x, y, w, h = b
        px >= x && px < x + w && py >= y && py < y + h
      end

      # --- the source gutter (F2g (c), F2g-removed (c)) --------------------

      # The removed lines' wedge: x 400-405 on the frame, the gutter's first
      # six pixels, pointing in at the text, `SEEN_WEDGE_H` tall and centred
      # on the boundary the removed lines were at. F2g-removed drew it at
      # 394-399, left of the pane, where the body's scissor clips it away
      # and `pane_gap_clear` forbids ink; Paul moved it here (2026-10-14).
      #
      # Drawn after the rows, so over a neighbouring line's tint where the
      # two meet.
      SEEN_WEDGE_W =  6
      SEEN_WEDGE_H = 11

      # The ids of this note's added and changed lines, for the tint. Empty
      # for a note whose lines are not marked.
      private def seen_tinted_ids : Set(String)
        return Set(String).new unless seen_line_marks?
        changes = @seen_changes || return Set(String).new
        changes.reject(&.kind.removed?).map(&.stable_id).to_set
      end

      # The tint behind one visible row's gutter, first on the row so the
      # conflict bar, its count and the remark mark draw over it. Every
      # wrapped segment of the line: the line changed, not its first row.
      #
      # From two pixels left of the gutter to where the text starts,
      # x 398-415 on the frame (the gutter is 400-415).
      private def draw_seen_tint(wl : RaylibWidgets::TextEditor::WrappedLine, y : Int32, tinted : Set(String)) : Nil
        return if tinted.empty? || body_gutter_w.zero?
        id = @body_editor.line_id(wl.logical_row) || return
        return unless tinted.includes?(id)
        x = @body_pane_x - REMARK_TINT_LEAD
        w = body_text_x - x
        Raylib.draw_rectangle(x, y - 2, w, ROW_HEIGHT, Palette.seen_added_band)
        record_region("body.seen_tint", x, y - 2, w, ROW_HEIGHT)
        # The source view's author card is asked for here, on the tint only
        # and never over the text being edited (1097's legend for
        # j4-changes-view-authors; app_author_card.cr).
        note_seen_row_drawn(id, x, y - 2, w, ROW_HEIGHT) # rule:sourcecardrow
      end

      # The removed lines' wedges, after the rows: one per place lines
      # were removed, however many went, on the boundary under the line
      # each removal now sits after, or above the first line for a removal
      # before every line.
      #
      # Columns of 1 px rectangles narrowing to the point, for
      # `#draw_squiggle`'s reason: a triangle rasterises differently
      # between hardware GL and llvmpipe, and goldens compare exactly.
      private def draw_seen_wedges(wrapped : Array(RaylibWidgets::TextEditor::WrappedLine), rows : BodyRows) : Nil
        return unless seen_line_marks?
        changes = @seen_changes || return
        anchors = changes.select(&.kind.removed?).map(&.after).uniq!
        return if anchors.empty? || body_gutter_w.zero?
        x0 = @body_pane_x
        anchors.each do |after|
          boundary = seen_boundary_y(after, wrapped, rows) || next
          SEEN_WEDGE_W.times do |col|
            half = (SEEN_WEDGE_H // 2) * (SEEN_WEDGE_W - col) // SEEN_WEDGE_W
            Raylib.draw_rectangle(x0 + col, boundary - half, 1, 2 * half + 1, Palette.seen_removed)
          end
          record_region("body.seen_removed", x0, boundary - SEEN_WEDGE_H // 2, SEEN_WEDGE_W, SEEN_WEDGE_H)
        end
      end

      # The y of the boundary under `after`'s last wrapped row, or above
      # the first row when `after` is nil. Nil when that boundary is
      # scrolled out of the pane, or names a line the buffer no longer has
      # (the diff is of the saved note, and the buffer may be ahead of it).
      private def seen_boundary_y(after : String?, wrapped : Array(RaylibWidgets::TextEditor::WrappedLine), rows : BodyRows) : Int32?
        v = if after
              last = nil
              wrapped.each_with_index do |wl, i|
                last = i if @body_editor.line_id(wl.logical_row) == after
              end
              rows.visual_of(last || return nil) + 1
            else
              rows.visual_of(0)
            end
        return nil if v < @body_scroll.offset || v > @body_scroll.offset + body_visible_rows
        rows.y_of(v, @body_scroll.offset, body_text_top) - 2
      end

      # The manifest's `seen` object: whether the switch is on, how many
      # lines of the open note changed, whether the changes view is on, and
      # the titles the tree drew bold -- as drawn, so a frame that bolded a
      # note the rule did not name fails, and a rule naming a note this
      # frame did not bold fails too. The tint and the wedge are regions
      # (`body.seen_tint`, `body.seen_removed`, `body.seen_change`).
      private def manifest_seen(j : JSON::Builder) : Nil
        j.field "seen" do
          j.object do
            j.field "on", @seen_on
            j.field "changes", seen_change_count
            j.field "view", changes_view?
            j.field "unseen" { j.array { @drawn_unseen_titles.each { |t| j.string t } } }
          end
        end
      end

      # --- the switch (S1) ---------------------------------------------------

      # Turns "what changed since you looked" on or off for this file:
      # S1's row in Settings' "This file" section, and the
      # `enable-changes`/`disable-changes` actions.
      #
      # On is `Seen#enable!`, which records every note as seen, now, on
      # this machine (Paul, Q6 (b)) -- never the bare file setting, which
      # would switch it on with no baseline (ADR-0053 §5).
      #
      # **Tells the autosaver**, as `#set_guidance_enabled!` does and for
      # its reason: the switch is a change to the file somebody made on
      # purpose, and "saved" over it would be false. Q7's "no autosave" is
      # about recording a look, which this is not.
      def set_changes_enabled!(on : Bool) : Nil
        seen = Burl::Seen.new(@db.db, @notes)
        on ? seen.enable! : seen.disable!
        @tail_autosaver.edited
        refresh_seen!
      end

      def changes_enabled? : Bool
        @seen_on
      end

      # --- recording a look -------------------------------------------------

      # The note the selection is leaving: record that this machine has
      # seen it as it is now, and close its changes view (F7).
      #
      # **No autosave is armed** (Paul, 2026-10-14, Q7): the footer does not
      # move on a note change. That costs nothing durable, which Q7 wrongly
      # said it did: `mark!` commits its own transaction to the WAL, and a
      # look survives SIGKILL with no save (ADR-0053 §6, measured on the
      # real display).
      #
      # Refused at once rather than waiting out SQLite's busy_timeout inside
      # the frame (`with_busy_timeout(0)`, Bind's reason, plan 186 note
      # 390). A refusal of any kind -- a held lock, a newer or held-elsewhere
      # file -- is swallowed: a look not recorded is a hint lost, and the
      # next leave records it.
      private def record_note_seen!(note_id : Int64?) : Nil
        @changes_view = false
        id = note_id || return
        # Passing a note is not looking at it (Paul, 2026-10-14).
        return unless @seen_dwell.looked?(id)
        Burl::WriteTransaction.with_busy_timeout(0) { Burl::Seen.new(@db.db, @notes).mark!(id) }
      rescue SQLite3::Exception
      end

      # The `remote-create:<title>:<body>` script step: an outside write that
      # creates a top-level note, as `burl_note_create` does -- REVIEW 1135
      # item 4's fixture, a note created since you looked. Then the
      # external-change reload, as `#script_remote_lines!` does, and the
      # refresh the counts read from.
      # `remote-create-todo:<title>[:<body>]`: the same, a todo.txt note.
      def script_remote_create_todo!(title : String, body : String) : Nil
        flush_body!
        @notes.create(nil, title, body: body, format: Burl::Tasks::FORMAT)
        reload_from_disk!
        refresh_seen!
      end

      def script_remote_create!(title : String, body : String) : Nil
        flush_body!
        @notes.create(nil, title, body: body)
        reload_from_disk!
        # The open note did not change, so no buffer rebuild refreshes it.
        refresh_seen!
      end

      # The `remote-create-as:<stable id>:<title>:<body>` script step: an
      # outside write that creates a top-level note under the given id, and
      # rehashes the file. Run in a fork, with the id of a note home holds
      # outside it, it builds a fork file holding that note: the fixture for
      # the import preview's rows under "outside the fork" (plan 280,
      # PREVIEWGAPS), which no key can make. Then the reload and refresh, as
      # `#script_remote_create!` does.
      def script_remote_create_as!(stable_id : String, title : String, body : String) : Nil
        flush_body!
        taken = @db.db.query_one?("SELECT title FROM notes WHERE stable_id = ?", stable_id, as: String)
        raise ArgumentError.new("remote-create-as: this file already holds #{taken.inspect} under #{stable_id}") if taken
        made = @notes.create(nil, title, body: body)
        @db.db.exec("UPDATE notes SET stable_id = ? WHERE id = ?", stable_id, made.id)
        @db.merkle.rebuild!
        reload_from_disk!
        refresh_seen!
      end

      # The `remote-insert:<row>:<text>`, `remote-set:<row>:<text>` and
      # `remote-remove:<row>` script steps: an outside write to the saved
      # note's line `row` **by identity**, every other line keeping its id
      # -- what `burl_note_insert_lines`, `burl_note_set_line` and
      # `burl_note_replace_lines` do, and so what an agent changing a note
      # does. Insert goes after `row`, -1 for the top.
      #
      # `remote-write:` and `remote-delete:` are positional against a base,
      # so a line split or removed moves the id of every line below it,
      # which a diff by line reads as every line below it changed: right
      # for #338's conflicts, and the wrong fixture here. Then the
      # external-change reload, as `#script_remote_delete!` does.
      def script_remote_lines!(op : String, row : Int32, text : String) : Nil
        id = @body_note_id || return
        flush_body!
        lines = @notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
        return if row < -1 || row >= lines.size || (row < 0 && !op.starts_with?("insert"))
        case op
        when "insert" then lines.insert(row + 1, {nil.as(String?), text})
        when "insert-as"
          # `<id>|<text>`: a line whose identity the scenario pins, for a frame that draws a link to it.
          pinned, _, words = text.partition('|')
          lines.insert(row + 1, {pinned.as(String?), words})
        when "set" then lines[row] = {lines[row][0], text}
        else            lines.delete_at(row)
        end
        @notes.set_body_lines(id, lines)
        reload_from_disk!
      end
    end
  end
end
