# Area 02 (formal-spec/02-participants.md): participants, their
# declarations, names and quoting, and the boxes they are drawn in.

module PlantUML
  # A `box ... end box` frame around some columns.
  #
  # **Boxes nest, and a box knows its parent**: a `box` opened inside
  # another is a child of it, and `end box` returns to the parent, so a
  # participant declared after an inner box closes is in the outer one.
  # A participant records only its innermost box (`Participant#enclosure`);
  # the chain outward is `#parent`. Two boxes with the same label are two
  # boxes -- compare them by identity, never by label.
  class Box
    # The label as written: the quoted text, or everything up to the
    # first `#` of an unquoted one. `""` for a box with no label, which
    # the oracle draws as a frame with no title.
    getter label : String
    # The colour, verbatim, if the line gave one. Read, not acted on.
    getter color : String?
    # `<<stereotype>>`, the text between the guillemets.
    getter stereotype : String?
    # The box this one was opened inside, if any.
    getter parent : Box?
    getter line_number : Int32

    def initialize(@label, @color, @stereotype, @parent, @line_number)
    end
  end

  # A declared or implied column.
  #
  # `name` is what is drawn in the box; `id` is the token messages refer
  # to it by. They differ only when the diagram gave an alias, and for an
  # undeclared participant they are the same string. A display written
  # as a `participant Foo [` ... `]` block holds one line per line of
  # the block, joined with `"\n"`; a `\n` written inside a quoted
  # display is kept as the two characters `\` `n`, and splitting it is
  # the renderer's job.
  class Participant
    getter name : String
    getter id : String
    getter kind : ParticipantKind
    # `order N` as written on the declaration that introduced this
    # participant. `nil` means none was written, which draws exactly as
    # `order 0` does: see `Diagram#participants`.
    getter order : Int32?
    # `<<stereotype>>`, kept verbatim including the guillemets' contents.
    getter stereotype : String?
    # A trailing `#colour`, kept as written. This shard reads it and does
    # not interpret it: burl draws in its own theme.
    getter color : String?
    # A `[[url]]` as written between the brackets. The oracle wraps the
    # head in an `<a href>`, which this shard does not draw, so a
    # participant that has one is refused (`DiagramChecks.participant`).
    getter url : String?
    # `false` for a participant that no `participant`/`actor`/... line
    # ever declared -- one PlantUML created because a message mentioned
    # it. A re-declaration makes it `true`, and changes nothing else.
    getter? declared : Bool
    # The innermost box this participant belongs to: the one open when it
    # was created or last re-declared.
    getter enclosure : Box?
    getter line_number : Int32

    def initialize(@name, @id, @kind = ParticipantKind::Participant,
                   @order = nil, @stereotype = nil, @color = nil,
                   @declared = false, @enclosure = nil, @line_number = 0, @url = nil)
    end

    # The label of the innermost box this participant is in: `nil` for
    # no box, `""` for a box with no label.
    def box : String?
      @enclosure.try(&.label)
    end

    # Every box this participant is in, innermost first.
    def boxes : Array(Box)
      chain = [] of Box
      current = @enclosure
      while current
        chain << current
        current = current.parent
      end
      chain
    end

    # :nodoc:
    #
    # A re-declaration: the oracle's `putParticipantInLast`, which moves
    # the participant and puts it in the box open now, and reads nothing
    # else off the line.
    def redeclare(enclosure : Box?)
      @enclosure = enclosure
      @declared = true
    end
  end

  # A `participant` / `actor` / `database` / ... declaration line,
  # the `participant Foo [` ... `]` block included.
  class ParticipantDecl < Element
    getter participant : Participant
    # True when the line named a participant that already existed. It
    # moved that participant to the end of its order group and put it in
    # the box open now; kind, display, order, stereotype, colour, URL and
    # `create` on the line were all ignored, as the oracle ignores them.
    getter? redeclaration : Bool

    def initialize(@line_number, @source, @participant, @redeclaration = false)
    end
  end

  # :nodoc:
  class Parser
    PARTICIPANT_KEYWORDS = {
      "participant" => ParticipantKind::Participant,
      "actor"       => ParticipantKind::Actor,
      "boundary"    => ParticipantKind::Boundary,
      "control"     => ParticipantKind::Control,
      "entity"      => ParticipantKind::Entity,
      "database"    => ParticipantKind::Database,
      "collections" => ParticipantKind::Collections,
      "queue"       => ParticipantKind::Queue,
    }

    # A bare (unquoted) participant reference in a message.
    #
    # The excluded set is the arrow alphabet plus whitespace and the
    # label separator, and it is derived rather than chosen: a name that
    # could be read as part of an arrow is a name PlantUML rejects.
    # Declarations do not use it: they use the oracle's own `code` class,
    # `DECL_CODE`, below.
    BARE_NAME = /[^ \t\n\x0B\f\r\x{00A0}\-<>\\\/:,\[\]"]+/
    NAME      = /"[^"]*"|#{BARE_NAME}/
    # `[` and `]` are the diagram's own edges -- a found or a lost
    # message -- and are endpoints without being names.
    ENDPOINT = /\[|\]|#{NAME}/

    # The oracle's grammar for a declaration, as regex source. The names
    # follow `formal-spec/02-participants.md`, *Grammar*.
    #
    # `%s` is `\s` plus NO-BREAK SPACE; `code` is `[\p{L}\p{N}_.@]+` and
    # is the whole alphabet of an unquoted id; `quoted` opens and closes
    # with any of `"`, U+201C, U+201D and holds at least one character
    # that is none of them. Keywords, `as` and `order` are
    # case-insensitive, ASCII letters only.
    private DECL_WS     = %q([\t\n\x0B\f\r \x{00A0}])
    private DECL_CODE   = %q([\p{L}\p{N}_.@]+)
    private DECL_QUOTE  = %q(["\x{201C}\x{201D}])
    private DECL_QUOTED = %q(["\x{201C}\x{201D}]([^"\x{201C}\x{201D}]+)["\x{201C}\x{201D}])
    private DECL_KINDS  = "participant|actor|boundary|control|entity|queue|database|collections"

    # A kind keyword. (`create` is area 04's: see `participant_decl`.)
    private DECL_PREFIX = "(?<kind>(?i:#{DECL_KINDS}))"

    # The tail every single-line form shares, **in this order**:
    # stereotype, `order`, URL, colour. The stereotype is lazy and
    # backtracks, so `<<A>> <<B>>` is one capture. `order` needs no
    # space of its own, which is how `participant Aorder 1` is id `A`.
    # The colour slot is deliberately loose; `valid_color?` decides.
    private DECL_TAIL = "#{DECL_WS}*(?:(?<stereo><<.+?>>))?#{DECL_WS}*" \
                        "(?:(?i:order)#{DECL_WS}+(?<order>-?[0-9]{1,7}))?#{DECL_WS}*" \
                        "(?<url>\\[\\[.*?\\]\\])?#{DECL_WS}*(?<color>\\#[^ \\t\\n\\x0B\\f\\r\\x{00A0}]*)?"

    private DECL_AS = "#{DECL_WS}+(?i:as)#{DECL_WS}+"

    # `CommandParticipantA`, `A2`, `A3`, `A4`, tried in the factory's
    # order. `code` is the id and `full` the display.
    DECL_FORMS = [
      Regex.new("\\A#{DECL_PREFIX}#{DECL_WS}+(?:#{DECL_QUOTE}(?<full>[^\"\\x{201C}\\x{201D}]+)#{DECL_QUOTE}#{DECL_AS})?(?<code>#{DECL_CODE})#{DECL_TAIL}\\z"),
      Regex.new("\\A#{DECL_PREFIX}#{DECL_WS}+(?<code>#{DECL_CODE})#{DECL_AS}#{DECL_QUOTE}(?<full>[^\"\\x{201C}\\x{201D}]+)#{DECL_QUOTE}#{DECL_TAIL}\\z"),
      Regex.new("\\A#{DECL_PREFIX}#{DECL_WS}+(?<full>#{DECL_CODE})#{DECL_AS}(?<code>#{DECL_CODE})#{DECL_TAIL}\\z"),
      Regex.new("\\A#{DECL_PREFIX}#{DECL_WS}+#{DECL_QUOTE}(?<code>[^\"\\x{201C}\\x{201D}]+)#{DECL_QUOTE}#{DECL_TAIL}\\z"),
    ]

    # `CommandParticipantMultilines`: only `participant` opens a block.
    # The colour is parsed and ignored, as the oracle ignores it.
    DECL_BLOCK = Regex.new(
      "\\A(?i:participant)#{DECL_WS}+(?<code>#{DECL_CODE})#{DECL_WS}*(?:(?<stereo><<.+?>>))?#{DECL_WS}*" \
      "(?:(?i:order)#{DECL_WS}+(?<order>-?[0-9]{1,7}))?#{DECL_WS}*(?<url>\\[\\[.*?\\]\\])?#{DECL_WS}*" \
      "(?<color>\\#[^ \\t\\n\\x0B\\f\\r\\x{00A0}]*?)?#{DECL_WS}*\\[\\z")
    DECL_BLOCK_END = /\A([^\[\]]*)\]\z/

    # Any line that starts like a declaration: a keyword and a space.
    DECL_START = Regex.new("\\A(?<word>(?i:#{DECL_KINDS}))#{DECL_WS}")

    # A declaration that quotes both halves of `as`: no id, and refused
    # with its own reason.
    DECL_BOTH_QUOTED = Regex.new("\\A#{DECL_PREFIX}#{DECL_WS}+#{DECL_QUOTED}#{DECL_AS}#{DECL_QUOTED}")

    # An unquoted id with a hyphen in it: `code` characters either side
    # of each `-`.
    HYPHEN_CODE = Regex.new("(?<![\\p{L}\\p{N}_.@#-])(?:[\\p{L}\\p{N}_.@]+(?:-[\\p{L}\\p{N}_.@]+)+)")

    # A message line whose only fault is a hyphen in an unquoted name, on
    # either side of the arrow. Worth its own pattern because it is the
    # single most confusing thing the reference implementation does; see
    # `CONFORMANCE.md`.
    HYPHENATED = Regex.new(
      "\\A(?:(?<left>#{HYPHEN_CODE.source})[ \\t]*(?:#{Arrow::PATTERN.source})" \
      "|(?:#{ENDPOINT.source})[ \\t]*(?:#{Arrow::PATTERN.source})[ \\t]*(?<right>#{HYPHEN_CODE.source}))")

    # Every colour name the oracle's `HColorSet` knows, lowercased (the
    # lookup is case-insensitive), read off 1.2026.3's
    # `HColorSet.instance().names()`, plus the three it accepts by
    # special case.
    COLOR_NAMES = Set{
      "aliceblue", "antiquewhite", "application", "aqua", "aquamarine",
      "azure", "beige", "bisque", "black", "blanchedalmond", "blue",
      "blueviolet", "brown", "burlywood", "business", "cadetblue",
      "chartreuse", "chocolate", "coral", "cornflowerblue", "cornsilk",
      "crimson", "cyan", "darkblue", "darkcyan", "darkgoldenrod",
      "darkgray", "darkgreen", "darkgrey", "darkkhaki", "darkmagenta",
      "darkolivegreen", "darkorange", "darkorchid", "darkred",
      "darksalmon", "darkseagreen", "darkslateblue", "darkslategray",
      "darkslategrey", "darkturquoise", "darkviolet", "deeppink",
      "deepskyblue", "dimgray", "dimgrey", "dodgerblue", "firebrick",
      "floralwhite", "forestgreen", "fuchsia", "gainsboro", "ghostwhite",
      "gold", "goldenrod", "gray", "green", "greenyellow", "grey",
      "honeydew", "hotpink", "implementation", "indianred", "indigo",
      "ivory", "khaki", "lavender", "lavenderblush", "lawngreen",
      "lemonchiffon", "lightblue", "lightcoral", "lightcyan",
      "lightgoldenrodyellow", "lightgray", "lightgreen", "lightgrey",
      "lightpink", "lightsalmon", "lightseagreen", "lightskyblue",
      "lightslategray", "lightslategrey", "lightsteelblue", "lightyellow",
      "lime", "limegreen", "linen", "magenta", "maroon", "mediumaquamarine",
      "mediumblue", "mediumorchid", "mediumpurple", "mediumseagreen",
      "mediumslateblue", "mediumspringgreen", "mediumturquoise",
      "mediumvioletred", "midnightblue", "mintcream", "mistyrose",
      "moccasin", "motivation", "navajowhite", "navy", "oldlace", "olive",
      "olivedrab", "orange", "orangered", "orchid", "palegoldenrod",
      "palegreen", "paleturquoise", "palevioletred", "papayawhip",
      "peachpuff", "peru", "physical", "pink", "plum", "powderblue",
      "purple", "red", "rosybrown", "royalblue", "saddlebrown", "salmon",
      "sandybrown", "seagreen", "seashell", "sienna", "silver", "skyblue",
      "slateblue", "slategray", "slategrey", "snow", "springgreen",
      "steelblue", "strategy", "tan", "teal", "technology", "thistle",
      "tomato", "turquoise", "violet", "wheat", "white", "whitesmoke",
      "yellow", "yellowgreen", "transparent", "background", "automatic",
    }

    # A participant or box colour the oracle accepts: `COLOR_REGEXP`
    # (`#`, a word, an optional `-` `\` `|` `/`, a word) naming one colour
    # or a two-colour gradient that `HColorSet.getColor` resolves. A name
    # is looked up case-insensitively; hex is 3, 6 or 8 digits.
    private def valid_color?(color : String) : Bool
      m = /\A#([A-Za-z0-9_]+?)(?:[-\\|\/]([A-Za-z0-9_]+))?\z/.match(color)
      return false unless m
      parts = [m[1]]
      parts << m[2] if m[2]?
      # `\w+[-\\|/]?\w+` needs two word characters when there is no
      # separator: `#F` is a syntax error, not a colour.
      return false if parts.size == 1 && color.size < 3
      parts.all? { |p| known_color?(p) }
    end

    private def known_color?(part : String) : Bool
      return true if COLOR_NAMES.includes?(part.downcase)
      part.matches?(/\A(?:[0-9A-Fa-f]{3}|[0-9A-Fa-f]{6}|[0-9A-Fa-f]{8})\z/)
    end

    # The colour check every `#colour` slot of a note, an activation, a
    # group line, a `ref` and a `return` makes (04 T61, T62; 05 G26,
    # T109-T111): the oracle resolves each through `HColorSet`, and an
    # unknown name or malformed hex is `No such color`, exit 200. The
    # table is this area's (`valid_color?`, `COLOR_NAMES`). Refuses the
    # line naming the first bad colour, and returns true when it did. An
    # arrow's bracket is checked by area 03's `unknown_color` (D26, T160).
    private def no_such_colour?(colours : Array(String?), raw, number) : Bool
      bad = colours.compact.find { |c| !valid_color?(c) }
      return false unless bad
      unsupported(number, raw, bad, Unsupported::Reason::OutOfScope,
        "no such colour; the reference implementation rejects the line")
      true
    end

    # Handle a line that starts with a declaration keyword. Returns the
    # index to continue from when the line was a declaration (or was
    # refused as one), and `nil` when it is some other command: a
    # message whose sender is named like a keyword (`participant -> Bob`)
    # is a message to the oracle too.
    #
    # `create` is not read here. Area 04 (`lifelines.cr`) owns the
    # `create` keyword and hands its declaration forms to
    # `participant_decl`.
    private def declaration(text, raw, number, lines, index) : Int32?
      return nil unless start = DECL_START.match(text)
      if m = DECL_BLOCK.match(text)
        return declaration_block(m, raw, number, lines, index)
      end
      return nil if MESSAGE.matches?(text) && !declaration_form(text)
      participant_decl(start["word"].downcase, text[start.end..], raw, number)
      index
    end

    private def declaration_form(text) : Regex::MatchData?
      DECL_FORMS.each do |form|
        if m = form.match(text)
          return m
        end
      end
      nil
    end

    # One single-line declaration, given as its keyword and the rest of
    # the line. `declaration` calls it, and so does any area that has
    # already read a prefix off the line (area 04's `create <kind> X`).
    # It either records a `ParticipantDecl` or refuses the line.
    private def participant_decl(word : String, rest : String, raw, number)
      text = "#{word} #{rest}"
      if m = declaration_form(text)
        declare(m, raw, number)
      elsif DECL_BOTH_QUOTED.matches?(text)
        unsupported(number, raw, word, Unsupported::Reason::OutOfScope,
          "both halves of `as` are quoted, so the declaration names " \
          "no id; the reference implementation rejects this")
      elsif hyphen = HYPHEN_CODE.match(text.gsub(Regex.new(DECL_QUOTED), "").gsub(/<<.*?>>/, ""))
        hyphen_refusal(hyphen[0], raw, number)
      else
        unsupported(number, raw, word, Unsupported::Reason::OutOfScope,
          "not a declaration the reference implementation accepts: an " \
          "unquoted id is letters, digits, `_`, `.` and `@`, and the " \
          "tail is `<<stereotype>>`, `order N`, `[[url]]`, `#colour`, " \
          "in that order")
      end
    end

    private def declare(m : Regex::MatchData, raw, number)
      kind = PARTICIPANT_KEYWORDS[m["kind"].downcase]
      id = m["code"]
      color = m["color"]?

      if color && !valid_color?(color)
        unsupported(number, raw, color, Unsupported::Reason::OutOfScope,
          "no such colour; the reference implementation rejects the line")
        return
      end

      # **A declaration of an id that exists does not update it.** It
      # moves the participant last and puts it in the box open now, and
      # everything else on the line is ignored.
      if existing = @participants.index { |p| p.id == id }
        participant = @participants.delete_at(existing)
        participant.redeclare(@box)
        @participants << participant
        @elements << ParticipantDecl.new(number, raw, participant, redeclaration: true)
        return
      end

      participant = Participant.new(
        name: m["full"]? || id, id: id, kind: kind,
        order: m["order"]?.try(&.to_i), stereotype: m["stereo"]?.try(&.[2..-3]),
        color: color, declared: true, enclosure: @box, line_number: number,
        url: m["url"]?.try { |u| u[2..-3] },
      )
      @participants << participant
      @elements << ParticipantDecl.new(number, raw, participant)
    end

    # `participant Foo [` ... `]`: the lines up to the closing `]` are the
    # display, less the indentation they share (`without_empty_columns`)
    # and nothing else: a line's other blanks are kept. `  ab` under
    # `wide line` is centred with its blanks and drawn 3.64 right of `ab`,
    # `ab  ` 3.64 left of it, and `  = h` there is text, not a heading
    # (burl-44, 2026-10-16; until then each line was trimmed here, a wrong
    # picture for every line with a blank at an edge). Text before the
    # `]` on the closing line is dropped, as the oracle drops it. A block
    # that never closes is refused on its opening line, and the lines
    # after it are read as ordinary lines.
    private def declaration_block(m : Regex::MatchData, raw, number, lines, index) : Int32
      stop = (index...lines.size).find { |i| lines[i].strip.starts_with?("@end") } || lines.size
      close = (index...stop).find { |i| DECL_BLOCK_END.matches?(lines[i].strip) }
      unless close
        unsupported(number, raw, "participant", Unsupported::Reason::OutOfScope,
          "a `participant ... [` block with no closing `]`; the reference " \
          "implementation rejects it")
        return index
      end

      id = m["code"]
      if existing = @participants.index { |p| p.id == id }
        participant = @participants.delete_at(existing)
        participant.redeclare(@box)
        @participants << participant
        @elements << ParticipantDecl.new(number, raw, participant, redeclaration: true)
        return close + 1
      end

      body = without_empty_columns(lines[index...close])
      # No line between `[` and `]`: 1.2026.8 fails on it (exit 200, an
      # IllegalArgumentException). One line that is empty, or blanks alone:
      # it draws no name and a head one blank narrower than the shard's,
      # where two or more such lines are each a blank, as here (2026-10-16).
      if body.empty? || body == [""]
        detail = body.empty? ? "a `participant ... [` block with no lines; the reference implementation rejects it" : "a `participant ... [` block of one blank line"
        unsupported(number, raw, "participant", body.empty? ? Unsupported::Reason::OutOfScope : Unsupported::Reason::NotImplemented, detail)
        return close + 1
      end
      participant = Participant.new(
        name: body.join("\n"), id: id, order: m["order"]?.try(&.to_i),
        stereotype: m["stereo"]?.try(&.[2..-3]), declared: true,
        enclosure: @box, line_number: number, url: m["url"]?.try { |u| u[2..-3] },
      )
      @participants << participant
      @elements << ParticipantDecl.new(number, raw, participant)
      close + 1
    end

    # `BlocLines.removeEmptyColumns` (`CommandParticipantMultilines.java:143`):
    # while every line that is not empty starts with a space or a tab,
    # each such line loses its first character. An empty line is passed
    # over, and a line of blanks alone may become one.
    private def without_empty_columns(body : Array(String)) : Array(String)
      while body.any? { |l| !l.empty? } && body.all? { |l| l.empty? || l[0].in?(' ', '\t') }
        body = body.map { |l| l.empty? ? l : l[1..] }
      end
      body
    end

    # A line with a hyphenated unquoted name that no other command read:
    # refused, naming the hyphenated name. Returns false for any other
    # line.
    private def hyphenated(text, raw, number) : Bool
      return false unless m = HYPHENATED.match(text)
      hyphen_refusal(m["left"]? || m["right"], raw, number)
      true
    end

    private def hyphen_refusal(name, raw, number)
      unsupported(number, raw, name, Unsupported::Reason::OutOfScope,
        "an unquoted participant name may not contain a hyphen -- " \
        "quote it; the reference implementation does not read a " \
        "hyphenated word as one name")
    end

    # `CommandBoxStart`: `box`, then an optional quoted or bare label,
    # an optional stereotype and an optional colour.
    BOX_START = Regex.new(
      "\\A(?i:box)(?:#{DECL_WS}+#{DECL_QUOTED}|#{DECL_WS}+(?<bare>[^#]+))?" \
      "#{DECL_WS}*(?:(?<stereo><<.+?>>))?#{DECL_WS}*(?<color>\\#[^ \\t\\n\\x0B\\f\\r\\x{00A0}]*)?\\z")
    # `CommandBoxEnd`: `end`, any whitespace or none, `box`.
    BOX_END = Regex.new("\\A(?i:end)#{DECL_WS}*(?i:box)\\z")

    # `box` and `end box`. They open and close a frame and make no
    # element (`02-participants.md`, D10e). Returns false for any other
    # line.
    private def box_command(text, raw, number) : Bool
      if BOX_END.matches?(text)
        if box = @box
          @box = box.parent
        else
          unsupported(number, raw, "end box", Unsupported::Reason::OutOfScope,
            "Missing starting box: no box is open; the reference " \
            "implementation rejects the line")
        end
        return true
      end
      # `CommandBoxStart` comes after `CommandArrow` in the factory, so
      # `box -> A` is a message.
      return false if MESSAGE.matches?(text)
      return false unless m = BOX_START.match(text)

      color = m["color"]?
      if color && !valid_color?(color)
        unsupported(number, raw, color, Unsupported::Reason::OutOfScope,
          "no such colour; the reference implementation rejects the line")
        return true
      end
      # An unquoted label is `CommandBoxStart`'s NAME2, `[^#]+`, as read:
      # the line is already trimmed (`logical_line`, of characters up to
      # U+0020 as Java's `trim` is), so what is left of it is its blank
      # before a `#colour` (`box Title #lightblue` draws a title as wide as
      # `Title `, 1.2026.8, plan 318 note 549, `w6`), and an NBSP at its
      # end is kept (`box = h<U+00A0>`, burl-ff's CR-4 pass).
      label = m[1]? || m["bare"]? || ""
      @box = Box.new(label, color, m["stereo"]?.try(&.[2..-3]), @box, number)
      true
    end

    # Introduce a participant a message mentioned, if it is new.
    private def touch(id : String, number : Int32)
      return if id.empty?
      # `[` and `]` are the diagram's left and right edges -- a found or
      # lost message, not a column.
      return if id == "[" || id == "]"
      return if @participants.any? { |p| p.id == id }
      @participants << Participant.new(
        name: id, id: id, declared: false, enclosure: @box, line_number: number,
      )
    end

    private def unquote(text : String) : String
      if text.size >= 2 && text.starts_with?('"') && text.ends_with?('"')
        text[1..-2]
      else
        text
      end
    end
  end
end
