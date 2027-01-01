module Burl
  module UI
    @[Part("window")]
    class App
      # A copy whose lines do not match its own record, in the window (plan
      # 2542, REBUILDWAY; DESIGN 2689, frames 1, 2 and 4). File > Import from
      # a copy shows the stop as it did, one more row under it, and for a
      # whole copy an "Import unsigned" button: the same preview, of the
      # copy with its record rebuilt (`Burl::Import`, `import_rebuild.cr`).
      # A fork gets a row that says it has no way through, and no button.
      # The Serve panel's Pull gets a row that says where to go, and no
      # button: a copy a named machine sent that fails its own record
      # stays a stop there.
      #
      # The row and the button belong to one stop. They are kept beside
      # the line that stop was said in, and shown only while the panel
      # still says that line, so nothing has to remember to clear them.
      IMPORT_UNSIGNED_ROW      = "Its lines can still be imported, as an unsigned copy."
      IMPORT_UNSIGNED_LABEL    = "Import unsigned"
      IMPORT_FORK_ROW          = "A fork's lines cannot be imported this way."
      IMPORT_PULL_ROW          = "To take its lines anyway, get the file from that machine and use File > Import from a copy."
      IMPORT_REBUILT_ROWS      = ["This copy's record was rebuilt from its lines.", "It is imported as an unsigned copy."]
      IMPORT_UNSIGNED_BUTTON_W = 150

      # A stop for a copy's record: the panel's line it was said in, the
      # row under it, and the file the button would import.
      record ImportStop, error : String, row : String, path : String?

      @browse_stop : ImportStop? = nil
      @pull_stop : ImportStop? = nil

      # File > Import from a copy, with `path` picked in its browser. Any
      # other refusal is the browser's own to word.
      private def import_copy_picked(path : String) : Nil
        preview_copy!(path)
      rescue ex : Burl::Import::RecordMismatch
        error = could_not_use_text(path, ex)
        browse_failed!(error)
        @browse_stop = ImportStop.new(error, ex.way_through? ? IMPORT_UNSIGNED_ROW : IMPORT_FORK_ROW,
          ex.way_through? ? path : nil) # rule:importforkbutton
      end

      # The browser's stop, while Import from a copy still says its line.
      private def browse_stop : ImportStop?
        stop = @browse_stop || return nil
        return nil unless @mode.file_browser? && @browse_purpose.import_copy? # rule:importstopbrowser
        @browse_error == stop.error ? stop : nil                              # rule:importstopfresh
      end

      # The row under the browser's stop, or nil when it shows none.
      def browse_stop_row : String?
        browse_stop.try(&.row)
      end

      # Whether the browser shows the "Import unsigned" button.
      def import_unsigned_offered? : Bool
        !browse_stop.try(&.path).nil?
      end

      # The button's action: the preview of the stopped copy with its
      # record rebuilt. Nothing when the button is not shown.
      def import_unsigned! : Nil
        path = browse_stop.try(&.path) || return
        begin
          preview_copy!(path, rebuild: true)
        rescue ex
          browse_failed!(could_not_use_text(path, ex))
        end
      end

      # Pull's handoff was refused with `error`: a copy stopped for its
      # record gets the row that says where to go, and nothing else does.
      private def pull_stopped!(ex : Exception, error : String) : Nil
        @pull_stop = ex.is_a?(Burl::Import::RecordMismatch) ? ImportStop.new(error, ex.way_through? ? IMPORT_PULL_ROW : IMPORT_FORK_ROW, nil) : nil
      end

      # The row under Pull's stop, while Pull still says that line.
      def pull_stop_row : String?
        stop = @pull_stop || return nil
        @pull_error == stop.error ? stop.row : nil
      end

      # The two rows the preview draws above its buttons for a copy whose
      # record was rebuilt, or none.
      def merge_preview_rebuilt_rows : Array(String)
        @merge_preview && @merge_preview_rebuild ? IMPORT_REBUILT_ROWS : [] of String
      end

      # --- the browser's rows ----------------------------------------

      # The row under the stop, wrapped to the panel as the hint is.
      private def import_stop_lines : Array(String)
        row = browse_stop_row || return [] of String
        _, _, w, _ = file_browser_bounds
        Footer.wrap(row, w - 2 * FILE_BROWSER_PAD, HINT_MAX_LINES, break_words: true) do |s|
          measure_text(s, MENU_FONT_SIZE)
        end
      end

      # The room the row and the button take between the hint and the
      # panel's own buttons; 0 when there is no stop.
      private def import_stop_h : Int32
        lines = import_stop_lines
        return 0 if lines.empty?
        lines.size * FILE_BROWSER_HINT_H + (import_unsigned_offered? ? FILE_BROWSER_BUTTON_H + FILE_BROWSER_PAD : 0)
      end

      # The button, right-aligned under the row.
      private def import_unsigned_button_bounds : Raylib::Rectangle
        hx, top, w, h = file_browser_hint_bounds
        Raylib::Rectangle.new(
          x: (hx + w - IMPORT_UNSIGNED_BUTTON_W).to_f32,
          y: (top + h + import_stop_lines.size * FILE_BROWSER_HINT_H).to_f32,
          width: IMPORT_UNSIGNED_BUTTON_W.to_f32, height: FILE_BROWSER_BUTTON_H.to_f32)
      end

      # The row, in the chrome gray: it is what can be done, not what
      # went wrong.
      private def draw_import_stop : Nil
        hx, top, _, h = file_browser_hint_bounds
        import_stop_lines.each_with_index do |line, i|
          draw_text(line, hx, top + h + i * FILE_BROWSER_HINT_H + (FILE_BROWSER_HINT_H - MENU_FONT_SIZE) // 2,
            MENU_FONT_SIZE, file_browser_label_color)
        end
      end

      # Draws the button when it is offered, and answers whether it was
      # pressed. The caller dispatches, after the panel's last control is
      # drawn (`#draw_file_browser`).
      private def import_unsigned_clicked? : Bool
        import_unsigned_offered? && Raygui.button(import_unsigned_button_bounds, IMPORT_UNSIGNED_LABEL) != 0
      end

      # Pull's row, under its error line, in the panel's own text color.
      # Returns the next free row.
      private def draw_pull_stop(left : Int32, row : Int32, text_w : Int32) : Int32
        text = pull_stop_row || return row
        Footer.wrap(text, text_w, PULL_TEXT_MAX_LINES) { |s| measure_text(s, MENU_FONT_SIZE) }.each do |chunk|
          draw_text(chunk, left, row, MENU_FONT_SIZE, Palette.muted)
          row += PULL_LINE_H
        end
        row
      end

      # The preview's rows for a rebuilt record, drawn directly above its
      # buttons. Answers where they start, which is where the report's own
      # rows must stop.
      private def draw_preview_rebuilt(left : Int32, button_y : Int32) : Int32
        rows = merge_preview_rebuilt_rows
        top = button_y - rows.size * MERGE_PREVIEW_LINE_H
        rows.each_with_index do |text, i|
          draw_preview_line(text, left, top + i * MERGE_PREVIEW_LINE_H, MENU_FONT_SIZE, Palette.muted)
        end
        top
      end

      # A stop for a copy's record, as drawn (plan 2542, REBUILDWAY): the
      # row under the browser's stop, its button's label, the row under
      # Pull's stop and the preview's rows for a rebuilt record, each empty
      # when the frame draws none. Added to the manifest object `j`.
      private def import_stop_manifest(j : JSON::Builder) : Nil
        j.field "import_stop" do
          j.object do
            j.field "row", browse_stop_row || ""
            j.field "button", import_unsigned_offered? ? IMPORT_UNSIGNED_LABEL : ""
            j.field "pull_row", @mode.serve? ? (pull_stop_row || "") : ""
            j.field "preview", @mode.merge_preview? ? merge_preview_rebuilt_rows.join(" | ") : ""
          end
        end
      end

      # --- script steps, for the render scenarios ---------------------

      # "copy-by-hand:FILE": changes a line in FILE, beside the open
      # notebook, on a plain connection, as another program would: the
      # file's rows then differ from its own record. A step, not an
      # action, so no keymap row binds it.
      def script_copy_by_hand!(name : String) : Nil
        path = File.join(File.dirname(@db.path), name)
        DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
          raw.exec "UPDATE blocks SET text = text || ' (by hand)' WHERE rowid = (SELECT MIN(rowid) FROM blocks)"
        end
      end
    end
  end
end
