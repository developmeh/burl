module Burl
  module UI
    @[Part("window")]
    class App
      # --- the Behaviour page of Edit theme (plan 285, SLICE TREEBAR (b)) --
      #
      # Paul, 2026-11-18, REVIEW note 1514, Decision 3 again: *"A Behaviour
      # page in Edit theme"* (frame 15), after Edit theme turned out to have
      # no room at 300 x 250 for rows at its foot. A Colours | Behaviour
      # toggle in the same footprint; Colours is the page that always was,
      # 12 px lower (the picker gave the 12 up: 76 to 64; 22 would not fit under the search drawer at 500x300), and Behaviour
      # holds the three auto-hide flags a theme carries
      # (`Theme::Behaviour`). Ticking one on a shipped theme forks it into
      # the custom scheme, as moving a colour does.
      THEME_TAB_W            = 80
      THEME_TAB_H            = 14
      THEME_BEHAVIOUR_ROW    = 24
      THEME_BEHAVIOUR_FIELDS = {
        {"autohide_tree", "Nav tree bar hides"},
        {"autohide_context", "Context bar hides"},
        {"autohide_notes", "Note bar hides"},
      }

      @theme_page : Int32 = 0

      def theme_behaviour_page? : Bool
        @theme_page == 1
      end

      def set_theme_page!(page : Int32) : Nil
        @theme_page = page.clamp(0, 1)
      end

      def toggle_theme_behaviour!(name : String) : Nil
        set_theme_behaviour!(name, !Palette.current.behaviour.field(name))
      end

      def theme_tab_bounds(page : Int32) : Tuple(Int32, Int32, Int32, Int32)
        {THEME_PANEL_X + THEME_PAD + page * (THEME_TAB_W + 2), theme_panel_y + THEME_ROW_TABS,
         THEME_TAB_W, THEME_TAB_H}
      end

      private def theme_tab_at(px : Int32, py : Int32) : Int32?
        (0..1).find do |page|
          x, y, w, h = theme_tab_bounds(page)
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      def theme_behaviour_row_bounds(index : Int32) : Tuple(Int32, Int32, Int32, Int32)
        {THEME_PANEL_X + THEME_PAD, theme_panel_y + THEME_ROW_SWATCH + index * THEME_BEHAVIOUR_ROW,
         THEME_PANEL_W - 2 * THEME_PAD, THEME_BEHAVIOUR_ROW - 4}
      end

      private def draw_theme_tabs : Nil
        {"Colours", "Behaviour"}.each_with_index do |label, page|
          x, y, w, h = theme_tab_bounds(page)
          on = page == @theme_page
          Raylib.draw_rectangle(x, y, w, h, on ? Chrome.ink : Palette.background)
          draw_thin_outline(x, y, w, h, Chrome.border)
          text_w = measure_text(label, FOOTER_FONT_SIZE)
          draw_text(label, x + (w - text_w) // 2, y + (h - FOOTER_FONT_SIZE) // 2, FOOTER_FONT_SIZE,
            on ? Palette.background : Chrome.ink)
        end
      end

      private def draw_theme_behaviour_page(theme : Theme) : Nil
        THEME_BEHAVIOUR_FIELDS.each_with_index do |(name, label), i|
          x, y, _, h = theme_behaviour_row_bounds(i)
          on = theme.behaviour.field(name)
          box = h
          draw_text(label, x + box + 8, y + (h - MENU_FONT_SIZE) // 2, MENU_FONT_SIZE, Chrome.ink)
          Raygui.check_box(Raylib::Rectangle.new(x: x.to_f32, y: y.to_f32, width: box.to_f32, height: h.to_f32),
            Pointer(LibC::Char).null, pointerof(on))
          set_theme_behaviour!(name, on)
        end
        hint = Footer.truncate("A hidden bar shows on hover, and after a scroll.",
          THEME_PANEL_W - 2 * THEME_PAD) { |s| measure_text(s, FOOTER_FONT_SIZE) }
        draw_text(hint, THEME_PANEL_X + THEME_PAD, theme_panel_y + THEME_ROW_SWATCH + 3 * THEME_BEHAVIOUR_ROW + 4,
          FOOTER_FONT_SIZE, Chrome.hint)
      end
    end
  end
end
