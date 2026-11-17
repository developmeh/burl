require "./skin"
require "./display_list"

module PlantUML::Render
  # The display-list paint of every role a page draws, for one diagram
  # (plan 318 slice 8): each built from `Skin`, so a cosmetic skinparam
  # reaches its primitives and nothing else, and each with no skinparam
  # set equal to the constant the drawers used before (T1 and 07's
  # baselines; the display-list spec's fixture round trip holds them to
  # the byte). `Layout#paints` holds one per layout.
  #
  # What reaches what, as measured on the teoz oracle on 2026-10-11 (07,
  # *Under teoz: the cosmetic rows, key by key*): a head's fill, stroke,
  # width and dash are its kind's; a glyph's lines take the stroke and
  # none of the fill; control's arrowhead is filled and stroked in the
  # border colour at width 1 whatever the thickness; a message's head
  # keeps stroke width 1; a self-loop's legs are never dashed; a
  # delay-cut bar piece is stroked in its own fill; a divider's rules are
  # half its border's thickness.
  class Paints
    alias S = Skin
    getter skin : Skin

    def initialize(@skin : Skin)
    end

    def self.for(d : Diagram) : Paints
      new(Skin.for(d))
    end

    private def stroke(element : String, width : Float64, dash : Array(Float64)? = nil, stereotype : String? = nil) : DL::Stroke
      DL::Stroke.new(@skin.colour!(element, S::LINE, stereotype), width, dash)
    end

    private def dash(d : {Float64, Float64}?) : Array(Float64)?
      d.try { |a, b| [a, b] }
    end

    private def width(element : String, stereotype : String? = nil) : Float64
      @skin.number(element, S::THICKNESS, stereotype) || raise "no default #{element} thickness"
    end

    # A corner's rx: half the RoundCorner reaching `element`, or `default`
    # when none does (07 T43: RoundCorner 20 draws rx 10).
    def radius(element : String, default : Float64?, stereotype : String? = nil) : Float64?
      @skin.raw(element, S::ROUND, stereotype) ? @skin.number(element, S::ROUND, stereotype).try(&./(2)) : default
    end

    def font(element : String, stereotype : String? = nil) : DL::Colour
      text_colour(element, S::FONT, stereotype)
    end

    # A text's colour, as drawn. It may be `NONE` (`transparent`, `none`
    # or `background`), and then `Draw.text` writes nothing.
    private def text_colour(element : String, prop : Symbol, stereotype : String?) : DL::Colour
      DL::Colour.new(@skin.colour!(element, prop, stereotype))
    end

    # ---- heads

    # A participant's own colour (`participant A #red`) is its fill, over
    # its kind's and its stereotype's skinparam (08 §8.2, T178;
    # `Participant.getUsedStyles`: `eventuallyOverride(getColors())`).
    def head(kind : ParticipantKind, stereotype : String?, colour : String? = nil) : DL::Paint
      k = kind.to_s.downcase
      fill = colour.try { |c| @skin.mono(Colour.parse(c, "a participant's colour")) } || @skin.colour!(k, S::FILL, stereotype)
      DL::Paint.new(fill: fill,
        stroke: stroke(k, width(k, stereotype), dash(@skin.dash(k, stereotype)), stereotype))
    end

    def head_lines(kind : ParticipantKind, stereotype : String?) : DL::Paint
      k = kind.to_s.downcase
      DL::Paint.new(fill: DL::NONE, stroke: stroke(k, width(k, stereotype), dash(@skin.dash(k, stereotype)), stereotype))
    end

    def head_ink(kind : ParticipantKind, stereotype : String?) : DL::Paint
      k = kind.to_s.downcase
      DL::Paint.new(stroke: stroke(k, width(k, stereotype), dash(@skin.dash(k, stereotype)), stereotype))
    end

    def control_arrow(stereotype : String?) : DL::Paint
      c = @skin.colour!("control", S::LINE, stereotype)
      DL::Paint.new(fill: c, stroke: DL::Stroke.new(c, 1.0))
    end

    def head_radius(kind : ParticipantKind, stereotype : String?) : Float64?
      case kind
      when .participant? then radius("participant", 2.5, stereotype)
      when .collections? then radius("collections", nil, stereotype)
      end
    end

    def head_font(kind : ParticipantKind, stereotype : String?) : DL::Colour
      font(kind.to_s.downcase, stereotype)
    end

    # A head's stereotype line: its own keys or the name's, last written
    # (`Skin#raw`).
    def stereotype_font(kind : ParticipantKind, stereotype : String?) : DL::Colour
      text_colour(kind.to_s.downcase, S::STEREO_FONT, stereotype)
    end

    def underline : String?
      @skin.underline? ? "underline" : nil
    end

    # A link's text (11 T22): its colour, and its decoration.
    def hyperlink : DL::Colour
      DL::Colour.new(@skin.hyperlink)
    end

    def hyperlink_underline : String?
      @skin.hyperlink_underline? ? "underline" : nil
    end

    # ---- lifelines, bars, crosses

    getter lifeline : DL::Paint { DL::Paint.new(stroke: stroke("lifeline", 0.5, [5.0, 5.0])) }
    # The dashed line from a message to a note above or below it
    # (`CommunicationTileNoteBottomTopAbstract.drawLine`, `:96-103 @
    # 149874a`): the sequence diagram's `LineColor`, `UStroke(2, 2, 1)`.
    # No skinparam reaches it here; the ones that would are refused (A13b).
    getter note_connector : DL::Paint { DL::Paint.new(stroke: DL::Stroke.new("#181818", 1.0, [2.0, 2.0])) }
    getter delay : DL::Paint { DL::Paint.new(stroke: stroke("delay", 0.5, [1.0, 4.0])) }
    # The lifeline's hit box keeps its black under monochrome: the oracle
    # writes it unmapped (it is never seen; fill-opacity 0).
    HIT_BOX = DL::Paint.new(fill: "#000000", fill_opacity: 0.0)

    # A bar's fill: its own `#colour` (`++ #red`, `activate B #red`), else
    # `sequenceLifeLineBackgroundColor`, else white; through monochrome.
    def bar_fill(colour : String?) : String
      colour.try { |c| @skin.mono(Colour.parse(c, "an activation's colour")) } || @skin.colour!("activation", S::FILL)
    end

    def bar(colour : String? = nil) : DL::Paint
      DL::Paint.new(fill: bar_fill(colour), stroke: stroke("activation", 1.0))
    end

    def bar_piece(colour : String? = nil) : DL::Paint
      f = bar_fill(colour)
      DL::Paint.new(fill: f, stroke: DL::Stroke.new(f, 1.0))
    end

    getter bar_edge : DL::Paint { DL::Paint.new(stroke: stroke("activation", 1.0)) }
    getter cross : DL::Paint { DL::Paint.new(stroke: stroke("cross", 2.0)) }
    getter delay_font : DL::Colour { font("delay") }

    # ---- messages

    def arrow_colour : String
      @skin.colour!("arrow", S::LINE)
    end

    getter arrow_head : DL::Paint { DL::Paint.new(fill: arrow_colour, stroke: DL::Stroke.new(arrow_colour, 1.0)) }
    getter shaft : DL::Paint { DL::Paint.new(stroke: stroke("arrow", width("arrow"), dash(@skin.dash("arrow")))) }
    getter dotted : DL::Paint { DL::Paint.new(stroke: stroke("arrow", width("arrow"), dash(@skin.dash("arrow")) || [2.0, 2.0])) }
    getter leg : DL::Paint { DL::Paint.new(stroke: stroke("arrow", width("arrow"))) }
    getter leg_dotted : DL::Paint { DL::Paint.new(stroke: stroke("arrow", width("arrow"), [2.0, 2.0])) }
    getter arrow_font : DL::Colour { font("arrow") }
    # A5a's marks at an arrow's ends. An async barb is drawn with the
    # arrow's thickness and never its dash (`applyThicknessOnly`); a
    # cross's strokes are 2 wide and a circle's 1.5, whatever the
    # thickness; a circle is filled black, the arrow style's background
    # (`ComponentRoseArrow.java:202-260`).
    getter barb : DL::Paint { DL::Paint.new(stroke: stroke("arrow", width("arrow"))) }
    getter arrow_cross : DL::Paint { DL::Paint.new(stroke: stroke("arrow", 2.0)) }
    getter arrow_circle : DL::Paint { DL::Paint.new(fill: circle_fill, stroke: stroke("arrow", ArrowEnds::THIN)) }

    # A circle end's fill: the arrow style's black background, through
    # monochrome like every other paint (`monochrome reverse` fills it
    # #FFFFFF; burl-ff's arrowcolour pass, 2026-10-16).
    private def circle_fill : String
      @skin.mono("#000000")
    end

    # Everything one message's arrow is painted with. With no colour of
    # its own, the skin's (the getters above). With one (`-[#c]->`, 08
    # A5b), every stroke of the arrow and a head's fill take it, through
    # monochrome, beating ArrowColor and <style>; widths and dashes stay
    # the skin's, and a circle keeps its black fill
    # (`AbstractMessage.java:69-70`: the message style's LineColor).
    record ArrowPaint, head : DL::Paint, shaft : DL::Paint, dotted : DL::Paint, leg : DL::Paint,
      leg_dotted : DL::Paint, barb : DL::Paint, cross : DL::Paint, circle : DL::Paint

    #
    # `at` is the index of the element the arrow is drawn for. With no
    # colour of its own, the arrow takes the last `ArrowColor` written
    # before that element, as 1.2026.8 does: each message keeps the style
    # as of its own line (`CommandArrow.java:401`, `CommandReturn.java:129`;
    # 08 T200). Only the colour is read that way. A late thickness or style
    # is refused (`SkinPosition`).
    def arrow(colour : String?, at : Int32? = nil, tag : ArrowTag? = nil) : ArrowPaint
      return tagged_arrow(colour, at, tag) if tag
      unless colour
        line = at ? @skin.colour!("arrow", S::LINE, before: at) : arrow_colour
        return skin_arrow(line) unless line == arrow_colour
        return ArrowPaint.new(arrow_head, shaft, dotted, leg, leg_dotted, barb, arrow_cross, arrow_circle)
      end
      c = @skin.mono(colour)
      # A stroke of none writes no dash (a106: `-[#transparent]->` is
      # `stroke:none` with no stroke-dasharray).
      st = ->(w : Float64, d : Array(Float64)?) { DL::Stroke.new(c, w, c == DL::NONE ? nil : d) }
      w = width("arrow")
      ArrowPaint.new(
        head: DL::Paint.new(fill: c, stroke: st.call(1.0, nil)),
        shaft: DL::Paint.new(stroke: st.call(w, dash(@skin.dash("arrow")))),
        dotted: DL::Paint.new(stroke: st.call(w, dash(@skin.dash("arrow")) || [2.0, 2.0])),
        leg: DL::Paint.new(stroke: st.call(w, nil)),
        leg_dotted: DL::Paint.new(stroke: st.call(w, [2.0, 2.0])),
        barb: DL::Paint.new(stroke: st.call(w, nil)),
        cross: DL::Paint.new(stroke: st.call(2.0, nil)),
        circle: DL::Paint.new(fill: circle_fill, stroke: st.call(ArrowEnds::THIN, nil)),
      )
    end

    # A message's tag (`ArrowTag`, 07 T146) over the skin: its own colour
    # beats the tag's, the tag's beats `ArrowColor`; the tag's dash beats
    # the skin's and a dotted arrow's 2,2 on the shaft, and never reaches a
    # self-message's legs; `line.bold` makes every stroke but the head's 2
    # wide, whatever the thickness, and a cross's strokes stay 2.
    private def tagged_arrow(colour : String?, at : Int32?, tag : ArrowTag) : ArrowPaint
      c = if own = colour || tag.colour
            @skin.mono(own)
          else
            at ? @skin.colour!("arrow", S::LINE, before: at) : arrow_colour
          end
      st = ->(w : Float64, d : Array(Float64)?) { DL::Stroke.new(c, w, c == DL::NONE ? nil : d) }
      w = tag.bold ? 2.0 : width("arrow")
      d = tag.dash || dash(@skin.dash("arrow"))
      ArrowPaint.new(
        head: DL::Paint.new(fill: c, stroke: st.call(1.0, nil)),
        shaft: DL::Paint.new(stroke: st.call(w, d)),
        dotted: DL::Paint.new(stroke: st.call(w, d || [2.0, 2.0])),
        leg: DL::Paint.new(stroke: st.call(w, nil)),
        leg_dotted: DL::Paint.new(stroke: st.call(w, [2.0, 2.0])),
        barb: DL::Paint.new(stroke: st.call(w, nil)),
        cross: DL::Paint.new(stroke: st.call(2.0, nil)),
        circle: DL::Paint.new(fill: circle_fill, stroke: st.call(ArrowEnds::THIN, nil)),
      )
    end

    # A message's tag, if a key names one of its stereotype's labels
    # before the element at `at`.
    def tag(m : Message, at : Int32) : ArrowTag?
      ArrowTag.for(@skin.diagram, m.stereotype, at)
    end

    # A tagged message's label colour: the tag's `text:`, through
    # monochrome, else `ArrowFontColor`'s.
    def arrow_font(tag : ArrowTag?) : DL::Colour
      tag.try(&.text).try { |t| DL::Colour.new(@skin.mono(t)) } || arrow_font
    end

    # The skin's arrow paint (the getters above) with the line colour `c`,
    # already through monochrome.
    private def skin_arrow(c : String) : ArrowPaint
      w = width("arrow")
      d = dash(@skin.dash("arrow"))
      ArrowPaint.new(
        head: DL::Paint.new(fill: c, stroke: DL::Stroke.new(c, 1.0, nil)),
        shaft: DL::Paint.new(stroke: DL::Stroke.new(c, w, d)),
        dotted: DL::Paint.new(stroke: DL::Stroke.new(c, w, d || [2.0, 2.0])),
        leg: DL::Paint.new(stroke: DL::Stroke.new(c, w, nil)),
        leg_dotted: DL::Paint.new(stroke: DL::Stroke.new(c, w, [2.0, 2.0])),
        barb: DL::Paint.new(stroke: DL::Stroke.new(c, w, nil)),
        cross: DL::Paint.new(stroke: DL::Stroke.new(c, 2.0, nil)),
        circle: DL::Paint.new(fill: circle_fill, stroke: DL::Stroke.new(c, ArrowEnds::THIN, nil)),
      )
    end

    # ---- notes

    # A note shape's paint; an inline colour, parsed, replaces the fill.
    def note(shape : NoteShape, colour : String? = nil) : DL::Paint
      k = NOTE_KINDS[shape]
      DL::Paint.new(fill: colour ? @skin.mono(colour) : @skin.colour!(k, S::FILL), stroke: stroke(k, width(k), dash(@skin.dash(k))))
    end

    # A rule across a note (`NoteRule`): the border's colour, 1 thick.
    def note_rule(shape : NoteShape) : DL::Paint
      DL::Paint.new(stroke: stroke(NOTE_KINDS[shape], 1.0))
    end

    def note_radius(shape : NoteShape) : Float64?
      shape.rectangle? ? radius("rnote", nil) : nil
    end

    def note_font(shape : NoteShape) : DL::Colour
      font(NOTE_KINDS[shape])
    end

    NOTE_KINDS = {NoteShape::Folded => "note", NoteShape::Hexagon => "hnote", NoteShape::Rectangle => "rnote"}

    # ---- groups

    getter tab : DL::Paint { DL::Paint.new(fill: @skin.colour!("groupheader", S::FILL), stroke: stroke("group", 1.5)) }
    getter frame : DL::Paint { DL::Paint.new(fill: DL::NONE, stroke: stroke("group", width("group"))) }
    getter else_line : DL::Paint { DL::Paint.new(stroke: stroke("group", 1.0, [2.0, 2.0])) }
    getter group_font : DL::Colour { font("group") }
    getter group_header_font : DL::Colour { font("groupheader") }

    # The body under a group's frame (`sequenceGroupBodyBackgroundColor`):
    # filled and stroked in its colour at width 1, or nil when unset.
    def group_body : DL::Paint?
      @skin.colour("groupbody", S::FILL).try { |c| DL::Paint.new(fill: c, stroke: DL::Stroke.new(c, 1.0)) }
    end

    # ---- dividers

    getter band : DL::Paint do
      c = @skin.colour!("divider", S::FILL)
      DL::Paint.new(fill: c, stroke: DL::Stroke.new(c, 1.0))
    end
    getter rule : DL::Paint { DL::Paint.new(stroke: stroke("divider", width("divider") / 2)) }
    getter divider : DL::Paint { DL::Paint.new(fill: @skin.colour!("divider", S::FILL), stroke: stroke("divider", width("divider"))) }
    getter divider_font : DL::Colour { font("divider") }
    getter divider_radius : Float64? { radius("divider", nil) }

    # ---- refs

    getter ref_tab : DL::Paint { DL::Paint.new(fill: @skin.colour!("referenceheader", S::FILL), stroke: stroke("reference", 2.0)) }
    getter ref_frame : DL::Paint { DL::Paint.new(fill: @skin.colour!("reference", S::FILL), stroke: stroke("reference", 1.5)) }
    getter ref_font : DL::Colour { font("reference") }

    # ---- boxes and legends

    # A box's frame and title: by its stereotypes (`sequencebox<<st>>`,
    # the key written last over all of them, then `sequenceBox…`), with its
    # inline `#colour` filling it over both (RND-3a; `Doll.getUsedStyles`,
    # measured in plan 318 note 549). An inline colour goes through
    # `monochrome` too (`#FF0000` draws `#4C4C4C`).
    def box(stereotype : String? = nil, colour : String? = nil) : DL::Paint
      DL::Paint.new(fill: colour ? @skin.mono(colour) : @skin.colour!("box", S::FILL, stereotype), stroke: stroke("box", 0.5, nil, stereotype))
    end

    def box_font(stereotype : String? = nil) : DL::Colour
      font("box", stereotype)
    end

    getter box_radius : Float64? { radius("box", nil) }
    getter legend : DL::Paint { DL::Paint.new(fill: @skin.colour!("legend", S::FILL), stroke: stroke("legend", width("legend"))) }
    getter legend_font : DL::Colour { font("legend") }
    getter legend_radius : Float64? { radius("legend", LegendBox::RX) }

    # The warning banner's (07 T138): fixed colours that no skinparam
    # reaches but monochrome (`DiagramChromeFactory.WarningBannerBlock`;
    # `#F9F9F9`/`#DDD` under `monochrome true`, `#060606`/`#222` and white
    # text under `reverse`, 1.2026.8, 2026-10-15).
    getter banner : DL::Paint { DL::Paint.new(fill: @skin.mono("#FFFFCC"), stroke: DL::Stroke.new(@skin.mono("#FFDD88"), Banner::STROKE)) }
    getter banner_font : DL::Colour { DL::Colour.new(@skin.mono("#000000")) }

    # ---- pages

    # The separator between pages (1.2026.8's, ruling I; 1.2026.3 draws
    # none). It takes only monochrome, which Java's `ColorMapper` applies
    # to every colour drawn: measured on the 1.2026.8 jar on 2026-10-11
    # (plan 318, lane-puml-geom6), it stays `#181818` under
    # `sequenceNewpageSeparatorColor`, `ArrowColor`, `LineColor`, the
    # lifeline, divider, group, background and font colours and
    # `monochrome true`, and is `#E7E7E7` under `monochrome reverse`.
    getter page_rule : DL::Paint { DL::Paint.new(stroke: DL::Stroke.new(@skin.mono("#181818"), 0.5, [2.0, 2.0])) }

    # ---- the canvas

    # The SVG's `background:` (nil under `transparent`), and whether a
    # canvas-sized rect is drawn first: for any colour written but white
    # (measured 2026-10-11; `monochrome reverse` turns white black and
    # still draws no rect).
    def background : String?
      c = @skin.colour("document", S::FILL) || @skin.mono("#FFFFFF")
      c == Colour::NONE ? nil : c
    end

    def background_rect : DL::Paint?
      el = @skin.raw("document", S::FILL) || return nil
      written = Colour.parse(el.value, "skinparam #{el.key}", el.line_number)
      return nil if written.in?("#FFFFFF", Colour::NONE)
      DL::Paint.new(fill: @skin.mono(written), stroke: DL::Stroke.new(DL::NONE, 1.0))
    end
  end
end

module PlantUML::Render
  # `Paints#arrow` reads `ArrowColor` as written before each message, so a
  # late one is drawn where 1.2026.8 draws it.
  SkinPosition.honours("arrowcolor")
end
