module PlantUML::Render
  # The corners of an hnote or rnote beside a self-message. It is drawn
  # folded (`NoteTile#shape`), so a round corner bends the folded outline
  # into arcs, which the shard does not draw: refused by name.
  module SelfNoteCorners
    def self.check(ctx : Context, note : Note) : Nil
      return if note.shape.folded?
      # Under `RoundCorner` it bends as a note does (rc-hnote on the jar,
      # 2026-11-07), which `Skin.check` refuses for a note.
      if ctx.diagram.elements.any? { |sp| sp.is_a?(Skinparam) && sp.normalized_key == "roundcorner" }
        raise Refused.new("skinparam RoundCorner with a note", note.line_number)
      end
      # ... and so it does under its own kind's `hnoteRoundCorner` or
      # `rnoteRoundCorner` other than 0 (burl-support-3's d06, e01), which
      # `Skin` otherwise ignores for an hnote and gives only an rnote's rect.
      key = "#{Paints::NOTE_KINDS[note.shape]}roundcorner"
      corner = ctx.diagram.elements.select(Skinparam).reverse_each.find(&.normalized_key.==(key))
      if corner && corner.value.strip.to_f? != 0
        raise Refused.new("skinparam #{corner.key} #{corner.value.strip} with a note beside a self-message", note.line_number)
      end
    end
  end
end
