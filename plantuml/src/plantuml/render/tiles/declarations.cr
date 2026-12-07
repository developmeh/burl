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

module PlantUML::Render
  # A C4 sprite's declaration draws nothing (07 T142).
  Tiles.register(SpriteDecl) { |_el, _index, _ctx| nil }
  FontSizes.honours(SpriteDecl)
  TextAlignment.honours(SpriteDecl)

  # C4's two `<style>` blocks colour one text each and move nothing (07
  # T143). Where that text is missing they draw nothing, so they place
  # nothing. Where it exists they are refused by name, because burl does
  # not draw the colour yet: `referenceHeader` with a ref, and `delay`
  # with a delay that has text (a bare `...` draws none).
  Tiles.register(StyleBlock) do |el, _index, ctx|
    s = el.as(StyleBlock)
    coloured = ctx.diagram.elements.any? do |e|
      s.selector == "referenceHeader" ? e.is_a?(Ref) : e.is_a?(Spacer) && e.kind.delay? && !e.text.nil?
    end
    raise Refused.new("a <style> #{s.selector} block with a #{s.selector == "delay" ? "delay's text" : "ref"}", s.line_number) if coloured
    nil
  end
  FontSizes.honours(StyleBlock)
  TextAlignment.honours(StyleBlock)
end

module PlantUML::Render
  # `ignore newpage` and `autonewpage N` place nothing, and neither does a
  # `newpage` that `ignore newpage` turned off (01 S19): 1.2026.10 draws
  # c0047 and c0510 as one page, and c0048, c0511 and c0512 as if the
  # line were not there.
  Tiles.register(PageSetting) { |_el, _index, _ctx| nil }
  Tiles.register(IgnoredNewpage) { |_el, _index, _ctx| nil }
  FontSizes.honours(PageSetting)
  TextAlignment.honours(PageSetting)
  FontSizes.honours(IgnoredNewpage)
  TextAlignment.honours(IgnoredNewpage)
end
