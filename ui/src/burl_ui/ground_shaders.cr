module Burl
  module UI
    # burl's two ground starters (plan 1857 G2b; Paul, REVIEW 2047 item 6:
    # "dusk-wash and cloud-meadow both, as starters beside drift"). Each says
    # `// burl: for ground`, so a pane's picker offers it and an edge's does
    # not.
    #
    # The sources are read in at compile time from `grounds/`, the same files
    # the shader bench times, so what was benched is what ships.
    module GroundShaders
      DUSK_WASH_NAME = "dusk-wash"
      # Still: it declares `time` and never reads it, so it is drawn once.
      DUSK_WASH = {{ read_file("#{__DIR__}/grounds/dusk-wash.frag") }}

      CLOUD_MEADOW_NAME = "cloud-meadow"
      # Animated: it reads `time`, so it redraws at the animation rate until
      # Animation stops cuts in (REVIEW 2047 item 2 A).
      CLOUD_MEADOW = {{ read_file("#{__DIR__}/grounds/cloud-meadow.frag") }}
    end
  end
end
