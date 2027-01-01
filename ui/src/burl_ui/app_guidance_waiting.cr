require "./app"
require "./shown_line"

module Burl
  module UI
    # The guidance box while its text waits for a press (REVIEW 3132): the
    # text as written, every line of it, and the press that accepts that
    # text and no other. `app_guidance.cr` draws and scrolls the box;
    # `app_guidance_markdown.cr` draws a text that is in force, formatted.
    @[Part("window")]
    class App
      # The box's heading while its text waits, and the one a narrow pane
      # has room for.
      GUIDANCE_WAITING_HEADER       = "GUIDANCE - waiting, shown as written"
      GUIDANCE_WAITING_HEADER_SHORT = "GUIDANCE - waiting"
      # Said when the note held another text than the box at the press.
      GUIDANCE_CHANGED = "The guidance changed. Read it again."
      # Between a line's last word and `ShownLine::HIDDEN`.
      GUIDANCE_MARK_GAP = "   "

      # Whether the selected note's own guidance waits for a press here: a
      # text the press can accept, with guidance turned on for the file.
      # The box then draws it as written.
      def guidance_waiting? : Bool
        return false unless view = guidance_view
        view.enabled && !view.own_accepted && !view.shown.empty? && view.removed.nil? &&
          !view.standing.not_in_force?
      end

      # The hash of the waiting text the box draws as written, nil while it
      # draws none: the box is the editor, or its text does not wait.
      private def guidance_waiting_shown : String?
        return nil if @mode == Mode::EditGuidance || !guidance_waiting?
        guidance_view.try(&.own_hash)
      end

      def guidance_waiting_header : String
        _, _, w, _ = guidance_header_bounds
        measure_text(GUIDANCE_WAITING_HEADER, GUIDANCE_FONT) <= w ? GUIDANCE_WAITING_HEADER : GUIDANCE_WAITING_HEADER_SHORT
      end

      # The waiting text laid out: its drawn rows, the written line each row
      # belongs to, and whether each written line is marked.
      private record GuidanceWaiting,
        rows : Array(StyledLine),
        line_of : Array(Int32),
        marked : Array(Bool)

      @guidance_waiting_memo : {Array(String), Int32, Int32, GuidanceWaiting}? = nil

      # `own` as written, wrapped to `width`: one row or more for every
      # line, a blank line included, a word wider than the box broken
      # across rows, in the note text's own colour: it is read before a press.
      # A marked line says `ShownLine::HIDDEN`, in gray, after its last
      # word, in the heading's size, or on rows of its own where that does
      # not fit. Memoised as the formatted rows are, on `own`'s identity.
      private def guidance_waiting_layout(own : Array(String), width : Int32) : GuidanceWaiting
        size = @settings.font_size
        if (memo = @guidance_waiting_memo) && memo[0].same?(own) && memo[1] == width && memo[2] == size
          return memo[3]
        end
        rows = [] of StyledLine
        line_of = [] of Int32
        marked = own.map { |line| ShownLine.marked?(line) }
        own.each_with_index do |line, index|
          text = ShownLine.drawn(line)
          pieces = wrap_source_rows(text, width, size).map { |(from, to)| text[from...to] }
          pieces << "" if pieces.empty?
          pieces.each do |piece|
            rows << StyledLine.new([StyledSpan.new(piece, Palette.text, size)], 0)
            line_of << index
          end
          next unless marked[index]
          guidance_mark_rows(pieces.last, width).each_with_index do |mark, at|
            span = StyledSpan.new(mark, Palette.muted, GUIDANCE_FONT)
            if at == 0 && mark.starts_with?(GUIDANCE_MARK_GAP)
              rows[-1] = StyledLine.new(rows[-1].spans + [span], 0)
            else
              rows << StyledLine.new([span], 0)
              line_of << index
            end
          end
        end
        layout = GuidanceWaiting.new(rows, line_of, marked)
        @guidance_waiting_memo = {own, width, size, layout}
        layout
      end

      # The mark for a line whose last row reads `last`: after it on that
      # row where there is room, which the gap in front says, else wrapped
      # onto rows of its own.
      private def guidance_mark_rows(last : String, width : Int32) : Array(String)
        beside = GUIDANCE_MARK_GAP + ShownLine::HIDDEN
        if measure_text(last, @settings.font_size) + measure_text(beside, GUIDANCE_FONT) <= width
          return [beside]
        end
        Footer.wrap(ShownLine::HIDDEN, width, 4) { |s| measure_text(s, GUIDANCE_FONT) }
      end

      # The waiting text's rows, for `#guidance_reading_rows`.
      private def guidance_waiting_rows(own : Array(String), width : Int32) : Array(StyledLine)
        guidance_waiting_layout(own, width).rows
      end

      # How many rows the box holds at its cap.
      private def guidance_row_capacity : Int32
        (guidance_section_max_h + guidance_notice_h - GUIDANCE_HEADER_H - GUIDANCE_PAD) // ROW_HEIGHT
      end

      # Whether the box keeps its last row for the line that says how much
      # of a waiting text is below: whenever that text does not fit the
      # box, wherever it is scrolled to, so the box's height and its rows
      # do not move while it scrolls.
      def guidance_below_row? : Bool
        return false unless guidance_shown? && @mode != Mode::EditGuidance && guidance_waiting?
        guidance_reading_rows.size > guidance_row_capacity
      end

      # The written lines not wholly shown above the box's foot, and how
      # many of them are marked; nil when the whole text is shown or has
      # been scrolled to its end. A line with any row below counts as below.
      def guidance_below : {Int32, Int32}?
        return nil unless guidance_below_row?
        return nil unless view = guidance_view
        _, _, w, _ = guidance_header_bounds
        layout = guidance_waiting_layout(view.shown, {w - 2 * GUIDANCE_PAD, 1}.max)
        sync_guidance_scroll!(guidance_reading_rows.size)
        hidden = {@guidance_scroll.offset + guidance_visible_rows - guidance_notice_rows.size, 0}.max
        line = layout.line_of[hidden]? || return nil
        {layout.marked.size - line, layout.marked[line..].count(true)}
      end

      # The words for `count` lines below, `marked` of them marked: the
      # long form where `measure` says it fits `width`, else the short one.
      def self.guidance_below_words(count : Int32, marked : Int32, width : Int32, & : String -> Int32) : String
        long = count == 1 ? "1 more line below" : "#{count} more lines below"
        long += ", #{marked} with characters burl cannot draw" if marked > 0
        return long if yield(long) <= width
        marked > 0 ? "#{count} more below, #{marked} marked" : "#{count} more below"
      end

      # The line at the box's foot this frame, "" when it says nothing.
      def guidance_below_text : String
        below = guidance_below || return ""
        _, _, w, _ = guidance_header_bounds
        App.guidance_below_words(below[0], below[1], w - 2 * GUIDANCE_PAD) { |s| measure_text(s, GUIDANCE_FONT) }
      end

      # Drawn in the row the box keeps under its text rows.
      private def draw_guidance_below(x : Int32, top : Int32) : Nil
        @drawn_guidance_below = guidance_below_text
        return if @drawn_guidance_below.empty?
        y = top + guidance_visible_rows * ROW_HEIGHT
        draw_text(@drawn_guidance_below, x, y + {(@settings.font_size - GUIDANCE_FONT) // 2, 0}.max,
          GUIDANCE_FONT, Palette.muted)
        record_region("body.guidance.below", x, y, measure_text(@drawn_guidance_below, GUIDANCE_FONT), ROW_HEIGHT)
      end

      # What the box drew this frame, for the manifest: each reading row's
      # text, and the line at its foot.
      @drawn_guidance_box_rows = [] of String
      @drawn_guidance_below = ""

      private def forget_drawn_guidance_box! : Nil
        @drawn_guidance_box_rows.clear
        @drawn_guidance_below = ""
      end

      private def drew_guidance_box_row!(text : String) : Nil
        @drawn_guidance_box_rows << text
      end

      private def manifest_guidance_waiting(j : JSON::Builder) : Nil
        j.field "guidance_waiting", guidance_shown? && @mode != Mode::EditGuidance && guidance_waiting?
        j.field "guidance_box_rows" do
          j.array { @drawn_guidance_box_rows.each { |text| j.string text } }
        end
        j.field "guidance_below", @drawn_guidance_below
      end

      # The `remote-guidance:<text>` script step: the selected note's guidance
      # becomes `text`, written as another program would write it. No view
      # is read again here, so a press in the next step meets a note that
      # holds another text than the box.
      # True when `step` is that step, or a wheel step (`#run_wheel_step?`),
      # which is where the script run asks for both.
      private def run_wheel_or_remote_step?(step : String) : Bool
        run_wheel_step?(step) || script_remote_guidance?(step)
      end

      private def script_remote_guidance?(step : String) : Bool
        return false unless step.starts_with?("remote-guidance:")
        text = step[16..].gsub("\\n", "\n")
        return true unless id = @tree.selected_row.try(&.item.id)
        Burl::Guidance.new(@db.db).set(id, text.split('\n'))
        true
      end

      # The strip's press: accepts **the text the box holds**, by its hash,
      # and nothing else.
      #
      # The box draws from `GuidanceView`, and the press names that view's
      # hash. `Guidance#accept!` writes a press only while the note still
      # holds that text; when it holds another, nothing is accepted, the
      # view is read again, so the box shows the new text, and the footer
      # says `GUIDANCE_CHANGED`. A removal that waits is named the same
      # way, by its mark.
      #
      # With the box hidden no text is on screen, so the action shows the
      # box and accepts nothing. With the box open as the editor it leaves
      # the editor, which saves, and accepts nothing: the box then draws
      # the text that waits.
      #
      # The selected note's own guidance only, never an ancestor's: the
      # window does not show the cascade, and an ancestor's guidance is
      # accepted where it lives.
      def accept_guidance! : Nil
        return unless id = @tree.selected_row.try(&.item.id)
        return show_guidance_box! unless guidance_shown?
        return leave_guidance_editor! if @mode == Mode::EditGuidance
        view = guidance_view
        return if view && (view.note_id != id || !view.enabled)
        # A press is for a text the box drew as written, or for a removal.
        # With no stored text to name, the press goes on and records nothing:
        # it says so when the note cannot be read.
        return if view && view.removed.nil? && view.own_hash && !guidance_waiting?
        guidance = Burl::Guidance.new(@db.db)
        begin
          accepted = if view && view.removed
                       guidance.accept_removal!(id, view.removal_mark || "")
                     else
                       # A text this file cannot read names no hash, and has no
                       # view: the call says why and writes nothing.
                       !guidance.accept!(id, view.try(&.own_hash) || "").nil?
                     end
        rescue ex : Burl::AcceptSignature::NoKey
          # This computer's key could not be read or made, so no press was
          # recorded and the strip stays as it was.
          return say_status!(ex.message || "Not accepted")
        end
        if accepted
          @tail_autosaver.edited
        elsif view && (view.removed || view.own_hash)
          say_status!(GUIDANCE_CHANGED)
        end
        # Re-read rather than patch: the marks, the strip and the
        # CONTEXT links all derive from the database.
        refresh_guidance_marks!
        # The File menu's row counts what still waits.
        accept_menu_ask!
      end
    end
  end
end
