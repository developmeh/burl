require "./app"

module Burl
  module UI
    # The settings panel's Text contrast row (plan 1857 G4; REVIEW 2053 items
    # 1 and 2): how far text over a ground changes color, Off, 3:1, 4.5:1 or 7:1. Its box
    # is a dropdown on Wrap at's raygui contract (`#draw_wrap_dropdown`),
    # drawn after every row so its open list covers the rows below it, and
    # like Wrap at it edits the file's pin while the file pins it.
    @[Part("window")]
    class App
      @ground_contrast_dropdown_open = false

      private def draw_ground_contrast_dropdown : Nil
        return unless settings_row_visible?(SETTINGS_ROW_GROUND_CONTRAST)
        active = @settings.ground_contrast_index
        clicked = Raygui.dropdown_box(settings_control_bounds(SETTINGS_ROW_GROUND_CONTRAST),
          Settings::GROUND_CONTRAST_LABELS.to_unsafe.as(Pointer(LibC::Char)), pointerof(active),
          @ground_contrast_dropdown_open)
        set_ground_contrast_index!(active)
        toggle_ground_contrast_dropdown! unless clicked.zero?
      end

      protected def toggle_ground_contrast_dropdown! : Nil
        # No row with `ShaderFeature` off, and an open flag with no row would
        # hold the panel's wheel and click-away.
        return unless @mode == Mode::Settings && SETTINGS_ROW_GROUND_CONTRAST >= 0
        @ground_contrast_dropdown_open = !@ground_contrast_dropdown_open
        fit_ground_contrast_dropdown! if @ground_contrast_dropdown_open
      end

      # The panel's scroll and its close-all clear the flag through here, so
      # every write of it stays in this file (burl-seams, "app state is
      # written in one file").
      private def close_ground_contrast_dropdown! : Nil
        @ground_contrast_dropdown_open = false
      end

      # raygui's list opens only downward, so opening it scrolls the panel
      # far enough for the list to end above the content's floor, as
      # `#fit_animation_stop_dropdown!` does for the row above.
      private def fit_ground_contrast_dropdown! : Nil
        over = settings_panel_y + settings_panel_h - content_h
        scroll_settings!((over + SETTINGS_ROW_H - 1) // SETTINGS_ROW_H) if over > 0
      end

      # The row writes the layer the "This file" section chose: the file's
      # pin while it pins the level, settings.json otherwise.
      private def set_ground_contrast_index!(index : Int32) : Nil
        value = Settings::GROUND_CONTRAST_OPTIONS[index % Settings::GROUND_CONTRAST_OPTIONS.size]
        return if value == @settings.ground_contrast
        if @settings.pinned?("ground_contrast")
          pin_for_file!("ground_contrast", value)
          return
        end
        @settings.set_ground_contrast!(value)
        @settings.save
      end
    end
  end
end
