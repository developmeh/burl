require "./settings"

module Burl
  module UI
    # The custom scheme's stored inks, read back with the tolerance
    # every hand-editable value in settings.json gets: a value that is not
    # one `#rrggbb` reads as nil, costing the value rather than the app,
    # and `Theme.restore` then takes the parent's or derives the ink from
    # the scheme's own colors. The three properties stay in settings.cr
    # with the others. `burl03` joined when the theme editor's third row
    # began editing it (plan 1857, theme item 5c, A), and the control
    # colors `burl04`-`burl06` with the fourth row (THEME-5B).
    class Settings
      def custom_theme_burl01_hex : String?
        stored_ink_hex(@custom_theme_burl01)
      end

      def custom_theme_burl02_hex : String?
        stored_ink_hex(@custom_theme_burl02)
      end

      def custom_theme_burl03_hex : String?
        stored_ink_hex(@custom_theme_burl03)
      end

      # `burl04`-`burl06`, the control fill, outline and text, in that
      # order (THEME-5B).
      def custom_theme_control_hexes : Array(String?)
        [@custom_theme_burl04, @custom_theme_burl05, @custom_theme_burl06].map { |v| stored_ink_hex(v) }
      end

      private def stored_ink_hex(value : String?) : String?
        value if value && HEX_COLOUR.matches?(value)
      end
    end
  end
end
