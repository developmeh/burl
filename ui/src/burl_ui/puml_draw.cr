require "plantuml"
require "plantuml/render"
# The shard's entry for state, which brings in description and both
# kinds' drawing: their parser files do not require what they name.
require "plantuml/state"
require "./puml_dot"
require "./puml_fence"

module Burl
  module UI
    # A PlantUML fence as SVG (plan 1591), by burl's own PlantUML shard
    # (`plantuml/`). Runs in the svg worker child, never on the frame:
    # the shard has no time or size guard of its own, so the child's clock
    # and address-space limit are what hold a hostile diagram. The child
    # is its own process group, so a `dot` it starts dies with it
    # (`SvgChild`).
    #
    # Sequence diagrams are drawn by the shard alone. State and C4 are
    # laid out by Graphviz `dot` (slice 4), found by `PumlDot`; a copy of
    # burl with none refuses them, saying so.
    #
    # Never raises: a diagram the shard cannot draw is a `Refusal`, with the
    # line it names, counted from 1 at the fence's first line.
    module PumlDraw
      record Refusal, reason : String, line : Int32?

      # The fence's diagram as SVG, or why it is not drawn, any line counted
      # in the fence as written.
      #
      # `skin` is the scheme's skinparams (slice 3, REVIEW 1592 D). They are
      # a sequence diagram's, and the shard's state and description
      # renderers refuse every one of them by name ("skinparam
      # defaultFontColor in a state diagram"), so a state or C4 fence is
      # drawn without them, in the shard's own colors. Measured 2026-12-05,
      # when the first render of a drawn state fence came back refused.
      def self.svg(source : String, dot : String? = PumlDot.path, skin : String = "") : Bytes | Refusal
        d = PlantUML.parse(source)
        return graph_svg(PlantUML::Description.parse(source), "a C4 or description diagram", dot) if PlantUML::Description.handoff?(d)
        return graph_svg(PlantUML::State.parse(source), "a state diagram", dot) if PlantUML::State.handoff?(d)
        sequence_svg(source, skin)
      end

      # A sequence diagram, drawn by the shard alone, with the scheme in it.
      private def self.sequence_svg(source : String, skin : String) : Bytes | Refusal
        d = PlantUML.parse(PumlFence.skinned(skin, source))
        if u = d.unsupported.first?
          return Refusal.new(u.message, PumlFence.fence_line(u.line_number, skin, source))
        end
        doc = PlantUML::Render::Page.build(PlantUML::Render::Layout.compute(d, page: 0))
        PlantUML::Render::Svg.serialise(doc).to_slice
      rescue e : PlantUML::Render::Refused
        # The construct alone: the row reads "not drawn: <it> (line N)"
        # (REVIEW 1592 C's frame).
        Refusal.new(e.construct, PumlFence.fence_line(e.line_number, skin, source))
      rescue e : PlantUML::Render::Unmeasurable
        Refusal.new("text the shard cannot size: #{e.message}", nil)
      end

      # A state or description graph, laid out by `dot`. Its parse
      # refusal comes first, as the shard's CLI does it.
      private def self.graph_svg(g : PlantUML::Description::Graph | PlantUML::State::Graph,
                                 kind : String, dot : String?) : Bytes | Refusal
        if u = g.diagram.unsupported.first?
          return Refusal.new(u.message, u.line_number)
        end
        return Refusal.new(NO_DOT % kind, nil) unless dot
        doc = case g
              in PlantUML::State::Graph       then PlantUML::State::Draw.page(g, dot: dot)
              in PlantUML::Description::Graph then PlantUML::Description::Draw.page(g, dot: dot)
              end
        PlantUML::Render::Svg.serialise(doc).to_slice
      rescue e : PlantUML::Render::Refused
        Refusal.new(e.construct, e.line_number)
      rescue e : PlantUML::Render::Unmeasurable
        Refusal.new("text the shard cannot size: #{e.message}", nil)
      end

      NO_DOT = "%s needs Graphviz, which this copy of burl does not have"
    end
  end
end
