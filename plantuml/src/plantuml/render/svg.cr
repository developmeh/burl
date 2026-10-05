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
    # What draws across tiles rather than from one (slice 3's bars, which
    # a diagram may open with `++` on any message): each is called once
    # per render, after every tile has drawn and before anything is
    # written, so what it buffers after a lifeline lands there.
    alias Drawer = Layout, SvgOut -> Nil
    DRAWERS = [] of Drawer

    def self.render(layout : Layout) : String
      ops = SvgOut.new
      layout.tiles.each { |t| t.draw(layout, ops) if layout.on_page?(t) }
      DRAWERS.each(&.call(layout, ops))
      w, h = layout.width_px, layout.height_px
      String.build do |io|
        io << %(<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" contentStyleType="text/css" )
        io << %(data-diagram-type="SEQUENCE" height="#{h}px" preserveAspectRatio="none" )
        io << %(style="width:#{w}px;height:#{h}px;background:#FFFFFF;" version="1.1" viewBox="0 0 #{w} #{h}" )
        io << %(width="#{w}px" zoomAndPan="magnify"><defs/><g>)
        layout.legend.try { |l| legend(io, l) if l.top? }
        layout.boxes.each { |b| box(io, b) }
        breaks = layout.lifeline_breaks
        layout.columns.each do |c|
          lifeline(io, c, breaks, title(c.participant, layout.context.diagram.hides.stereotype?))
          ops.after_lifeline?(c.index).try { |extra| io << extra.to_s }
        end
        layout.columns.each { |c| Heads.draw(io, c.participant.kind, c.head, c.head_name, false) }
        layout.columns.each { |c| (f = c.foot) && (n = c.foot_name) && Heads.draw(io, c.participant.kind, f, n, true) }
        io << ops.body.to_s
        layout.legend.try { |l| legend(io, l) unless l.top? }
        io << %(</g></svg>)
      end
    end

    # A column's lifeline: one titled `<g>` per unbroken piece, and between
    # two pieces the break's 1,4-dotted line outside any group (a delay,
    # `...`: measured on 1.2026.3 / 208af3a, 2026-10-05, the pieces
    # 44.0679-83.7739 and 111.7739-153.4799 around 83.7739-111.7739).
    # Two breaks that touch are two dotted lines with no piece between
    # (two delays in a row, measured by burl-66 the same day: dotted
    # 199.48..227.48 and 227.48..270.462 between one group and the next).
    # With no breaks this is the one piece from top to bottom.
    private def self.lifeline(io : IO, c : Column, breaks : Array({Float64, Float64}), title : String) : Nil
      from = c.top
      breaks.each do |top, bottom|
        next unless from <= top && top < c.bottom
        lifeline_piece(io, c, from, top, title) if from < top
        stop = {bottom, c.bottom}.min
        io << %(<line style="stroke:#181818;stroke-width:0.5;stroke-dasharray:1,4;" )
        io << %(x1="#{num(c.x)}" x2="#{num(c.x)}" y1="#{num(top)}" y2="#{num(stop)}"/>)
        from = stop
      end
      lifeline_piece(io, c, from, c.bottom, title) if from < c.bottom
    end

    private def self.lifeline_piece(io : IO, c : Column, top : Float64, bottom : Float64, title : String) : Nil
      io << %(<g><title>#{title}</title>)
      io << %(<rect fill="#000000" fill-opacity="0.00000" height="#{num(bottom - top)}" width="8" )
      io << %(x="#{num(c.x - Constants::LIFELINE_HALF)}" y="#{num(top)}"/>)
      io << %(<line style="stroke:#181818;stroke-width:0.5;stroke-dasharray:5,5;" )
      io << %(x1="#{num(c.x)}" x2="#{num(c.x)}" y1="#{num(top)}" y2="#{num(bottom)}"/></g>)
    end

    # A lifeline's title as the oracle writes it: the participant's name,
    # or `<<stereotype>>` when it has one, with every character but a
    # letter, a digit, a space, `-`, `_` and `.` written as `.` (measured
    # 2026-10-05: `Ünïcødé` is `.n.c.d.`, `a b-c_d.e(f)g:h/i` is
    # `a b-c_d.e.f.g.h.i`, `<<Ab c-d>>` is `..Ab c-d..`). The oracle reads
    # `\t` in a name as one character (`Tab\there` is `Tab.here`); the
    # parser keeps it as two, which is not modelled here. A stereotyped
    # participant is refused today, so that form waits for the slice
    # that draws one. Under `hide stereotype` the title is the name
    # (`"Long name" as A <<Stereo>>` is titled `Long name`, 2026-10-05).
    def self.title(p : Participant, hide_stereotype : Bool = false) : String
      text = (s = p.stereotype) && !hide_stereotype ? "<<#{s}>>" : p.name
      text.gsub { |ch| ch.ascii_alphanumeric? || ch.in?(' ', '-', '_', '.') ? ch : '.' }
    end

    # A message: its head polygon, its shaft, its label's texts.
    def self.message(io : IO, m : MessageDraw) : Nil
      points = m.head.join(',') { |x, y| "#{num(x)},#{num(y)}" }
      io << %(<polygon fill="#181818" points="#{points}" style="stroke:#181818;stroke-width:1;"/>)
      dash = m.dotted? ? "stroke-dasharray:2,2;" : ""
      io << %(<line style="stroke:#181818;stroke-width:1;#{dash}" x1="#{num(m.shaft[0])}" x2="#{num(m.shaft[1])}" )
      io << %(y1="#{num(m.y)}" y2="#{num(m.y)}"/>)
      m.label_box.try { |b| label_box(io, b) }
      m.labels.each { |label| text(io, label) }
    end

    # A padded label's rect: drawn, though it shows nothing.
    def self.label_box(io : IO, b : Rect) : Nil
      io << %(<rect fill="none" height="#{num(b.h)}" style="stroke:none;stroke-width:1;" width="#{num(b.w)}" x="#{num(b.x)}" y="#{num(b.y)}"/>)
    end

    def self.text(io : IO, t : TextRun) : Nil
      io << %(<text fill="#000000" font-family="sans-serif" font-size="#{num(t.size)}" #{t.bold ? %(font-weight="700" ) : ""}lengthAdjust="spacing" )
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
        Text.as_drawn(text).each_char do |c|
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
