require "./app"

module Burl
  module UI
    # The guidance editor's wrap: the rows the box draws while it is being
    # edited, where each sits in the buffer, and which row a caret is on.
    # One walk that the drawing, the arrow keys, a click and the caret all
    # read, remembered because the height asks for it every frame.
    # `app_guidance.cr` draws and scrolls the box.
    @[Part("window")]
    class App
      # What the section shows while it is being edited: the buffer, not
      # the database.
      #
      # One method for both states so the draw loop cannot show stale
      # rows mid-edit -- the same reason `#body_text` reads the editor
      # rather than the note while `EditBody` is up.
      def guidance_edit_lines : Array(String)
        guidance_wrap.lines
      end

      # The buffer's wrap, once: the drawn rows and their positions in
      # the buffer, from one walk.
      #
      # **Remembered, because the height asks for it about a hundred
      # times a frame.** `#guidance_section_h` counts these rows, and
      # `#body_text_top`, `#body_visible_rows` and the hit tests all ask
      # the height. Wrapping the source measures every word, and
      # burl-ff measured it on note 177's guidance (17,882 characters)
      # on 2026-10-17: a 311 ms mean frame while scrolling the editor,
      # against 28 ms for the view, which already remembers its rows.
      #
      # The key is read from live state, `BodyMemo`'s rule: which editor
      # this is, each of its lines BY IDENTITY, the width and the font
      # size. `TextEditor` replaces a line's string whenever it changes
      # it, and Crystal strings are immutable, so the same object at the
      # same row means the same characters. A rebuilt line with the same
      # characters costs one re-wrap. Nothing reads as unchanged when it
      # has changed.
      #
      # The returned arrays belong to the memo; callers only read them.
      private record GuidanceWrap,
        lines : Array(String),
        positions : Array(Tuple(Int32, Int32, Int32))

      @guidance_wrap : GuidanceWrap? = nil
      @guidance_wrap_editor : RaylibWidgets::TextEditor? = nil
      @guidance_wrap_source = [] of String
      @guidance_wrap_width = 0
      @guidance_wrap_size = 0

      private def guidance_wrap : GuidanceWrap
        _, _, w, _ = guidance_header_bounds
        width = {w - 2 * GUIDANCE_PAD, 1}.max
        size = @settings.font_size
        editor = @guidance_editor
        cached = @guidance_wrap
        if cached && editor.same?(@guidance_wrap_editor) && width == @guidance_wrap_width &&
           size == @guidance_wrap_size && guidance_wrap_source_same?(editor)
          return cached
        end
        lines = [] of String
        positions = [] of Tuple(Int32, Int32, Int32)
        # By the editor's rows rather than `text.each_line`, which drops
        # the empty last line Enter just made. That line is the caret's,
        # and with no row for it the caret draws on row 0 and the box
        # scrolls up to it (BUG GUIDECARET). `#remark_row_positions`
        # walks the remark editor the same way.
        editor.line_count.times do |row|
          line = editor.line(row)
          wrap_source_rows(line, width, size).each do |from, to|
            lines << line[from...to]
            positions << {row, from, to}
          end
        end
        lines << "" if lines.empty?
        positions << {0, 0, 0} if positions.empty?
        @guidance_wrap_editor = editor
        @guidance_wrap_source = Array(String).new(editor.line_count) { |row| editor.line(row) }
        @guidance_wrap_width = width
        @guidance_wrap_size = size
        @guidance_wrap = GuidanceWrap.new(lines, positions)
      end

      private def guidance_wrap_source_same?(editor : RaylibWidgets::TextEditor) : Bool
        source = @guidance_wrap_source
        return false unless source.size == editor.line_count
        source.each_with_index do |line, row|
          return false unless line.same?(editor.line(row))
        end
        true
      end

      # Every visual row of the buffer as `{logical_row, from_col,
      # to_col}` -- the SAME wrap `#guidance_edit_lines` draws and
      # `#guidance_caret_row` counts.
      #
      # One walk, three consumers. The box's own instance of the rule
      # `#body_text_top` enforces one level up: a caret placed by one
      # wrap over text drawn by another is off by however much the two
      # disagree, and they disagree exactly where a line is long.
      #
      # **The caret and the text share ONE wrap, and they share it only
      # as long as nobody gives this box a second one.** That is the
      # invariant to protect here, the same way the cap is what keeps
      # `#guidance_section_h` invariant under scrolling. Three callers
      # read this walk -- the drawing, the arrow keys, and
      # `#guidance_caret_row` -- and the failure a fourth wrap would
      # cause is a caret moved by one arithmetic over text drawn by
      # another, off by exactly however much the two disagree, which is
      # wherever a line is long. It is the trap this avoided rather
      # than one it solved.
      def guidance_row_positions : Array(Tuple(Int32, Int32, Int32))
        guidance_wrap.positions
      end

      # Which VISUAL row the caret is on, counted from the top of the
      # whole block -- the draw loop subtracts the scroll offset.
      #
      # Reads `#guidance_row_positions`, the same walk the arrows and
      # the drawing read. It used to do its own pass over the same
      # wrap, which is two implementations of one thing agreeing until
      # somebody edits one -- and the disagreement would show as a
      # caret one row off in a box where the text is right.
      def guidance_caret_row : Int32
        guidance_visual_row(@guidance_editor.cursors.first.cursor, guidance_row_positions)
      end

      # The visual row a buffer position is drawn on, among `rows` from
      # `#guidance_row_positions`. One answer for the primary caret, every
      # other caret, and the row walk, so they cannot disagree about
      # where a position is.
      def guidance_visual_row(cur : RaylibWidgets::TextEditor::Pos, rows : Array(Tuple(Int32, Int32, Int32))) : Int32
        rows.index { |r| r[0] == cur.row && r[1] <= cur.col && cur.col <= r[2] } ||
          rows.rindex { |r| r[0] == cur.row } || 0
      end
    end
  end
end
