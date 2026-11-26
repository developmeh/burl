require "./edge_band"

module Burl
  module UI
    # The shaders burl ships and a person can install from the bind panel
    # (plan 1857, DECOR-STARTERS; Paul chose "starter shaders in the bind
    # panel, drift first" on 2026-11-26). One entry today, `drift`, the
    # edge shader REVIEW 1727 Q2 asked for. A starter is copied into the
    # file's `shaders` table under its own name, and from then on it is an
    # ordinary shader of the file.
    module StarterShaders
      # name => GLSL source, in the order the panel lists them.
      ALL = {EdgeBand::DRIFT_NAME => EdgeBand::DRIFT}

      # What the panel says under the name.
      DESCRIPTIONS = {EdgeBand::DRIFT_NAME => "a slow wandering line, with grain"}
    end
  end
end
