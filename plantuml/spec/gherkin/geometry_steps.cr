# The geometry half of `../../features/README.md`'s renderer vocabulary
# (*Added for `08-layout`*): steps that compare `<ref>`s, plus `the
# diagram is <n> by <n> pixels` and `message <n>'s label is drawn on <n>
# lines`. README.md gives them two meanings: they hold of burl's layout
# after `When it is laid out`, and of the oracle's SVG after `When it is
# run through the oracle as svg`.
#
# **Each step is defined once, here**: its pattern, how it reads its
# refs, and what it asserts about them. What a ref *is* on a particular
# picture is not here. That is a `Geometry`, and each runner supplies
# one: `OracleSteps.geometry` returns an `OracleGeometry` when the
# scenario's When ran the oracle as svg, and refuses every other When.
# The renderer adds its arm the same way, by handing these definitions a
# `Geometry` of burl's layout from its `When it is laid out` world. It
# adds no second definition of any step.
module GeometrySteps
  # The step ran and its claim is false.
  class Failure < Exception
  end

  # The ref cannot be read off this picture by any rule written down. The
  # runner decides this before the run where it can
  # (`Geometry.static_reason`) and makes the scenario pending, naming it.
  class Unrecoverable < Exception
  end

  # One axis of a ref: a span, or a point when `lo == hi`.
  record Span, lo : Float64, hi : Float64 do
    def centre : Float64
      (lo + hi) / 2
    end

    def size : Float64
      hi - lo
    end
  end

  # A ref's extent on the axes it has. A lifeline has both, an arrow's y
  # is a point, `the right edge of` keeps only an x.
  record Box, x : Span?, y : Span? do
    def x! : Span
      x || raise Failure.new("this ref has no x extent")
    end

    def y! : Span
      y || raise Failure.new("this ref has no y extent")
    end
  end

  # A ref as written: `kind` names the form, `name` a participant id,
  # `n` the number in it, `inner` the ref an edge is taken of.
  # A class, not a record: an edge's ref holds the ref it is taken of.
  class Ref
    getter kind : String
    getter text : String
    getter name : String?
    getter n : Int32?
    getter inner : Ref?

    def initialize(@kind, @text, @name = nil, @n = nil, @inner = nil)
    end
  end

  REF_FORMS = [
    {"head", /\Athe head of "(.+)"\z/},
    {"footbox", /\Athe footbox of "(.+)"\z/},
    {"lifeline", /\Athe lifeline of "(.+)"\z/},
    {"arrow", /\Amessage (\d+)'s arrow\z/},
    {"label", /\Amessage (\d+)'s label\z/},
    {"message row", /\Amessage (\d+)'s row\z/},
    {"self-loop", /\Athe self-loop of message (\d+)\z/},
    {"bar", /\Athe activation bar of "(.+)" at message (\d+)\z/},
    {"cross", /\Athe destroy cross of "(.+)"\z/},
    {"note", /\Athe note at element (\d+)\z/},
    {"frame", /\Athe frame of the group at element (\d+)\z/},
    {"tab", /\Athe tab of the group at element (\d+)\z/},
    {"else line", /\Athe else line at element (\d+)\z/},
    {"divider", /\Athe divider at element (\d+)\z/},
    {"row", /\Athe row of element (\d+)\z/},
    {"diagram left", /\Athe left edge of the diagram\z/},
    {"diagram top", /\Athe top edge of the diagram\z/},
  ]

  EDGES = {
    "left edge"  => /\Athe left edge of (.+)\z/,
    "right edge" => /\Athe right edge of (.+)\z/,
    "top"        => /\Athe top of (.+)\z/,
    "bottom"     => /\Athe bottom of (.+)\z/,
  }

  def self.parse_ref(text : String) : Ref
    REF_FORMS.each do |kind, pattern|
      next unless m = pattern.match(text)
      case kind
      when "bar"
        return Ref.new(kind, text, name: m[1], n: m[2].to_i)
      when "head", "footbox", "lifeline", "cross"
        return Ref.new(kind, text, name: m[1])
      when "diagram left", "diagram top"
        return Ref.new(kind, text)
      else
        return Ref.new(kind, text, n: m[1].to_i)
      end
    end
    EDGES.each do |kind, pattern|
      if m = pattern.match(text)
        return Ref.new(kind, text, inner: parse_ref(m[1]))
      end
    end
    raise Failure.new("not a ref of README.md's 08 vocabulary: #{text.inspect}")
  end

  # Every ref a ref is read through, itself included, innermost last.
  def self.chain(ref : Ref) : Array(Ref)
    (inner = ref.inner) ? [ref] + chain(inner) : [ref]
  end

  # How a ref is painted (plan 318 slice 8, 07's cosmetic rows): its
  # shape's fill and stroke as the oracle writes them (`#RRGGBB` or
  # `none`), stroke width, dash (`7,7`; nil when solid), corner radius
  # (nil when square), and its text's fill and underline. A field a ref's
  # shape does not carry is nil, and a step reading it fails naming that.
  # `text_fill` and `underline` are a head's name; `stereotype_fill` is its
  # stereotype lines' colour, nil when none is drawn.
  record Paint, fill : String? = nil, stroke : String? = nil, width : Float64? = nil,
    dash : String? = nil, radius : Float64? = nil, text_fill : String? = nil, underline : Bool? = nil,
    stereotype_fill : String? = nil

  # What a picture answers about refs. `box` is nil for a ref the picture
  # does not draw (`is not drawn`), and raises `Unrecoverable` for one no
  # rule can read.
  abstract class Geometry
    abstract def base_box(ref : Ref) : Box?
    abstract def size : {Float64, Float64}
    abstract def label_lines(n : Int32) : Int32
    abstract def paint(ref : Ref) : Paint
    # The canvas's background: `#RRGGBB`, or nil when none is set.
    abstract def background : String?

    def box(ref : Ref) : Box?
      if inner = ref.inner
        b = box(inner) || raise Failure.new("#{inner.text} is not drawn")
        case ref.kind
        when "left edge"  then Box.new(Span.new(b.x!.lo, b.x!.lo), nil)
        when "right edge" then Box.new(Span.new(b.x!.hi, b.x!.hi), nil)
        when "top"        then Box.new(nil, Span.new(b.y!.lo, b.y!.lo))
        else                   Box.new(nil, Span.new(b.y!.hi, b.y!.hi))
        end
      else
        base_box(ref)
      end
    end

    def box!(ref : Ref) : Box
      box(ref) || raise Failure.new("#{ref.text} is not drawn")
    end
  end

  # Pixel values compare at three decimals, as the oracle's own are read
  # (README.md, *Added for `08-layout`*).
  def self.px(actual : Float64, expected : String, what : String) : Nil
    return if (actual - expected.to_f).abs < 0.0005 + 1e-9
    raise Failure.new("#{what}: expected #{expected}, got #{actual.round(4)}")
  end

  alias Body = Geometry, Regex::MatchData -> Nil

  record Definition, pattern : Regex, body : Body, refs : Array(Int32)

  DEFINITIONS = [] of Definition

  # `refs` names the capture groups that hold a ref, so a runner can read
  # them before the run.
  def self.step(pattern : Regex, refs : Array(Int32), &body : Body)
    DEFINITIONS << Definition.new(pattern, body, refs)
  end

  def self.matching(text : String) : Array({Definition, Regex::MatchData})
    DEFINITIONS.compact_map do |d|
      if m = d.pattern.match(text)
        {d, m}
      end
    end
  end

  # The refs a step's text names, or nil when it is not a geometry step.
  def self.refs_of(text : String) : Array(Ref)?
    found = matching(text)
    return nil unless found.size == 1
    d, m = found.first
    d.refs.map { |i| parse_ref(m[i]) }
  end

  NUM = "(-?\\d+(?:\\.\\d+)?)"

  step(/\A(.+) is left of (.+)\z/, [1, 2]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).x!, g.box!(parse_ref(m[2])).x!
    raise Failure.new("#{m[1]} ends at x #{a.hi.round(3)}, past #{m[2]}'s start at #{b.lo.round(3)}") unless a.hi <= b.lo + 0.0005
  end

  step(/\A(.+) is above (.+)\z/, [1, 2]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).y!, g.box!(parse_ref(m[2])).y!
    raise Failure.new("#{m[1]} ends at y #{a.hi.round(3)}, below #{m[2]}'s top at #{b.lo.round(3)}") unless a.hi <= b.lo + 0.0005
  end

  step(/\A(.+) is inside (.+)\z/, [1, 2]) do |g, m|
    a, b = g.box!(parse_ref(m[1])), g.box!(parse_ref(m[2]))
    {a.x, b.x, a.y, b.y}.each_slice(2) do |pair|
      inner, outer = pair[0], pair[1]
      next unless inner && outer
      next if outer.lo <= inner.lo + 0.0005 && inner.hi <= outer.hi + 0.0005
      raise Failure.new("#{m[1]} #{inner} is not inside #{m[2]} #{outer}")
    end
  end

  step(/\A(.+) overlaps (.+)\z/, [1, 2]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).x!, g.box!(parse_ref(m[2])).x!
    next if a.lo <= b.hi && b.lo <= a.hi
    raise Failure.new("#{m[1]} (x #{a.lo.round(3)}..#{a.hi.round(3)}) does not overlap #{m[2]} (x #{b.lo.round(3)}..#{b.hi.round(3)})")
  end

  step(/\A(.+) is centred on (.+)\z/, [1, 2]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).x!.centre, g.box!(parse_ref(m[2])).x!.centre
    raise Failure.new("#{m[1]} is centred at #{a.round(3)}, #{m[2]} at #{b.round(3)}") unless (a - b).abs <= 0.5
  end

  step(Regex.new("\\A(.+) is centred #{NUM} pixels right of (.+)\\z"), [1, 3]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).x!.centre, g.box!(parse_ref(m[3])).x!.centre
    px(a - b, m[2], "#{m[1]}'s centre right of #{m[3]}'s")
  end

  step(Regex.new("\\A(.+) is #{NUM} pixels right of (.+)\\z"), [1, 3]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).x!.lo, g.box!(parse_ref(m[3])).x!.lo
    px(a - b, m[2], "#{m[1]}'s left x right of #{m[3]}'s")
  end

  step(Regex.new("\\A(.+) is #{NUM} pixels below (.+)\\z"), [1, 3]) do |g, m|
    a, b = g.box!(parse_ref(m[1])).y!.lo, g.box!(parse_ref(m[3])).y!.lo
    px(a - b, m[2], "#{m[1]}'s top y below #{m[3]}'s")
  end

  step(Regex.new("\\A(.+) is #{NUM} pixels wide\\z"), [1]) do |g, m|
    px(g.box!(parse_ref(m[1])).x!.size, m[2], "#{m[1]}'s width")
  end

  step(Regex.new("\\A(.+) is #{NUM} pixels tall\\z"), [1]) do |g, m|
    px(g.box!(parse_ref(m[1])).y!.size, m[2], "#{m[1]}'s height")
  end

  step(/\A(.+) is drawn\z/, [1]) do |g, m|
    g.box!(parse_ref(m[1]))
  end

  step(/\A(.+) is not drawn\z/, [1]) do |g, m|
    if b = g.box(parse_ref(m[1]))
      raise Failure.new("#{m[1]} is drawn: #{b}")
    end
  end

  step(/\Athe diagram is (\d+) by (\d+) pixels\z/, [] of Int32) do |g, m|
    w, h = g.size
    px(w, m[1], "the diagram's width")
    px(h, m[2], "the diagram's height")
  end

  step(/\Amessage (\d+)'s label is drawn on (\d+) lines\z/, [] of Int32) do |g, m|
    got = g.label_lines(m[1].to_i)
    raise Failure.new("message #{m[1]}'s label is drawn on #{got} lines, not #{m[2]}") unless got == m[2].to_i
  end

  # ------------------------------------------------------------ paint
  #
  # 07's cosmetic rows (plan 318 slice 8). A colour is written as the
  # oracle writes it, `#RRGGBB` or `none`, and compared exactly: these
  # steps assert what is drawn, so a name (`red`) is not accepted where
  # the picture holds `#FF0000`.

  COLOUR = %q{"(#[0-9A-F]{6}|none)"}

  def self.field(g : Geometry, text : String, what : String, & : Paint -> T?) : T forall T
    v = yield g.paint(parse_ref(text))
    v.nil? ? raise Failure.new("#{text} has no #{what} to read") : v
  end

  step(Regex.new("\\A(?!the text of |the stereotype of )(.+) is filled #{COLOUR}\\z"), [1]) do |g, m|
    got = field(g, m[1], "fill", &.fill)
    raise Failure.new("#{m[1]} is filled #{got}, not #{m[2]}") unless got == m[2]
  end

  step(Regex.new("\\A(?!the text of )(.+) is stroked #{COLOUR}\\z"), [1]) do |g, m|
    got = field(g, m[1], "stroke", &.stroke)
    raise Failure.new("#{m[1]} is stroked #{got}, not #{m[2]}") unless got == m[2]
  end

  step(Regex.new("\\A(.+) is stroked #{NUM} wide\\z"), [1]) do |g, m|
    px(field(g, m[1], "stroke width", &.width), m[2], "#{m[1]}'s stroke width")
  end

  step(/\A(.+) is stroked dashed (\d+(?:\.\d+)?,\d+(?:\.\d+)?)\z/, [1]) do |g, m|
    got = g.paint(parse_ref(m[1])).dash
    raise Failure.new("#{m[1]} is #{got ? "dashed #{got}" : "solid"}, not dashed #{m[2]}") unless got == m[2]
  end

  step(/\A(.+) is stroked solid\z/, [1]) do |g, m|
    got = g.paint(parse_ref(m[1])).dash
    raise Failure.new("#{m[1]} is dashed #{got}") if got
  end

  step(Regex.new("\\A(.+) has corners of radius #{NUM}\\z"), [1]) do |g, m|
    px(g.paint(parse_ref(m[1])).radius || 0.0, m[2], "#{m[1]}'s corner radius")
  end

  step(Regex.new("\\Athe text of (.+) is filled #{COLOUR}\\z"), [1]) do |g, m|
    got = field(g, m[1], "text", &.text_fill)
    raise Failure.new("the text of #{m[1]} is filled #{got}, not #{m[2]}") unless got == m[2]
  end

  step(Regex.new("\\Athe stereotype of (.+) is filled #{COLOUR}\\z"), [1]) do |g, m|
    got = g.paint(parse_ref(m[1])).stereotype_fill || raise Failure.new("#{m[1]} draws no stereotype line")
    raise Failure.new("the stereotype of #{m[1]} is filled #{got}, not #{m[2]}") unless got == m[2]
  end

  step(/\Athe text of (?!.* is not underlined\z)(.+) is underlined\z/, [1]) do |g, m|
    raise Failure.new("the text of #{m[1]} is not underlined") unless field(g, m[1], "text", &.underline)
  end

  step(/\Athe text of (.+) is not underlined\z/, [1]) do |g, m|
    raise Failure.new("the text of #{m[1]} is underlined") if field(g, m[1], "text", &.underline)
  end

  step(Regex.new("\\Athe diagram's background is #{COLOUR}\\z"), [] of Int32) do |g, m|
    got = g.background || "absent"
    raise Failure.new("the diagram's background is #{got}, not #{m[1]}") unless got == m[1]
  end

  step(/\Athe diagram has no background\z/, [] of Int32) do |g, _|
    got = g.background
    raise Failure.new("the diagram's background is #{got}") if got
  end
end
