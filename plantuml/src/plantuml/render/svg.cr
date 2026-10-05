module PlantUML::Render
  # The SVG of a `Layout`, drawn with the oracle's conventions: its
  # element order, colours, stroke widths and dashes, as PlantUML
  # 1.2026.3 draws a teoz diagram (T1 p02, read 2026-10-04). Plan 318
  # decision F (Paul, 2026-10-04: "Both"): the same SVG is read by
  # `OracleGeometry`, the reader the oracle's own SVG goes through, so
  # the two can be compared shape for shape.
  #
  # Order, as the oracle draws it: each lifeline in a `<g>` titled with
  # its participant's name, followed by whatever a tile draws after that
  # lifeline; then every head with its name; then every footbox with its
  # name; then each tile's body drawing, in element order. Numbers are
  # printed to four decimals with trailing zeros dropped, as the oracle
  # prints them. A tile draws through the helpers below, so every kind
  # prints the same way.
  module Svg
    def self.render(layout : Layout) : String
      ops = SvgOut.new
      layout.tiles.each(&.draw(layout, ops))
      w, h = layout.width_px, layout.height_px
      String.build do |io|
        io << %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" contentStyleType="text/css" )
        io << %(data-diagram-type="SEQUENCE" height="#{h}px" preserveAspectRatio="none" )
        io << %(style="width:#{w}px;height:#{h}px;background:#FFFFFF;" version="1.1" viewBox="0 0 #{w} #{h}" )
        io << %(width="#{w}px" zoomAndPan="magnify"><defs/><g>)
        layout.columns.each do |c|
          lifeline(io, c)
          ops.after_lifeline?(c.index).try { |extra| io << extra.to_s }
        end
        layout.columns.each { |c| head(io, c.head, c.head_name) }
        layout.columns.each { |c| head(io, c.foot, c.foot_name) }
        io << ops.body.to_s
        io << %(</g></svg>)
      end
    end

    private def self.lifeline(io : IO, c : Column) : Nil
      height = c.bottom - c.top
      io << %(<g><title>#{escape(c.participant.name)}</title>)
      io << %(<rect fill="#000000" fill-opacity="0.00000" height="#{num(height)}" width="8" )
      io << %(x="#{num(c.x - Constants::LIFELINE_HALF)}" y="#{num(c.top)}"/>)
      io << %(<line style="stroke:#181818;stroke-width:0.5;stroke-dasharray:5,5;" )
      io << %(x1="#{num(c.x)}" x2="#{num(c.x)}" y1="#{num(c.top)}" y2="#{num(c.bottom)}"/></g>)
    end

    private def self.head(io : IO, r : Rect, name : TextRun) : Nil
      io << %(<rect fill="#E2E2F0" height="#{num(r.h)}" rx="2.5" ry="2.5" style="stroke:#181818;stroke-width:0.5;" )
      io << %(width="#{num(r.w)}" x="#{num(r.x)}" y="#{num(r.y)}"/>)
      text(io, name)
    end

    # A message: its head polygon, its shaft, its label.
    def self.message(io : IO, m : MessageDraw) : Nil
      points = m.head.join(',') { |x, y| "#{num(x)},#{num(y)}" }
      io << %(<polygon fill="#181818" points="#{points}" style="stroke:#181818;stroke-width:1;"/>)
      dash = m.dotted? ? "stroke-dasharray:2,2;" : ""
      io << %(<line style="stroke:#181818;stroke-width:1;#{dash}" x1="#{num(m.shaft[0])}" x2="#{num(m.shaft[1])}" )
      io << %(y1="#{num(m.y)}" y2="#{num(m.y)}"/>)
      if label = m.label
        text(io, label)
      end
    end

    def self.text(io : IO, t : TextRun) : Nil
      io << %(<text fill="#000000" font-family="sans-serif" font-size="#{num(t.size)}" lengthAdjust="spacing" )
      io << %(textLength="#{num(t.width)}" x="#{num(t.x)}" y="#{num(t.y)}">#{escape(t.text)}</text>)
    end

    # Four decimals, trailing zeros and a bare point dropped.
    def self.num(v : Float64) : String
      s = "%.4f" % v
      s = s.rstrip('0').rstrip('.') if s.includes?('.')
      s == "-0" ? "0" : s
    end

    # As the oracle escapes text: the XML specials by name, and every
    # character outside ASCII as a decimal reference (`ü` is `&#252;`,
    # measured 2026-10-04).
    def self.escape(text : String) : String
      String.build do |io|
        text.each_char do |c|
          case c
          when '&' then io << "&amp;"
          when '<' then io << "&lt;"
          when '>' then io << "&gt;"
          when '"' then io << "&quot;"
          else
            c.ord < 128 ? io << c : io << "&#" << c.ord << ';'
          end
        end
      end
    end
  end
end
