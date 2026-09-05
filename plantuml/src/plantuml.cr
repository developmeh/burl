require "./plantuml/version"

# A parser for the **sequence-diagram** dialect of PlantUML.
#
# PlantUML has no specification. It is defined by one implementation,
# and the rules this shard follows were read off that implementation
# rather than out of a document -- see `CONFORMANCE.md`, which names the
# oracle version every claim was checked against and the spec example
# that proves each one.
#
# The parse is total: every line of a diagram becomes an element, and a
# line this shard does not understand becomes an `Unsupported` element
# naming the construct rather than disappearing. That is the whole point
# of the design. A subset renderer that silently drops what it cannot
# draw produces a picture that is wrong in a way nobody can see, and the
# only defence is that dropping is impossible to express.
#
# ```
# diagram = PlantUML.parse("@startuml\nAlice -> Bob : hello\n@enduml")
# diagram.participants.map(&.name) # => ["Alice", "Bob"]
# diagram.messages.size            # => 1
# diagram.messages.first.label     # => "hello"
# diagram.complete?                # => true
# ```
module PlantUML
  # What kind of column a participant is drawn as.
  #
  # The kind changes the head and foot glyph and nothing else about
  # layout: every one of these occupies a column and has a lifeline.
  enum ParticipantKind
    Participant
    Actor
    Boundary
    Control
    Entity
    Database
    Collections
    Queue

    # The keyword that declares this kind.
    #
    # ```
    # PlantUML::ParticipantKind::Database.keyword # => "database"
    # ```
    def keyword : String
      to_s.downcase
    end
  end

  # Whether an arrow's line is drawn solid or dotted.
  enum LineStyle
    Solid
    Dotted
  end

  # Which way a message travels between its two columns.
  #
  # `x` and `o` decorate an *end* without saying anything about
  # direction; `<`, `\` and `/` on the left, and `>`, `\` and `/` on the
  # right, are what set it.
  enum Direction
    LeftToRight
    RightToLeft
    Bidirectional
  end

  # The glyph drawn where an arrow meets a lifeline.
  enum Head
    None
    # `>` or `<` -- the ordinary open arrowhead.
    Open
    # `>>` or `<<` -- the thin head PlantUML draws for an async message.
    Thin
    # `\` -- the top half of an arrowhead.
    HalfTop
    # `/` -- the bottom half of an arrowhead.
    HalfBottom
    # `x` -- a lost or destroyed message.
    Cross
    # `o` -- a circle at the end of the line.
    Circle
  end

  # Where a note sits relative to the columns it names.
  enum NotePosition
    # `note left` / `note right`, with no participant -- placed against
    # the previous message.
    Left
    Right
    # `note left of A` / `note right of A`.
    LeftOf
    RightOf
    # `note over A` or `note over A, B`.
    Over
  end

  # The outline a note is drawn with: `note`, `hnote`, `rnote`.
  enum NoteShape
    Folded
    Hexagon
    Rectangle
  end

  # The kinds of `... end` block a sequence diagram can open.
  enum GroupKind
    Alt
    Opt
    Loop
    Par
    Par2
    Break
    Critical
    Group

    def keyword : String
      to_s.downcase
    end
  end

  # A declared or implied column.
  #
  # `name` is what is drawn in the box; `id` is the token messages refer
  # to it by. They differ only when the diagram gave an alias, and for an
  # undeclared participant they are the same string.
  class Participant
    getter name : String
    getter id : String
    getter kind : ParticipantKind
    # `order N`, which overrides first-mention order. `nil` means the
    # participant takes its position from the order it was introduced in.
    getter order : Int32?
    # `<<stereotype>>`, kept verbatim including the guillemets' contents.
    getter stereotype : String?
    # A trailing `#colour`, kept as written. This shard reads it and does
    # not interpret it: burl draws in its own theme.
    getter color : String?
    # `false` for a participant that no `participant`/`actor`/... line
    # ever declared -- one PlantUML created because a message mentioned
    # it. The distinction matters to a renderer only in that an implied
    # participant can never carry an explicit `order`.
    getter? declared : Bool
    # The `box "..."` this participant was declared inside, if any.
    getter box : String?
    getter line_number : Int32

    def initialize(@name, @id, @kind = ParticipantKind::Participant,
                   @order = nil, @stereotype = nil, @color = nil,
                   @declared = false, @box = nil, @line_number = 0)
    end
  end

  # A parsed arrow lexeme -- the `->`, `-->>`, `-[#red]>` between two
  # participants.
  #
  # **A sequence arrow always contains at least one `-`.** That single
  # fact is why an unquoted participant name may not contain a hyphen,
  # and it is the load-bearing rule of this lexer; `CONFORMANCE.md`
  # records what the reference implementation does with `Foo-Bar -> Baz`
  # and it is not what anybody expects.
  #
  # ```
  # PlantUML::Arrow.parse("-->").not_nil!.style      # => PlantUML::LineStyle::Dotted
  # PlantUML::Arrow.parse("->").not_nil!.style       # => PlantUML::LineStyle::Solid
  # PlantUML::Arrow.parse("<-").not_nil!.direction   # => PlantUML::Direction::RightToLeft
  # PlantUML::Arrow.parse("-[#red]>").not_nil!.color # => "#red"
  # ```
  struct Arrow
    getter raw : String
    getter style : LineStyle
    getter left_head : Head
    getter right_head : Head
    getter direction : Direction
    # The `[...]` decoration, verbatim and without its brackets:
    # `-[#red]->` gives `"#red"`, `-[bold]->` gives `"bold"`.
    getter color : String?

    def initialize(@raw, @style, @left_head, @right_head, @direction, @color)
    end

    # The left and right ends of an arrow, before and after the dashes.
    #
    # An end can be two glyphs deep: `->x` is an arrowhead *and* a
    # terminating cross, and `x->` puts the cross on the source side
    # instead. That is why these are not a single character class.
    LEFT_HEAD  = /[xo*]?(?:<{1,2}|\\{1,2}|\/{1,2})|[xo*]/
    RIGHT_HEAD = /(?:>{1,2}|\\{1,2}|\/{1,2})[xo*]?|[xo*]/

    # The whole lexeme. Anchored nowhere, because `Message` uses it to
    # find the arrow inside a line.
    PATTERN = /(?:#{LEFT_HEAD})?-+(?:\[[^\]]*\])?-*(?:#{RIGHT_HEAD})?/

    ANCHORED = /\A#{PATTERN}\z/

    # Parse a lexeme on its own, returning `nil` if it is not an arrow.
    def self.parse(raw : String) : Arrow?
      return nil unless ANCHORED.match(raw)

      color = nil
      body = raw
      if m = /\[([^\]]*)\]/.match(raw)
        color = m[1]
        body = raw.sub(m[0], "")
      end

      dashes = body.count('-')
      return nil if dashes == 0

      lead = body[0, body.index('-') || 0]
      trail = body[(body.rindex('-') || 0) + 1..]

      Arrow.new(
        raw: raw,
        # **Dashes are counted across the bracket.** `-[bold]->` is two
        # dashes and therefore dotted, which is what the reference
        # implementation draws and is not obvious from looking at it.
        style: dashes >= 2 ? LineStyle::Dotted : LineStyle::Solid,
        left_head: head_for(lead),
        right_head: head_for(trail),
        direction: direction_for(lead, trail),
        color: color,
      )
    end

    private def self.head_for(text : String) : Head
      # The terminator wins over the arrowhead: `->x` draws a cross
      # where the head would be, so reporting `Open` for it would send a
      # renderer to the wrong glyph.
      return Head::Cross if text.includes?('x')
      return Head::Circle if text.includes?('o')
      case text
      when ""           then Head::None
      when "<<", ">>"   then Head::Thin
      when "<", ">"     then Head::Open
      when "\\", "\\\\" then Head::HalfTop
      when "/", "//"    then Head::HalfBottom
      else                   Head::Open
      end
    end

    private def self.direction_for(lead : String, trail : String) : Direction
      # `x` and `o` decorate an end without pointing anywhere, so they
      # are deliberately absent from both tests.
      left = lead.matches?(/[<\\\/]/)
      right = trail.matches?(/[>\\\/]/)
      if left && right
        Direction::Bidirectional
      elsif left
        Direction::RightToLeft
      else
        Direction::LeftToRight
      end
    end
  end

  # Anything a line of a diagram body becomes.
  #
  # Every line becomes exactly one of these, `Unsupported` included --
  # there is no path through the parser that discards a line.
  abstract class Element
    getter line_number : Int32
    getter source : String

    def initialize(@line_number, @source)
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

    def initialize(@line_number, @source, @from, @to, @arrow, @label,
                   @activates = false, @deactivates = false,
                   @creates = false, @destroys = false)
    end

    # True when both ends are the same column.
    def self_message? : Bool
      from == to
    end
  end

  # A `participant` / `actor` / `database` / ... declaration line.
  class ParticipantDecl < Element
    getter participant : Participant

    def initialize(@line_number, @source, @participant)
    end
  end

  # `activate A`, `deactivate A`, `destroy A`.
  class Lifeline < Element
    enum Action
      Activate
      Deactivate
      Destroy
      Create
    end

    getter action : Action
    getter target : String
    getter color : String?

    def initialize(@line_number, @source, @action, @target, @color = nil)
    end
  end

  # A `note`, `hnote` or `rnote`, in either its one-line or its
  # `end note` form.
  class Note < Element
    getter position : NotePosition
    getter shape : NoteShape
    getter participants : Array(String)
    getter text : String
    getter color : String?

    def initialize(@line_number, @source, @position, @shape,
                   @participants, @text, @color = nil)
    end
  end

  # `alt` / `opt` / `loop` / `par` / `break` / `critical` / `group`.
  class GroupStart < Element
    getter kind : GroupKind
    getter label : String?
    # `group A [B]` -- the bracketed second label PlantUML draws on the
    # right of the frame.
    getter secondary_label : String?

    def initialize(@line_number, @source, @kind, @label, @secondary_label = nil)
    end
  end

  # `else`, which separates the branches of every multi-branch group.
  #
  # **Including `par`.** `and` is not a keyword in this grammar; see
  # `CONFORMANCE.md`.
  class GroupElse < Element
    getter label : String?

    def initialize(@line_number, @source, @label)
    end
  end

  # `end`, closing the innermost open group.
  class GroupEnd < Element
  end

  # `== text ==`.
  class Divider < Element
    getter text : String

    def initialize(@line_number, @source, @text)
    end
  end

  # `...`, `...text...`, `|||` and `||42||` -- the two ways a diagram
  # asks for vertical space.
  class Spacer < Element
    enum Kind
      # `...` or `...five minutes later...`
      Delay
      # `|||` or `||42||`
      Gap
    end

    getter kind : Kind
    getter text : String?
    getter pixels : Int32?

    def initialize(@line_number, @source, @kind, @text = nil, @pixels = nil)
    end
  end

  # `autonumber`, in each of its forms.
  class Autonumber < Element
    enum Action
      Start
      Stop
      Resume
    end

    getter action : Action
    getter start : Int32?
    getter increment : Int32?
    # `autonumber "<b>[000]"` -- kept verbatim, unparsed.
    getter format : String?

    def initialize(@line_number, @source, @action, @start = nil,
                   @increment = nil, @format = nil)
    end
  end

  # `return`, the shorthand for a dotted reply that also deactivates.
  class Return < Element
    getter label : String?

    def initialize(@line_number, @source, @label)
    end
  end

  # `skinparam key value`, or one entry of a `skinparam name { ... }`
  # block flattened to the same shape.
  class Skinparam < Element
    getter key : String
    getter value : String
    # True for the subset that changes *layout* rather than only colour.
    # `Skinparam.layout?` is the list, and it is short on purpose.
    getter? layout : Bool

    def initialize(@line_number, @source, @key, @value, @layout)
    end

    # The skinparams that move something.
    #
    # Everything else is read and recorded and changes no geometry: burl
    # draws in its own theme, so a colour is information about the
    # source rather than an instruction. Compared case-insensitively,
    # because PlantUML does.
    LAYOUT = %w[
      sequencemessagealign
      maxmessagesize
      wrapwidth
      participantpadding
      boxpadding
      sequenceboxpadding
      responsemessagebelowarrow
      lifelinestrategy
      sequencereferencealign
      defaultfontsize
      defaultfontname
      padding
      style
      sequencearrowthickness
      sequenceparticipant
    ]

    # ```
    # PlantUML::Skinparam.layout?("maxMessageSize") # => true
    # PlantUML::Skinparam.layout?("ArrowColor")     # => false
    # ```
    def self.layout?(key : String) : Bool
      LAYOUT.includes?(key.downcase)
    end
  end

  # A line the sequence grammar does not accept, or accepts and this
  # shard does not implement.
  #
  # **This is the element that keeps the subset honest.** A renderer is
  # expected to refuse a diagram that holds one of these, naming
  # `#construct`, rather than drawing the rest and hoping.
  #
  # The distinction between the two reasons is not academic. A construct
  # PlantUML itself rejects is a *bug in the note*; one PlantUML accepts
  # and this shard does not is a *gap in burl*, and only the second is a
  # promise to the reader.
  class Unsupported < Element
    enum Reason
      # In PlantUML's sequence grammar, not implemented here.
      NotImplemented
      # Not in the sequence grammar at all: the preprocessor, another
      # diagram type, or a line the reference implementation rejects.
      OutOfScope
    end

    getter construct : String
    getter reason : Reason
    getter detail : String?

    def initialize(@line_number, @source, @construct, @reason, @detail = nil)
    end

    def message : String
      base = "burl does not draw this yet: #{construct}"
      detail ? "#{base} (#{detail})" : base
    end
  end

  # A parsed sequence diagram.
  class Diagram
    # The name after `@startuml`, if the block gave one.
    getter name : String?
    getter title : String?
    getter header : String?
    getter footer : String?
    getter caption : String?
    getter elements : Array(Element)
    getter skinparams : Hash(String, String)
    # `hide footbox`.
    getter? footbox : Bool
    # `false` when the source never closed its `@startuml` with an
    # `@enduml`, or never opened one.
    getter? complete : Bool

    def initialize(@name, @title, @header, @footer, @caption, @elements,
                   @participants : Array(Participant), @skinparams,
                   @footbox, @complete)
    end

    # Columns in the order they are drawn: **every participant without
    # an `order` first, in the order it was introduced, and only then
    # the ordered ones, ascending.**
    #
    # This is measured behaviour and it is not what the keyword's name
    # suggests. `order` does not place a participant among the others;
    # it moves it out of the natural sequence entirely and into a group
    # that always follows. `participant Big order 99` written as the
    # *first* line of a diagram still draws last, and `order 1` written
    # as the last line does not draw first -- both checked against the
    # reference implementation, both the opposite of the obvious
    # reading. See `CONFORMANCE.md` for the six cases this was pinned
    # down with.
    #
    # ```
    # d = PlantUML.parse("participant Big order 99\nZed -> Amy : x")
    # d.participants.map(&.id) # => ["Zed", "Amy", "Big"]
    # ```
    def participants : Array(Participant)
      ordered, unordered = @participants.partition { |p| p.order }
      unordered + ordered.sort_by! { |p| p.order.not_nil! }
    end

    def participant?(id : String) : Participant?
      @participants.find { |p| p.id == id }
    end

    def messages : Array(Message)
      elements.compact_map(&.as?(Message))
    end

    def notes : Array(Note)
      elements.compact_map(&.as?(Note))
    end

    # Every line this shard will not draw, in source order.
    def unsupported : Array(Unsupported)
      elements.compact_map(&.as?(Unsupported))
    end

    # True when nothing in the diagram is unsupported and the block is
    # closed -- the only condition under which a renderer may draw it
    # without also telling the reader something is missing.
    def renderable? : Bool
      complete? && unsupported.empty?
    end
  end

  # Parse one diagram.
  #
  # A `@startuml`/`@enduml` frame is optional: a bare body parses too,
  # which is what a markdown fence in a burl note holds. A second
  # `@startuml` in the same source is recorded as `Unsupported` rather
  # than parsed, because one fence is one picture.
  #
  # ```
  # d = PlantUML.parse("Alice -> Bob : hi")
  # d.participants.size # => 2
  # d.complete?         # => true
  # ```
  def self.parse(source : String) : Diagram
    Parser.new(source).parse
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

    GROUP_KEYWORDS = {
      "alt"      => GroupKind::Alt,
      "opt"      => GroupKind::Opt,
      "loop"     => GroupKind::Loop,
      "par"      => GroupKind::Par,
      "par2"     => GroupKind::Par2,
      "break"    => GroupKind::Break,
      "critical" => GroupKind::Critical,
      "group"    => GroupKind::Group,
    }

    # A bare (unquoted) participant reference.
    #
    # The excluded set is the arrow alphabet plus whitespace and the
    # label separator, and it is derived rather than chosen: a name that
    # could be read as part of an arrow is a name PlantUML rejects.
    BARE_NAME = /[^\s\-<>\\\/:,\[\]"]+/
    NAME      = /"[^"]*"|#{BARE_NAME}/
    # `[` and `]` are the diagram's own edges -- a found or a lost
    # message -- and are endpoints without being names.
    ENDPOINT = /\[|\]|#{NAME}/

    # A message line whose only fault is a hyphen in an unquoted name.
    # Worth its own pattern because it is the single most confusing
    # thing the reference implementation does; see `CONFORMANCE.md`.
    HYPHENATED = /\A[^\s:"]*[A-Za-z0-9_.]-[A-Za-z0-9_.][^\s:"]*\s*(?:#{Arrow::PATTERN})/

    MESSAGE = /
      \A(?<left>#{ENDPOINT})[ \t]*
      (?<arrow>#{Arrow::PATTERN})[ \t]*
      (?<right>#{ENDPOINT})
      (?<act>(?:[ \t]*(?:\+\+|--|\*\*|!!)(?:[ \t]*\#[A-Za-z0-9]+)?)*)
      [ \t]*(?::(?<label>.*))?\z
    /x

    def initialize(@source : String)
      @elements = [] of Element
      @participants = [] of Participant
      @skinparams = {} of String => String
      @name = nil.as(String?)
      @title = nil.as(String?)
      @header = nil.as(String?)
      @footer = nil.as(String?)
      @caption = nil.as(String?)
      @footbox = true
      @opened = false
      @closed = false
      @box = nil.as(String?)
    end

    def parse : Diagram
      lines = @source.lines
      index = 0
      in_block_comment = false
      seen_body = false

      while index < lines.size
        raw = lines[index]
        number = index + 1
        index += 1
        text = raw.strip

        if in_block_comment
          in_block_comment = false if text.includes?("'/")
          next
        end
        if text.starts_with?("/'")
          in_block_comment = true unless text.includes?("'/")
          next
        end
        next if text.empty?
        next if text.starts_with?("'")

        if m = /\A@start(\w+)(?:\s+(.*))?\z/.match(text)
          if m[1] == "uml"
            if @opened
              unsupported(number, raw, "a second @startuml in one source",
                Unsupported::Reason::OutOfScope)
            else
              @opened = true
              @name = m[2]?.try(&.strip).presence
            end
          else
            unsupported(number, raw, "@start#{m[1]}",
              Unsupported::Reason::OutOfScope,
              "only sequence diagrams are in scope")
          end
          next
        end

        if /\A@end\w*\z/.match(text)
          @closed = true
          next
        end

        seen_body = true
        index = dispatch(text, raw, number, lines, index)
      end

      # A body with no frame at all is complete; a frame that opened and
      # never closed is not.
      complete = @opened ? @closed : seen_body

      Diagram.new(
        name: @name, title: @title, header: @header, footer: @footer,
        caption: @caption, elements: @elements, participants: @participants,
        skinparams: @skinparams, footbox: @footbox, complete: complete,
      )
    end

    # Handle one body line. Returns the index to continue reading from,
    # which the multi-line forms advance past their own terminator.
    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when text.starts_with?('!')
        unsupported(number, raw, text.split(/\s/).first,
          Unsupported::Reason::OutOfScope, "the preprocessor is out of scope")
      when m = /\A(hide|show)\s+(.+)\z/i.match(text)
        if m[2].downcase == "footbox"
          @footbox = m[1].downcase == "show"
        else
          unsupported(number, raw, "#{m[1]} #{m[2]}", Unsupported::Reason::NotImplemented)
        end
      when text =~ /\Aend\s+box\z/i
        @box = nil
      when m = /\Abox\s*(.*)\z/i.match(text)
        rest = m[1]
        label = if q = /\A"([^"]*)"/.match(rest)
                  q[1]
                else
                  rest.split(/\s+#/).first.strip.presence
                end
        @box = label
      when m = /\A(title|header|footer|caption|legend)\b(.*)\z/i.match(text)
        return heading(m[1].downcase, m[2].strip, raw, number, lines, index)
      when m = /\A(?:autonumber)\b(.*)\z/i.match(text)
        autonumber(m[1].strip, raw, number)
      when m = /\Askinparam\s+(\S+)\s*\{\z/i.match(text)
        return skinparam_block(m[1], raw, number, lines, index)
      when m = /\Askinparam\s+(\S+)\s+(.*)\z/i.match(text)
        skinparam(m[1], m[2].strip, raw, number)
      when m = /\A==+\s*(.*?)\s*==+\z/.match(text)
        @elements << Divider.new(number, raw, m[1])
      when m = /\A\.\.\.(.*?)\.\.\.\z/.match(text)
        @elements << Spacer.new(number, raw, Spacer::Kind::Delay, text: m[1].presence)
      when text == "..."
        @elements << Spacer.new(number, raw, Spacer::Kind::Delay)
      when m = /\A\|\|(\d*)\|\|\z/.match(text)
        @elements << Spacer.new(number, raw, Spacer::Kind::Gap, pixels: m[1].to_i?)
      when text == "|||"
        @elements << Spacer.new(number, raw, Spacer::Kind::Gap)
      when m = /\A(activate|deactivate|destroy|create)\s+(.+)\z/i.match(text)
        lifeline(m[1].downcase, m[2].strip, raw, number)
      when m = /\Areturn\b(.*)\z/i.match(text)
        @elements << Return.new(number, raw, m[1].strip.presence)
      when text =~ /\Aend(\s+(alt|opt|loop|par|par2|break|critical|group|ref))?\z/i
        @elements << GroupEnd.new(number, raw)
      when m = /\Aelse\b(.*)\z/i.match(text)
        @elements << GroupElse.new(number, raw, m[1].strip.presence)
      when m = /\Aand\b(.*)\z/i.match(text)
        # Not a keyword here, whatever a Mermaid habit suggests. The
        # reference implementation rejects the whole diagram; so does
        # this, by name.
        unsupported(number, raw, "and", Unsupported::Reason::OutOfScope,
          "`par` branches are separated by `else`; `and` is a syntax error")
      when m = /\A(#{GROUP_KEYWORDS.keys.join("|")})\b(.*)\z/i.match(text)
        group(m[1].downcase, m[2].strip, raw, number)
      when m = /\A(h|r)?note\b(.*)\z/i.match(text)
        return note(m[1]?, m[2].strip, raw, number, lines, index)
      when m = /\Aref\b(.*)\z/i.match(text)
        return reference(m[1].strip, raw, number, lines, index)
      when m = /\A(#{PARTICIPANT_KEYWORDS.keys.join("|")})\s+(.+)\z/i.match(text)
        participant_decl(m[1].downcase, m[2].strip, raw, number)
      when MESSAGE.match(text)
        message(text, raw, number)
      when HYPHENATED.match(text)
        unsupported(number, raw, text.split(/\s+/).first,
          Unsupported::Reason::OutOfScope,
          "an unquoted participant name may not contain a hyphen -- " \
          "quote it, and the reference implementation stops treating " \
          "the whole diagram as a sequence diagram if you do not")
      else
        unsupported(number, raw, text.split(/\s+/).first,
          Unsupported::Reason::OutOfScope,
          "not a line of the sequence grammar")
      end
      index
    end

    private def heading(key, rest, raw, number, lines, index) : Int32
      if key == "legend"
        unsupported(number, raw, "legend", Unsupported::Reason::NotImplemented)
        return skip_to_end(lines, index, /\Aend\s*legend\z/i)
      end

      if rest.empty?
        body = [] of String
        terminator = /\Aend\s*#{key}\z/i
        while index < lines.size
          line = lines[index]
          index += 1
          break if terminator.match(line.strip)
          body << line.strip
        end
        rest = body.join("\n")
      end

      case key
      when "title"   then @title = rest
      when "header"  then @header = rest
      when "footer"  then @footer = rest
      when "caption" then @caption = rest
      end
      index
    end

    private def skip_to_end(lines, index, terminator) : Int32
      while index < lines.size
        line = lines[index]
        index += 1
        break if terminator.match(line.strip)
      end
      index
    end

    private def autonumber(rest, raw, number)
      case rest.downcase
      when "stop"
        @elements << Autonumber.new(number, raw, Autonumber::Action::Stop)
      when "resume"
        @elements << Autonumber.new(number, raw, Autonumber::Action::Resume)
      else
        format = nil
        if m = /"([^"]*)"/.match(rest)
          format = m[1]
          rest = rest.sub(m[0], "")
        end
        numbers = rest.scan(/\d+/).map(&.[0].to_i)
        @elements << Autonumber.new(number, raw, Autonumber::Action::Start,
          start: numbers[0]?, increment: numbers[1]?, format: format)
      end
    end

    private def skinparam_block(prefix, raw, number, lines, index) : Int32
      while index < lines.size
        line = lines[index].strip
        index += 1
        break if line == "}"
        next if line.empty? || line.starts_with?("'")
        if m = /\A(\S+)\s+(.*)\z/.match(line)
          skinparam("#{prefix}#{m[1]}", m[2].strip, lines[index - 1], number + (index - 1))
        end
      end
      index
    end

    private def skinparam(key, value, raw, number)
      @skinparams[key] = value
      @elements << Skinparam.new(number, raw, key, value, Skinparam.layout?(key))
    end

    private def lifeline(word, rest, raw, number)
      color = nil
      if m = /\s(\#\S+)\z/.match(rest)
        color = m[1]
        rest = rest[0...m.begin(0)]
      end
      action = case word
               when "activate"   then Lifeline::Action::Activate
               when "deactivate" then Lifeline::Action::Deactivate
               when "destroy"    then Lifeline::Action::Destroy
               else                   Lifeline::Action::Create
               end
      target = unquote(rest.strip)
      touch(target, number)
      @elements << Lifeline.new(number, raw, action, target, color)
    end

    private def group(word, rest, raw, number)
      kind = GROUP_KEYWORDS[word]
      secondary = nil
      if m = /\[([^\]]*)\]\z/.match(rest)
        secondary = m[1]
        rest = rest[0...m.begin(0)].strip
      end
      @elements << GroupStart.new(number, raw, kind, rest.presence, secondary)
    end

    NOTE_HEAD = /
      \A(?<pos>over|left\s+of|right\s+of|left|right)
      (?<targets>[^:\#]*)
      (?:\s*(?<color>\#[A-Za-z0-9]+))?
      \s*(?::(?<text>.*))?\z
    /xi

    private def note(prefix, rest, raw, number, lines, index) : Int32
      shape = case prefix
              when "h" then NoteShape::Hexagon
              when "r" then NoteShape::Rectangle
              else          NoteShape::Folded
              end

      m = NOTE_HEAD.match(rest)
      unless m
        unsupported(number, raw, "note", Unsupported::Reason::NotImplemented,
          "unrecognised note placement")
        return index
      end

      position = case m["pos"].downcase.gsub(/\s+/, " ")
                 when "over"     then NotePosition::Over
                 when "left of"  then NotePosition::LeftOf
                 when "right of" then NotePosition::RightOf
                 when "left"     then NotePosition::Left
                 else                 NotePosition::Right
                 end

      targets = m["targets"].split(',').map { |t| unquote(t.strip) }.reject(&.empty?)
      targets.each { |t| touch(t, number) }

      text = m["text"]?.try(&.strip)
      if text.nil? || text.empty?
        body = [] of String
        while index < lines.size
          line = lines[index]
          index += 1
          break if /\Aend\s*[hr]?note\z/i.match(line.strip)
          body << line.strip
        end
        text = body.join("\n")
      end

      @elements << Note.new(number, raw, position, shape, targets, text, m["color"]?)
      index
    end

    private def reference(rest, raw, number, lines, index) : Int32
      unsupported(number, raw, "ref", Unsupported::Reason::NotImplemented,
        "a reference frame points at a diagram burl has no way to resolve")
      rest.includes?(':') ? index : skip_to_end(lines, index, /\Aend\s*ref\z/i)
    end

    DECL = /
      \A(?<name>"[^"]*"|#{BARE_NAME})
      (?:\s+as\s+(?<alias>"[^"]*"|#{BARE_NAME}))?
      (?<tail>.*)\z
    /x

    private def participant_decl(word, rest, raw, number)
      kind = PARTICIPANT_KEYWORDS[word]
      m = DECL.match(rest)
      unless m
        unsupported(number, raw, word, Unsupported::Reason::NotImplemented,
          "unrecognised participant declaration")
        return
      end

      first = unquote(m["name"])
      second = m["alias"]?.try { |a| unquote(a) }
      tail = m["tail"]

      # **The id is always the unquoted token.** `participant "Long
      # Name" as L` and `participant L as "Long Name"` both give a
      # participant whose id is `L`; the quoted half is only ever the
      # drawn label. That is one rule rather than two orderings, and it
      # predicts the case that surprised us: `participant "Foo" as
      # "Bar"` quotes both halves, leaves no id, and the reference
      # implementation rejects it.
      if second
        if m["alias"].starts_with?('"')
          if m["name"].starts_with?('"')
            unsupported(number, raw, word, Unsupported::Reason::OutOfScope,
              "both halves of `as` are quoted, so the declaration names " \
              "no id; the reference implementation rejects this")
            return
          end
          name, id = second, first
        else
          name, id = first, second
        end
      else
        name = id = first
      end

      order = tail.match(/\border\s+(\d+)/i).try { |o| o[1].to_i }
      stereotype = tail.match(/<<(.*)>>/).try { |s| s[1] }
      color = tail.match(/(\#[A-Za-z0-9]+)\s*\z/).try { |c| c[1] }

      participant = Participant.new(
        name: name, id: id, kind: kind, order: order,
        stereotype: stereotype, color: color, declared: true,
        box: @box, line_number: number,
      )

      if existing = @participants.index { |p| p.id == id }
        @participants[existing] = participant
      else
        @participants << participant
      end
      @elements << ParticipantDecl.new(number, raw, participant)
    end

    private def message(text, raw, number)
      m = MESSAGE.match(text).not_nil!
      arrow = Arrow.parse(m["arrow"])
      unless arrow
        unsupported(number, raw, m["arrow"], Unsupported::Reason::OutOfScope,
          "not an arrow this grammar knows")
        return
      end

      from = unquote(m["left"])
      to = unquote(m["right"])
      touch(from, number)
      touch(to, number)

      act = m["act"]? || ""
      @elements << Message.new(
        number, raw, from, to, arrow,
        m["label"]?.try(&.strip).presence,
        activates: act.includes?("++"),
        deactivates: act.includes?("--"),
        creates: act.includes?("**"),
        destroys: act.includes?("!!"),
      )
    end

    # Introduce a participant a message mentioned, if it is new.
    private def touch(id : String, number : Int32)
      return if id.empty?
      # `[` and `]` are the diagram's left and right edges -- a found or
      # lost message, not a column.
      return if id == "[" || id == "]"
      return if @participants.any? { |p| p.id == id }
      @participants << Participant.new(
        name: id, id: id, declared: false, box: @box, line_number: number,
      )
    end

    private def unquote(text : String) : String
      if text.size >= 2 && text.starts_with?('"') && text.ends_with?('"')
        text[1..-2]
      else
        text
      end
    end

    private def unsupported(number, raw, construct, reason, detail = nil)
      @elements << Unsupported.new(number, raw, construct, reason, detail)
    end
  end
end
