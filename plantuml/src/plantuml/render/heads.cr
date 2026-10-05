module PlantUML::Render
  # A participant's head by its kind (A3, §8.2; plan 318 slice 6), as the
  # oracle draws it: the box, the glyphs, and where the name goes.
  # Measured on 1.2026.3 and 1.2026.8 on 2026-10-05, which agree but for
  # the footbox (T13, ruling I: 1.2026.8's), with `tw` and `th` the name's
  # 14-pt width and line height:
  #
  # | kind | width | height | drawn |
  # |---|---|---|---|
  # | participant | tw + 14 | th + 15 | a rounded box, the name 7 in |
  # | collections | tw + 18 | th + 19 | two boxes, the back one 4 up-right |
  # | queue | tw + 20 | th + 10 | a cylinder on its side, the name 5 in |
  # | actor | max(27, tw + 6) | 60 + th | a stick figure |
  # | boundary | max(49, tw + 6) | 32 + th | a bar and a circle |
  # | control | max(32, tw + 6) | 32 + th | a circle with an arrowhead |
  # | entity | max(32, tw + 6) | 32 + th | a circle on a line |
  # | database | max(36, tw + 6) | 46 + th | a cylinder |
  #
  # The five glyph kinds centre their glyph and their name on the
  # lifeline: in the head row the glyph is on top and the name under it;
  # in the footbox 1.2026.8 puts the name first and the glyph under it
  # (1.2026.3 kept the head's order, T13). The name's text is written
  # before the glyph either way. `X` as an actor: the figure's circle at
  # 23.5, 18.5, the name at 16.398, 84.966.
  module Heads
    GLYPHS = {
      ParticipantKind::Actor    => {27.0, 60.0},
      ParticipantKind::Boundary => {49.0, 32.0},
      ParticipantKind::Control  => {32.0, 32.0},
      ParticipantKind::Entity   => {32.0, 32.0},
      ParticipantKind::Database => {36.0, 46.0},
    }
    NAME_ROOM   =  6.0 # a glyph kind's name plus this
    BOX_PAD     =  7.0 # a participant's or collections' name inside
    STACK       =  4.0 # collections' back box, up and right
    QUEUE_PAD   =  5.0 # queue's name inside, and its ends' curve
    QUEUE_ROOM  = 20.0
    QUEUE_EXTRA = 10.0

    def self.glyph?(kind : ParticipantKind) : Bool
      GLYPHS.has_key?(kind)
    end

    # A head's preferred width and height, from its name's.
    # `min_box` is `skinparam MinClassWidth N`: a participant's or
    # collections' box is at least N + 14 wide, its name staying 7 in from
    # the left; no other kind is widened (07, T55; measured 2026-10-05:
    # an actor, a boundary, a database and a queue keep their width).
    def self.size(kind : ParticipantKind, tw : Float64, th : Float64, min_box : Float64 = 0.0) : {Float64, Float64}
      box = {tw, min_box}.max
      if g = GLYPHS[kind]?
        { {g[0], tw + NAME_ROOM}.max, g[1] + th }
      else
        case kind
        when .collections? then {box + 2 * BOX_PAD + STACK, th + 2 * BOX_PAD + Constants::HEAD_EXTRA + STACK}
        when .queue?       then {tw + QUEUE_ROOM, th + QUEUE_EXTRA}
        else                    {box + 2 * BOX_PAD, th + 2 * BOX_PAD + Constants::HEAD_EXTRA}
        end
      end
    end

    # The rect a head is drawn in and read by (F2's `head` and `footbox`):
    # a participant's or collections' drawn outline, which is 1 shorter
    # than its preferred height; any other kind's preferred box.
    def self.box(kind : ParticipantKind, left : Float64, top : Float64, w : Float64, pref : Float64) : Rect
      kind.participant? || kind.collections? ? Rect.new(left, top, w, pref - Constants::HEAD_EXTRA) : Rect.new(left, top, w, pref)
    end

    # Where the name is drawn in `box`, in the head row or the footbox.
    def self.name(kind : ParticipantKind, box : Rect, foot : Bool, text : String, tw : Float64, m : TextMeasure, size : Float64 = Constants::PARTICIPANT_SIZE) : TextRun
      ascent = m.ascent(size)
      x, y = case
             when g = GLYPHS[kind]?
               {box.x + box.w / 2 - (tw + NAME_ROOM) / 2, foot ? box.y + ascent : box.y + g[1] + ascent}
             when kind.collections?
               {box.x + BOX_PAD, box.y + STACK + BOX_PAD + ascent}
             when kind.queue?
               {box.x + QUEUE_PAD, box.y + QUEUE_PAD + ascent}
             else
               {box.x + BOX_PAD, box.y + BOX_PAD + ascent}
             end
      TextRun.new(text, x, y, tw, size)
    end

    def self.draw(io : IO, kind : ParticipantKind, box : Rect, name : TextRun, foot : Bool) : Nil
      n = ->(v : Float64) { Svg.num(v) }
      fill, stroke = %(fill="#E2E2F0"), %(style="stroke:#181818;stroke-width:0.5;")
      case
      when g = GLYPHS[kind]?
        Svg.text(io, name)
        c = box.x + box.w / 2
        top = foot ? box.y + (box.h - g[1]) : box.y
        glyph(io, kind, c, top, fill, stroke, n)
      when kind.collections?
        w, h = box.w - STACK, box.h - STACK
        io << %(<rect #{fill} height="#{n.call(h)}" #{stroke} width="#{n.call(w)}" x="#{n.call(box.x + STACK)}" y="#{n.call(box.y)}"/>)
        io << %(<rect #{fill} height="#{n.call(h)}" #{stroke} width="#{n.call(w)}" x="#{n.call(box.x)}" y="#{n.call(box.y + STACK)}"/>)
        Svg.text(io, name)
      when kind.queue?
        l, r, t, b, mid = box.x, box.x + box.w, box.y, box.y + box.h, box.y + box.h / 2
        p = QUEUE_PAD
        io << %(<path d="M#{n.call(l + p)},#{n.call(t)} L#{n.call(r - p)},#{n.call(t)} C#{n.call(r)},#{n.call(t)} #{n.call(r)},#{n.call(mid)} #{n.call(r)},#{n.call(mid)} )
        io << %(C#{n.call(r)},#{n.call(mid)} #{n.call(r)},#{n.call(b)} #{n.call(r - p)},#{n.call(b)} L#{n.call(l + p)},#{n.call(b)} )
        io << %(C#{n.call(l)},#{n.call(b)} #{n.call(l)},#{n.call(mid)} #{n.call(l)},#{n.call(mid)} C#{n.call(l)},#{n.call(mid)} #{n.call(l)},#{n.call(t)} #{n.call(l + p)},#{n.call(t)}" #{fill} #{stroke}/>)
        io << %(<path d="M#{n.call(r - p)},#{n.call(t)} C#{n.call(r - 2 * p)},#{n.call(t)} #{n.call(r - 2 * p)},#{n.call(mid)} #{n.call(r - 2 * p)},#{n.call(mid)} )
        io << %(C#{n.call(r - 2 * p)},#{n.call(b)} #{n.call(r - p)},#{n.call(b)} #{n.call(r - p)},#{n.call(b)}" fill="none" #{stroke}/>)
        Svg.text(io, name)
      else
        io << %(<rect fill="#E2E2F0" height="#{n.call(box.h)}" rx="2.5" ry="2.5" #{stroke} )
        io << %(width="#{n.call(box.w)}" x="#{n.call(box.x)}" y="#{n.call(box.y)}"/>)
        Svg.text(io, name)
      end
    end

    # One glyph, centred on `c`, its top at `t`, as the oracle draws it
    # (`ComponentRoseActor` and the other four).
    private def self.glyph(io : IO, kind : ParticipantKind, c : Float64, t : Float64, fill : String, stroke : String, n : Float64 -> String) : Nil
      ellipse = ->(cx : Float64, cy : Float64, r : Float64) do
        io << %(<ellipse cx="#{n.call(cx)}" cy="#{n.call(cy)}" #{fill} rx="#{n.call(r)}" ry="#{n.call(r)}" #{stroke}/>)
      end
      pt = ->(x : Float64, y : Float64) { "#{n.call(x)},#{n.call(y)}" }
      case kind
      when .actor?
        ellipse.call(c, t + 8.5, 8.0)
        io << %(<path d="M#{pt.call(c, t + 16.5)} L#{pt.call(c, t + 43.5)} M#{pt.call(c - 13, t + 24.5)} L#{pt.call(c + 13, t + 24.5)} )
        io << %(M#{pt.call(c, t + 43.5)} L#{pt.call(c - 13, t + 58.5)} M#{pt.call(c, t + 43.5)} L#{pt.call(c + 13, t + 58.5)}" fill="none" #{stroke}/>)
      when .boundary?
        io << %(<path d="M#{pt.call(c - 20.5, t + 4)} L#{pt.call(c - 20.5, t + 28)} M#{pt.call(c - 20.5, t + 16)} L#{pt.call(c - 3.5, t + 16)}" fill="none" #{stroke}/>)
        ellipse.call(c + 8.5, t + 16, 12.0)
      when .control?
        ellipse.call(c, t + 16, 12.0)
        io << %(<polygon fill="#181818" points="#{pt.call(c - 4, t + 4)},#{pt.call(c + 2, t - 1)},#{pt.call(c, t + 4)},#{pt.call(c + 2, t + 9)},#{pt.call(c - 4, t + 4)}" style="stroke:#181818;stroke-width:1;"/>)
      when .entity?
        ellipse.call(c, t + 16, 12.0)
        io << %(<line #{stroke} x1="#{n.call(c - 12)}" x2="#{n.call(c + 12)}" y1="#{n.call(t + 30)}" y2="#{n.call(t + 30)}"/>)
      when .database?
        l, r = c - 18, c + 18
        io << %(<path d="M#{pt.call(l, t + 10)} C#{pt.call(l, t)} #{pt.call(c, t)} #{pt.call(c, t)} C#{pt.call(c, t)} #{pt.call(r, t)} #{pt.call(r, t + 10)} )
        io << %(L#{pt.call(r, t + 36)} C#{pt.call(r, t + 46)} #{pt.call(c, t + 46)} #{pt.call(c, t + 46)} C#{pt.call(c, t + 46)} #{pt.call(l, t + 46)} #{pt.call(l, t + 36)} )
        io << %(L#{pt.call(l, t + 10)}" #{fill} #{stroke}/>)
        io << %(<path d="M#{pt.call(l, t + 10)} C#{pt.call(l, t + 20)} #{pt.call(c, t + 20)} #{pt.call(c, t + 20)} C#{pt.call(c, t + 20)} #{pt.call(r, t + 20)} #{pt.call(r, t + 10)}" fill="none" #{stroke}/>)
      end
    end
  end
end
