module PlantUML::Description
  # The leaf-keyword symbols (formal-spec 12 G11, S55-S58), drawn by
  # `Render::USymbol`: `rectangle`, `agent`, `artifact`, `stack`, `hexagon`,
  # `label`, `process`, `action`, `queue` and `collections` as a box or its text,
  # `boundary`, `control` and `entity` as a figure over their label, and `circle`
  # as an interface's circle.
  LEAF_KINDS = Render::USymbol::BODIES + Render::USymbol::LEAVES
  # The words read as one: `circle` is an interface to the jar (12 S55).
  LEAF_WORDS = LEAF_KINDS + %w(circle)

  # A leaf's shape to dot: a hexagon is dot's `shape=hexagon` (12 S55), every
  # other a box.
  def self.leaf_dot_shape(shape : String) : Dot::Shape
    shape == "hexagon" ? Dot::Shape::Hexagon : Dot::Shape::Rect
  end

  class Parser
    LEAF_ALT = LEAF_WORDS.join('|')
    # A leaf, `kind X` or `kind "L" as a` (12 G11).
    LEAF = /\A(#{LEAF_ALT})#{WS}+(?:"([^"]*)"#{WS}+as#{WS}+([\p{L}\p{N}_]+)|([\p{L}\p{N}_.]+))\z/i
    # A body's opening line (12 S57), for the kinds the jar draws a body of.
    LEAF_OPEN = /\A(#{Render::USymbol::BODIES.join('|')})#{WS}+(?:"([^"]*)"|([\p{L}\p{N}_.]+))#{WS}*\{\z/i
    # A body of a kind the jar errors on (12 S57).
    LEAF_NO_BODY = /\A(#{(Render::USymbol::LEAVES + %w(circle)).join('|')})#{WS}.*\{\z/i
    # `kind "L"` alone: unmeasured.
    LEAF_QUOTED = /\A(#{LEAF_ALT})#{WS}+"[^"]*"#{WS}*\z/i
    # Any other line of these kinds: a stereotype, a color, a body's text.
    LEAF_LINE = /\A(#{LEAF_ALT})(?:#{WS}|\z)/i
    # The kinds that are no sequence participant, whose line the hand-off
    # takes (12 G11): `queue`, `collections`, `boundary`, `control` and
    # `entity` are, and a source of them and links alone stays a sequence
    # diagram, as it does to the jar.
    LEAF_NOT_SEQUENCE = /\A(?:rectangle|agent|artifact|stack|hexagon|label|process|action|circle)#{WS}/i

    # Whether the hand-off takes a source whose first refusal is this line
    # (12 G11): a leaf of a kind that is no sequence participant, or any body.
    def self.leaf_line?(s : String) : Bool
      (LEAF_NOT_SEQUENCE.matches?(s) && LEAF.matches?(s)) || LEAF_OPEN.matches?(s)
    end

    # A leaf-keyword line (12 G11, S55-S57): a leaf, a body's opening line, or
    # one refused by name. False when it is none, and for a `rectangle` or a
    # `queue` with a stereotype, which C4's `ENTITY` and `BOUNDARY` read.
    private def leaf_line(text, raw, number) : Bool
      return false if ENTITY.matches?(text) || (text.includes?("<<") && C4_WORDS.matches?(text))
      case
      when m = LEAF_OPEN.match(text)
        open_group(m[2]? || m[3], m[1].downcase, raw, number)
      when m = LEAF_NO_BODY.match(text)
        gap(number, raw, "#{Parser.a(m[1])} with a body")
      when m = LEAF.match(text)
        label = m[2]? || m[4]
        return true.tap { gap(number, raw, "#{Parser.a(m[1])} name of more than one line") } if label.includes?("\\n")
        kind = m[1].downcase
        component(label, m[3]?, raw, number, shape: kind == "circle" ? "interface" : kind)
      when m = LEAF_QUOTED.match(text)
        gap(number, raw, "#{Parser.a(m[1])} named by a quoted label alone")
      when m = LEAF_LINE.match(text)
        gap(number, raw, "#{Parser.a(m[1])} with a stereotype, a color or a body")
      else
        return false
      end
      true
    end

    # The two kinds C4 writes with a stereotype (12 S17).
    C4_WORDS = /\A(?:rectangle|queue)#{WS}/i

    # A kind with its article: "an artifact", "a stack".
    def self.a(kind : String) : String
      k = kind.downcase
      "#{k.starts_with?(/[aeiou]/) ? "an" : "a"} #{k}"
    end
  end
end

module PlantUML::Description
  module Draw
    # A leaf-keyword symbol (12 S55, S56): its outline or its figure, then its
    # text. A hexagon's outline is dot's polygon, moved as its node is.
    def self.leaf(items : Array(Render::DL::Prim), image : EntityImage, x : Float64, y : Float64,
                  hexagon : Array(Point)?) : Nil
      shape = image.entity.shape
      if image.figure?
        Render::USymbol::Figure.draw(items, shape, x + image.width / 2, y + image.stereo_height)
      else
        Render::USymbol.leaf(items, shape, x, y, image.width, image.height, hexagon)
      end
      image.draw_text(items, x, y, COMPONENT_PAINT)
    end

    # Its extent (12 S55, S56): its outline's, and a label's or a figure's text,
    # which lies outside any outline, as an actor's does.
    def self.leaf_extent(img : EntityImage, x : Float64, y : Float64, m : Render::TextMeasure,
                         hexagon : Array(Point)?) : Array({Float64, Float64, Float64, Float64})
      shape = img.entity.shape
      boxes = if img.figure?
                Render::USymbol::Figure.extent(shape, x + img.width / 2, y + img.stereo_height)
              else
                Render::USymbol.leaf_extent(shape, x, y, img.width, img.height, hexagon)
              end
      return boxes unless img.figure? || shape == "label"
      img.line_runs(x, y).each do |(l, ts)|
        ts.each { |t| boxes << {t.x - l.room, t.y - m.line_height(t.size) + 1.5, t.x + t.width + l.room, t.y + 1.5} }
      end
      boxes
    end
  end
end
