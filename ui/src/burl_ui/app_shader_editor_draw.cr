require "./app"
require "./shader_compile_log"
require "./shader_inventory"

module Burl
  module UI
    # The shader editor's words and pixels (plan 186 slice 10): the compile
    # log's lines, the panel's drawing, its mode line and its manifest.
    # Split from app_shader_editor.cr, which keeps every write to the
    # editor's state, so this file only reads it (`burl-shape`, `burl-seams`).
    @[Part("window")]
    class App
      # --- the log's words ------------------------------------------------

      # One line of the log: its text, its colour, and whether it is the
      # driver's own text (drawn in the mono face).
      record ShaderLogLine, text : String, color : Raylib::Color, mono : Bool, bold : Bool = false

      def shader_log_lines : Array(ShaderLogLine)
        lines = [] of ShaderLogLine
        if refusal = @shader_edit_refusal
          lines << ShaderLogLine.new(refusal, Chrome.error, false, true)
          return lines
        end
        outcome = @shader_outcome
        unless outcome
          lines << ShaderLogLine.new("Not compiled since you opened it. Ctrl+Enter compiles it;", Palette.muted, false)
          lines << ShaderLogLine.new("Save compiles it too.", Palette.muted, false)
          return lines
        end
        saved = @shader_saved_note == :saved
        if outcome.ok?
          lines << ShaderLogLine.new(saved ? "Saved. Compiled and linked." : "Compiled and linked. Not saved yet.", Palette.seen_added, false, true)
          if saved && shader_file_trusted?
            lines << ShaderLogLine.new("Your edit, made here, so this file stays trusted and nothing asks again.", Palette.muted, false)
          elsif !saved
            lines << ShaderLogLine.new("Ctrl+S saves it.", Palette.muted, false)
          end
          return lines
        end
        lines << ShaderLogLine.new(shader_failure_heading(outcome, saved), Chrome.error, false, true)
        outcome.errors.each { |e| lines << ShaderLogLine.new(e.message, Chrome.error, true) }
        lines << ShaderLogLine.new("Also in #{shader_log_shown_path}", Palette.muted, false)
        lines
      end

      # "Did not compile - lines 9 and 21", or "did not link".
      # Is the text still what was last compiled?
      def shader_marks_current? : Bool
        @shader_compiled_source == @shader_editor.text
      end

      # The source lines to mark: none once the text has moved on.
      def shader_marked_lines : Array(Int32)
        outcome = @shader_outcome
        outcome && shader_marks_current? ? outcome.marked_lines : [] of Int32
      end

      private def shader_failure_heading(outcome : ShaderCompileLog::Outcome, saved : Bool) : String
        verb = outcome.failure.try(&.link?) ? "Did not link" : "Did not compile"
        marked = shader_marks_current? ? outcome.marked_lines : [] of Int32
        where = case marked.size
                when 0 then ""
                when 1 then " - line #{marked[0]}"
                else        " - lines #{marked[0..-2].join(", ")} and #{marked[-1]}"
                end
        since = shader_marks_current? ? "" : " - edited since"
        saved ? "Saved. #{verb}#{where}#{since}" : "#{verb}#{where}#{since}"
      end

      # The session's shader log as SE3 names it: under your home, with `~`
      # for it; anywhere else, the file's name alone. The render harness
      # keeps the log out of HOME in a fresh temp directory per scenario,
      # so a golden reads the same name every run.
      private def shader_log_shown_path : String
        path = @shader_cache.log.path
        home = ENV["HOME"]?.presence
        return "~" + path[home.size..] if home && path.starts_with?(home + "/")
        File.basename(path)
      end

      # Whether the shader just saved may draw (per shader since
      # SHADER-TRUST): allowed with it before the save and carried, or
      # signed by this machine. Read from the verdicts the save's refresh
      # just made, not from the file.
      private def shader_file_trusted? : Bool
        shader_enabled?(@shader_edit_new ? @shader_name_field.text : @shader_edit_name)
      end

      private def shader_log_visible_rows : Int32
        {(SHADER_LOG_H - 12) // SHADER_LOG_ROW_H, 1}.max
      end

      # The regions bound to the shader being edited, for "bound to:".
      private def shader_bound_regions : Array(String)
        Burl::Bindings.new(@db.db).all.select { |b| b.shader == @shader_edit_name }.map(&.region).sort!
      rescue SQLite3::Exception
        [] of String
      end

      # --- drawing --------------------------------------------------------

      def draw_shader_editor : Nil
        x, y, w, h = shader_editor_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.shader_editor.border", x, y, w, h)
        draw_text(@shader_edit_new ? "NEW SHADER" : "EDIT SHADER", x + 12, y + 10, 12, Palette.muted)
        bound = shader_bound_regions
        unless bound.empty?
          words = "bound to: #{bound.join(", ")}"
          draw_text(words, x + w - 12 - measure_text(words, 12), y + 10, 12, Palette.muted)
        end
        draw_shader_name(x, y)
        draw_shader_source
        _, ly, _, _ = shader_log_rect
        draw_text("COMPILE LOG", x + 12, ly - 14, 12, Palette.muted)
        draw_shader_log
        draw_shader_buttons(x)
      end

      private def draw_shader_name(x : Int32, y : Int32) : Nil
        # A new shader's name can be edited (ruling m4), so it is drawn
        # as a field: an outline a click focuses, a link-coloured one
        # while it has the keyboard.
        if @shader_edit_new
          fx, fy, fw, fh = shader_name_rect
          draw_thin_outline(fx, fy, fw, fh, @shader_name_focused ? Palette.link : Chrome.border)
        end
        name = @shader_edit_new ? @shader_name_field.text : @shader_edit_name
        draw_text(name, x + 12, y + 30, 16, Palette.text)
        if @shader_edit_new && @shader_name_focused
          nx = x + 12 + measure_text(name, 16)
          Raylib.draw_rectangle(nx + 1, y + 30, 2, 18, Palette.link)
        end
        if shader_edit_dirty?
          after = if @shader_edit_new
                    rx, _, rw, _ = shader_name_rect
                    rx + rw + 10
                  else
                    x + 12 + measure_text(name, 16) + 10
                  end
          draw_text(@shader_edit_new ? "(new, not saved)" : "(edited, not saved)", after, y + 31, 16, Palette.text)
        end
      end

      private def draw_shader_source : Nil
        sx, sy, sw, sh = shader_source_rect
        Raylib.draw_rectangle(sx, sy, sw, sh, Raylib::WHITE)
        draw_thin_outline(sx, sy, sw, sh, Chrome.border)
        Raylib.draw_rectangle(sx + 1, sy + 1, SHADER_EDITOR_GUTTER, sh - 2, Chrome.faint)
        record_region("panel.shader_editor.source", sx, sy, sw, sh)
        marked = shader_marked_lines
        font = shader_mono_font
        cell = shader_cell_w
        tx = shader_text_x
        Raylib.begin_scissor_mode(sx + 1, sy + 1, sw - 2, sh - 2)
        shader_visible_rows.times do |i|
          row = @shader_source_top + i
          break if row >= @shader_editor.line_count
          ry = sy + 8 + i * SHADER_EDITOR_ROW_H
          if marked.includes?(row + 1)
            Raylib.draw_rectangle(sx + SHADER_EDITOR_GUTTER + 1, ry - 2, sw - SHADER_EDITOR_GUTTER - 2, SHADER_EDITOR_ROW_H, Raylib.fade(Chrome.error, 0.15))
            Raylib.draw_rectangle(sx + 1, ry - 2, 3, SHADER_EDITOR_ROW_H, Chrome.error)
          end
          num = (row + 1).to_s
          numw = Raylib.measure_text_ex(font, num, 12_f32, @faces.spacing).x.round.to_i
          Raylib.draw_text_ex(font, num, Raylib::Vector2.new(x: (sx + SHADER_EDITOR_GUTTER - 8 - numw).to_f32, y: (ry + 1).to_f32),
            12_f32, @faces.spacing, marked.includes?(row + 1) ? Chrome.error : Palette.muted)
          draw_shader_selection(row, ry, tx, cell)
          Raylib.draw_text_ex(font, @shader_editor.line(row), Raylib::Vector2.new(x: tx.to_f32, y: ry.to_f32),
            SHADER_EDITOR_TEXT.to_f32, @faces.spacing, Palette.text)
        end
        unless @shader_name_focused
          @shader_editor.cursors.each do |state|
            c = state.cursor
            next unless c.row >= @shader_source_top && c.row < @shader_source_top + shader_visible_rows
            cy = sy + 8 + (c.row - @shader_source_top) * SHADER_EDITOR_ROW_H
            Raylib.draw_rectangle(tx + c.col * cell, cy - 1, 2, SHADER_EDITOR_ROW_H - 2, Palette.link)
          end
        end
        Raylib.end_scissor_mode
      end

      private def draw_shader_selection(row : Int32, ry : Int32, tx : Int32, cell : Int32) : Nil
        @shader_editor.selection_ranges.each do |(from, to)|
          next if row < from.row || row > to.row
          c0 = row == from.row ? from.col : 0
          c1 = row == to.row ? to.col : @shader_editor.line(row).size + 1
          next if c1 <= c0
          Raylib.draw_rectangle(tx + c0 * cell, ry - 1, (c1 - c0) * cell, SHADER_EDITOR_ROW_H - 2, Chrome.selection_dim)
        end
      end

      # The log's lines as the last frame drew them, for the render manifest:
      # a saved shader's "stays trusted" line asks `#shader_file_trusted?`,
      # which reads the file's shaders, and the manifest is written after the
      # database has closed (plan 430's audit; the manifest read guard's
      # sticky check caught it in se-saved, where the read's error was
      # rescued into "shader icons stay off"). Written only here.
      @drawn_shader_log = [] of String

      private def draw_shader_log : Nil
        lx, ly, lw, lh = shader_log_rect
        Raylib.draw_rectangle(lx, ly, lw, lh, Raylib::WHITE)
        draw_thin_outline(lx, ly, lw, lh, Chrome.border)
        record_region("panel.shader_editor.log", lx, ly, lw, lh)
        lines = shader_log_lines
        @drawn_shader_log = lines.map(&.text)
        Raylib.begin_scissor_mode(lx + 1, ly + 1, lw - 2, lh - 2)
        lines[@shader_log_top, shader_log_visible_rows]?.try &.each_with_index do |line, i|
          ty = ly + 8 + i * SHADER_LOG_ROW_H
          if line.mono
            Raylib.draw_text_ex(shader_mono_font, line.text, Raylib::Vector2.new(x: (lx + 10).to_f32, y: ty.to_f32),
              13_f32, @faces.spacing, line.color)
          else
            draw_text(line.text, lx + 10, ty, 13, line.color, line.bold ? Fonts::Face::Bold : Fonts::Face::Regular)
          end
        end
        Raylib.end_scissor_mode
        if lines.size > shader_log_visible_rows
          more = "#{@shader_log_top + 1}-#{{@shader_log_top + shader_log_visible_rows, lines.size}.min} of #{lines.size}"
          draw_text(more, lx + lw - 10 - measure_text(more, 11), ly + lh - 15, 11, Palette.muted)
        end
      end

      private def draw_shader_buttons(x : Int32) : Nil
        draw_text("Ctrl+Enter compiles - Ctrl+S saves - Esc back to the list", x + 12, shader_buttons_y + 4, 12, Palette.muted)
        {% for pair in [{"shader_compile_rect", "Compile"}, {"shader_cancel_rect", "Cancel"}] %}
          bx, by, bw, bh = {{pair[0].id}}
          draw_thin_outline(bx, by, bw, bh, Chrome.border)
          draw_text({{pair[1]}}, bx + (bw - measure_text({{pair[1]}}, 12)) // 2, by + 4, 12, Palette.text)
        {% end %}
        bx, by, bw, bh = shader_save_rect
        Raylib.draw_rectangle(bx, by, bw, bh, Palette.link)
        draw_text("Save", bx + (bw - measure_text("Save", 12)) // 2, by + 4, 12, Palette.background)
      end

      # --- the mode line --------------------------------------------------

      def shader_edit_mode_line : String
        state = if refusal = @shader_edit_refusal
                  refusal
                elsif outcome = @shader_outcome
                  if outcome.ok?
                    @shader_saved_note == :saved ? "saved" : "compiled"
                  else
                    shader_failure_heading(outcome, false).downcase
                  end
                end
        parts = ["editing #{@shader_edit_new ? @shader_name_field.text : @shader_edit_name}"]
        parts << state if state
        parts << "Ctrl+Enter compiles" unless @shader_saved_note == :saved
        parts << "Ctrl+S saves" if shader_edit_dirty?
        parts << "Esc back to the list"
        parts.join(" - ")
      end

      # --- the manifest -----------------------------------------------------

      # What a render scenario asserts about the editor; null when it is
      # not open.
      def shader_editor_manifest(j : JSON::Builder) : Nil
        unless @mode == Mode::ShaderEdit
          j.field "shader_editor", nil
          return
        end
        j.field "shader_editor" do
          j.object do
            j.field "name", @shader_edit_new ? @shader_name_field.text : @shader_edit_name
            j.field "new", @shader_edit_new
            j.field "dirty", shader_edit_dirty?
            j.field "name_focused", @shader_name_focused
            j.field "caret" { j.array { j.number @shader_editor.cursor.row; j.number @shader_editor.cursor.col } }
            j.field "compiled", @shader_outcome ? (@shader_outcome.try(&.ok?) ? "ok" : "failed") : "not-yet"
            j.field "marked" { j.array { shader_marked_lines.each { |n| j.number n } } }
            j.field "log" { j.array { @drawn_shader_log.each { |t| j.string t } } }
          end
        end
      end
    end
  end
end
