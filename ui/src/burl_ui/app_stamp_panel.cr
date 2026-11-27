require "raylib-cr"
require "./app"
require "./app_stamps"
require "./app_stamp_drag"
require "./stamp_panel"
require "./stamp_button"
require "./stamp_panel_layout"
require "./sticker_shaders"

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
      STAMP_NO_SHADERS   = "no shaders in this file - add one in Decorate mode"

      @stamp_panel : StampPanel? = nil
      # What the panel was opened on, so a different note closes it.
      @stamp_panel_note : Int64? = nil
      @stamp_panel_title : String = ""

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
      private def stamp_choices : Array(StampPanel::Choice)
        names = shader_icons_enabled? ? @shader_sources.keys.select { |name| icon_shader(name) } : [] of String
        own = StickerShaders::ALL.keys.select { |name| names.includes?(name) }
        files = (own + (names - own).sort!).map { |name| stamp_choice(name, false) }
        starters = StickerShaders::ALL.keys.reject { |name| @shader_sources.has_key?(name) }
        files + starters.map { |name| stamp_choice(name, true) }
      end

      private def stamp_choice(name : String, starter : Bool) : StampPanel::Choice
        if meta = StickerShaders::META[name]?
          StampPanel::Choice.new(name, meta[0], "#{meta[1]} - #{meta[2]}", meta[3], starter)
        else
          StampPanel::Choice.new(name, name, "", "once", starter)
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
      end

      def close_stamp_panel! : Nil
        @stamp_panel = nil
        @stamp_panel_note = nil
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
        panel.visible.each_with_index do |index, slot|
          x, y, w, h = StampPanelLayout.tile(px, py, slot)
          chosen = index == panel.selected
          Raylib.draw_rectangle(x, y, w, h, chosen ? STAMP_CHOSEN : STAMP_TILE)
          draw_thin_outline(x, y, w, h, chosen ? STAMP_CHOSEN_EDGE : STAMP_LINE)
          choice = panel.choices[index]
          paint_shader_stamp(choice.shader, "tile:#{choice.shader}", "perpetual",
            x + (w - STAMP_TILE_PICTURE) // 2, y + 6, STAMP_TILE_PICTURE, choice.starter)
        end
        if choice = panel.chosen
          more = panel.more_below
          tail = more > 0 ? " - #{more} more below (scroll)" : ""
          words = choice.starter ? "#{choice.label} - #{STAMP_STARTER_NOTE}#{tail}" : "#{choice.label}#{tail}"
          stamp_caption_lines(words, StampPanelLayout::W - 2 * StampPanelLayout::PAD).each_with_index do |line, i|
            draw_text(line, px + StampPanelLayout::PAD, StampPanelLayout.caption_y(py) + i * 11, 11, Chrome.hint)
          end
        end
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
        draw_text("plays", px + pad, StampPanelLayout.plays_y(py) + 3, STAMP_TEXT, Chrome.ink)
        stamp_button(StampPanelLayout.once(px, py), "once", panel.animation == "once")
        stamp_button(StampPanelLayout.perpetual(px, py), "keeps going", panel.animation == "perpetual")
        draw_text("size", px + pad, StampPanelLayout.numbers_y(py), 12, Chrome.hint)
        stamp_button(StampPanelLayout.minus(px, py, 0), "-")
        stamp_button(StampPanelLayout.plus(px, py, 0), "+")
        text = panel.size_cells.to_s
        draw_text(text, px + pad + StampPanelLayout::STEP_W + (StampPanelLayout::GROUP_W - 2 * StampPanelLayout::STEP_W - 6 - measure_text(text, STAMP_TEXT)) // 2,
          StampPanelLayout.numbers_y(py) + 19, STAMP_TEXT, Chrome.ink)
        stamp_button(StampPanelLayout.place(px, py), "Place", true)
        stamp_button(StampPanelLayout.cancel(px, py), "Cancel")
      end

      # --- input ----------------------------------------------------------------

      # What a press on `target` does; a click and a scenario's step share it.
      # A press on a tile chooses it and starts a placing drag: letting go on
      # the page pins it, letting go on the panel keeps it chosen.
      def stamp_panel_press!(target : StampPanelLayout::Target, slot : Int32 = 0) : Nil
        panel = @stamp_panel || return
        case target
        in .tile?
          panel.select!(panel.visible.begin + slot)
          begin_stamp_place_drag!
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
        update_stamp_keys
        true
      end

      # The keyboard half, apart so a spec reaches it with no note shown
      # (`keymap_dialogs_spec.cr`).
      def update_stamp_keys : Nil
        dispatch_keys(Keys::Chain::StampKeys) { |row| fire!(row); true }
      end

      # The `stamp-stickers` step: burl's four stickers into this file's
      # `shaders` table, as `edge-shader:` does for the drift edge. Run before
      # `shader-feature-on`, which adopts what the table holds.
      def install_stickers_for_scenario! : Nil
        shaders = Burl::Shaders.new(@db.db)
        StickerShaders::ALL.each { |name, source| shaders.create(name, source) unless shaders.find(name) }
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
        when "stamp-place-now"                                           then stamp_place!
        when "stamp-cancel"                                              then close_stamp_panel!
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
        else
          raise "unknown stamp step #{step}"
        end
      end
    end
  end
end
