require "./app"
require "./fonts"
require "./shader_compile_log"
require "./shader_inventory"
require "./shader_log"
require "./app_shader_editor_draw"

module Burl
  module UI
    # The shader editor (plan 186 slice 10; REVIEW 1506, SE1-SE5r): a
    # floating `panel.shader_editor` opened from the bind panel's Edit
    # (or E) on a shader, or its "+ new shader" row. The source is drawn
    # in DejaVu Sans Mono with line numbers; the compile log sits under
    # it; Compile, Save and Cancel are at the foot.
    #
    # - Ctrl+Enter or Compile compiles; so does Save (Paul, question 4).
    #   Nothing compiles on a timer.
    # - Save writes the source through `#commit_authored_shader!`, the
    #   authored path, so your own save keeps the file's trust (ruling
    #   m1). A source that does not compile is still saved, and the log
    #   stays red (Paul, question 5).
    # - The log lists every error the driver reports, and every source
    #   line one names is marked (Paul, 2026-11-18, after the correction
    #   on 1506).
    # - Esc goes back to the bind panel's list. Nothing previews before
    #   the flip (the coordinator's approval of the plan, matching the
    #   October ruling), so Esc has nothing to put back.
    #
    # The keyboard runs through the body's shared input core
    # (`#update_editor_input`), as the remark editor's does: every
    # `input_*` arm in app_body.cr names `Mode::ShaderEdit`.
    @[Part("window")]
    class App
      SHADER_EDITOR_GUTTER =  44
      SHADER_EDITOR_ROW_H  =  20
      SHADER_EDITOR_TEXT   =  14
      SHADER_LOG_H         = 110
      SHADER_LOG_ROW_H     =  19
      SHADER_BUTTON_W      =  80
      SHADER_BUTTON_H      =  20

      # A new shader's first source: the uniforms burl hands a region
      # (ADR-0023 §3) and a fragment that draws the region as it was.
      # It says it is for edges, since "+ new shader" is on an edge's bind
      # panel (review 2045 item 3 B); its author can change the line.
      SHADER_STARTER = <<-GLSL
        #version 330
        // burl: for edges
        in vec2 fragTexCoord;
        in vec4 fragColor;
        uniform vec2 resolution;   // the region's own rectangle
        uniform vec4 fg;
        out vec4 finalColor;

        void main() {
            finalColor = fragColor;
        }
        GLSL

      @shader_editor : RaylibWidgets::TextEditor = RaylibWidgets::TextEditor.new
      # The shader being edited. For a new one this is the name field's
      # text, and nothing by that name is in the file until Save.
      @shader_edit_name : String = ""
      @shader_edit_new : Bool = false
      @shader_name_field : RaylibWidgets::LineEdit = RaylibWidgets::LineEdit.new(max_chars: 64)
      # True while a new shader's name has the keyboard instead of its
      # source. Only a new shader's name can be edited (ruling m4): an
      # existing one's would orphan every binding that names it.
      @shader_name_focused : Bool = false
      # The source as the file holds it, for "(edited, not saved)".
      @shader_edit_saved : String = ""
      # The last compile's outcome; nil until something compiles it.
      @shader_outcome : ShaderCompileLog::Outcome? = nil
      # The source that outcome is of. Marks and line numbers hold only
      # while the text is still this (burl-support2's break pass, F4):
      # an edit above an error moves the line it names.
      @shader_compiled_source : String? = nil
      # What the last Save did, for the log's heading; nil before a save.
      @shader_saved_note : Symbol? = nil
      # A refusal to say in the log (a duplicate name, a busy file).
      @shader_edit_refusal : String? = nil
      @shader_source_top : Int32 = 0
      @shader_log_top : Int32 = 0
      # The editor's face. One load per process, on the first open, and
      # kept (`Fonts.load_mono`'s contract); the regular face when the
      # build has no mono face.
      @shader_mono : Raylib::Font? = nil
      @shader_mono_tried : Bool = false
      # What compiles the source: `ShaderCompileLog.compile`, which needs a
      # GL context. A spec, which has none, hands in a stub that answers
      # the outcome it wants to test.
      @shader_compiler : Proc(String, ShaderCompileLog::Outcome) = ->(source : String) { ShaderCompileLog.compile(source) }

      # --- opening and closing --------------------------------------------

      # Edit on the bind panel's selected row (SE1). "none" opens nothing.
      def open_shader_editor!(name : String) : Nil
        return unless @mode == Mode::DecorateBind
        source = ShaderInventory.inventory(@db)[name]? || return
        start_shader_edit!(name, source, new: false)
      end

      # Edit and E on the bind panel: the selected shader, a new one on
      # "+ new shader", nothing on "none".
      def shader_edit_selected! : Nil
        if bind_new_row_selected?
          open_new_shader!
        elsif name = @bind_rows[@bind_selected]?
          open_shader_editor!(name)
        end
      end

      # "+ new shader": a starter source under the first free `shader-N`.
      def open_new_shader! : Nil
        return unless @mode == Mode::DecorateBind
        start_shader_edit!(next_shader_name, SHADER_STARTER, new: true)
      end

      private def start_shader_edit!(name : String, source : String, new : Bool) : Nil
        @shader_edit_name = name
        @shader_edit_new = new
        @shader_name_field = RaylibWidgets::LineEdit.new(max_chars: 64)
        @shader_name_field.set(name, select_all: true)
        @shader_name_focused = false
        @shader_edit_saved = new ? "" : source
        @shader_editor = RaylibWidgets::TextEditor.new(source)
        @shader_outcome = nil
        @shader_compiled_source = nil
        @shader_saved_note = nil
        @shader_edit_refusal = nil
        @shader_source_top = 0
        @shader_log_top = 0
        enter_shader_edit_mode!
      end

      # Esc and Cancel: back to the bind panel's list, the edit dropped.
      def close_shader_editor! : Nil
        return unless @mode == Mode::ShaderEdit
        leave_shader_edit_mode!
        rebuild_bind_rows!
      end

      private def next_shader_name : String
        taken = ShaderInventory.inventory(@db).keys.to_set
        n = 1
        while taken.includes?("shader-#{n}")
          n += 1
        end
        "shader-#{n}"
      end

      def shader_edit_dirty? : Bool
        @shader_edit_new || @shader_editor.text != @shader_edit_saved
      end

      # --- compiling and saving -------------------------------------------

      # Ctrl+Enter and Compile. The failure also goes to the session's
      # shader log, as an icon's does, marked as the editor's.
      # `burl.ui.shader.compile`, as `ShaderCache#compile` emits it.
      def compile_shader_edit! : Nil
        return unless @mode == Mode::ShaderEdit
        source = @shader_editor.text
        Burl::Trace.tracer.span("burl.ui.shader.compile") do |span|
          compile_shader_edit_source!(source)
          DecorationTrace.describe_compile(span, @shader_edit_name, source, @shader_outcome.try(&.failure).nil?)
        end
      end

      private def compile_shader_edit_source!(source : String) : Nil
        outcome = @shader_compiler.call(source)
        if failure = outcome.failure
          @shader_cache.log.record(@shader_edit_name, Burl::Shader.content_hash_of(source), failure, origin: "editor")
        end
        @shader_outcome = outcome
        @shader_compiled_source = source
        @shader_saved_note = nil
        @shader_edit_refusal = nil
        @shader_log_top = 0
      end

      # Ctrl+S and Save: compile, then write whatever compiled or not.
      def save_shader_edit! : Nil
        return unless @mode == Mode::ShaderEdit
        name = @shader_edit_new ? @shader_name_field.text.strip : @shader_edit_name
        if refusal = shader_name_refusal(name)
          @shader_edit_refusal = refusal
          return
        end
        compile_shader_edit!
        source = @shader_editor.text
        unless commit_authored_shader!(name, source, create_only: @shader_edit_new)
          @shader_edit_refusal = @authored_last_refusal.try(&.sub(/\Ashader /, "")) || "not saved"
          return
        end
        @shader_edit_name = name
        @shader_edit_new = false
        @shader_name_focused = false
        @shader_edit_saved = source
        @shader_saved_note = :saved
      end

      # Why a new shader's name cannot be saved, or nil.
      private def shader_name_refusal(name : String) : String?
        return nil unless @shader_edit_new
        return "not saved: a shader needs a name" if name.empty?
        return "not saved: this file already has a shader named #{name}" if ShaderInventory.inventory(@db).has_key?(name)
        nil
      end

      # --- the frame ------------------------------------------------------

      def update_shader_editor : Nil
        # The command keys are keymap rows (plan 1501's pattern): the
        # chains end the frame when a row fires, as the polls they replace
        # returned (backend/src/burl/keymap_dialogs.cr, ShaderEdit*).
        return if dispatch_keys(Keys::Chain::ShaderEditCommit) { |row| fire!(row); true }
        return if dispatch_keys(Keys::Chain::ShaderEditKeys) { |row| fire!(row); true }
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        if Raylib::MouseButton::Left.pressed? && shader_editor_press!(mx, my)
          return
        end
        update_shader_wheel(mx, my, Raylib.get_mouse_wheel_move)
        if @shader_name_focused
          # Enter or Tab hands the keyboard to the source; the field's
          # own keys are the field's.
          return if dispatch_keys(Keys::Chain::ShaderEditName) { |row| fire!(row); true }
          update_text_field_keys
          # The characters typed this frame, into the field (`#type_char`'s
          # ShaderEdit arm), as Find's field drains them. The shared input
          # core does this for the source, and this branch never reaches
          # it: without the drain a typed name went nowhere, which only a
          # real keyboard showed (shaderedit-gesture.sh, C6).
          while (ch = Raylib.get_char_pressed) != 0
            type_char(ch.chr)
          end
          return
        end
        update_editor_input(mx, my)
      end

      # `shader-escape`: one layer per press (#476), the name field first,
      # then extra carets, then back to the bind panel's list. Only in the
      # editor: a script naming it in another mode does nothing (plan
      # 1501 2c1's F1, an editor verb that edited the body behind it).
      def shader_escape! : Nil
        return unless @mode == Mode::ShaderEdit
        if @shader_name_focused
          @shader_name_focused = false
        elsif @shader_editor.cursors.size > 1
          @shader_editor.collapse_to_primary
        else
          close_shader_editor!
        end
      end

      # `shader-name-done`: Enter or Tab in a new shader's name field hands
      # the keyboard to the source. Nothing outside the field.
      def shader_name_done! : Nil
        return unless @mode == Mode::ShaderEdit && @shader_name_focused
        @shader_name_focused = false
      end

      # Tab in the editor: a new shader's name has no indent, so there it
      # hands the keyboard to the source; in the source it indents, at
      # each caret or across the selected lines, as the body's Tab does.
      def shader_tab! : Nil
        if @shader_name_focused
          @shader_name_focused = false
          return
        end
        if @shader_editor.selection_ranges.empty?
          @shader_editor.insert_text(@settings.indent_string)
        else
          @shader_editor.indent_lines(@settings.indent_string)
        end
        follow_shader_caret!
      end

      # A left press the editor answers itself. True when the frame's
      # input is over.
      private def shader_editor_press!(mx : Int32, my : Int32) : Bool
        if inside?(shader_compile_rect, mx, my)
          @actions["shader-compile"].call
          return true
        end
        if inside?(shader_save_rect, mx, my)
          @actions["shader-save"].call
          return true
        end
        if inside?(shader_cancel_rect, mx, my)
          @actions["shader-cancel"].call
          return true
        end
        if @shader_edit_new && inside?(shader_name_rect, mx, my)
          @shader_name_focused = true
          return true
        end
        if inside?(shader_source_rect, mx, my)
          @shader_name_focused = false
          return false
        end
        true
      end

      # The wheel is the editor's wherever it is turned, so nothing behind
      # the panel scrolls (burl-support2's break pass, F2): over the log
      # it scrolls the log, over the source the source, anywhere else
      # nothing. The shared input core skips its own wheel in ShaderEdit.
      def update_shader_wheel(mx : Int32, my : Int32, wheel : Float32) : Nil
        return if wheel == 0
        step = wheel.round.to_i
        if inside?(shader_log_rect, mx, my)
          @shader_log_top = (@shader_log_top - step).clamp(0, {shader_log_lines.size - shader_log_visible_rows, 0}.max)
        elsif inside?(shader_source_rect, mx, my)
          @shader_source_top = (@shader_source_top - step * 3).clamp(0, {@shader_editor.line_count - shader_visible_rows, 0}.max)
        end
      end

      # --- the source's geometry, for the shared input core ----------------

      private def shader_mono_font : Raylib::Font
        unless @shader_mono_tried
          @shader_mono_tried = true
          @shader_mono = Fonts.load_mono
        end
        @shader_mono || @faces.font
      end

      # One glyph's advance: the mono face is fixed-pitch, and raylib adds
      # its spacing after every glyph, so two glyphs less one is one cell.
      private def shader_cell_w : Int32
        two = Raylib.measure_text_ex(shader_mono_font, "MM", SHADER_EDITOR_TEXT.to_f32, @faces.spacing).x
        one = Raylib.measure_text_ex(shader_mono_font, "M", SHADER_EDITOR_TEXT.to_f32, @faces.spacing).x
        {(two - one).round.to_i, 1}.max
      end

      private def shader_text_x : Int32
        x, _, _, _ = shader_source_rect
        x + SHADER_EDITOR_GUTTER + 8
      end

      private def shader_visible_rows : Int32
        _, _, _, h = shader_source_rect
        {(h - 16) // SHADER_EDITOR_ROW_H, 1}.max
      end

      def shader_at?(mx : Int32, my : Int32) : Bool
        inside?(shader_source_rect, mx, my)
      end

      # The source does not wrap: a shader is code, and a wrapped line of
      # code would put the compiler's line numbers beside the wrong text.
      def shader_wrap : RaylibWidgets::TextEditor::WrapSpec
        RaylibWidgets::TextEditor::WrapWidth.columns(Int32::MAX)
      end

      def shader_position_at(mx : Int32, my : Int32) : RaylibWidgets::TextEditor::Pos?
        return nil unless shader_at?(mx, my)
        _, y, _, _ = shader_source_rect
        row = (@shader_source_top + (my - (y + 8)) // SHADER_EDITOR_ROW_H).clamp(0, @shader_editor.line_count - 1)
        col = ((mx - shader_text_x + shader_cell_w // 2) // shader_cell_w).clamp(0, @shader_editor.line(row).size)
        RaylibWidgets::TextEditor::Pos.new(row: row, col: col)
      end

      def shader_move_visual(kind : Symbol, extending : Bool) : Nil
        case kind
        when :up   then @shader_editor.move_up(shader_wrap, extending)
        when :down then @shader_editor.move_down(shader_wrap, extending)
        when :home then @shader_editor.move_home(shader_wrap, extending)
        else            @shader_editor.move_end(shader_wrap, extending)
        end
      end

      # Keeps the caret's row on screen.
      def follow_shader_caret! : Nil
        row = @shader_editor.cursor.row
        rows = shader_visible_rows
        if row < @shader_source_top
          @shader_source_top = row
        elsif row >= @shader_source_top + rows
          @shader_source_top = row - rows + 1
        end
      end

      # --- geometry -------------------------------------------------------

      # SE2: beside the tree's divider, over the body, so the picked
      # region stays in view; 852x716 at 1280x800, pulled in to fit.
      def shader_editor_bounds : Tuple(Int32, Int32, Int32, Int32)
        x = (@tree_pane_width + 20).clamp(8, {@window_w - 400, 8}.max)
        w = {@window_w - x - 30, 360}.max
        y = 32
        h = {content_h - 64, 300}.max
        {x, y, w, h}
      end

      private def shader_name_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, _ = shader_editor_bounds
        {x + 8, y + 26, {w // 2, 160}.max, 24}
      end

      def shader_source_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = shader_editor_bounds
        top = y + 64
        bottom = y + h - 56 - SHADER_LOG_H - 32
        {x + 12, top, w - 24, {bottom - top, SHADER_EDITOR_ROW_H * 3}.max}
      end

      def shader_log_rect : Tuple(Int32, Int32, Int32, Int32)
        x, y, w, h = shader_editor_bounds
        {x + 12, y + h - 56 - SHADER_LOG_H, w - 24, SHADER_LOG_H}
      end

      private def shader_buttons_y : Int32
        _, y, _, h = shader_editor_bounds
        y + h - 30
      end

      private def shader_compile_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = shader_editor_bounds
        {x + w - 262, shader_buttons_y, SHADER_BUTTON_W, SHADER_BUTTON_H}
      end

      private def shader_save_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = shader_editor_bounds
        {x + w - 174, shader_buttons_y, SHADER_BUTTON_W, SHADER_BUTTON_H}
      end

      private def shader_cancel_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = shader_editor_bounds
        {x + w - 86, shader_buttons_y, SHADER_BUTTON_W, SHADER_BUTTON_H}
      end

      # --- actions --------------------------------------------------------

      private def shader_editor_actions : Hash(String, Proc(Nil))
        {
          "shader-edit"      => -> { shader_edit_selected!; nil },
          "shader-new"       => -> { open_new_shader!; nil },
          "shader-compile"   => -> { compile_shader_edit!; nil },
          "shader-save"      => -> { save_shader_edit!; nil },
          "shader-cancel"    => -> { close_shader_editor!; nil },
          "shader-escape"    => -> { shader_escape!; nil },
          "shader-name-done" => -> { shader_name_done!; nil },
        } of String => Proc(Nil)
      end
    end
  end
end
