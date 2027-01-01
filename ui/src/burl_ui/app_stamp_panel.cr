require "raylib-cr"
require "./app"
require "./app_stamps"
require "./app_stamp_drag"
require "./stamp_panel"
require "./stamp_button"
require "./stamp_panel_layout"
require "./sticker_shaders"
require "./shader_pragmas"
require "./app_stamp_pictures"
require "./caption_fit"
require "./sticker_pictures"

module Burl
  module UI
    # The "+ stamp" button and the docked sticker panel (plan 1857, ADR-0062
    # design F; frames Paul approved on 2026-11-26 and 2026-11-27: stickers
    # item 2 A, item 7 A, and "Stickers anywhere" items 1 to 4 A).
    #
    # The button sits at the right end of the path row on any note's page, in
    # every format, and shows only while the pointer is over that row (merge
    # review item 3 B). It opens the panel: a scrolling grid of live tiles, the
    # plays toggle, the size, Place and Cancel. A sticker is placed by
    # dragging its tile out of the panel onto the page (`app_stamp_drag.cr`),
    # and Place and Enter pin it in the middle of the visible page; either
    # closes the panel.
    #
    # Like Ctrl+F's bar the panel is a state laid over the tree, not a mode:
    # while it is open it has the keyboard (`#host_mode_update` asks it
    # first), and a press outside it closes it and still reaches the note.
    @[Part("window")]
    class App
      STAMP_BUTTON       = "+ stamp"
      STAMP_TEXT         = 13
      STAMP_PANEL_EDGE   =  8
      STAMP_TILE_PICTURE = 48
      STAMP_FILL         = Raylib::Color.new(r: 0xC9, g: 0xC9, b: 0xC9, a: 0xFF)
      STAMP_LINE         = Raylib::Color.new(r: 0x83, g: 0x83, b: 0x83, a: 0xFF)
      STAMP_LABEL        = Raylib::Color.new(r: 0x68, g: 0x68, b: 0x68, a: 0xFF)
      STAMP_ON           = Raylib::Color.new(r: 0x5F, g: 0xB4, b: 0xF5, a: 0xFF)
      STAMP_TILE         = Raylib::Color.new(r: 0xFA, g: 0xFA, b: 0xFA, a: 0xFF)
      STAMP_CHOSEN       = Raylib::Color.new(r: 0xCC, g: 0xE5, b: 0xFF, a: 0xFF)
      STAMP_CHOSEN_EDGE  = Raylib::Color.new(r: 0x2F, g: 0x7F, b: 0xE8, a: 0xFF)
      STAMP_AMBER        = Raylib::Color.new(r: 0xFF, g: 0xB9, b: 0x38, a: 0xFF)
      STAMP_STARTER_NOTE = "burl's own, copied into this file when you place"
      STAMP_IN_FILE_NOTE = "burl's own, already in this file"
      STAMP_STILL_NOTE   = "this file's own version, runs once you enable shaders"
      STAMP_STILL_WAITS  = {"waits for", "Enable"}
      STAMP_NO_SHADERS   = "no shaders in this file - add one in Decorate mode"

      @stamp_panel : StampPanel? = nil
      # What the panel was opened on, so a different note closes it.
      @stamp_panel_note : Int64? = nil
      @stamp_panel_title : String = ""
      # The caption row's field (frame pic-1-tile), for every sticker, and
      # whether it has the keys. It keeps its text while the panel is open.
      @stamp_caption_editor : RaylibWidgets::TextEditor? = nil
      @stamp_caption_focused = false
      # The visible tiles whose picture or program drew nothing on the last
      # frame, by label, for the manifest: a tile left empty and a tile
      # running look alike in a frame where the program draws little.
      @stamp_tiles_blank = [] of String

      STAMP_CAPTION_LABEL = "caption"
      STAMP_CAPTION_HINT  = "optional, up to 60 letters"
      STAMP_ADD_PLUS      = "+"
      STAMP_ADD_WORD      = "picture"
      STAMP_ADD_ENTER     = "Enter opens the browser"

      def stamp_panel : StampPanel?
        @stamp_panel
      end

      def stamp_panel_open? : Bool
        !@stamp_panel.nil?
      end

      # --- the button -------------------------------------------------------

      # Shown only while the pointer is over the path row (merge review item
      # 3 B, `StampButton`).
      def stamp_button_rect : {Int32, Int32, Int32, Int32}?
        available = page_stamps_shown? && path_row_shown? && @stamp_panel.nil? && @stamp_drag.nil?
        mx, my = stamp_pointer
        StampButton.rect(available, @body_pane_x, @body_pane_width, PATH_ROW_H,
          measure_text(STAMP_BUTTON, STAMP_TEXT), PATH_ROW_PAD, mx, my)
      end

      private def draw_stamp_button : Nil
        return unless rect = stamp_button_rect
        x, y, w, h = rect
        Raylib.draw_rectangle(x, y, w, h, STAMP_FILL)
        draw_thin_outline(x, y, w, h, STAMP_LINE)
        draw_text(STAMP_BUTTON, x + 8, y + (h - STAMP_TEXT) // 2, STAMP_TEXT, STAMP_LABEL)
      end

      # A press on the button, before the note sees it.
      def update_stamp_button : Bool
        return false unless Raylib::MouseButton::Left.pressed?
        mx, my = stamp_pointer
        return false unless StampButton.pressed?(stamp_button_rect, mx, my)
        open_stamp_panel!
        true
      end

      # --- opening and closing ----------------------------------------------

      # What the grid offers: this file's own shaders that build under the
      # trust gate (`#icon_shader`), burl's stickers first in the sheet's
      # order; then burl's own stickers the file does not carry yet, as
      # starters (item 7 A, Paul 2026-11-27: their tiles run at once, even in
      # a file whose shaders are not enabled, because they are burl's own
      # code and not the file's). Placing a starter copies it into the file.
      # Then burl's picture stickers, and last the pictures this file's
      # stickers have used (PICTURE-REOPEN), just before "+ picture".
      #
      # Of the file's shaders, only those made for stickers and those that
      # say nothing about what they are for (review 2045 item 3 B;
      # `ShaderPragmas`): an edge shader such as `drift`, which declares
      # `for edges`, is not offered as a sticker. Asked before
      # `#icon_shader`, so an edge shader is not compiled to be left out.
      private def stamp_choices : Array(StampPanel::Choice)
        # Per shader since SHADER-TRUST: `#icon_shader` answers nil for one
        # that may not draw, so only those that may are listed.
        names = @shader_sources.select { |_, source| ShaderPragmas.offered?(source, ShaderPragmas::STICKERS) }
          .keys.select { |name| icon_shader(name) }
        own = StickerShaders::ALL.keys.select { |name| names.includes?(name) }
        files = (own + (names - own).sort!).map { |name| stamp_choice(name, false) }
        starters = StickerShaders::ALL.compact_map { |name, source| sticker_starter_choice(name, source) }
        files + starters + bundled_picture_choices + earlier_picture_choices
      end

      # One of burl's shader stickers as a starter tile, or nil when the
      # file's own arm lists it. A sticker the file already holds keeps its
      # tile in a file whose shaders are not enabled, where the file's arm
      # is empty; otherwise placing fire there takes its tile away until
      # Enable shaders (plan 1857 STARTER-VANISHES). The tile runs burl's
      # program only while the file's copy is burl's own source; an edited
      # copy is `still` (`StampPanel::Choice`). An enabled file lists what
      # it holds in its own arm, as before, so its grid does not move.
      private def sticker_starter_choice(name : String, source : String) : StampPanel::Choice?
        held = @shader_sources[name]?
        return stamp_choice(name, true) unless held
        return nil if shader_enabled?(name)
        held == source ? stamp_choice(name, true, in_file: true) : stamp_choice(name, false, still: true)
      end

      # Whether the file holds burl's sticker `name` as burl's own source,
      # so Place pins it without copying it again: the copy is create-only
      # and refuses a name the file already has.
      private def sticker_in_file?(name : String) : Bool
        source = StickerShaders::ALL[name]? || return false
        @shader_sources[name]? == source
      end

      # burl's picture stickers (`StickerPictures`), after the shader ones:
      # starters too, copied into the note's attachments when placed.
      private def bundled_picture_choices : Array(StampPanel::Choice)
        StickerPictures::ALL.map do |sticker|
          StampPanel::Choice.new(StampPanel::PICTURE, sticker.label, "#{sticker.feeling} - #{sticker.motion}",
            sticker.animation, true, image_hash: sticker.hash_hex, default_caption: sticker.caption)
        end
      end

      private def stamp_choice(name : String, starter : Bool, in_file : Bool = false, still : Bool = false) : StampPanel::Choice
        if meta = StickerShaders::META[name]?
          StampPanel::Choice.new(name, meta[0], "#{meta[1]} - #{meta[2]}", meta[3], starter, in_file: in_file, still: still)
        else
          StampPanel::Choice.new(name, name, "", "once", starter, in_file: in_file, still: still)
        end
      end

      # burl's own sticker program, by name. **The one place a program is
      # built without the file's trust** (ADR-0062, Paul 2026-11-27, item 7
      # A): `StickerShaders::ALL` is compiled into the program, so nothing the
      # file holds reaches the driver here, and a name outside it answers
      # nil. A file's own shader, a sticker's copy in the file included, still
      # goes through `#icon_shader`'s gate.
      private def own_sticker_shader(name : String) : Raylib::Shader?
        source = StickerShaders::ALL[name]? || return
        @shader_cache.entry(name, source).shader
      end

      def open_stamp_panel! : Nil
        return unless page_stamps_shown?
        note = @body_note_id || return
        @stamp_panel = StampPanel.new(stamp_choices)
        @stamp_panel_note = note
        @stamp_panel_title = @db.db.query_one?("SELECT title FROM notes WHERE id = :id", note, as: String) || ""
        @stamp_caption_editor = RaylibWidgets::TextEditor.new("")
        @stamp_caption_focused = false
      end

      def close_stamp_panel! : Nil
        @stamp_panel = nil
        @stamp_panel_note = nil
        @stamp_caption_editor = nil
        @stamp_caption_focused = false
      end

      # The caption typed in the panel, cleaned, or nil when there is none.
      def stamp_caption_text : String?
        CaptionFit.clean(@stamp_caption_editor.try(&.text) || "").presence
      end

      def stamp_caption_focused? : Bool
        @stamp_caption_focused && !@stamp_caption_editor.nil?
      end

      # Enter and Escape in the field give the keys back to the panel; the
      # text stays.
      def leave_stamp_caption! : Nil
        @stamp_caption_focused = false
      end

      # One typed character, kept to `CaptionFit::MAX_CHARS`.
      def stamp_caption_type_char(ch : Char) : Nil
        editor = @stamp_caption_editor || return
        return if ch == '\n' || ch == '\r'
        return if editor.text.size >= CaptionFit::MAX_CHARS
        editor.insert_char(ch)
      end

      # After a paste: the field cut back to `CaptionFit::MAX_CHARS`.
      def clamp_stamp_caption! : Nil
        editor = @stamp_caption_editor || return
        return if editor.text.size <= CaptionFit::MAX_CHARS
        @stamp_caption_editor = cut = RaylibWidgets::TextEditor.new(editor.text[0, CaptionFit::MAX_CHARS])
        cut.move_end(CaptionFit::MAX_CHARS, false)
      end

      # --- where the panel is -----------------------------------------------

      # Bottom right of the body, above the footer.
      def stamp_panel_origin : {Int32, Int32}
        x = {@body_pane_x + @body_pane_width - StampPanelLayout::W - STAMP_PANEL_EDGE, @body_pane_x + 4}.max
        y = {stamp_pane_bottom - StampPanelLayout::H - 4, body_text_top + 4}.max
        {x, y}
      end

      # --- the frame ----------------------------------------------------------

      # Over everything the body draws, a recipe's RUN bar included: the
      # button, the panel and a sticker being dragged. From the body surface,
      # after `#draw_body_pane`.
      def draw_stamp_overlay : Nil
        return unless page_stamps_shown?
        draw_stamp_button
        if panel = @stamp_panel
          draw_stamp_panel(panel)
        end
        draw_stamp_ghost
        release_offscreen_pictures!
      end

      private def draw_stamp_panel(panel : StampPanel) : Nil
        px, py = stamp_panel_origin
        Raylib.draw_rectangle(px, py, StampPanelLayout::W, StampPanelLayout::H, Palette.background)
        draw_thin_outline(px, py, StampPanelLayout::W, StampPanelLayout::H, Chrome.border)
        title = "STAMP ON: #{@stamp_panel_title.strip[0, 26]}"
        draw_text(title, px + StampPanelLayout::PAD, StampPanelLayout.title_y(py), 12, Chrome.hint)
        if panel.empty?
          draw_text(STAMP_NO_SHADERS, px + StampPanelLayout::PAD, StampPanelLayout.grid_top(py) + 8, 12, Chrome.hint)
        else
          draw_stamp_tiles(panel, px, py)
        end
        draw_stamp_controls(panel, px, py)
      end

      private def draw_stamp_tiles(panel : StampPanel, px : Int32, py : Int32) : Nil
        @stamp_tiles_blank.clear
        panel.visible.each_with_index do |index, slot|
          x, y, w, h = StampPanelLayout.tile(px, py, slot)
          if panel.add_tile?(index)
            draw_stamp_add_tile(x, y, w, h, panel.add_tile_chosen?)
            next
          end
          chosen = index == panel.selected
          Raylib.draw_rectangle(x, y, w, h, chosen ? STAMP_CHOSEN : STAMP_TILE)
          draw_thin_outline(x, y, w, h, chosen ? STAMP_CHOSEN_EDGE : STAMP_LINE)
          choice = panel.choices[index]
          if choice.still
            draw_stamp_still_tile(choice.label, x, y, w)
            next
          end
          key = choice.image_hash ? "tile:#{choice.image_hash}" : "tile:#{choice.shader}"
          drew = paint_stamp(choice.shader, choice.image_hash, choice.default_caption, key, "perpetual",
            x + (w - STAMP_TILE_PICTURE) // 2, y + 6, STAMP_TILE_PICTURE, choice.starter)
          @stamp_tiles_blank << choice.label unless drew
        end
        if words = stamp_label_words(panel)
          stamp_caption_lines(words, StampPanelLayout::W - 2 * StampPanelLayout::PAD).each_with_index do |line, i|
            draw_text(line, px + StampPanelLayout::PAD, StampPanelLayout.caption_y(py) + i * 11, 11, Chrome.hint)
          end
        end
      end

      # The line under the grid: the chosen sticker's label, or what Enter
      # does on "+ picture" (frame pics-keys-a), then how many tiles are
      # below. Nil when nothing is chosen.
      private def stamp_label_words(panel : StampPanel) : String?
        more = panel.more_below
        tail = more > 0 ? " - #{more} more below (scroll)" : ""
        return "#{STAMP_ADD_PLUS} #{STAMP_ADD_WORD} - #{STAMP_ADD_ENTER}#{tail}" if panel.add_tile_chosen?
        choice = panel.chosen || return
        note = if choice.still
                 STAMP_STILL_NOTE
               elsif choice.in_file
                 STAMP_IN_FILE_NOTE
               elsif choice.starter
                 STAMP_STARTER_NOTE
               end
        note ? "#{choice.label} - #{note}#{tail}" : "#{choice.label}#{tail}"
      end

      # A tile whose program may not run yet (frame
      # starters-vanish-differs-a-still): its name, and that it waits for
      # Enable shaders, on the tile's own fill.
      private def draw_stamp_still_tile(label : String, x : Int32, y : Int32, w : Int32) : Nil
        draw_text(label, x + (w - measure_text(label, 12)) // 2, y + 16, 12, STAMP_LABEL)
        STAMP_STILL_WAITS.each_with_index do |line, i|
          draw_text(line, x + (w - measure_text(line, 10)) // 2, y + 36 + i * 11, 10, Chrome.hint)
        end
      end

      # Place is blue while there is a sticker to place, and grey on "+
      # picture" (frame pics-keys-a), where `#stamp_place!` does nothing.
      private def stamp_place_on?(panel : StampPanel) : Bool
        !panel.chosen.nil?
      end

      # The "+ picture" tile (frame pic-1-tile): a dashed blue edge, a plus
      # and the word, on the chosen fill when the arrow keys rest on it
      # (frame pics-keys-a).
      private def draw_stamp_add_tile(x : Int32, y : Int32, w : Int32, h : Int32, chosen : Bool) : Nil
        Raylib.draw_rectangle(x, y, w, h, chosen ? STAMP_CHOSEN : STAMP_TILE)
        draw_dashed_outline(x, y, w, h, STAMP_CHOSEN_EDGE)
        draw_text(STAMP_ADD_PLUS, x + (w - measure_text(STAMP_ADD_PLUS, 22)) // 2, y + 12, 22, STAMP_CHOSEN_EDGE)
        draw_text(STAMP_ADD_WORD, x + (w - measure_text(STAMP_ADD_WORD, 11)) // 2, y + 40, 11, STAMP_CHOSEN_EDGE)
      end

      # A one-pixel outline in dashes of 4 with gaps of 3, as filled
      # rectangles (`burl-gl-primitives` refuses raylib's line primitives).
      private def draw_dashed_outline(x : Int32, y : Int32, w : Int32, h : Int32, color : Raylib::Color) : Nil
        (0...w).step(7) do |d|
          len = {4, w - d}.min
          Raylib.draw_rectangle(x + d, y, len, 1, color)
          Raylib.draw_rectangle(x + d, y + h - 1, len, 1, color)
        end
        (0...h).step(7) do |d|
          len = {4, h - d}.min
          Raylib.draw_rectangle(x, y + d, 1, len, color)
          Raylib.draw_rectangle(x + w - 1, y + d, 1, len, color)
        end
      end

      # The caption row: its label and its field, the typed text or the
      # hint, and a caret while it has the keys.
      private def draw_stamp_caption_row(px : Int32, py : Int32) : Nil
        draw_text(STAMP_CAPTION_LABEL, px + StampPanelLayout::PAD, StampPanelLayout.words_y(py) + 5, STAMP_TEXT, Chrome.ink)
        x, y, w, h = StampPanelLayout.words(px, py)
        Raylib.draw_rectangle(x, y, w, h, STAMP_TILE)
        draw_thin_outline(x, y, w, h, STAMP_LINE)
        editor = @stamp_caption_editor
        text = editor.try(&.text) || ""
        # A caption wider than the field shows its tail, where typing is.
        shown = text
        while shown.size > 1 && measure_text(shown, 11) > w - 12
          shown = shown[1..]
        end
        if text.empty?
          draw_text(STAMP_CAPTION_HINT, x + 6, y + 4, 11, Chrome.hint) unless stamp_caption_focused?
        else
          draw_text(shown, x + 6, y + 4, 11, Chrome.ink)
        end
        return unless stamp_caption_focused? && editor
        col = (editor.cursor.col - (text.size - shown.size)).clamp(0, shown.size)
        Raylib.draw_rectangle(x + 6 + measure_text(shown[0, col], 11), y + 3, 1, h - 6, Chrome.ink)
      end

      # `text` broken at spaces into at most two lines no wider than `max_w`
      # at the caption size, the second cut with an ellipsis if it still
      # does not fit.
      private def stamp_caption_lines(text : String, max_w : Int32) : Array(String)
        lines = [] of String
        current = ""
        text.split(" ").each do |word|
          trial = current.empty? ? word : "#{current} #{word}"
          if measure_text(trial, 11) <= max_w || current.empty? || lines.size == 1
            current = trial
          else
            lines << current
            current = word
          end
        end
        lines << current
        lines.map_with_index { |line, i| i == 1 && measure_text(line, 11) > max_w ? "#{line[0, {line.size - 3, 1}.max]}..." : line }
      end

      private def stamp_button(rect : {Int32, Int32, Int32, Int32}, text : String, on : Bool = false) : Nil
        x, y, w, h = rect
        Raylib.draw_rectangle(x, y, w, h, on ? STAMP_ON : STAMP_FILL)
        draw_thin_outline(x, y, w, h, STAMP_LINE)
        draw_text(text, x + (w - measure_text(text, STAMP_TEXT)) // 2, y + (h - STAMP_TEXT) // 2, STAMP_TEXT, STAMP_LABEL)
      end

      private def draw_stamp_controls(panel : StampPanel, px : Int32, py : Int32) : Nil
        pad = StampPanelLayout::PAD
        draw_stamp_caption_row(px, py)
        draw_text("plays", px + pad, StampPanelLayout.plays_y(py) + 3, STAMP_TEXT, Chrome.ink)
        stamp_button(StampPanelLayout.once(px, py), "once", panel.animation == "once")
        stamp_button(StampPanelLayout.perpetual(px, py), "keeps going", panel.animation == "perpetual")
        draw_text("size", px + pad, StampPanelLayout.numbers_y(py), 12, Chrome.hint)
        stamp_button(StampPanelLayout.minus(px, py, 0), "-")
        stamp_button(StampPanelLayout.plus(px, py, 0), "+")
        text = panel.size_cells.to_s
        draw_text(text, px + pad + StampPanelLayout::STEP_W + (StampPanelLayout::GROUP_W - 2 * StampPanelLayout::STEP_W - 6 - measure_text(text, STAMP_TEXT)) // 2,
          StampPanelLayout.numbers_y(py) + 19, STAMP_TEXT, Chrome.ink)
        stamp_button(StampPanelLayout.place(px, py), "Place", stamp_place_on?(panel))
        stamp_button(StampPanelLayout.cancel(px, py), "Cancel")
      end

      # --- input ----------------------------------------------------------------

      # What a press on `target` does; a click and a scenario's step share it.
      # A press on a tile chooses it and starts a placing drag: letting go on
      # the page pins it, letting go on the panel keeps it chosen. A press
      # on the "+ picture" tile opens the browser instead, and one on the
      # caption field gives it the keys.
      def stamp_panel_press!(target : StampPanelLayout::Target, slot : Int32 = 0) : Nil
        panel = @stamp_panel || return
        @stamp_caption_focused = target.caption?
        case target
        in .tile?
          index = panel.visible.begin + slot
          if panel.add_tile?(index)
            open_picture_browser!
          else
            panel.select!(index)
            begin_stamp_place_drag!
          end
        in .caption?
          # The field has the keys now (above), until Enter, Escape or a
          # press anywhere else in the panel.
        in .once?      then panel.animation = "once"
        in .perpetual? then panel.animation = "perpetual"
        in .size_down? then panel.nudge_size!(-1)
        in .size_up?   then panel.nudge_size!(1)
        in .place?     then stamp_place!
        in .cancel?    then close_stamp_panel!
        in .none?, .inside?
        end
      end

      # The panel has the keyboard while it is open. Returns true when it
      # took the frame; false for a press outside it, which closes it and
      # still reaches the note.
      def update_stamp_panel : Bool
        panel = @stamp_panel || return false
        if @stamp_panel_note != @body_note_id || !page_stamps_shown?
          close_stamp_panel!
          return false
        end
        px, py = stamp_panel_origin
        mx, my = stamp_pointer
        if Raylib::MouseButton::Left.pressed?
          target, slot = StampPanelLayout.hit(px, py, mx, my, panel.visible.size)
          if target.none?
            close_stamp_panel!
            return false
          end
          stamp_panel_press!(target, slot)
          return true
        end
        wheel = Raylib.get_mouse_wheel_move
        panel.scroll!(wheel < 0 ? 1 : -1) if wheel != 0 && StampPanelLayout.hit(px, py, mx, my, 0)[0] != StampPanelLayout::Target::None
        if stamp_caption_focused?
          update_stamp_caption_keys
        else
          update_stamp_keys
        end
        true
      end

      # The caption field has the keys: the `inline-*` family, as a board's
      # lane name takes them, then the typed characters.
      private def update_stamp_caption_keys : Nil
        if key_input.mods.accel?
          dispatch_inline(Keys::Chain::InlineAccel, :stamp_caption)
          clamp_stamp_caption!
          return
        end
        return if dispatch_inline(Keys::Chain::InlineCommit, :stamp_caption)
        dispatch_inline(Keys::Chain::InlineMotion, :stamp_caption)
        while (ch = Raylib.get_char_pressed) != 0
          stamp_caption_type_char(ch.chr)
        end
      end

      # The keyboard half, apart so a spec reaches it with no note shown
      # (`keymap_dialogs_spec.cr`).
      def update_stamp_keys : Nil
        dispatch_keys(Keys::Chain::StampKeys) { |row| fire!(row); true }
      end

      # The `stamp-stickers` step: burl's four stickers into this file's
      # `shaders` table, as `edge-shader:` does for the drift edge. Run before
      # `shader-feature-on`, which adopts what the table holds.
      #
      # Written as nobody: a scenario's file stands for one received, so
      # nothing signs it (SHADER-TRUST; `shader-signed:` signs one).
      def install_stickers_for_scenario! : Nil
        shaders = Burl::Shaders.new(@db.db, nil)
        StickerShaders::ALL.each { |name, source| shaders.create(name, source) unless shaders.find(name) }
      end

      # The `stamp-sticker-edited:<name>` step: burl's sticker `name` into
      # this file's `shaders` table with one comment line added, as an edit
      # in Decorate would leave it, so the file's copy is no longer burl's
      # own (plan 1857 STARTER-VANISHES). Run before the step that adopts
      # the table.
      def install_edited_sticker_for_scenario!(name : String) : Nil
        source = StickerShaders::ALL[name]? || raise ArgumentError.new("stamp-sticker-edited: no sticker #{name}")
        Burl::Shaders.new(@db.db, nil).create(name, "#{source}\n// edited in this file\n")
      end

      # The `stamp-*` scenario steps, which drive the panel and the drags by
      # the same methods a press reaches. A drag is a grab, any number of
      # `stamp-pointer:x:y` rests, and `stamp-release`.
      def script_stamp!(step : String) : Nil
        case step
        when .starts_with?("stamp-place:")                               then place_stamp_for_scenario!(step[12..])
        when .starts_with?("stamp-hover:"), "stamp-remove", "stamp-grab" then script_stamp_hover!(step)
        when "stamp-open"                                                then open_stamp_panel!
        when "stamp-stickers"                                            then install_stickers_for_scenario!
        when .starts_with?("stamp-sticker-edited:")                      then install_edited_sticker_for_scenario!(step[21..])
        when "stamp-place-now"                                           then stamp_place!
        when .starts_with?("stamp-place-now-at:")                        then stamp_place!(step[19..])
        when "stamp-cancel"                                              then close_stamp_panel!
        when "stamp-browse-picture"                                      then open_picture_browser!
        when .starts_with?("stamp-add-picture:")                         then add_stamp_picture!(step[18..])
        when .starts_with?("stamp-place-picture:")                       then place_picture_for_scenario!(step[20..])
        when .starts_with?("stamp-caption:")
          # Underscores stand for spaces: a step cannot hold a comma, and
          # spaces read badly in scenarios.tsv.
          editor = @stamp_caption_editor || raise "stamp-caption: the panel is not open"
          editor.insert_text(step[14..].tr("_", " "))
          clamp_stamp_caption!
        when "stamp-caption-focus" then @stamp_caption_focused = true
        when .starts_with?("stamp-scroll:")
          # Scrolls the note body to row N, as the wheel would, so a sticker
          # can leave the screen and come back (plan 1857 REPLAY).
          @body_scroll.scroll_to(step[13..].to_i)
        when "stamp-release"
          mx, my = stamp_pointer
          finish_stamp_drag!(mx, my)
        when .starts_with?("stamp-pointer:")
          x, y = step[14..].split(':').map(&.to_i)
          pin_stamp_pointer!(x, y)
        when .starts_with?("stamp-grab-tile:")
          # Presses tile N of the open panel, with the pointer on its middle.
          panel = @stamp_panel || raise "stamp-grab-tile: the panel is not open"
          slot = step[16..].to_i - panel.visible.begin
          px, py = stamp_panel_origin
          tx, ty, tw, th = StampPanelLayout.tile(px, py, slot)
          pin_stamp_pointer!(tx + tw // 2, ty + th // 2)
          stamp_panel_press!(StampPanelLayout::Target::Tile, slot)
          hold_stamp_drag_for_scenario!
        when .starts_with?("stamp-tile:")
          (@stamp_panel || raise "stamp-tile: the panel is not open").select!(step[11..].to_i)
        when .starts_with?("stamp-size:")
          panel = @stamp_panel || raise "stamp-size: the panel is not open"
          panel.nudge_size!(step[11..].to_i - panel.size_cells)
        when .starts_with?("stamp-plays:")
          (@stamp_panel || raise "stamp-plays: the panel is not open").animation = step[12..]
        when "stamp-left", "stamp-right", "stamp-up", "stamp-down", "stamp-place"
          # The verbs the panel's arrow keys and Enter fire (StampKeys), by
          # the same `@actions` entry. Their names start "stamp-", so they
          # arrive here and not at the step runner's action table.
          @actions[step].call
        else
          raise "unknown stamp step #{step}"
        end
      end
    end
  end
end
