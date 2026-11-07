module PlantUML
  # Text art (`-tutxt`) as PlantUML 1.2026.3 draws it: the classic
  # engine's layout (`sequencediagram/graphic/`) on a grid of characters
  # (`asciiart/`), both read at `208af3a` (plan 318, slice 11; Paul,
  # 2026-10-04: "1.2026.3 classic"). It shares nothing with the teoz SVG
  # layout but the parse and the folds.
  #
  # Slices 11a and 11b draw participant heads and footboxes, lifelines,
  # and messages between two participants or to oneself, with their
  # labels, under every arrowhead and decoration (the text art draws
  # them all as `>` and `<`) and hidden.
  # Anything else raises `NotDrawn`, naming the construct, rather than
  # being drawn approximately.
  #
  # ```
  # d = PlantUML.parse("@startuml\nAlice -> Bob : hello\n@enduml")
  # PlantUML::Txt.render(d).first.first # => "     ┌─────┐          ┌───┐"
  # ```
  module Txt
    # A construct the text art does not draw yet. `line_number` is the
    # source line that holds it, where the refusal can name one.
    class NotDrawn < Exception
      getter construct : String
      getter line_number : Int32?

      def initialize(@construct : String, @line_number : Int32? = nil)
        super("not drawn in text art yet: #{@construct}")
      end
    end

    # The diagram as pages of lines -- always one page. 1.2026.3's text art
    # does not paginate: `newpage` draws a `═` rule across the one page
    # (`ComponentTextNewpage`), so there is nothing for a caller to join.
    # The array stays so a paginating renderer can share the shape.
    def self.render(diagram : Diagram) : Array(Array(String))
      [Classic.new(diagram).lines]
    end
  end
end
