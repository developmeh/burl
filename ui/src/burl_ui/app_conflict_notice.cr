require "raylib-widgets/button"
require "./app"

module Burl
  module UI
    # The notice at the top of a note with write conflicts (plan 2052 S3,
    # REVIEW 2055 items 4 and 5, frames cl-4a to cl-4d). Paul, 2026-12-02:
    # *"a note should have a notice at the top if it has conflicts and
    # arrows to move the carret to them like a diff viewer"*.
    #
    # One row under the path row, above the rich toolbar and GUIDANCE,
    # reading "8 write conflicts in this note" (Paul's remark on item 4:
    # *"Owe an answer sucks let's call it a write conflict"*). At the
    # right end, where the caret is among the marked lines ("3 of 8") and
    # two arrows: ^ and v move the caret to the previous or next marked
    # line and scroll it into view, as Ctrl+] does for questions
    # (`#next_action!`), and unfold nothing. They wrap at the ends (item
    # 4), and on the last line the position says so: "8 of 8 - v goes to
    # 1".
    #
    # After the note's last conflict is answered the notice stays, muted,
    # reading "All answered in this note", until the note is left (item
    # 5). The lines below it do not move under the pointer that answered.
    #
    # It is one `ROW_HEIGHT` row, not the 24px the frames drew, so it
    # enters `#body_text_top` and `#body_visible_rows` as a whole row like
    # every other block above the text.
    @[Part("window")]
    class App
      CONFLICT_NOTICE_TEXT_SIZE = 14
      CONFLICT_NOTICE_BTN_W     = 20
      CONFLICT_NOTICE_BTN_H     = 18
      CONFLICT_NOTICE_ANSWERED  = "All answered in this note"

      # The note the notice is about, and whether that note has had a
      # conflict since it was opened, so the answered notice can stay
      # until the note is left.
      @conflict_notice_note : Int64? = nil
      @conflict_notice_had = false
      # The marked line the arrows last landed on, by note: the position
      # a view with no caret on a marked line still shows.
      @conflict_notice_landed : {Int64, Int32}? = nil
      @conflict_notice_prev = RaylibWidgets::Button.new("^", "conflict-notice-prev",
        width: CONFLICT_NOTICE_BTN_W, height: CONFLICT_NOTICE_BTN_H)
      @conflict_notice_next = RaylibWidgets::Button.new("v", "conflict-notice-next",
        width: CONFLICT_NOTICE_BTN_W, height: CONFLICT_NOTICE_BTN_H)

      private def conflict_notice_actions : Hash(String, Proc(Nil))
        {
          "conflict-notice-next" => -> { step_conflict_notice!(true); nil },
          "conflict-notice-prev" => -> { step_conflict_notice!(false); nil },
        }
      end

      # Called from `#refresh_body_conflicts!` with whether the open note
      # has any conflict now. A different note starts over; the same note
      # remembers that it had one.
      def note_conflict_notice!(any : Bool) : Nil
        if @conflict_notice_note != @body_note_id
          @conflict_notice_note = @body_note_id
          @conflict_notice_had = false
        end
        @conflict_notice_had ||= any
      end

      # Whether the notice is up: a note on screen, the path row shown
      # (so not a shown reference, the Updates view or the find bar), and
      # the note either owing an answer or having owed one this visit.
      def conflict_notice_shown? : Bool
        return false unless path_row_shown?
        return true unless @body_conflicts.empty?
        @conflict_notice_had && @conflict_notice_note == @body_note_id
      end

      def conflict_notice_h : Int32
        conflict_notice_shown? ? ROW_HEIGHT : 0
      end

      def conflict_notice_rows : Int32
        conflict_notice_shown? ? 1 : 0
      end

      # The notice's top: under the path row, where the rich toolbar was.
      def conflict_notice_top : Int32
        TEXT_TOP + note_find_inset + path_row_h - 2
      end

      # The marked lines' buffer rows, in order.
      private def conflict_notice_rows_list : Array(Int32)
        rows = [] of Int32
        @body_editor.line_count.times do |row|
          id = @body_editor.line_id(row)
          rows << row if id && @body_conflicts.has_key?(id)
        end
        rows
      end

      # The words on the left.
      def conflict_notice_text : String
        # An open merge says how to finish it (TAKEBOTH, frame tb-2-editing-v2).
        if merge = line_merge
          return App.line_merge_notice(merge.sent)
        end
        n = @body_conflicts.size
        return CONFLICT_NOTICE_ANSWERED if n.zero?
        n == 1 ? "1 write conflict in this note" : "#{n} write conflicts in this note"
      end

      # Where the caret is among the marked lines, or nil when it is on
      # none and no arrow has landed in this note.
      def conflict_notice_position : String?
        rows = conflict_notice_rows_list
        return nil if rows.empty?
        index = rows.index(conflict_notice_caret_row) ||
                @conflict_notice_landed.try { |l| l[0] == @body_note_id ? rows.index(l[1]) : nil }
        return nil unless index
        k, n = index + 1, rows.size
        k == n && n > 1 ? "#{k} of #{n} - v goes to 1" : "#{k} of #{n}"
      end

      # The caret's line: the editor's while editing, the reading caret's
      # while reading, or nil.
      private def conflict_notice_caret_row : Int32?
        return @body_editor.cursor.row if editing_body?
        caret = read_caret || return nil
        next_action_line_of(body_text, caret)
      end

      # ^ or v: the caret to the previous or next marked line, wrapping.
      # Reading view: the reading caret goes there and the body takes the
      # keys, as `#next_action!` does. Editing: the editor's caret.
      private def step_conflict_notice!(forward : Bool) : Nil
        return unless note_id = @body_note_id
        rows = conflict_notice_rows_list
        return if rows.empty?
        from = conflict_notice_caret_row ||
               (@conflict_notice_landed.try { |l| l[0] == note_id ? l[1] : nil }) ||
               (forward ? -1 : Int32::MAX)
        target = if forward
                   rows.find { |r| r > from } || rows.first
                 else
                   rows.reverse.find { |r| r < from } || rows.last
                 end
        @conflict_notice_landed = {note_id, target}
        if editing_body?
          @body_scroll.follow!
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(target, 0))
        else
          jump_to_line!(target + 1)
        end
      end

      # A press on an arrow in the reading view: answered here, before the
      # pane's own click (`#handle_click`). The editor routes it through
      # the toolbar's arm instead.
      def conflict_notice_press!(px : Int32, py : Int32) : Bool
        arrow = conflict_notice_button_at(px, py) || return false
        @actions[arrow.action].call
        true
      end

      # `#handle_click`'s first question in the body pane: the notice's
      # arrows, then the reading view's remark triangles and cards. One call
      # there, so that method's branch count does not grow.
      def reading_body_chrome_press!(px : Int32, py : Int32) : Bool
        conflict_notice_press!(px, py) || history_band_press!(px, py) || reading_remark_press!(px, py)
      end

      # The arrow under the pointer, as placed last frame, for the press
      # routes: the editor's (`PressRoute`'s toolbar arm) and the reading
      # view's (`#handle_click`).
      def conflict_notice_button_at(px : Int32, py : Int32) : RaylibWidgets::Button?
        return nil unless conflict_notice_shown?
        return nil if @body_conflicts.empty?
        return nil if line_merge # no arrows are drawn while merging
        [@conflict_notice_prev, @conflict_notice_next].find(&.hit?(px, py))
      end

      # The strip: a band in the card's tint with the mark's bar at its
      # left, the words, and, while anything is owed, the position and the
      # arrows at the right end.
      def draw_conflict_notice : Nil
        return unless conflict_notice_shown?
        x = @body_pane_x
        y = conflict_notice_top
        w = @body_pane_width
        owed = !@body_conflicts.empty?
        Raylib.draw_rectangle(x, y, w, ROW_HEIGHT, Palette.embed_band)
        Raylib.draw_rectangle(x, y, BODY_MARK_W, ROW_HEIGHT, owed ? Palette.link_dangling : Palette.muted)
        record_region("body.conflict_notice", x, y, w, ROW_HEIGHT)
        ty = y + (ROW_HEIGHT - CONFLICT_NOTICE_TEXT_SIZE) // 2
        words = conflict_notice_text
        # While merging, the words alone, in the conflict blue: the arrows
        # would move the caret out of the band, which keeps the merge.
        if line_merge
          draw_text(Footer.truncate(words, w - 24) { |s| measure_text(s, CONFLICT_NOTICE_TEXT_SIZE) },
            x + 12, ty, CONFLICT_NOTICE_TEXT_SIZE, Palette.link_dangling)
          return
        end
        unless owed
          draw_text(words, x + 12, ty, CONFLICT_NOTICE_TEXT_SIZE, Palette.muted)
          return
        end
        by = y + (ROW_HEIGHT - CONFLICT_NOTICE_BTN_H) // 2
        nx = x + w - 6 - CONFLICT_NOTICE_BTN_W
        px = nx - 4 - CONFLICT_NOTICE_BTN_W
        # The words get what is left of the arrows. The position goes
        # first when both do not fit, and the words are cut after that, so
        # nothing is drawn over anything at 800x450 with the tree open.
        room = px - 8 - (x + 12)
        position = conflict_notice_position
        pw = position ? measure_text(position, CONFLICT_NOTICE_TEXT_SIZE - 1) : 0
        position = nil if position && measure_text(words, CONFLICT_NOTICE_TEXT_SIZE) + 8 + pw > room
        words_room = position ? room - 8 - pw : room
        draw_text(Footer.truncate(words, words_room) { |s| measure_text(s, CONFLICT_NOTICE_TEXT_SIZE) },
          x + 12, ty, CONFLICT_NOTICE_TEXT_SIZE, Palette.link_dangling)
        @conflict_notice_next.place(nx, by)
        @conflict_notice_prev.place(px, by)
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        [@conflict_notice_prev, @conflict_notice_next].each do |button|
          b = button.bounds
          Raylib.draw_rectangle(b.x, b.y, b.w, b.h, button.hit?(mx, my) ? Chrome.accent : Palette.background)
          draw_thin_outline(b.x, b.y, b.w, b.h, Palette.link_dangling)
          lw = measure_text(button.label, CONFLICT_NOTICE_TEXT_SIZE)
          draw_text(button.label, b.x + (b.w - lw) // 2, b.y + 1, CONFLICT_NOTICE_TEXT_SIZE, Palette.link_dangling)
          record_region("body.conflict_notice_arrow", b.x, b.y, b.w, b.h)
        end
        return unless position
        draw_text(position, px - 8 - pw, ty + 1, CONFLICT_NOTICE_TEXT_SIZE - 1, Palette.text)
      end
    end
  end
end
