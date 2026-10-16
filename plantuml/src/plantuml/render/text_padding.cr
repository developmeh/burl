module PlantUML::Render
  # `skinparam padding N` (07 T42, T139), in its one-line and its block
  # form alike. Every text 1.2026.8 draws through creole is a
  # `SheetBlock1` padded N on every side (`Display.getCreole`,
  # `Display.java:692-700` at `149874a`, from `SkinParam.getPadding`): the
  # block is 2N wider and taller than its text, and the text N in from
  # its left and top. So a head is 2N wider and taller with its name N
  # further in, a label's row 2N taller with its text N further right and
  # down, and a numbered label pads its number and its text as two blocks
  # (`createMessageNumber`), the text 3N right of where it was. A message
  # with no label draws no text and does not move (`TextBlockEmpty`).
  #
  # Every construct the shard draws was measured padded at N = 5 and 40
  # (2026-10-15, 07 T139). Padding beside `MinClassWidth`,
  # `SequenceMessagePadding` or `SequenceMessageMargin` is unmeasured,
  # and refused by name.
  module TextPadding
    # N: the value the diagram ends on, 0 with none. 1.2026.8 reads a
    # value that is not a number as 0 (`SkinParam.getAsDouble`); that one
    # is refused here instead, being unmeasured.
    def self.of(d : Diagram) : Float64
      last = nil
      d.elements.each { |el| last = el if el.is_a?(Skinparam) && el.normalized_key == "padding" }
      return 0.0 unless el = last
      v = el.value.strip
      raise Refused.new("skinparam #{el.key} #{v}", el.line_number) unless v.matches?(/\A\d+(?:\.\d+)?\z/)
      v.to_f
    end

    def self.check(ctx : Context) : Nil
      d = ctx.diagram
      return if of(d) == 0.0
      d.elements.each do |el|
        next unless el.is_a?(Skinparam) && el.normalized_key.in?("minclasswidth", "sequencemessagepadding", "sequencemessagemargin")
        raise Refused.new("skinparam #{el.key} with skinparam padding", el.line_number)
      end
    end
  end
end
