require "json"

module PlantUML::State
  # One value of a `json` entity's data (plan 1355 S13), as minimal-json
  # reads it in 1.2026.10: a scalar's `text` as `toString` writes it (a
  # string's own text, a number as written, `true`, `false`, `null`), an
  # array's `items`, or an object's `members` in order, a repeated key
  # kept as written twice.
  class JsonValue
    getter text : String?
    getter items : Array(JsonValue)?
    getter members : Array({String, JsonValue})?

    def initialize(@text = nil, @items = nil, @members = nil)
    end

    # The value `s` holds, or nil when it is not JSON or has more after it.
    # `JSON.parse` decides that: the pull parser stops at its first value
    # and reports the end of input after `"a": [` (measured 2026-11-17).
    # The pull parser then reads it, for its order and its repeated keys.
    def self.parse(s : String) : JsonValue?
      JSON.parse(s)
      read(JSON::PullParser.new(s))
    rescue JSON::ParseException
      nil
    end

    private def self.read(pull : JSON::PullParser) : JsonValue
      case pull.kind
      when .begin_object?
        members = [] of {String, JsonValue}
        pull.read_object { |k| members << {k, read(pull)} }
        new(members: members)
      when .begin_array?
        items = [] of JsonValue
        pull.read_array { items << read(pull) }
        new(items: items)
      when .string? then new(text: pull.read_string)
      when .bool?   then new(text: pull.read_bool.to_s)
      when .null?
        pull.read_null
        new(text: "null")
      else
        new(text: pull.read_raw)
      end
    end
  end

  class Parser
    # `json X {` (`CommandCreateJson`, read at a00eddaf), its data on the
    # lines up to a `}` alone. Another form (a quoted name, a stereotype, a
    # colour, the one-line form) is refused by name, unmeasured.
    JSON_LINE = /\Ajson#{WS}/i
    JSON_OPEN = /\Ajson#{WS}+(#{NAME})#{WS}*\{\z/i
    JSON_END  = /\A[ \t]*\}[ \t]*\z/

    # The data is the lines between, each trimmed, joined with nothing and
    # read inside `{ }`; failing that, read as they stand
    # (`getJsonValue`). Data that reads neither way is the jar's "Bad
    # data", refused here.
    private def json(text, raw, number, lines, index) : Int32
      m = JSON_OPEN.match(text)
      unless m
        gap(number, raw, "a json entity written #{text.rstrip}")
        return index
      end
      closer = (index...lines.size).find { |i| JSON_END.matches?(lines[i]) }
      unless closer
        gap(number, raw, "a json entity with no closing }")
        return index
      end
      body = lines[index...closer].map(&.strip).join
      name = m[1]
      if @declared.any?(&.alias.==(name))
        gap(number, raw, "a json entity named as a state is")
      elsif @open.last?
        gap(number, raw, "a json entity inside a composite state or a frame")
      elsif v = JsonValue.parse("{#{body}}") || JsonValue.parse(body)
        @declared << Entity.new(name, name, Kind::Json, number, nil)
        @json[name] = v
      else
        gap(number, raw, "json data that does not parse")
      end
      closer + 1
    end
  end

  module Draw
    # `EntityImageJson` and `TextBlockCucaJSon` (read at a00eddaf; measured
    # on w36): each key and each scalar at 14 with 5 either side and 2
    # above and below; the name the same with 2 all round; a rect of
    # corner 5 (drawn as a radius of 2.5), its rules 1 wide.
    JSON_CELL_X = 5.0
    JSON_CELL_Y = 2.0
    JSON_NAME_M = 2.0
    JSON_CORNER = 2.5
    JSON_RULE   = 1.0

    # The entity's size: its data's under its name,
    # at least as wide as the name and 10 more.
    #
    # Data that is not an object with a member (no data at all, or data
    # the second reading finds to be an array or a scalar) is unmeasured:
    # refused by name. So the entity's rules always reach its right side
    # and its middle line its foot.
    def self.json_image(e : Entity, v : JsonValue, m : Render::TextMeasure) : Image
      if (ms = v.members).nil? || ms.empty?
        raise Render::Refused.new("json data that is not an object with a member", e.line_number)
      end
      name_w = cell_width(e.label, m, e.line_number) - 2 * JSON_CELL_X
      title_h = text_h(m) + 2 * JSON_NAME_M
      fw, fh = json_size(v, m, e.line_number)
      Image.new({fw, name_w + 2 * JSON_NAME_M + 10}.max, fh + title_h, name_w, json: v)
    end

    private def self.text_h(m : Render::TextMeasure) : Float64
      m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
    end

    # A key's or a scalar's width with its margin. An empty one, or one
    # across lines, is unmeasured and refused.
    private def self.cell_width(s : String, m : Render::TextMeasure, line : Int32) : Float64
      raise Render::Refused.new("an empty key or value in json data", line) if s.empty?
      raise Render::Refused.new("a line break in json data", line) if s.includes?('\n') || s.includes?('\r')
      check_empty_style(s, line)
      pieces = Render::Creole.pieces(s, NAME_SIZE, "state diagram's text", line, unicode: true, escape: BODY_ESCAPE)
      pieces.sum { |p| Render::Creole.width(m, p) } + 2 * JSON_CELL_X
    end

    # An object is its widest key and its widest value side by side, each
    # row as tall as the taller; an array is its items stacked.
    private def self.json_size(v : JsonValue, m : Render::TextMeasure, line : Int32) : Point
      if t = v.text
        {cell_width(t, m, line), text_h(m) + 2 * JSON_CELL_Y}
      elsif items = v.items
        sizes = items.map { |i| json_size(i, m, line) }
        {sizes.max_of?(&.[0]) || 0.0, sizes.sum(&.[1])}
      else
        members = v.members.not_nil!
        w1 = members.max_of? { |(k, _)| cell_width(k, m, line) } || 0.0
        rows = members.map { |(k, val)| {json_size(val, m, line), cell_width(k, m, line)} }
        w2 = rows.max_of? { |(s, _)| s[0] } || 0.0
        {w1 + w2, rows.sum { |(s, _)| {s[1], text_h(m) + 2 * JSON_CELL_Y}.max }}
      end
    end

    # The rect, the name centred in its band, then the data from under
    # the band, its rules as wide as the entity.
    private def self.draw_json(items : Array(Render::DL::Prim), e : Entity, img : Image, at : Point, m : Render::TextMeasure) : Nil
      x, y = at
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      items << Render::DL::Rect.new(x, y, img.w, img.h, Render::DL::Paint.new(fill: FILL, stroke: line), JSON_CORNER, JSON_CORNER)
      text(items, e.label, x + (img.w - img.name_w) / 2, y + JSON_NAME_M + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
      draw_value(items, img.json.not_nil!, x, y + text_h(m) + 2 * JSON_NAME_M, img.w, m, e.line_number)
    end

    # A value at its corner, its rules `w` wide: an object's line between
    # keys and values first, then each row's rule above it, its key and its
    # value; an array's rule between items (`TextBlockJson.drawU`,
    # `TextBlockArray.drawU`).
    private def self.draw_value(items : Array(Render::DL::Prim), v : JsonValue, x : Float64, y : Float64, w : Float64,
                                m : Render::TextMeasure, line : Int32) : Nil
      rule = Render::DL::Paint.new(stroke: Render::DL::Stroke.new(BORDER, JSON_RULE))
      if t = v.text
        text(items, t, x + JSON_CELL_X, y + JSON_CELL_Y + m.ascent(NAME_SIZE), NAME_SIZE, m, line)
      elsif list = v.items
        list.each_with_index do |i, n|
          items << Render::DL::Line.new(x, y, x + w, y, rule) if n > 0
          draw_value(items, i, x, y, w, m, line)
          y += json_size(i, m, line)[1]
        end
      else
        members = v.members.not_nil!
        w1 = members.max_of? { |(k, _)| cell_width(k, m, line) } || 0.0
        h = json_size(v, m, line)[1]
        items << Render::DL::Line.new(x + w1, y, x + w1, y + h, rule)
        members.each do |(k, val)|
          items << Render::DL::Line.new(x, y, x + w, y, rule)
          text(items, k, x + JSON_CELL_X, y + JSON_CELL_Y + m.ascent(NAME_SIZE), NAME_SIZE, m, line)
          draw_value(items, val, x + w1, y, w - w1, m, line)
          y += {json_size(val, m, line)[1], text_h(m) + 2 * JSON_CELL_Y}.max
        end
      end
    end

    # A transition or a note on a json entity is unmeasured: refused by
    # name.
    private def self.check_json(g : Graph) : Nil
      g.json.each_key do |name|
        if g.links.any? { |l| l.from == name || l.to == name }
          line = g.entities.find(&.alias.==(name)).try(&.line_number)
          raise Render::Refused.new("a transition or a note on a json entity", line)
        end
      end
    end
  end
end
