require "./app"

module Burl
  module UI
    # The settings panel's three animation rows (plan 186, REVIEW 1532 RV1;
    # Paul: "Approved as drawn"): Animation fps, Animation stops (its box is
    # `#draw_animation_stop_dropdown`, drawn after every row), and the cost
    # line (`AnimationCost`). Their own file and one arm in
    # `#draw_settings_row`, which was at its complexity limit.
    @[Part("window")]
    class App
      private def draw_animation_settings_row(row : Int32) : Nil
        case row
        when SETTINGS_ROW_ANIMATION_FPS
          draw_settings_label("Animation fps", row)
          animation_fps = @settings.animation_fps
          Raygui.spinner(settings_control_bounds(row),
            Pointer(LibC::Char).null, pointerof(animation_fps),
            Settings::MIN_ANIMATION_FPS, Settings::MAX_ANIMATION_FPS, false)
          set_animation_fps!(animation_fps)
        when SETTINGS_ROW_ANIMATION_STOP
          # The box itself is `#draw_animation_stop_dropdown`, drawn after
          # every row so its open list covers the rows below it.
          draw_settings_label("Animation stops", row)
        when SETTINGS_ROW_ANIMATION_COST
          bounds = settings_control_bounds(row)
          draw_text(animation_cost_line, SETTINGS_PANEL_X + 6,
            bounds.y.to_i + (SETTINGS_CONTROL_H - SETTINGS_NOTE_FONT_SIZE) // 2,
            SETTINGS_NOTE_FONT_SIZE, Chrome.hint)
        end
      end

      private def set_animation_fps!(fps : Int32) : Nil
        return if fps == @settings.animation_fps
        @settings.set_animation_fps!(fps)
        @settings.save
      end

      private def set_animation_stop_index!(index : Int32) : Nil
        seconds = Settings::ANIMATION_STOP_OPTIONS[index]? || return
        return if seconds == @settings.animation_stop_seconds
        @settings.set_animation_stop_seconds!(seconds)
        @settings.save
      end
    end
  end
end
