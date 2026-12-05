require "plantuml/description/dot"
require "./bundled"

module Burl
  module UI
    # Which Graphviz `dot` draws a state or C4 fence (plan 1591 slice 4,
    # REVIEW 2205: "Ship it in all three"). The shard lays those kinds out
    # by running `dot`, and burl has two places to find one:
    #
    # - **Shipped beside burl-ui**, in a release: `libexec/burl/dot` in the
    #   Linux tree and `Contents/MacOS/dot` in the Mac app, each with its
    #   libraries and plugins (`nix/dist/flake-module.nix`). Graphviz 15.1.0
    #   on Linux and Apple Silicon. On an Intel Mac it is 12.2.1, the
    #   newest nixpkgs-intel has, which the shard is not tested against
    #   (Paul, 2026-12-05: "we ship them 12 and 15 for everyone else").
    # - **The nix build's own**, baked in at compile time from
    #   `BURL_PLANTUML_DOT` (`PlantUML::Description::Dot::PINNED`).
    #
    # The shipped one wins: a release's burl-ui still carries the store
    # path it was built with, and that path is not on the host. Never
    # looked up on PATH, so the version that draws is always one burl chose.
    module PumlDot
      NAME = "dot"

      # Set only by the UI spec binary when it serves as an svg child, so a
      # spec can hand the child a stand-in `dot`.
      class_property override : String? = nil

      # The `dot` to run, or nil when this copy of burl has none that runs.
      def self.path(exe : String? = Bundled.executable,
                    pinned : String = PlantUML::Description::Dot::PINNED) : String?
        if o = override
          return o
        end
        if exe
          shipped = File.join(File.dirname(exe), NAME)
          return shipped if File::Info.executable?(shipped)
        end
        pinned if !pinned.empty? && File::Info.executable?(pinned)
      end
    end
  end
end
