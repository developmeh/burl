require "plantuml"
require "plantuml/render"
# The shard's own entry for state (which brings in description): its
# parser files do not require what they name. Only `handoff?` is called,
# so nothing that runs `dot` is reached.
require "plantuml/state"

module Burl
  module UI
    # A PlantUML fence as SVG (plan 1591, slice 1), by burl's own PlantUML
    # shard (`plantuml/`). Runs in the svg worker child, never on the frame:
    # the shard has no time or size guard of its own, so the child's clock
    # and address-space limit are what hold a hostile diagram.
    #
    # Sequence diagrams only (REVIEW 1592 B: "Sequence first; state and C4
    # once `dot` is packaged"). The shard draws those two kinds by running
    # Graphviz `dot`, which no burl package ships, so they are refused here
    # by name, before anything would look for it.
    #
    # Never raises: a diagram the shard cannot draw is a `Refusal`, with the
    # line it names, counted from 1 at the fence's first line.
    module PumlDraw
      record Refusal, reason : String, line : Int32?

      # The fence's diagram as SVG, or why it is not drawn.
      def self.svg(source : String) : Bytes | Refusal
        d = PlantUML.parse(source)
        return Refusal.new(WAITS_ON_DOT % "a state diagram", nil) if PlantUML::State.handoff?(d)
        return Refusal.new(WAITS_ON_DOT % "a C4 or description diagram", nil) if PlantUML::Description.handoff?(d)
        if u = d.unsupported.first?
          return Refusal.new(u.message, u.line_number)
        end
        doc = PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(d, page: 0))
        PlantUML::Render::Svg.serialise(doc).to_slice
      rescue e : PlantUML::Render::Refused
        # The construct alone: the row reads "not drawn: <it> (line N)"
        # (REVIEW 1592 C's frame).
        Refusal.new(e.construct, e.line_number)
      rescue e : PlantUML::Render::Unmeasurable
        Refusal.new("text the shard cannot size: #{e.message}", nil)
      end

      WAITS_ON_DOT = "burl does not draw %s yet"
    end
  end
end
