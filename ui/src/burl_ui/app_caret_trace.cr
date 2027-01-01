require "json"
require "./app"

module Burl
  module UI
    @[Part("window")]
    class App
      # BUG CARETBOUNCE (plan 285, note 1496; Paul, 2026-11-18: "the caret
      # is also rather bouncy between nav and src when there are a lot of
      # elements that change"). A test hook, as `BURL_UI_EXTERNAL_WRITE` is:
      # `BURL_UI_CARET_TRACE` makes `#draw_guarded` write this line after
      # every drawn frame, so a run shows, frame by frame, which line the caret is on (by
      # stable id), its column, the mode, and the row y it was painted at.
      #
      # Both carets are reported: the editor's (`src_*`), whose position
      # exists in every mode but is painted only in the editor, and the
      # reading view's (`read_*`), nil when there is none. `*_y` is nil for
      # a caret this frame did not paint.
      # The file, opened on the first drawn frame when the variable is set;
      # nil, and nothing written, otherwise.
      @caret_trace : File? = nil
      @caret_trace_checked = false

      # Called after every drawn frame (`#draw_guarded`).
      private def trace_caret! : Nil
        unless @caret_trace_checked
          @caret_trace_checked = true
          @caret_trace = ENV["BURL_UI_CARET_TRACE"]?.try { |path| File.open(path, "w") }
        end
        return unless file = @caret_trace
        file.puts(caret_trace_line)
        file.flush
      end

      def caret_trace_line : String
        JSON.build do |j|
          j.object do
            j.field "frame", @frame
            j.field "note", @body_note_id
            j.field "mode", @mode.to_s
            cursor = @body_editor.cursor
            j.field "src_row", cursor.row
            j.field "src_col", cursor.col
            j.field "src_line_id", @body_editor.line_id(cursor.row)
            j.field "src_y", @drawn_body_caret_y
            if offset = read_caret
              pos = body_pos_of(offset)
              j.field "read_row", pos.row
              j.field "read_col", pos.col
              j.field "read_line_id", @body_editor.line_id(pos.row)
            end
            j.field "read_y", @drawn_read_caret.try(&.[1])
            # Plan 285 D1: the position Escape kept, drawn dimmed.
            if offset = read_kept
              pos = body_pos_of(offset)
              j.field "kept_row", pos.row
              j.field "kept_col", pos.col
              j.field "kept_line_id", @body_editor.line_id(pos.row)
            end
            j.field "kept_y", @drawn_read_kept.try(&.[1])
            j.field "scroll", @body_scroll.offset
            j.field "lines", @body_editor.line_count
          end
        end
      end
    end
  end
end
