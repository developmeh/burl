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

    # A head or footbox in its kind's paints (`Paints`: the kind's, or a
    # `<<stereotype>>`-qualified key's for a participant with one).
    def self.draw(l : Draw::Prims, participant : Participant, box : Rect, name : TextRun, foot : Bool, p : Paints) : Nil
      kind, st = participant.kind, participant.stereotype
      head = p.head(kind, st)
      text = -> { Draw.text(l, name, fill: p.head_font(kind, st), decoration: p.underline) }
      case
      when g = GLYPHS[kind]?
        text.call
        c = box.x + box.w / 2
        top = foot ? box.y + (box.h - g[1]) : box.y
        glyph(l, kind, c, top, head, p.head_lines(kind, st), p.head_ink(kind, st), p.control_arrow(st))
      when kind.collections?
        w, h = box.w - STACK, box.h - STACK
        r = p.head_radius(kind, st)
        l << DL::Rect.new(box.x + STACK, box.y, w, h, head, rx: r, ry: r)
        l << DL::Rect.new(box.x, box.y + STACK, w, h, head, rx: r, ry: r)
        text.call
      when kind.queue?
        lf, r, t, b, mid = box.x, box.x + box.w, box.y, box.y + box.h, box.y + box.h / 2
        q = QUEUE_PAD
        l << Draw.path([{'M', [lf + q, t]}, {'L', [r - q, t]}, {'C', [r, t, r, mid, r, mid]},
                        {'C', [r, mid, r, b, r - q, b]}, {'L', [lf + q, b]},
                        {'C', [lf, b, lf, mid, lf, mid]}, {'C', [lf, mid, lf, t, lf + q, t]}], head)
        l << Draw.path([{'M', [r - q, t]}, {'C', [r - 2 * q, t, r - 2 * q, mid, r - 2 * q, mid]},
                        {'C', [r - 2 * q, b, r - q, b, r - q, b]}], p.head_lines(kind, st))
        text.call
      else
        r = p.head_radius(kind, st)
        l << DL::Rect.new(box.x, box.y, box.w, box.h, head, rx: r, ry: r)
        text.call
      end
    end

    # One glyph, centred on `c`, its top at `t`, as the oracle draws it
    # (`ComponentRoseActor` and the other four).
    private def self.glyph(l : Draw::Prims, kind : ParticipantKind, c : Float64, t : Float64,
                           head : DL::Paint, lines : DL::Paint, ink : DL::Paint, arrow : DL::Paint) : Nil
      circle = ->(cx : Float64, cy : Float64, r : Float64) { l << DL::Ellipse.new(cx, cy, r, r, head) }
      case kind
      when .actor?
        circle.call(c, t + 8.5, 8.0)
        l << Draw.path([{'M', [c, t + 16.5]}, {'L', [c, t + 43.5]}, {'M', [c - 13, t + 24.5]}, {'L', [c + 13, t + 24.5]},
                        {'M', [c, t + 43.5]}, {'L', [c - 13, t + 58.5]}, {'M', [c, t + 43.5]}, {'L', [c + 13, t + 58.5]}], lines)
      when .boundary?
        l << Draw.path([{'M', [c - 20.5, t + 4]}, {'L', [c - 20.5, t + 28]}, {'M', [c - 20.5, t + 16]}, {'L', [c - 3.5, t + 16]}], lines)
        circle.call(c + 8.5, t + 16, 12.0)
      when .control?
        circle.call(c, t + 16, 12.0)
        l << DL::Poly.new([{c - 4, t + 4}, {c + 2, t - 1}, {c, t + 4}, {c + 2, t + 9}, {c - 4, t + 4}], arrow)
      when .entity?
        circle.call(c, t + 16, 12.0)
        l << DL::Line.new(c - 12, t + 30, c + 12, t + 30, ink)
      when .database?
        lf, r = c - 18, c + 18
        l << Draw.path([{'M', [lf, t + 10]}, {'C', [lf, t, c, t, c, t]}, {'C', [c, t, r, t, r, t + 10]},
                        {'L', [r, t + 36]}, {'C', [r, t + 46, c, t + 46, c, t + 46]}, {'C', [c, t + 46, lf, t + 46, lf, t + 36]},
                        {'L', [lf, t + 10]}], head)
        l << Draw.path([{'M', [lf, t + 10]}, {'C', [lf, t + 20, c, t + 20, c, t + 20]}, {'C', [c, t + 20, r, t + 20, r, t + 10]}], lines)
      end
    end
  end
end
