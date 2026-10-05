module PlantUML::Render
  # `newpage` (§8.10, T46): a tile 21 tall (`NewpageTile`, 1 + 2 x 10)
  # whose dashed line, 10 below its top, runs border to border, and where
  # one page ends and the next begins. Ruling I gives T46 to 1.2026.8,
  # whose pages are measured 2026-10-05 off the 1.2026.8 jar (149874a):
  #
  # - the whole diagram is laid out once; page i shows the body from the
  #   previous newpage tile's top (0 for the first) to this one's top + 21
  #   (the full body for the last), so the newpage tile is drawn on both
  #   pages it divides (`PlayingSpaceWithParticipants.getYMin/getYMax`);
  # - every page repeats every head and footbox, the footbox at the
  #   page's end; lifelines are drawn whole and clipped to the page,
  #   which reaches 1 past its end (`UClip ... pageHeight + 1`): page one
  #   of `A -> B : x`, `newpage`, `A -> B : y` has lifelines to 105.774
  #   and its footboxes at 104.774;
  # - the separator is `stroke:#181818;stroke-width:0.5;dasharray 2,2`.
  #
  # 1.2026.3 draws page one at the whole diagram's height and no
  # separator (T46). A page title (`newpage title`) is drawn like a
  # diagram title, which the renderer refuses, so it is refused here; so
  # is a `newpage` inside a group, whose frame the page would cut.
  class NewpageTile < Tile
    HEIGHT = 21.0 # 1 + 2 x MARGINY
    LINE   = 10.0 # MARGINY

    def height(ctx : Context) : Float64
      HEIGHT
    end

    def draw(layout : Layout, svg : SvgOut) : Nil
      y = layout.cy(@top) + LINE
      io = svg.body
      io << %(<line style="stroke:#181818;stroke-width:0.5;stroke-dasharray:2,2;" )
      io << %(x1="#{Svg.num(layout.left_border)}" x2="#{Svg.num(layout.right_border)}" y1="#{Svg.num(y)}" y2="#{Svg.num(y)}"/>)
    end
  end

  Tiles.register(Newpage) do |el, index, ctx|
    np = el.as(Newpage)
    raise Refused.new("a newpage title", np.line_number) if np.title
    raise Refused.new("a newpage inside a group", np.line_number) if ctx.nested?
    NewpageTile.new(np, index)
  end
end
