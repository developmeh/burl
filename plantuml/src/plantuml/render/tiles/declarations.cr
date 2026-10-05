module PlantUML::Render
  # Elements that place nothing: a participant declaration only names a
  # column (A2 lists the zero-height elements in §8.2), and `!pragma
  # teoz true` names the engine this layout always is (plan 193,
  # decision A). Any other pragma is refused.
  Tiles.register(ParticipantDecl) { |_el, _index, _ctx| nil }

  Tiles.register(Pragma) do |el, _index, _ctx|
    p = el.as(Pragma)
    unless p.name.downcase == "teoz" && p.value.try(&.downcase) == "true"
      raise Refused.new("!pragma #{p.name} #{p.value}", p.line_number)
    end
    nil
  end
end

module PlantUML::Render
  # A skinparam line places nothing; the layout reads its value through
  # `Context#skinparam`, and `DiagramChecks` refuses a key no slice draws.
  Tiles.register(Skinparam) { |_el, _index, _ctx| nil }
end
