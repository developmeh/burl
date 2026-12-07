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
    RULE_ROW    = 10.0 # a separator row in a name: its height, and its least width
    BOX_PAD     =  7.0 # a participant's or collections' name inside
    STACK       =  4.0 # collections' back box, up and right
    QUEUE_PAD   =  5.0 # queue's name inside, and its ends' curve
    QUEUE_ROOM  = 20.0
    QUEUE_EXTRA = 10.0

    def self.glyph?(kind : ParticipantKind) : Bool
      GLYPHS.has_key?(kind)
    end

    # `skinparam actorStyle` (07, T60-T62): the actor's figure. Measured
    # under teoz on 1.2026.3 and 1.2026.8 on 2026-10-11 (plan 318,
    # lane-puml-geom6), which agree but for the footbox's order (ruling
    # I, as for every glyph kind): `awesome` is a 16-radius head over a
    # filled shoulder path, 55 by 61; `hollow` a 4.5-radius head over a
    # filled outline of a figure, 26 by 33. Like the stick figure, each is
    # drawn 1 smaller than it measures, centred on the lifeline, the name
    # under it, and every other rule is the stick figure's. Both shapes
    # take the head's fill and stroke. The value is read in any case, the
    # last one written wins, and anything else is the stick figure.
    enum ActorStyle
      Stickman
      Awesome
      Hollow
    end

    ACTOR_GLYPHS = {ActorStyle::Stickman => {27.0, 60.0}, ActorStyle::Awesome => {55.0, 61.0}, ActorStyle::Hollow => {26.0, 33.0}}

    def self.actor_style(d : Diagram) : ActorStyle
      v = nil
      d.skinparams.each { |k, value| v = value if Skinparam.normalize(k) == "actorstyle" }
      ActorStyle.parse?(v.try(&.strip) || "") || ActorStyle::Stickman
    end

    # A glyph kind's width and height, an actor's in its style.
    def self.glyph_size(kind : ParticipantKind, style : ActorStyle) : {Float64, Float64}?
      kind.actor? ? ACTOR_GLYPHS[style] : GLYPHS[kind]?
    end

    # A stereotype as the oracle cuts it into parts
    # (`StereotypeDecoration.cutLabels` at 208af3a): each `<<...>>` in
    # turn, a part opening `<<<` dropped. `s` is the text the parser kept
    # between the outer guillemets, so `<<A>> <<B>>` comes in as
    # `A>> <<B`.
    PART = /<{2,3}.*?>{2,3}/

    def self.stereotype_parts(s : String) : Array(String)
      "<<#{s}>>".scan(PART).map(&.[0]).reject(&.starts_with?("<<<"))
    end

    # The lines a stereotype draws over the name, top first: one `«label»`
    # per part, set in italic, the part's one space each side trimmed
    # (`Guillemet.manageGuillemetStrict`). Measured on 1.2026.3 and
    # 1.2026.8, which agree, 2026-10-11 (02 T13, T14): `<<A>> <<B>>` and
    # `<<A>><<B>>` draw `«A»` over `«B»` over the name; `<< Svc >>`
    # draws `«Svc»`. Under `hide stereotype` there are none. A form not
    # measured is refused by name (`check_stereotype`).
    def self.stereotype_lines(p : Participant, hide : Bool) : Array(String)
      s = p.stereotype
      return [] of String if hide || s.nil?
      stereotype_parts(s).map { |g| "«#{trimmed(g)}»" }
    end

    private def self.trimmed(part : String) : String
      inner = part[2..-3]
      inner = inner[1..] if inner.starts_with?(' ')
      inner = inner[..-2] if inner.ends_with?(' ')
      inner
    end

    # What the stereotype lines above cannot say, refused by name rather
    # than drawn wrong. Measured 2026-10-11:
    # - a spot, `<< (C,#ADD1B2) Svc >>`: the oracle draws the letter in a
    #   circle as a glyph-outline path; `<<(C) Svc>>` crashes 1.2026.3
    #   and is an error on 1.2026.8; `<<(C,red)>>` draws no line at all.
    #   A `$sprite` spot is the same family, unmeasured;
    # - creole (`creole?`);
    # - `<<O-O>>`, which the Java draws no label for (`isWithOOSymbol`),
    #   text between two parts, a part opening `<<<` or closing `>>>`,
    #   and an empty part: unmeasured.
    def self.check_stereotype(p : Participant) : Nil
      s = p.stereotype || return
      full = "<<#{s}>>"
      refuse = ->(what : String) { raise Refused.new(what, p.line_number) }
      refuse.call("a stereotype <<O-O>>") if full.compare("<<O-O>>", case_insensitive: true) == 0
      refuse.call("text between a stereotype's parts") unless full.gsub(PART, "").strip.empty?
      full.scan(PART).map(&.[0]).each do |g|
        refuse.call("a stereotype part in triple guillemets") if g.starts_with?("<<<") || g.ends_with?(">>>")
        inner = trimmed(g)
        refuse.call("an empty stereotype") if inner.strip.empty?
        refuse.call("a stereotype's spot") if inner.lstrip.starts_with?('(') || inner.lstrip.starts_with?('$')
        refuse.call("creole or an escape in a stereotype") if creole?(inner)
      end
    end

    # Whether the oracle reads a stereotype part as creole: draws it as
    # more than one run, styled, transformed or not at all. Measured
    # 2026-10-11 on 1.2026.3 and 1.2026.8, which agree on all 52 probes:
    # - creole: a doubled marker twice (`**b**` bold, `//i//`, `""m""`,
    #   `--x--` struck, `__u__`, `~~s~~`); any `<...>` (`<b>x</b>`,
    #   `<color:red>x`, `<&star>`, `<U+0041>`, `<$foo>`: no line at all);
    #   `[[url]]` (a blue link); `&#65;` (drawn `A`); `\t` (two runs);
    #   `~` before anything but a letter, a digit or another `~` (`~*x*`
    #   draws `*x*`; `a~~b` is drawn as written);
    # - drawn as written, one italic run as wide as the table says: every
    #   one of `_ * ~ " \ # | ^ [ ] < > & % $` alone, a doubled marker
    #   once (`a**b`, `a--b`), `^^x^^`, `,,x,,`, `&amp;`, `a<i`, `a~b~c`,
    #   and `\n`, `\r`, `\l`, `\\` as their two characters.
    # Narrower than a name's refusal (`DiagramChecks::CREOLE`), which no
    # one has measured this way.
    MARKERS = {"**", "//", "\"\"", "--", "__", "~~"}

    def self.creole?(inner : String) : Bool
      # A preprocessor call is evaluated in a stereotype too (`<<%true()>>`
      # draws «1» in 1.2026.8; burl-ff, lane-puml-creolegap, 2026-10-16).
      return true if DiagramChecks.preprocessor_call?(inner)
      return true if inner.includes?("\\t") || inner.includes?('\t')
      return true if inner.matches?(/<[^<>]*>/) || inner.matches?(/\[\[.*\]\]/) || inner.includes?("&#")
      return true if inner.matches?(/~([^A-Za-z0-9~]|\z)/)
      MARKERS.any? { |m| inner.scan(Regex.new(Regex.escape(m))).size >= 2 }
    end

    # A head's preferred width and height, from its text's: `tw` is the
    # widest line (the name or a stereotype line) and `th` all the lines'
    # height. The stereotype lines sit over the name in one block, each
    # line centred in it, and the block takes the name's place: a
    # participant with `<<X>>` is 33.068 + 19.068 = 52.136 tall and
    # `max(tw, sw) + 14` wide (measured 2026-10-11 for every kind,
    # 1.2026.3 and 1.2026.8 agreeing).
    #
    # The original rule, from the name alone:
    # `min_box` is `skinparam MinClassWidth N`: a participant's or
    # collections' box is at least N + 14 wide, its name centred in the N
    # (`Heads.texts`); no other kind is widened (07, T55; measured 2026-10-05:
    # an actor, a boundary, a database and a queue keep their width).
    def self.size(kind : ParticipantKind, tw : Float64, th : Float64, min_box : Float64 = 0.0, style : ActorStyle = ActorStyle::Stickman) : {Float64, Float64}
      box = {tw, min_box}.max
      if g = glyph_size(kind, style)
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

    # A separator's line in a head, across the whole box at `y` (11 S26).
    record HeadRule, y : Float64

    # The strokes of a separator row in a participant's name (11 S26):
    # 1 for `----`, 2 for a line of four or more `=`; nil for any other
    # line. A titled rule (`--s--`, `==s==`) and a dotted one are not
    # separators here, and stay refused.
    def self.separator(line : String) : Int32?
      case line.strip
      when "----"      then 1
      when /\A={4,}\z/ then 2
      end
    end

    # One line of a head's text: its creole pieces (formal-spec 11), its
    # width, and whether it is a stereotype line (italic, drawn as it is).
    record Line, pieces : Array(Creole::Piece), width : Float64, stereotype : Bool = false, rule : Int32 = 0 do
      def self.stereotype(text : String, size : Float64, m : TextMeasure) : Line
        new([Creole::Piece.new(text, italic: true, size: size)], m.width(text, size, italic: true), true)
      end

      def self.name(pieces : Array(Creole::Piece), m : TextMeasure) : Line
        new(pieces, pieces.sum { |p| Creole.width(m, p) })
      end

      # A separator row (11 S26): `strokes` lines, 10 tall and 10 wide.
      def self.separator(strokes : Int32) : Line
        new(Array(Creole::Piece).new, RULE_ROW, false, strokes)
      end

      # Its largest ascent and descent over its pieces' sizes (11 S5); a
      # separator row's line is half its height down.
      def ascent(m : TextMeasure) : Float64
        rule > 0 ? RULE_ROW / 2 : Creole.ascent(m, pieces)
      end

      def descent(m : TextMeasure) : Float64
        rule > 0 ? RULE_ROW / 2 : Creole.descent(m, pieces)
      end

      def height(m : TextMeasure) : Float64
        ascent(m) + descent(m)
      end
    end

    # Where a head's lines are drawn in `box`, in the head row or the
    # footbox, top first: its stereotype lines, then its name's. They are
    # one block as wide as the widest line, each line centred in it (a
    # glyph kind's on its lifeline, as its name always was). A glyph
    # kind's footbox has the block over the glyph (1.2026.8, ruling I;
    # with `<<X>>` on an actor, `«X»` at 204.51 and the name at 223.58 over
    # the circle at 236.18, measured 2026-10-11). Under `skinparam padding
    # N` (`TextPadding`) the block is N further in and down; the caller has
    # sized the head from the block 2N larger.
    #
    # `centre_in` is `skinparam MinClassWidth N`, or 0 under
    # `defaultTextAlignment left` (`LayoutPass#head_centring_width`). When
    # N is wider than a participant's or collections' block, the block is
    # centred in the N the box was widened to: `participant A` under
    # `MinClassWidth 100` draws `A` at 62.527, not 17 (PlantUML 1.2026.10,
    # upstream 54cbdd6e; 1.2026.3 to 1.2026.9 drew it at the left padding).
    # `skinparam padding` with MinClassWidth is refused (`TextPadding`), so
    # no padding is added to the block here.
    #
    # A name of several lines, or with creole (11 S1-S7; a display, a
    # `\n`): each line's baseline is the last one's, plus that line's
    # largest descent, plus this one's largest ascent; a run smaller than
    # its line sits on the line's descent; and each run starts where the
    # last one's whole width ended, drawn without its blanks at either end
    # (`Creole.trimmed`; `participant " a "` draws `a` 3.64 in, measured
    # 2026-10-11 on 1.2026.8). A stereotype line is drawn as it is: its
    # part's one blank each side is already trimmed.
    #
    # Each line is centred in the widest line's block, unless `left`
    # (`defaultTextAlignment left`), where each takes the widest line's x:
    # `participant "x\nyyyyyy"` draws both at 17, a stereotype and its name
    # alike, and an actor's, a database's, a queue's and a collections'
    # lines too (probes lefthead-*, measured 2026-11-17 on 1.2026.8 and
    # 1.2026.10, which agree; until then the shard centred them).
    #
    # A separator row (11 S26) is a `HeadRule` in the runs, in its place
    # among them: its line at the row's middle, a second 2 below it for
    # `====`, each across the whole box.
    def self.texts(kind : ParticipantKind, box : Rect, foot : Bool, lines : Array(Line), m : TextMeasure, style : ActorStyle = ActorStyle::Stickman, pad : Float64 = 0.0, centre_in : Float64 = 0.0, left_aligned : Bool = false) : Array(TextRun | HeadRule)
      block = lines.max_of(&.width)
      room = kind.participant? || kind.collections? ? {centre_in - block, 0.0}.max / 2 : 0.0
      left, top = case
                  when g = glyph_size(kind, style)
                    {nil, foot ? box.y : box.y + g[1]}
                  when kind.collections?
                    {box.x + BOX_PAD, box.y + STACK + BOX_PAD}
                  when kind.queue?
                    {box.x + QUEUE_PAD, box.y + QUEUE_PAD}
                  else
                    {box.x + BOX_PAD, box.y + BOX_PAD}
                  end
      left, top = left.try(&.+(pad + room)), top + pad
      runs = [] of TextRun | HeadRule
      baseline, below = top, 0.0
      lines.each do |line|
        baseline += below + line.ascent(m)
        below = line.descent(m)
        w = left_aligned ? block : line.width
        x = left ? left + (block - w) / 2 : box.x + box.w / 2 - (w + NAME_ROOM) / 2
        if line.rule > 0
          line.rule.times { |i| runs << HeadRule.new(baseline + 2 * i) }
        elsif line.stereotype
          runs.concat(line.pieces.map { |p| TextRun.new(p.text, x, baseline, line.width, p.size, italic: true) })
        else
          runs.concat(Creole.runs(line.pieces, x, baseline, below, m))
        end
      end
      runs
    end

    # A head or footbox in its kind's paints (`Paints`: the kind's, or a
    # `<<stereotype>>`-qualified key's for a participant with one). A
    # stereotype line takes its own colour and is never underlined:
    # `sequenceParticipant underline` underlines the name alone (measured
    # 2026-10-11, 1.2026.3 and 1.2026.8).
    def self.draw(l : Draw::Prims, participant : Participant, box : Rect, texts : Array(TextRun | HeadRule), foot : Bool, p : Paints, style : ActorStyle = ActorStyle::Stickman) : Nil
      kind, st = participant.kind, participant.stereotype
      head = p.head(kind, st, participant.color)
      text = -> do
        texts.each do |run|
          if run.is_a?(HeadRule)
            # In the head's border colour, 1 wide (11 S26).
            ink = head.stroke.try(&.colour) || "#181818"
            l << DL::Line.new(box.x, run.y, box.x + box.w, run.y, DL::Paint.new(stroke: DL::Stroke.new(ink, 1.0)))
            next
          end
          if name = run.sprite
            # Coloured from the head's fill to the name's colour (T15).
            l << Sprite.prim(name, run.x, run.y, run.size, head.fill, p.head_font(kind, st))
          elsif run.italic
            Draw.text(l, run, fill: p.stereotype_font(kind, st))
          else
            Draw.text(l, run, fill: p.head_font(kind, st), decoration: p.underline)
          end
        end
      end
      case
      when g = glyph_size(kind, style)
        text.call
        c = box.x + box.w / 2
        top = foot ? box.y + (box.h - g[1]) : box.y
        glyph(l, kind, c, top, head, p.head_lines(kind, st), p.head_ink(kind, st), p.control_arrow(st), style)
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
                           head : DL::Paint, lines : DL::Paint, ink : DL::Paint, arrow : DL::Paint, style : ActorStyle) : Nil
      circle = ->(cx : Float64, cy : Float64, r : Float64) { l << DL::Ellipse.new(cx, cy, r, r, head) }
      case kind
      when .actor?
        if style.awesome?
          circle.call(c, t + 16.5, 16.0)
          y, top = t + 36.5, t + 32.5
          l << Draw.path([{'M', [c, y]}, {'C', [c + 4, y, c + 7, y, c + 11, top]},
                          {'C', [c + 19, top, c + 27, t + 40.5, c + 27, t + 48.5]}, {'L', [c + 27, t + 52.5]},
                          {'C', [c + 27, t + 56.5, c + 23, t + 60.5, c + 19, t + 60.5]}, {'L', [c - 19, t + 60.5]},
                          {'C', [c - 23, t + 60.5, c - 27, t + 56.5, c - 27, t + 52.5]}, {'L', [c - 27, t + 48.5]},
                          {'C', [c - 27, t + 40.5, c - 19, top, c - 11, top]}, {'C', [c - 7, y, c - 4, y, c, y]}], head)
          return
        end
        if style.hollow?
          circle.call(c, t + 5, 4.5)
          s = 3 * Math.sqrt(2.0)
          l << Draw.path([{'M', [c - 12.5, t + 11.5]}, {'L', [c - 12.5, t + 16.5]}, {'L', [c - 3, t + 16.5]},
                          {'L', [c - 3, t + 23 - s]}, {'L', [c - 12.5, t + 32.5 - s]}, {'L', [c - 12.5 + s, t + 32.5]},
                          {'L', [c, t + 20 + s]}, {'L', [c + 12.5 - s, t + 32.5]}, {'L', [c + 12.5, t + 32.5 - s]},
                          {'L', [c + 3, t + 23 - s]}, {'L', [c + 3, t + 16.5]}, {'L', [c + 12.5, t + 16.5]},
                          {'L', [c + 12.5, t + 11.5]}, {'L', [c - 12.5, t + 11.5]}], head)
          return
        end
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

module PlantUML::Render
  DiagramChecks.accept_skinparam("actorstyle")
end

module PlantUML::Render
  module FontSizes
    # The size `p`'s stereotype line is drawn at: the last of its kind's
    # four keys written before `p` was declared, else `default` (07 T144).
    # A key written later reaches only the heads declared after it, so
    # this counts elements, not source lines: every line one `!include`
    # makes carries the include's line number. `create participant X`
    # declares X where it is written, as a `Lifeline`.
    def self.stereotype_size(d : Diagram, p : Participant, default : Float64) : Float64
      kind = p.kind.keyword
      keys = {"#{kind}stereotypefontsize", "sequencestereotypefontsize", "#{kind}fontsize", "defaultfontsize"}
      at = d.elements.index { |el| declares?(el, p) } || d.elements.size
      last = d.elements[0, at].reverse_each.find { |el| el.is_a?(Skinparam) && keys.includes?(Skinparam.normalize(el.key)) }
      last ? whole(last.as(Skinparam)).to_f : default
    end

    private def self.declares?(el : Element, p : Participant) : Bool
      case el
      when ParticipantDecl then el.participant.same?(p) && !el.redeclaration?
      when Lifeline        then !!el.declaration.try(&.same?(p))
      else                      false
      end
    end
  end

  # `stereotype_size` reads each key's last value before the head, so a
  # late one is drawn where 1.2026.8 draws it.
  ParticipantKind.values.each { |k| SkinPosition.honours("#{k.keyword}stereotypefontsize") }
  SkinPosition.honours("sequencestereotypefontsize")
end
