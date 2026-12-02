require "../spec_helper"
require "../../src/burl_ui/*"

# Helpers for the specs that drive a real `App` with no window, kept in
# one file and required by every spec that uses them. Every `ui/spec`
# file compiles into one binary, so two files reopening `App` with a def
# of the same name and parameter list leave only the copy loaded last,
# and a one-file run cannot show which (`checks.burl-spec-clash`).
class Burl::UI::App
  def spec_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  # Through `#run_script`, one step at a time, not `#run_script_step`: the
  # former is the script path the render harness takes, and its per-step
  # compare is what marks the saver for a verb's edit. Calling the step
  # alone skips it, and a paste then looked lost to the gate (measured --
  # an artefact of the harness, not of burl).
  def spec_step(step : String) : Nil
    run_script(step)
  end

  def spec_run_script_step(step : String) : Nil
    run_script_step(step)
  end

  def spec_actions : RaylibCompose::ActionTable
    @actions
  end

  def spec_detect_external_change! : Nil
    detect_external_change!
  end

  def spec_save_or_compact! : Nil
    save_or_compact!
  end

  # A key row's action, the way a frame runs it after `Keymap#dispatch`.
  def spec_fire_key!(row : Burl::Keys::Binding) : Nil
    fire!(row)
  end

  def spec_context_menu_action!(action : String) : Nil
    dispatch_context_menu_action(action)
  end

  # A view's `x`, as `#handle_views_band_click` runs it once its hit test
  # has found the zone, which needs a window.
  def spec_views_x!(id : Int64) : Nil
    with_action_input("views:x") { delete_view!(id) }
  end
end
