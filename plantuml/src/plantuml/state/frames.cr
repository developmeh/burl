module PlantUML::State
  # Frames (plan 1355 S13): the `mainframe` drawn around the page, and a
  # `frame X { … }` group drawn as a cluster with a tab. Both draw the same
  # tab (`BigFrame` and `USymbolFrame.drawFrame`, read at a00eddaf).
  module Draw
    # `mainframe` in the default skin (`plantuml.skin`, read at a00eddaf):
    # a margin of 10 above and below and 5 either side, padding of 1 above
    # and below and 5 either side, a white fill and a line 1.5 wide.
    MAINFRAME_MARGIN_X =  5.0
    MAINFRAME_MARGIN_Y = 10.0
    MAINFRAME_PAD_X    =  5.0
    MAINFRAME_PAD_Y    =  1.0
    MAINFRAME_LINE     =  1.5
    MAINFRAME_FILL     = "#FFFFFF"
    # The tab: as wide as the title and 10 more, as tall as the title and
    # 3 more, its corner cut 10; the title 3 in and 1 down.
    TAB_EXTRA_W = 10.0
    TAB_EXTRA_H =  3.0
    TAB_CORNER  = 10.0
    TAB_TEXT_X  =  3.0
    TAB_TEXT_Y  =  1.0
    # A `frame` group's border: the state group style's (`STATEDIAG_STATE_GROUP`).
    FRAME_LINE = 0.5
    # A frame less than this much wider than its title draws the title as
    # a text block, which counts in the page's extent (`frame_boxes`).
    SPECIAL_TEXT_ROOM = 25.0

    # The page inside a `mainframe` (`DiagramChromeFactory.decorateWithFrame`,
    # read at a00eddaf), drawn into `items`; returns the size of the page
    # before its document margin.
    #
    # The chrome measures the page's run before `SvekResult` moves its
    # least corner to 6, so the run is drawn where dot put it: moved only
    # by the margin, the padding and the title, and by any extent below
    # 0. Measured on w39 and two probes (2026-11-17): a state at dot's
    # x 1 and y 8 is drawn at 11 and 48.068.
    def self.mainframe(items : Array(Render::DL::Prim), top : Laid, mf : {String, Int32}, m : Render::TextMeasure) : Point
      title, line = mf
      tw = title_pieces(title, line).sum { |p| Render::Creole.width(m, p) }
      th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
      x0, y0, x1, y1 = top.raw
      ww = x0 >= 0 ? x1 : x1 - x0
      hh = y0 >= 0 ? y1 : y1 - y0
      # `BigFrame.computeWidth` and `computeHeight`: the padding's top
      # grows by the title and 10, and the height counts the title again.
      pad_top = MAINFRAME_PAD_Y + th + 10
      w = MAINFRAME_PAD_X + {ww + 12, tw + TAB_EXTRA_W}.max + MAINFRAME_PAD_X
      h = pad_top + th + hh + MAINFRAME_PAD_Y
      fx, fy = MAINFRAME_MARGIN_X, MAINFRAME_MARGIN_Y
      line_paint = Render::DL::Stroke.new(BORDER, MAINFRAME_LINE)
      items << Render::DL::Rect.new(fx, fy, w, h, Render::DL::Paint.new(fill: MAINFRAME_FILL, stroke: line_paint))
      tab(items, fx, fy, tw, th, line_paint)
      text(items, title, fx + TAB_TEXT_X, fy + TAB_TEXT_Y + m.ascent(NAME_SIZE), NAME_SIZE, m, line)
      ox = fx + MAINFRAME_PAD_X + (x0 < 0 ? -x0 : 0.0) - top.shift[0]
      oy = fy + pad_top + (y0 < 0 ? -y0 : 0.0) - top.shift[1]
      top.draw(items, ox, oy)
      {2 * MAINFRAME_MARGIN_X + w, 2 * MAINFRAME_MARGIN_Y + h}
    end

    # A frame's title: its name at 14, bold (the state group's title style,
    # w40: `font-weight="700"`). Dot gets a table of its width by its
    # height less 5, truncated, as a cluster's (w40's capture: `frame`,
    # 41 by 14).
    #
    # An italic run is refused by name, unmeasured: the jar draws it as we
    # do but sizes the tab wider than the run, by 0.644 for an `x` and
    # 3.53 for `wwww` (burl-support's break pass on 27e5225c, f4 and
    # h1-h3). A mainframe's italic title, and a frame's bold one, draw EQ.
    def self.frame_header(e : Entity, m : Render::TextMeasure) : Header
      pieces = title_pieces(e.label, e.line_number, bold: true)
      raise Render::Refused.new("italic in a frame's title", e.line_number) if pieces.any?(&.italic)
      w = pieces.sum { |p| Render::Creole.width(m, p) }
      Header.new(w, m.ascent(NAME_SIZE) + m.descent(NAME_SIZE), [] of BodyLine, 0.0, 0.0)
    end

    # An empty `<i></i>` or `<b></b>`, refused by name in what S13 draws (a
    # title, a json key or value). The jar reads it as the tag open to the
    # end of the line, with `</i>` drawn as text, as it reads `<u></u>`
    # (`CommandCreoleStyle.createLegacyEol`). The shared creole reader drops
    # the pair, so it would draw plain (burl-support's re-pass on
    # 8f5762ef, F2: k5 and k10 DIFF). The reader's own fix is on the
    # plan's backlog, since every diagram kind shares it.
    EMPTY_STYLE = /<([ib])><\/\1>/i

    def self.check_empty_style(s : String, line : Int32) : Nil
      if m = EMPTY_STYLE.match(s)
        raise Render::Refused.new("an empty <#{m[1]}></#{m[1]}>, which 1.2026.10 reads as open to the line's end", line)
      end
    end

    # A title's creole pieces at 14, all bold for a frame's. A title is
    # measured by its pieces, not its source: `**x**` is one bold x (probes
    # c3 and c4, 2026-11-17: a tab measured from the source was 30 wide).
    private def self.title_pieces(s : String, line : Int32, bold : Bool = false) : Array(Render::Creole::Piece)
      check_empty_style(s, line)
      ps = Render::Creole.pieces(s, NAME_SIZE, "state diagram's text", line, unicode: true, escape: BODY_ESCAPE)
      bold ? ps.map(&.copy_with(bold: true)) : ps
    end

    # A frame as `Cluster.drawU` draws a group with a symbol
    # (`ClusterDecoration`, `USymbolFrame.asBig`, read at a00eddaf;
    # measured on w40 and probes p04, p05): the frame dot gave, unfilled,
    # its corner the state group's, its tab, and its title 3 in and 1 down.
    private def self.draw_frame(items : Array(Render::DL::Prim), e : Entity, hd : Header, at : Point, w : Float64, h : Float64,
                                m : Render::TextMeasure) : Nil
      x, y = at
      line = Render::DL::Stroke.new(BORDER, FRAME_LINE)
      items << Render::DL::Rect.new(x, y, w, h, Render::DL::Paint.new(fill: "none", stroke: line), CORNER, CORNER)
      tab(items, x, y, hd.name_w, hd.name_h, line)
      bold = title_pieces(e.label, e.line_number, bold: true)
      Render::Creole.runs(bold, x + TAB_TEXT_X, y + TAB_TEXT_Y + m.ascent(NAME_SIZE), m.descent(NAME_SIZE), m).each do |t|
        Render::Draw.text(items, t, fill: INK)
      end
    end

    # What a frame adds to its run's extent besides its rect. It has no
    # line under its name, so nothing reaches its right side (w40). Its
    # title counts only when the frame is less than 25 wider than it: the
    # jar then draws it as a text block, which `LimitFinder.drawText`
    # counts from its baseline less its height, plus 1.5, to 1.5 below the
    # baseline; a wider frame draws it as `SpecialText`, which
    # `LimitFinder` ignores (`USymbolFrame.asBig`'s "temporary hack",
    # read at a00eddaf; s13-frame-beside: the page 0.602 lower).
    def self.frame_boxes(boxes : Array({Float64, Float64, Float64, Float64}), hd : Header, x : Float64, y : Float64,
                         w : Float64, m : Render::TextMeasure) : Nil
      return unless w - hd.name_w < SPECIAL_TEXT_ROOM
      base = y + TAB_TEXT_Y + m.ascent(NAME_SIZE)
      boxes << {x + TAB_TEXT_X, base - hd.name_h + 1.5, x + TAB_TEXT_X + hd.name_w, base + 1.5}
    end

    # What a frame holds that is unmeasured, refused by name: nothing, a
    # composite state or another frame, a concurrent region or a port; a
    # frame inside a composite state; a transition, a note or a
    # description on the frame itself.
    private def self.check_frames(g : Graph) : Nil
      g.frames.each do |f|
        e = g.entities.find! { |x| x.alias == f }
        line = e.line_number
        raise Render::Refused.new("a frame inside a composite state or a frame", line) if e.parent
        children = g.entities.select(&.parent.==(f))
        raise Render::Refused.new("an empty frame", line) if children.empty?
        raise Render::Refused.new("a concurrent region in a frame", line) if g.regions.has_key?(f)
        if children.any? { |c| g.composites.includes?(c.alias) }
          raise Render::Refused.new("a composite state or a frame inside a frame", line)
        end
        raise Render::Refused.new("an entry or exit point or a pin in a frame", line) if children.any?(&.kind.port?)
        raise Render::Refused.new("a description on a frame", line) if g.fields[f]?
        if g.links.any? { |l| l.from == f || l.to == f }
          raise Render::Refused.new("a transition or a note on a frame", line)
        end
      end
    end

    # The tab's outline, from its top edge down, across its cut corner and
    # left to the frame's side, unfilled.
    def self.tab(items : Array(Render::DL::Prim), x : Float64, y : Float64, tw : Float64, th : Float64,
                 stroke : Render::DL::Stroke) : Nil
      right = x + tw + TAB_EXTRA_W
      bottom = y + th + TAB_EXTRA_H
      tab = [
        Render::DL::Segment.new('M', [right, y]),
        Render::DL::Segment.new('L', [right, bottom - TAB_CORNER]),
        Render::DL::Segment.new('L', [right - TAB_CORNER, bottom]),
        Render::DL::Segment.new('L', [x, bottom]),
      ]
      items << Render::DL::Path.new(tab, Render::DL::Paint.new(fill: "none", stroke: stroke))
    end
  end

  class Parser
    # `mainframe text` (`CommandMainframe`, read at a00eddaf): the text
    # needs a letter, a digit, `_` or `.`. `mainframe : text` is not one:
    # the state diagram reads a description line first (`CommandAddField`
    # is ahead of the common commands), so it is a state named `mainframe`
    # (s13-mainframe-wide, measured), and is left to `FIELD`.
    MAINFRAME = /\Amainframe#{WS}+(?!#{WS}|:)(.*[\p{L}\p{N}_.].*)\z/i
    # `frame X {`, `frame "Label" as X {` and `frame X as "Label" {`
    # (`CommandCreatePackage2`). A stereotype, a link, a colour or a `begin`
    # is refused by name, unmeasured.
    FRAME_LINE = /\Aframe#{WS}/i
    FRAME      = /\Aframe#{WS}+(?:([\p{L}\p{N}_.]+)#{WS}+as#{WS}+"([^"]+)"|(?:"([^"]+)"#{WS}+as#{WS}+)?([\p{L}\p{N}_.]+))#{WS}*\{\z/i

    # A frame (S13): declared where it is written, as a composite is, and
    # the lines up to its `}` declared in it.
    private def frame(text, raw, number)
      m = FRAME.match(text)
      return gap(number, raw, "a frame written #{text.rstrip}") unless m
      name, label = m[1]? ? {m[1], m[2]} : {m[4], m[3]? || m[4]}
      return gap(number, raw, "a frame name with a dot") if name.includes?('.')
      return gap(number, raw, "a frame named as a state is") if @declared.any?(&.alias.==(name))
      if SURROGATE.matches?(label)
        return gap(number, raw, "a surrogate code point in a frame's name")
      end
      @declared << Entity.new(name, label, Kind::State, number, @open.last?)
      @composites << name
      @frames << name
      @open << name
    end
  end
end
