require "./edge_band"
require "./ground_shaders"

module Burl
  module UI
    # The shaders burl ships and a person can install from the bind panel
    # (plan 1857, DECOR-STARTERS; Paul chose "starter shaders in the bind
    # panel, drift first" on 2026-11-26). A starter is copied into the
    # file's `shaders` table under its own name, and from then on it is an
    # ordinary shader of the file.
    #
    # The panel lists only the starters whose `// burl: for` line matches
    # the picked region: `drift` for an edge, the two grounds for a pane,
    # all three for a floating panel (`App#bind_uses`).
    module StarterShaders
      # name => GLSL source, in the order the panel lists them.
      ALL = {
        EdgeBand::DRIFT_NAME             => EdgeBand::DRIFT,
        GroundShaders::DUSK_WASH_NAME    => GroundShaders::DUSK_WASH,
        GroundShaders::CLOUD_MEADOW_NAME => GroundShaders::CLOUD_MEADOW,
      }

      # What the panel says under the name.
      DESCRIPTIONS = {
        EdgeBand::DRIFT_NAME             => "a slow wandering line, with grain",
        GroundShaders::DUSK_WASH_NAME    => "a still wash, peach into lavender",
        GroundShaders::CLOUD_MEADOW_NAME => "clouds over a meadow, moving",
      }
    end
  end
end
