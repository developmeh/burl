require "../spec_helper"
require "../../src/burl_ui/*"

# `#draw` and `#reset_draw_modes!` replaced by stand-ins, for the specs
# that drive `App#draw_guarded` with no window. Kept in one file, required
# by each of them, because every `ui/spec` file compiles into one binary
# and two copies of a reopened def leave only the last
# (`checks.burl-spec-clash`).
#
# `#draw` is replaced outright, by a block the spec sets: a local
# `just spec ui` on one file links no raygui (the nix check does), and
# referencing the real `#draw` breaks that link. No other spec under
# `ui/spec` calls `#draw` (grep, 2026-10-17).
#
# The draw modes are reset by raylib calls a spec cannot make without a
# window, so `#reset_draw_modes!` is replaced by a counter: the spec shows
# it is called, not what raylib does with it.
class Burl::UI::App
  class_property draw_for_spec : Proc(Nil)? = nil
  class_property draw_mode_resets = 0

  def draw : Nil
    Burl::UI::App.draw_for_spec.try &.call
  end

  private def reset_draw_modes! : Nil
    Burl::UI::App.draw_mode_resets += 1
  end
end
