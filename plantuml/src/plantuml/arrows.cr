# Area 03 (formal-spec/03-arrows-and-messages.md): the arrow lexeme and
# messages.

module PlantUML
  # A parsed arrow lexeme -- the `->`, `-->>`, `-[#red]>` between two
  # participants.
  #
  # **A sequence arrow always contains at least one `-`.** That single
  # fact is why an unquoted participant name may not contain a hyphen,
  # and it is the load-bearing rule of this lexer; `CONFORMANCE.md`
  # records what the reference implementation does with `Foo-Bar -> Baz`
  # and it is not what anybody expects.
  #
  # Every field describes the arrow **as written**: `left_head` is the
  # glyph at the written left end, whichever participant sends. Which
  # one sends is `direction` (and `Message#sender`).
  #
  # ```
  # PlantUML::Arrow.parse("-->").not_nil!.style         # => PlantUML::LineStyle::Dotted
  # PlantUML::Arrow.parse("->").not_nil!.style          # => PlantUML::LineStyle::Solid
  # PlantUML::Arrow.parse("<-").not_nil!.direction      # => PlantUML::Direction::RightToLeft
  # PlantUML::Arrow.parse("-[#red]>").not_nil!.color    # => "#red"
  # PlantUML::Arrow.parse("->o").not_nil!.right_head    # => PlantUML::Head::Open
  # PlantUML::Arrow.parse("->o").not_nil!.right_circle? # => true
  # PlantUML::Arrow.parse("-o")                         # => nil
  # ```
  struct Arrow
    getter raw : String
    getter style : LineStyle
    getter left_head : Head
    getter right_head : Head
    getter direction : Direction
    # The `[...]` decoration, verbatim and without its brackets:
    # `-[#red]->` gives `"#red"`, `-[bold]->` gives `"bold"`. Its
    # `dashed`/`dotted` are already in `style` and its `hidden` in
    # `hidden?`; what else it says (a colour) is cosmetic.
    getter color : String?
    # A circle (`o`) at the written left / right end. It is drawn beside
    # the head, not instead of it (S3).
    getter? left_circle : Bool
    getter? right_circle : Bool
    # `-[hidden]>`: the message keeps its row and draws nothing (S2, T48).
    getter? hidden : Bool
    # The pixels `(N)` slants the line by, both ends added (S3, T58,
    # T158). Read, and not acted on: burl draws level arrows.
    getter inclination : Int32
    # The half (`:top` or `:bottom`) the Java's `withPart` gave the end
    # at the written left / right, whatever its head. A half head already
    # says it (`HalfTop`, ...), but an `x` on that end replaces the head
    # and keeps the part, and a self-loop draws its OTHER head by it
    # (`ArrowConfiguration.getPart`; 08 A5a, T152: `A /->x A`).
    getter left_part : Symbol?
    getter right_part : Symbol?

    def initialize(@raw, @style, @left_head, @right_head, @direction, @color,
                   @left_circle = false, @right_circle = false,
                   @hidden = false, @inclination = 0,
                   @left_part = nil, @right_part = nil)
    end

    # The left and right ends of an arrow, before and after the dashes,
    # loosely. **Not the grammar** (that is `DRESSING1`, `BODY`,
    # `DRESSING2`): this finds something arrow-shaped inside a line, and
    # `Parser::HYPHENATED` uses it to recognise a hyphenated name.
    LEFT_HEAD  = /[xo*]?(?:<{1,2}|\\{1,2}|\/{1,2})|[xo*]/
    RIGHT_HEAD = /(?:>{1,2}|\\{1,2}|\/{1,2})[xo*]?|[xo*]/

    # Something arrow-shaped, anchored nowhere.
    PATTERN = /(?:#{LEFT_HEAD})?-+(?:\[[^\]]*\])?-*(?:#{RIGHT_HEAD})?/

    # G0's `%s`: a blank, and the no-break space the Java adds to `\s`.
    # Written out because Crystal's `\s` is Unicode-aware and Java's is
    # not.
    WS = %q([ \t\f\x0B\x{00A0}])

    # G3: what may sit inside `-[...]->`, comma-separated.
    STYLE_TOKEN = %q((?:#[A-Za-z0-9_]+|dotted|dashed|plain|bold|hidden|norank|single|node|thickness=[0-9]+))
    STYLE       = "#{STYLE_TOKEN}(?:,#{STYLE_TOKEN})*"

    # G2, `CommandArrow.java:110-127`. The `x`/`o` of a terminator
    # carries its whitespace with it: one blank before it on the left,
    # one after it on the right.
    DRESSING1 = "(?:#{WS}[ox]|(?:#{WS}[ox]|\\([0-9]+\\))?<<?_?|(?:#{WS}[ox])?//?|(?:#{WS}[ox])?\\\\\\\\?)"
    DRESSING2 = "(?:_?>>?(?:[ox]#{WS}|\\([0-9]+\\))?|//?(?:[ox]#{WS})?|\\\\\\\\?(?:[ox]#{WS})?|[ox]#{WS})"

    # At least one dash, on either side of the one bracket.
    BODY = "(?:(?<ba1>-+)(?:\\[(?<bs1>#{STYLE})\\])?(?<bb1>-*)|(?<ba2>-*)(?:\\[(?<bs2>#{STYLE})\\])?(?<bb2>-+))"

    # A lexeme on its own: the blank a terminator needs is supplied by
    # the ends of the string.
    ALONE = Regex.new("\\A(?<d1>#{DRESSING1})?#{BODY}(?<d2>#{DRESSING2})?\\z", Regex::Options::IGNORE_CASE)

    # Parse a lexeme on its own, returning `nil` if it is not an arrow
    # the sequence grammar accepts.
    def self.parse(raw : String) : Arrow?
      m = ALONE.match(" #{raw} ".sub(/\A (?![ox])/i, "").sub(/(?<![ox]) \z/i, ""))
      return nil unless m
      result = from_match(raw, m)
      result.is_a?(Arrow) ? result : nil
    end

    # An arrow from a match of `DRESSING1`, `BODY` and `DRESSING2` named
    # `d1`, `ba*`/`bs*`/`bb*` and `d2`, or the reason the oracle refuses
    # it.
    def self.from_match(raw : String, m : Regex::MatchData) : Arrow | String
      dashes = (m["ba1"]? || m["ba2"]? || "").size + (m["bb1"]? || m["bb2"]? || "").size
      build(raw, m["d1"]? || "", m["d2"]? || "", dashes, m["bs1"]? || m["bs2"]?)
    end

    # An edge message's arrow (S7), from a match of `Parser::EXO_LEFT` or
    # `EXO_RIGHT`: `CommandExoArrowAny.executeArg`
    # (`CommandExoArrowAny.java:72-134`), read end for end like `build`.
    # `edge_first` is the left form, the edge glyph written first.
    def self.from_exo(m : Regex::MatchData, edge_first : Bool) : Arrow | String
      both = m["both"]?
      main = m["main1"]? || m["main2"]? || ""
      points_right = !m["main1"]?.nil?
      dashes = (m["xa1"]? || m["xa2"]? || "") + (m["xb1"]? || m["xb2"]? || "")
      style = m["xs1"]? || m["xs2"]?
      bracket = style.try { |s| "[#{s}]" }
      raw = points_right ? "#{both}#{m["xa1"]}#{bracket}#{m["xb1"]}#{main}" : "#{main}#{m["xb2"]}#{bracket}#{m["xa2"]}"

      # One head where the arrow points, and one at the other end only
      # for `[<->`; a doubled main glyph makes every head async, and a
      # doubled `both` glyph alone does not (probe p017: `[<<-> A` has
      # two filled heads).
      kind = main.size == 2 ? Java::Async : Java::Normal
      right = kind if points_right || both
      left = kind if !points_right || both

      # `getMessageExoType(...).getDirection()`: +1 for a message drawn
      # left to right. The half follows it, not the written side.
      edge = m["edge"]? || ""
      mirrored = edge_first ? edge.includes?(']') : edge.includes?('[')
      rightward = mirrored ? !points_right : points_right
      part = if main.includes?('/')
               rightward ? :bottom : :top
             elsif main.includes?('\\')
               rightward ? :top : :bottom
             end

      # The `x`/`o` beside the edge glyph and the one beside the
      # participant, by written side. `containsSymbol` is a plain
      # `contains`, so an upper-case `X` or `O` matches the pattern and
      # is then ignored (probe p035).
      near = m["pxo"]? || ""
      left_xo, right_xo = edge_first ? {edge, near} : {near, edge}
      left = Java::Cross if left_xo.includes?('x')
      right = Java::Cross if right_xo.includes?('x')
      left_circle = left_xo.includes?('o')
      right_circle = right_xo.includes?('o')

      body_style, hidden = style_of(style, dashes.size)
      return body_style if body_style.is_a?(String)

      Arrow.new(
        raw: raw,
        style: body_style,
        left_head: head(left, points_right ? nil : part, left_circle),
        right_head: head(right, points_right ? part : nil, right_circle),
        direction: both ? Direction::Bidirectional : (points_right ? Direction::LeftToRight : Direction::RightToLeft),
        color: style,
        left_circle: left_circle,
        right_circle: right_circle,
        hidden: hidden,
        left_part: part_at(part, points_right, :left),
        right_part: part_at(part, points_right, :right),
      )
    end

    # `CommandArrow.executeArg` (`CommandArrow.java:300-420`), read in
    # terms of the arrow's written ends rather than its sender and
    # receiver -- the two agree end for end, which is what lets burl keep
    # `from`/`to` as written (D13).
    private def self.build(raw, dressing1, dressing2, dashes, style) : Arrow | String
      # `getDressing`: `_` removed, lower-cased (the patterns are
      # case-insensitive, so `X` is a cross too -- T41).
      d1 = dressing1.delete('_').downcase
      d2 = dressing2.delete('_').downcase
      pointing1 = d1.matches?(/[<\\\/]/)
      pointing2 = d2.matches?(/[>\\\/]/)
      x1 = d1.includes?('x')
      x2 = d2.includes?('x')

      # G4. An `o` alone does not say which way the arrow points.
      reversed = if pointing2 || (x1 && x2)
                   false
                 elsif pointing1
                   true
                 elsif x1 || x2
                   false
                 else
                   return "Illegal sequence arrow: it has no head, half head or x"
                 end
      both = pointing1 && pointing2

      # The receiver starts with a filled head; the sender has one only
      # when both ends point.
      left = Java::Normal if reversed || both
      right = Java::Normal if !reversed || both
      left = Java::Async if left && async?(d1)
      right = Java::Async if right && async?(d2)

      # A half applies to one head only: the receiver's.
      part = nil
      part = :top if d2.includes?('\\') || d1.includes?('/')
      part = :bottom if d2.includes?('/') || d1.includes?('\\')

      left = Java::Cross if x1
      right = Java::Cross if x2

      body_style, hidden = style_of(style, dashes)
      return body_style if body_style.is_a?(String)

      Arrow.new(
        raw: raw,
        style: body_style,
        left_head: head(left, reversed ? part : nil, d1.includes?('o')),
        right_head: head(right, reversed ? nil : part, d2.includes?('o')),
        direction: both ? Direction::Bidirectional : (reversed ? Direction::RightToLeft : Direction::LeftToRight),
        color: style,
        left_circle: d1.includes?('o'),
        right_circle: d2.includes?('o'),
        hidden: hidden,
        inclination: inclination(dressing1) + inclination(dressing2),
        left_part: part_at(part, !reversed, :left),
        right_part: part_at(part, !reversed, :right),
      )
    end

    # The half on the written `side`: the receiver's end has it, which
    # is the right end when the arrow points right.
    private def self.part_at(part : Symbol?, points_right : Bool, side : Symbol) : Symbol?
      (side == :right) == points_right ? part : nil
    end

    # `ArrowHead`, the Java head kinds (`skin/ArrowHead.java:38-40`).
    private enum Java
      Normal
      Async
      Cross
    end

    # `>>`, `<<`, `\\` and `//` are async (`CommandArrow.java:340-348`).
    private def self.async?(d : String) : Bool
      d.includes?("<<") || d.includes?(">>") || d.includes?("\\\\") || d.includes?("//")
    end

    private def self.head(kind : Java?, part : Symbol?, circle : Bool) : Head
      case kind
      in Nil         then circle ? Head::Circle : Head::None
      in Java::Cross then Head::Cross
      in Java::Normal
        case part
        when :top    then Head::HalfTop
        when :bottom then Head::HalfBottom
        else              Head::Open
        end
      in Java::Async
        case part
        when :top    then Head::ThinHalfTop
        when :bottom then Head::ThinHalfBottom
        else              Head::Thin
        end
      end
    end

    # `getInclination`: the digits of an `(N)` dressing.
    private def self.inclination(dressing : String) : Int32
      dressing[/\(([0-9]+)\)/, 1]?.try(&.to_i) || 0
    end

    # The line style, from the dash count and the bracket (S2):
    # **dotted is more than one dash, counted across the bracket**, and
    # `dashed`/`dotted` make it dotted whatever the count
    # (`CommandArrow.java:351, 493-513`). Every token that is not one of
    # the four keywords `applyStyle` reads is looked up as a colour, and
    # the keywords that are not colours fail the line (G3, T50, T51).
    private def self.style_of(style : String?, dashes : Int32) : {LineStyle | String, Bool}
      line = dashes > 1 ? LineStyle::Dotted : LineStyle::Solid
      hidden = false
      (style || "").split(',', remove_empty: true).each do |token|
        case token.downcase
        # `dashed`, `dotted` and `hidden` each set the body, so the last of
        # them wins (`applyStyle`, `CommandArrow.java:490-496`): `[hidden,
        # dashed]` is drawn dotted, `[dashed,hidden]` hidden (burl-ff,
        # 2026-10-16; 08 A5c, T155).
        when "dashed", "dotted"
          line = LineStyle::Dotted
          hidden = false
        when "bold"   then nil
        when "hidden" then hidden = true
        else
          unless token.starts_with?('#')
            return {"`#{token}` is not a colour, and the oracle stops reading the diagram as a sequence diagram", false}
          end
        end
      end
      {line, hidden}
    end
  end

  # A message between two columns.
  class Message < Element
    getter from : String
    getter to : String
    getter arrow : Arrow
    getter label : String?
    # `++` / `--` / `**` / `!!` written after the target.
    getter? activates : Bool
    getter? deactivates : Bool
    getter? creates : Bool
    getter? destroys : Bool

    # The activation spec exactly as written -- `"++"`, `"--++"`, `"++--"`,
    # or an edge message's free run such as `"+-*!"` -- so the order of a
    # two-part spec survives: `--++` closes the sender's bar before
    # opening the target's, `++--` the other way round (S4).
    getter activation : String?
    # `#colour` after the target: the activation bar's tint (T150),
    # recorded whether or not an activation opens a bar (T77). Read, and
    # not acted on.
    getter life_color : String?
    # `?` in place of an edge glyph: a short arrow, drawn a little way from
    # the lifeline rather than from the diagram's edge (S7, T91). The
    # endpoint is still `"["` or `"]"`, for the side the `?` is written on.
    getter? short : Bool
    # `&` before the line: drawn level with the message before it (T103).
    getter? parallel : Bool
    # `& C & D` after the target: further receivers, each a participant.
    # Under puma no arrow to them is drawn (S6, T102); read, recorded.
    getter multicast : Array(String)
    # `<<...>>` after the target, verbatim, guillemets and all (T105).
    getter stereotype : String?
    # The text inside `[[...]]` after the target (T106).
    getter url : String?

    def initialize(@line_number, @source, @from, @to, @arrow, @label,
                   @activates = false, @deactivates = false,
                   @creates = false, @destroys = false,
                   @activation = nil, @life_color = nil,
                   @short = false, @parallel = false,
                   @multicast = [] of String, @stereotype = nil, @url = nil)
    end

    # True when both ends are the same column.
    def self_message? : Bool
      from == to
    end

    # The participant (or edge) that sends: `to` for a reversed arrow,
    # `from` otherwise, a two-way arrow counting as forward (S1,
    # `CommandArrow.java:333-341`). `from`/`to` stay as written (D13).
    #
    # ```
    # m = PlantUML.parse("Zed <- Amy : x").messages.first
    # {m.from, m.sender} # => {"Zed", "Amy"}
    # ```
    def sender : String
      arrow.direction.right_to_left? ? to : from
    end

    # The other end from `sender`.
    def receiver : String
      arrow.direction.right_to_left? ? from : to
    end
  end

  # :nodoc:
  class Parser
    # G0 and G1 (`CommandArrow.java:99-144`), as strings so that they are
    # compiled once, case-insensitively, the way `Pattern2` compiles
    # every PlantUML pattern.
    private Q        = %q(["\x{201C}\x{201D}])
    private NQ       = %q([^"\x{201C}\x{201D}])
    private CODE     = %q([\p{L}\p{N}_.@]+)
    private WS       = Arrow::WS
    private LABEL    = "(?::#{WS}*(?<label>.*))?"
    private LIFE     = "(?<life>#[A-Za-z0-9_]+)?"
    private STEREO   = "(?:#{WS}*(?<stereo><<.+?>>(?:#{WS}*<<.+?>>)*))?"
    private URL      = "(?:#{WS}*(?<url>\\[\\[[^\\]]+\\]\\]))?"
    private PARALLEL = "(?<parallel>&#{WS}*)?"

    private def self.anchor(n) : String
      "(?:\\{(?<#{n}>[\\p{L}\\p{N}_]+)\\}#{WS}+)?"
    end

    # The four spellings of an endpoint: `A`, `"A"`, `"Long" as A`,
    # `A as "Long"`. The code is the id; the quoted text the drawn name.
    private def self.part(n) : String
      "(?:(?<#{n}c>#{CODE})|#{Q}(?<#{n}l>#{NQ}+)#{Q}" \
      "|#{Q}(?<#{n}lcd>#{NQ}+)#{Q}#{WS}*as#{WS}+(?<#{n}lc>#{CODE})" \
      "|(?<#{n}cl>#{CODE})#{WS}+as#{WS}*#{Q}(?<#{n}cld>#{NQ}+)#{Q})"
    end

    # A message between two participants (G1).
    LINE = Regex.new(
      "\\A#{PARALLEL}#{anchor("a0")}#{part("p1")}#{anchor("a1")}#{WS}*" \
      "(?<d1>#{Arrow::DRESSING1})?#{Arrow::BODY}(?<d2>#{Arrow::DRESSING2})?#{WS}*" \
      "#{part("p2")}(?<multicast>(?:#{WS}&#{WS}#{CODE})*)#{anchor("a2")}#{WS}*" \
      "(?<act>\\+\\+|\\*\\*|!!|--|--\\+\\+|\\+\\+--)?#{WS}*#{LIFE}#{STEREO}#{URL}#{WS}*#{LABEL}\\z",
      Regex::Options::IGNORE_CASE)

    # The arrow of an edge message (G5, G6): a head is mandatory, and the
    # `x`/`o` dressing lives outside it, with the edge glyph or with the
    # participant.
    private EXO_ARROW = "(?:(?<both><<?|//?|\\\\\\\\?)?(?<xa1>-+)(?:\\[(?<xs1>#{Arrow::STYLE})\\])?(?<xb1>-*)(?<main1>>>?|//?|\\\\\\\\?)" \
                        "|(?<main2><<?|//?|\\\\\\\\?)(?<xb2>-*)(?:\\[(?<xs2>#{Arrow::STYLE})\\])?(?<xa2>-+))"
    private EXO_PART = "(?<part>#{CODE}|#{Q}#{NQ}+#{Q})"
    private EXO_TAIL = "#{WS}*(?<act>[+*!-]+)?#{WS}*#{LIFE}#{WS}*#{URL}#{WS}*#{LABEL}\\z"

    # `[-> A`, `]<- A`, `?-> A`, `-> A` (`CommandExoArrowLeft.java:62-95`).
    EXO_LEFT = Regex.new(
      "\\A#{PARALLEL}#{anchor("a0")}(?<edge>[?\\[\\]][ox]?)?#{EXO_ARROW}(?<pxo>[ox]#{WS}+)?#{WS}*#{EXO_PART}#{EXO_TAIL}",
      Regex::Options::IGNORE_CASE)

    # `A ->]`, `A <-[`, `A ->?`, `A ->` (`CommandExoArrowRight.java:64-97`).
    EXO_RIGHT = Regex.new(
      "\\A#{PARALLEL}#{anchor("a0")}#{EXO_PART}#{WS}*(?<pxo>#{WS}+[ox])?#{EXO_ARROW}(?<edge>[ox]?[?\\]\\[])?#{EXO_TAIL}",
      Regex::Options::IGNORE_CASE)

    # "Is this line a message?" for the other areas' dispatch guards: a
    # line one of the message grammars matches (G1, G5, G6), whether or
    # not its arrow is then legal.
    module MessageLine
      def self.matches?(text : String) : Bool
        LINE.matches?(text) || EXO_LEFT.matches?(text) || EXO_RIGHT.matches?(text)
      end
    end

    MESSAGE = MessageLine

    # `{a} <-> {b}`, the teoz anchor link (G7, `CommandLinkAnchor.java:61-68`).
    LINK_ANCHOR = Regex.new(
      "\\A\\{(?<a>[\\p{L}\\p{N}_]+)\\}#{WS}*<->#{WS}*\\{(?<b>[\\p{L}\\p{N}_]+)\\}#{WS}*#{LABEL}\\z",
      Regex::Options::IGNORE_CASE)

    # Area 03's line, if it is one: a message, an edge message, or an
    # anchor link. The sequence factory's order is kept (G8): a line
    # both could read is a message first. Returns false for a line none
    # of them matches, which the dispatch then refuses.
    private def message(text, raw, number) : Bool
      if (LINE.matches?(text) || EXO_LEFT.matches?(text) || EXO_RIGHT.matches?(text)) &&
         java_line_break?(raw, number)
        return true
      end
      if m = LINE.match(text)
        message_line(m, raw, number)
      elsif m = EXO_LEFT.match(text)
        edge_message(m, raw, number, edge_first: true)
      elsif m = EXO_RIGHT.match(text)
        edge_message(m, raw, number, edge_first: false)
      elsif m = LINK_ANCHOR.match(text)
        unsupported(number, raw, "{#{m["a"]}} <-> {#{m["b"]}}", Unsupported::Reason::NotImplemented,
          "an anchor link is a teoz duration between two anchored messages")
      else
        return false
      end
      true
    end

    # U+0085, U+2028 and U+2029: Java's `.` does not match them, and `$`
    # matches only before one of them that ends the input (`Pattern`
    # without `DOTALL`). So the oracle's message rule fails on a line
    # that carries one anywhere but at its very end, once the line is
    # trimmed, and the line is a syntax error (T162). PCRE's `.` matches
    # them, so the rule is checked here: refuses the line naming the
    # character, and returns true when it did.
    #
    # Every other command whose text the oracle matches with `.` fails the
    # same way, and calls this with `what` naming itself: a note's,
    # group's, else's or `end`'s text, a divider, a delay, a one-line
    # ref, a return's label, a one-line title, header, footer, caption or
    # legend, and a newpage title (03 T163, measured 2026-10-05).
    # A pattern that reads the text with `[^"]` or `\S` takes the
    # character: a quoted participant name, a box's title, a skinparam's
    # value and an autonumber format accept it (03 T163).
    JAVA_LINE_BREAK = /[\x{85}\x{2028}\x{2029}]/

    private def java_line_break?(raw, number, what = "a message") : Bool
      line = raw.strip { |c| c.ord <= 0x20 }
      i = line.index(JAVA_LINE_BREAK)
      return false if i.nil? || i == line.size - 1
      unsupported(number, raw, "U+%04X" % line[i].ord, Unsupported::Reason::OutOfScope,
        "a line break to the reference implementation's patterns, inside #{what}; it rejects the line")
      true
    end

    # What a message line may carry that this shard does not implement,
    # or nil. Anchors mean something only to the teoz anchor link, which
    # is refused too (D21, D25).
    private def not_implemented(m : Regex::MatchData) : String?
      return "{#{m["a0"]}}" if m["a0"]?
      return "{#{m["a1"]? || m["a2"]?}}" if m["a1"]? || m["a2"]?
      nil
    end

    # A message endpoint: its id, after introducing it. `"Long" as C` and
    # `C as "Long"` name the id `C` and draw `Long` (S6, T108); the name
    # applies only if this mention introduces the participant.
    private def endpoint(m : Regex::MatchData, n : String, number) : String
      id = m["#{n}c"]? || m["#{n}l"]? || m["#{n}lc"]? || m["#{n}cl"]
      name = m["#{n}lcd"]? || m["#{n}cld"]?
      if name && @participants.none? { |p| p.id == id }
        @participants << Participant.new(
          name: name, id: id, declared: false, enclosure: @box, line_number: number,
        )
      end
      touch(id, number)
      id
    end

    # D26: `applyStyle` and the lifeline colour look every `#` token up
    # in `HColorSet`, and an unknown name fails the line (probes p022,
    # p023). Refuses the line, naming the colour, and says so.
    private def unknown_color(arrow : Arrow, m : Regex::MatchData, raw, number) : Bool
      tokens = (arrow.color || "").split(',').select(&.starts_with?('#'))
      tokens << m["life"] if m["life"]?
      bad = tokens.find { |c| !valid_color?(c) }
      return false unless bad
      unsupported(number, raw, bad, Unsupported::Reason::OutOfScope,
        "no such colour; the reference implementation stops reading the diagram as a sequence diagram")
      true
    end

    private def message_line(m : Regex::MatchData, raw, number)
      lexeme = "#{m["d1"]?}#{m["ba1"]? || m["ba2"]?}#{m["bs1"]?.try { |s| "[#{s}]" } || m["bs2"]?.try { |s| "[#{s}]" }}#{m["bb1"]? || m["bb2"]?}#{m["d2"]?}".strip
      arrow = Arrow.from_match(lexeme, m)
      if arrow.is_a?(String)
        unsupported(number, raw, lexeme, Unsupported::Reason::OutOfScope, arrow)
        return
      end
      return if unknown_color(arrow, m, raw, number)
      if construct = not_implemented(m)
        unsupported(number, raw, construct, Unsupported::Reason::NotImplemented)
        return
      end

      from = endpoint(m, "p1", number)
      to = endpoint(m, "p2", number)
      multicast = (m["multicast"]? || "").split('&').map(&.strip).reject(&.empty?)
      multicast.each { |id| touch(id, number) }

      # S4: the first character, and the third of a four-character spec.
      act = m["act"]?
      marks = act ? [act[0], act[2]?].compact : [] of Char
      @elements << Message.new(
        number, raw, from, to, arrow,
        nonempty(m["label"]?.try { |l| text_trim(l) }),
        activates: marks.includes?('+'),
        deactivates: marks.includes?('-'),
        creates: marks.includes?('*'),
        destroys: marks.includes?('!'),
        activation: act,
        life_color: m["life"]?,
        parallel: !m["parallel"]?.nil?,
        multicast: multicast,
        stereotype: m["stereo"]?,
        url: m["url"]?.try { |u| u[2..-3] },
      )
    end

    # An edge message: one participant, and `[` or `]` for the side of
    # the diagram written in place of the other (S7).
    private def edge_message(m : Regex::MatchData, raw, number, edge_first : Bool)
      edge = m["edge"]? || ""
      arrow = Arrow.from_exo(m, edge_first)
      if arrow.is_a?(String)
        unsupported(number, raw, edge, Unsupported::Reason::OutOfScope, arrow)
        return
      end
      return if unknown_color(arrow, m, raw, number)
      if construct = not_implemented(m)
        unsupported(number, raw, construct, Unsupported::Reason::NotImplemented)
        return
      end

      side = if edge_first
               edge.includes?(']') ? "]" : "["
             else
               edge.includes?('[') ? "[" : "]"
             end
      participant = unquote(m["part"])
      touch(participant, number)

      # Only the first character of the run is read (G5).
      act = m["act"]?
      first = act.try(&.[0])
      @elements << Message.new(
        number, raw,
        edge_first ? side : participant, edge_first ? participant : side,
        arrow, nonempty(m["label"]?.try { |l| text_trim(l) }),
        activates: first == '+', deactivates: first == '-',
        creates: first == '*', destroys: first == '!',
        activation: act, life_color: m["life"]?,
        short: edge.includes?('?'), parallel: !m["parallel"]?.nil?,
        url: m["url"]?.try { |u| u[2..-3] },
      )
    end
  end
end
