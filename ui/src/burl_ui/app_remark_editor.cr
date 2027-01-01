require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # Plan 185 S2d's core: typing a remark under a line (frames C3 and
      # C5, approved 2026-10-04). The card it sits in is S2c's
      # (`app_annotations.cr`, lane-ann2c); this file is the editor, its
      # keys, its clicks, and the write.
      #
      # ## What was ruled
      #
      # - **One way to add** (Paul, 2026-10-04): every open card ends in
      #   `+ add remark`, which is replaced in place by this editor and
      #   **[add] / [cancel]**; Ctrl+Enter and Esc are their shortcuts,
      #   never the only way. A first remark opens the same card titled
      #   "new remark" with the editor already focused (C5).
      # - **Enter is a newline.** The editor wraps at the card's inner
      #   width and grows with its content, from two rows, capped at the
      #   pane (`content_h - 4`), after which it scrolls inside itself --
      #   the 2026-09-25 panel rules, moved inline.
      # - **[cancel] and Esc discard** the draft (coordinator, 2026-10-06,
      #   from C3: "cancel means cancel"). Cancelling an empty editor on a
      #   line with no remarks closes the card and leaves no mark (C5).
      # - **A click outside hands focus back and keeps the draft** -- the
      #   editor stays open, unfocused, in its card; a click back in
      #   refocuses it. **Leaving the note keeps a non-empty draft** for
      #   the session, keyed by line id, and it comes back when that
      #   line's editor opens again; an empty one is dropped. Nothing is
      #   written until [add] (coordinator, 2026-10-06, on Paul's ruling
      #   for the question field's draft).
      # - **Author is `DeviceId.current`** (Paul, 2026-10-05).
      #
      # ## The invariant
      #
      # While a remark has the keyboard (`Mode::EditRemark`), nothing
      # moves the body's caret or edits its buffer. The mode is the
      # mechanism: the frame dispatch sends `EditRemark` to
      # `#update_edit_remark` and never to `#update_edit_body`
      # (app_kit.cr), and the shared input core's `input_*` arms
      # (app_body.cr) aim at this editor. What the mode does NOT cover by
      # itself is a body mutation guarded by `#editing_body?`, which is
      # true here so the edit view keeps drawing; there were two
      # (`#indent_body_lines!`, `#outdent_body_lines!`), and each now asks
      # for this mode first. `remark_editor_spec.cr` drives every one of
      # these with a spy or a buffer comparison, and each was shown red
      # under a mutant.

      # The editor's box, inside the rectangle S2c's card gives it: the
      # text inset, the button row under the text, and the two buttons
      # (C3: [add] 444-484, [cancel] 492-556, 20 high).
      REMARK_PAD        =  6
      REMARK_MIN_ROWS   =  2
      REMARK_BUTTON_H   = 20
      REMARK_ADD_W      = 40
      REMARK_BUTTON_GAP =  8
      REMARK_CANCEL_W   = 64

      @remark_editor : RaylibWidgets::TextEditor = RaylibWidgets::TextEditor.new
      # The line the open editor belongs to, focused or not; nil when no
      # editor is open.
      @remark_line : String? = nil
      # Session drafts, by line id (the ruling above). Never written.
      @remark_drafts = {} of String => String
      # The first wrapped row shown once the editor is past its cap.
      @remark_top = 0
      # Why the last [add] wrote nothing, while the editor still holds
      # the text.
      @remark_notice : String? = nil
      # Whether the open editor was opened from the reading view, where the
      # note stays while the remark is typed (SLICE NAVREMARKS, frame NR4):
      # leaving it goes back to `Tree`, and `#editing_body?` is false
      # meanwhile, so nothing reaches the body's buffer.
      @remark_reading = false

      def remark_editing? : Bool
        @mode == Mode::EditRemark
      end

      def remark_reading? : Bool
        @remark_reading
      end

      def remark_editing_line : String?
        @remark_line
      end

      def remark_notice : String?
        @remark_notice
      end

      # **The seam with S2c**: the editor's box is `#remark_editor_rect`,
      # defined by the card (app_annotations.cr) -- the stub that stood here
      # was deleted at integration, since two definitions would compile and
      # the later file would silently win.

      # **The other half of the seam**: how many whole rows the card's slot
      # needs for the editor -- its wrapped text, at least two, capped at
      # the pane, plus the button row -- or 0 when no editor is open,
      # which is when the card shows `+ add remark` instead.
      def remark_editor_rows(width : Int32) : Int32
        return 0 unless @remark_line
        remark_text_rows(width) + 1
      end

      private def remark_text_rows(width : Int32) : Int32
        cap = {(content_h - 4) // ROW_HEIGHT - 1, 1}.max
        remark_row_positions(width).size.clamp(REMARK_MIN_ROWS, {cap, REMARK_MIN_ROWS}.max)
      end

      # Every wrapped row of the editor as `{logical_row, from, to}`: the
      # ONE wrap the drawing, the caret's row moves and a click all read
      # (`#guidance_row_positions`' rule). By the editor's rows rather
      # than `text.each_line`, which drops the empty last line a newline
      # just made -- the line the caret is on.
      def remark_row_positions(width : Int32) : Array(Tuple(Int32, Int32, Int32))
        inner = {width - 2 * REMARK_PAD, 1}.max
        size = @settings.font_size
        out = [] of Tuple(Int32, Int32, Int32)
        @remark_editor.line_count.times do |row|
          spans = wrap_source_rows(@remark_editor.line(row), inner, size)
          spans = [{0, 0}] if spans.empty?
          spans.each { |from, to| out << {row, from, to} }
        end
        out
      end

      # [add] and [cancel], laid out on the button row as C3 draws them.
      def remark_button_rects(line_id : String) : { {Int32, Int32, Int32, Int32}, {Int32, Int32, Int32, Int32} }?
        x, y, _, h = remark_editor_rect(line_id) || return nil
        by = y + h - ROW_HEIGHT + (ROW_HEIGHT - REMARK_BUTTON_H) // 2
        add = {x, by, REMARK_ADD_W, REMARK_BUTTON_H}
        cancel = {x + REMARK_ADD_W + REMARK_BUTTON_GAP, by, REMARK_CANCEL_W, REMARK_BUTTON_H}
        {add, cancel}
      end

      # --- the transitions ------------------------------------------------

      # Opens (or refocuses) the editor under `line_id`, with that line's
      # session draft if it has one. From the body's edit view (the card's
      # `+ add remark`, the gutter's `+`) or from a markdown note's reading
      # view (its card's `+ add remark`), and it returns to the view it was
      # opened from.
      def begin_remark!(line_id : String) : Nil
        return unless @body_note_id
        return unless @mode == Mode::EditBody || @mode == Mode::EditRemark ||
                      (@mode == Mode::Tree && reading_remarks_shown?)
        # Asked before `#park_remark!`, which closes the previous editor and
        # clears the flag with it.
        reading = @mode == Mode::Tree || (@mode == Mode::EditRemark && @remark_reading)
        if @remark_line != line_id
          park_remark!
          @remark_editor = RaylibWidgets::TextEditor.new(@remark_drafts[line_id]? || "")
          last = @remark_editor.line_count - 1
          @remark_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row: last, col: @remark_editor.line(last).size))
          @remark_line = line_id
          @remark_top = 0
          @remark_notice = nil
        end
        @remark_reading = reading
        enter_remark_mode!
      end

      # The gutter's `+` on a line the database may not know yet: a line
      # typed since the last flush has no id, and `Notes#annotate` refuses
      # a line that is not in `blocks`. The flush mints it.
      def begin_remark_at_row!(row : Int32) : Nil
        return if row < 0 || row >= @body_editor.line_count
        flush_body! if @body_editor.line_id(row).nil?
        id = @body_editor.line_id(row) || return
        begin_remark!(id)
      end

      # A click outside: the keyboard goes back to the body, the editor
      # stays open with its text.
      def blur_remark! : Nil
        leave_remark_mode!
      end

      # [cancel] and Esc: the draft is discarded. On a line with no
      # remarks the card was opened for this editor alone, so it closes
      # with it (C5).
      def cancel_remark! : Nil
        line = @remark_line || return
        @remark_drafts.delete(line)
        close_remark_editor!
        close_remark_card!(line) unless line_has_remarks?(line)
      end

      # [add] and Ctrl+Enter. True when the remark was written. A refusal
      # keeps the editor open with the text in it and says why.
      def commit_remark! : Bool
        line = @remark_line || return false
        note_id = @body_note_id || return false
        unless remark_line_present?
          drop_remark_for_lost_line!
          return false
        end
        text = @remark_editor.text
        if text.strip.empty?
          @remark_notice = "remark not added: it is empty"
          return false
        end
        # Plan 285 backlog (lane-footertruth): the note was archived -- by
        # another program, while this editor was open -- so the remark is
        # refused here, before the body flush and the annotate, as ONE
        # refusal naming the note by title. Asking the backend first gave
        # the card `note 9 is archived`, an internal id, and a dirty body
        # would also have put its own message in the footer.
        if archived_selection?
          @remark_notice = archived_remark_notice
          return false
        end
        begin
          # Both writes refuse at once on a held lock rather than waiting
          # out `busy_timeout` with the window frozen (burl-ff, note 379;
          # `WriteTransaction.with_busy_timeout`). The refusal lands in the
          # rescues below, and the text is kept for a second Ctrl+Enter.
          Burl::WriteTransaction.with_busy_timeout(0) do
            # The backend snapshots the line's text inside `annotate`, so
            # an unsaved body is flushed first: what was annotated is what
            # is on screen, not the last autosave. **Only when the buffer
            # differs from what is stored** (coordinator, 2026-10-07): an
            # unchanged buffer takes no write lock. Asked of the CONTENT as
            # well as the saver's flag, because the snapshot must be the
            # line on screen whatever the flag's clock says -- the frame's
            # end-of-frame compare is what sets it, and an edit that
            # reached the buffer some other way would otherwise be
            # annotated as it was before (remark_editor_spec's "the line as
            # on screen" goes red with the flag alone).
            flush_body! if @body_autosaver.dirty? || body_differs_from_base?
            # `#pinned_remark_at`: nil, so `annotate` stamps it, except under
            # the render harness's clock pins, where a committed remark's time
            # row must be the same on every run (plan 185 S2c's ruling).
            @notes.annotate(note_id, line, text, Burl::DeviceId.current, at: pinned_remark_at)
          end
        rescue ex : Burl::Annotations::Error | Burl::NewerFileRefused | Burl::UnknownSchemaRefused | Burl::HeldElsewhereRefused
          @remark_notice = archived_selection? ? archived_remark_notice : "remark not added: #{ex.message} - your text is kept"
          return false
        rescue Burl::ReplacedRefused
          # Not a lock, so not "busy" (BUG KEEPEDITS): the replaced footer's
          # own words, which Paul approved.
          @remark_notice = "remark not added: #{Footer::REPLACED_ON_DISK} - your text is kept"
          return false
        rescue Burl::PathEmptyRefused
          # Nor this: the words Paul picked for the footer while nothing is
          # at the notebook's path (the review on BUG A1-A3, note 666).
          @remark_notice = "remark not added: #{Footer::NOT_AT_PATH} - your text is kept"
          return false
        rescue SQLite3::Exception
          # burl-ff's F4: another process holding the write lock raised
          # `Burl::WriteRefused` (an SQLite3::Exception) out of here
          # uncaught, and burl-ui exited with the remark lost. Every other
          # write in this app rescues the same class (`#write_to_database!`);
          # this one keeps the editor open with the text, so a second
          # Ctrl+Enter once the lock is free writes it.
          say_refusal!(REMARK_BUSY)
          return false
        end
        # A remark is a write the file's tail has to take in, like every
        # other write here. It used to be armed only by the flush above,
        # which an unchanged body no longer makes (lane-busyfreeze).
        @tail_autosaver.edited
        @remark_drafts.delete(line)
        close_remark_editor!
        # The marks, the hover count and the footer read the remarks the
        # last refresh found (app_annotations.cr), and a commit is a write
        # none of the usual refresh points sees -- selection, flush, an
        # external write -- so the new remark's mark would not appear until
        # one of them did. Found at integration (plan 185 S2d).
        refresh_body_remarks!
        true
      end

      # Leaving the note, or opening another line's editor: a non-empty
      # draft is kept for the session, an empty one dropped. Its label is
      # taken now, off the screen, while its note is the one open: later
      # the notebook may refuse the read, or be another notebook.
      def park_remark! : Nil
        line = @remark_line || return
        text = @remark_editor.text
        if text.strip.empty?
          @remark_drafts.delete(line)
        else
          @remark_drafts[line] = text
          @remark_draft_labels[line] = remark_draft_label(line)
        end
        close_remark_editor!
      end

      # Each parked draft's `A remark on ...` heading, by line id.
      @remark_draft_labels = {} of String => String

      # The recovered file this window's remark drafts went to at quit, so
      # a second keep overwrites it rather than adding one.
      @remark_recovered_path : String? = nil

      # At quit (plan 285, BUG KEEPEDITS; burl-fb, 2026-10-17): every
      # remark draft -- the open editor, with the keyboard or without it,
      # and every one parked by leaving its line -- goes to the recovered
      # folder. None is committed, since nothing is written until [add] and
      # a quit is not an [add]. So nothing here touches the notebook, and
      # nothing waits on its lock or is refused by it.
      #
      # Not while the notebook is away: the away file carries them then
      # (`#keep_unwritten_edits!`), so the quit writes one file, not two.
      # False when a draft's write failed, so the quit can be refused once
      # (plan 285, NEWERQUITLOSS-R2). The drafts stay in the window.
      private def keep_remark_drafts! : Bool
        @db.path_empty? ? true : write_remark_drafts!
      end

      private def write_remark_drafts! : Bool
        entries = remark_draft_entries
        return true if entries.empty?
        path = Recovered.write!(@db.path, entries, into: @remark_recovered_path, why: Recovered::Why::Remarks)
        @remark_recovered_path = path if path
        !path.nil?
      end

      # Whether any remark draft exists, open or parked. Typing one writes
      # nothing, so no refused write keeps it while the notebook is away;
      # `#poll_away!` refreshes the away file while this is true, and the
      # file is rewritten only when the text changed.
      private def remark_drafts? : Bool
        !@remark_line.nil? || !@remark_drafts.empty?
      end

      # A switch to another notebook writes the drafts first, as a quit
      # does, and is refused when that write fails (plan 285, burl-support2's
      # M1): `#reset_to!` would otherwise drop them with the notebook.
      private def refuse_switch_losing_drafts! : Bool
        return false unless remark_drafts?
        return false if keep_remark_drafts! # rule:draftswitch
        say_refusal!(Footer::SWITCH_NOT_KEPT)
        true
      end

      # Switching to another notebook (`#reset_to!`): the drafts belong to
      # the one being left. They go to the recovered folder under its name,
      # then are dropped, so none is kept under the next notebook's name
      # (burl-fb's K2).
      #
      # When that write fails they are not dropped (plan 285, burl-support2's
      # M1): the open one is parked with the rest, and the next keep, a
      # quit's or a switch's, tries them again. A switch asks first
      # (`#refuse_switch_losing_drafts!`), so this is the last line.
      private def leave_remark_drafts! : Nil
        unless write_remark_drafts! # rule:draftleave
          park_remark!
          return
        end
        @remark_drafts.clear
        @remark_draft_labels.clear
        @remark_recovered_path = nil
        close_remark_editor!
      end

      private def remark_draft_entries : Array(Recovered::Entry)
        drafts = @remark_drafts.dup
        if open = @remark_line
          drafts[open] = @remark_editor.text
        end
        drafts.compact_map do |line, text|
          next if text.strip.empty?
          Recovered::Entry.new(@remark_draft_labels[line]? || remark_draft_label(line), text)
        end
      end

      # `A remark on "Title", under "the line"`, so it can be found again.
      # The open note's line is read off the screen; a parked draft's line
      # may be in another note, and is read from the notebook, which may
      # refuse the read (replaced, or away).
      private def remark_draft_label(line : String) : String
        note_id, text = remark_line_place(line) || return "A remark on a line burl could not find (line #{line})"
        title = @tree.items.find { |note| note.id == note_id }.try(&.title) || "note #{note_id}"
        text = "#{text[0, 60]}..." if text.size > 60
        %(A remark on "#{title}", under "#{text}")
      end

      private def remark_line_place(line : String) : {Int64, String}?
        if note_id = @body_note_id
          @body_editor.line_count.times do |row|
            return {note_id, @body_editor.line(row)} if @body_editor.line_id(row) == line
          end
        end
        block = Burl::Blocks.new(@db.db).find(line) || return nil
        {block.note_id, block.text}
      rescue SQLite3::Exception
        nil
      end

      private def close_remark_editor! : Nil
        @remark_line = nil
        @remark_editor = RaylibWidgets::TextEditor.new
        @remark_top = 0
        @remark_notice = nil
        leave_remark_mode!
        @remark_reading = false
      end

      # `remote-delete:row` -- a second writer deletes line `row` of the
      # open note while a remark may be being typed (burl-ff's F3), on
      # `remote-write:`'s standing, as a merge from a second writer. By id
      # since plan 280 BODYIDSHIFT: the whole-body `Notes#merge_body` pairs
      # ids by index, so this delete used to hand line `row`'s id to the
      # line below it, and `Notes#merge_body` now refuses a body that
      # changes the line count. A script's own writes bump no
      # `data_version`, so the external-change path would never see it;
      # the step runs that path's reload itself.
      def script_remote_delete!(row : Int32) : Nil
        id = @body_note_id || return
        base = @body_base.dup
        return if row < 0 || row >= base.size
        flush_body!
        lines = base.map { |b| {b.stable_id.as(String?), b.text} }
        lines.delete_at(row)
        @notes.merge_body_lines(id, lines, base, Burl::Blocks::Side::Theirs)
        # The external-change path's own reload: it refreshes the tree the
        # body reload compares against, then reloads the body (EditRemark
        # included) and drops an editor whose line has gone.
        reload_from_disk!
      end

      # The footer's words when a commit meets a busy file (F4), in
      # roattach's wording.
      REMARK_BUSY = "remark not added: the file is busy - your text is kept"
      # ...and when the line a remark was being written for has gone (F3).
      REMARK_LINE_GONE = "remark not added: its line was removed - your text is on the clipboard"

      # Whether the line this editor is open on is still a line of the body
      # buffer. An outside write (the MCP, another burl) can delete it while
      # a remark is being typed; the body reloads in EditRemark as it does
      # in EditBody, and this is how the editor finds out.
      def remark_line_present? : Bool
        line = @remark_line || return false
        @body_editor.line_count.times.any? { |r| @body_editor.line_id(r) == line }
      end

      # burl-ff's F3: the remark's line was deleted by an outside write.
      # The card has nothing to hang under, so the editor closes and the
      # mode returns to EditBody -- never an EditRemark with no editor on
      # screen, swallowing every key -- and the draft is NOT discarded
      # silently: it goes to the clipboard, and the footer says so.
      def drop_remark_for_lost_line! : Nil
        text = @remark_editor.text
        if line = @remark_line
          @remark_drafts.delete(line)
        end
        close_remark_editor!
        unless text.strip.empty?
          RaylibWidgets::Clipboard.write(text)
          say_refusal!(REMARK_LINE_GONE)
        end
      end

      # The card's refusal for a remark on an archived note: the note's
      # title, the read-only word the footer's chip uses, and that the
      # text is kept (it is: the editor stays open with it).
      private def archived_remark_notice : String
        title = @tree.selected_row.try(&.item.title) || ""
        %(remark not added: "#{title}" is read-only - your text is kept)
      end

      private def line_has_remarks?(line : String) : Bool
        note_id = @body_note_id || return false
        @notes.annotations(note_id).any? { |a| a.line_stable_id == line && !a.retired? }
      end

      # The line a press in the body's edit view opens a remark editor
      # for: a card's `+ add remark` row, or back into the editor a click
      # outside left open (unfocused). Nil for every other pixel.
      def remark_press_line(px : Int32, py : Int32) : String?
        if (line = @remark_line) && remark_at?(px, py)
          return line
        end
        remark_add_line_at(px, py)
      end

      # --- the frame --------------------------------------------------------

      # The frame's input while a remark has the keyboard. The shortcuts
      # first, then a press (classified by `PressRoute.remark_press`),
      # then the shared input core, whose `input_*` arms aim here.
      private def update_edit_remark : Nil
        line = @remark_line
        unless line && @body_note_id
          close_remark_editor!
          return
        end
        # F3: never sit in EditRemark with no editor on screen.
        unless remark_line_present?
          drop_remark_for_lost_line!
          return
        end
        # Escape drops extra carets, then cancels (`#editor_escape!`);
        # Accel+Enter commits the remark.
        return if escape_editor?
        return if dispatch_keys(Keys::Chain::RemarkCommit) { |row| fire!(row); true }
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        if Raylib::MouseButton::Left.pressed? && remark_press!(line, mx, my)
          return
        end
        update_editor_input(mx, my)
      end

      # A left press while the editor has focus. True when the press was
      # answered here and the frame's input is over.
      private def remark_press!(line : String, mx : Int32, my : Int32) : Bool
        buttons = remark_button_rects(line)
        case PressRoute.remark_press(mx, my, remark_editor_rect(line),
          buttons.try(&.[0]), buttons.try(&.[1]))
        in PressRoute::RemarkPress::InEditor then false
        in PressRoute::RemarkPress::Add
          commit_remark!
          # The editor has closed and the mode is EditBody again, so the
          # frames this button stays down for would reach the body's caret
          # path as a hold and drag a selection (burl-ff's F2). Answered.
          consume_body_press!
          true
        in PressRoute::RemarkPress::Cancel
          cancel_remark!
          consume_body_press!
          true
        in PressRoute::RemarkPress::Outside
          # Focus back, and then the press does what it would have done
          # in the view the editor was opened from (the guidance box's G2
          # shape): the source editor's frame, or the reading view's click.
          reading = @remark_reading
          blur_remark!
          reading ? handle_click(mx, my) : update_edit_body
          true
        end
      end

      # --- the caret, by the editor's own wrap -----------------------------

      private def remark_width : Int32
        line = @remark_line || return 1
        _, _, w, _ = remark_editor_rect(line) || return 1
        w
      end

      def remark_position_at(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        line = @remark_line || return nil
        x, y, w, _ = remark_editor_rect(line) || return nil
        rows = remark_row_positions(w)
        index = (@remark_top + (my - y) // ROW_HEIGHT).clamp(0, rows.size - 1)
        row, from, to = rows[index]
        text = @remark_editor.line(row)
        px = mx - (x + REMARK_PAD)
        col = from
        while col < to
          left = measure_text(text[from, col - from], @settings.font_size)
          right = measure_text(text[from, col + 1 - from], @settings.font_size)
          break if px < (left + right) // 2
          col += 1
        end
        RaylibWidgets::TextEditor::Pos.new(row: row, col: col)
      end

      def remark_at?(mx : Int32, my : Int32) : Bool
        line = @remark_line || return false
        x, y, w, h = remark_editor_rect(line) || return false
        mx >= x && mx < x + w && my >= y && my < y + h - ROW_HEIGHT
      end

      private def remark_move_visual(kind : Symbol, extending : Bool) : Nil
        rows = remark_row_positions(remark_width)
        @remark_editor.move_each do |state|
          cur = state.cursor
          here = rows.index { |(r, from, to)| r == cur.row && cur.col >= from && cur.col <= to } || 0
          row, from, to = rows[here]
          target = case kind
                   when :home then RaylibWidgets::TextEditor::Pos.new(row: row, col: from)
                   when :end  then RaylibWidgets::TextEditor::Pos.new(row: row, col: to)
                   else
                     want = (here + (kind == :up ? -1 : 1)).clamp(0, {rows.size - 1, 0}.max)
                     w_row, w_from, w_to = rows[want]
                     into = {cur.col - from, 0}.max
                     RaylibWidgets::TextEditor::Pos.new(row: w_row, col: {w_from + into, w_to}.min)
                   end
          RaylibWidgets::TextEditor::CursorState.new(target, extending ? (state.anchor || cur) : nil)
        end
      end

      # Keeps the caret's row inside the editor once it is past its cap.
      private def follow_remark_caret! : Nil
        width = remark_width
        rows = remark_row_positions(width)
        cur = @remark_editor.cursor
        caret = rows.index { |(r, from, to)| r == cur.row && cur.col >= from && cur.col <= to } || 0
        visible = remark_text_rows(width)
        @remark_top = caret if caret < @remark_top
        @remark_top = caret - visible + 1 if caret >= @remark_top + visible
      end
    end
  end
end
