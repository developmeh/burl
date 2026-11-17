module PlantUML::State
  # A state diagram's node (plan 1355 S1): a state, or the diagram's start
  # or end, which `[*]` writes on the left of a transition and on its right.
  # `label` is what the state draws: its quoted name, or its name.
  enum Kind
    State
    Start
    End
  end

  # `parent` is the composite state it is declared or first named in (S3),
  # or nil at the top level.
  record Entity, alias : String, label : String, kind : Kind, line_number : Int32, parent : String? = nil

  # The start's and the end's aliases, which no state name can be: a name is
  # letters, digits and `_` here. Each composite has its own start and end
  # (S3: `state A { [*] -> B }`), so a nested one's alias names its
  # composite after the `@`.
  START  = "[*]start"
  FINISH = "[*]end"

  def self.start_of(container : String?) : String
    container ? "#{START}@#{container}" : START
  end

  def self.finish_of(container : String?) : String
    container ? "#{FINISH}@#{container}" : FINISH
  end

  # A state diagram: the elements the shared frame, preprocessor and
  # skinparam reading produced (its `Diagram`), its entities in 1.2026.8's
  # creation order, and its transitions in source order.
  #
  # The order is the jar's (`StateDiagramFactory`, read at 149874a; plan
  # 1355's note 1368): the factory reads every line three times, creating
  # the states a `state` line names on the first pass and the ones a
  # transition names on the second. So every declared state comes first,
  # then the others in the order transitions first name them, each
  # transition's left end before its right (w41, w42, w01: their dot ids).
  #
  # `fields` holds each state's description lines (S2), as `X : text` and
  # `state X : text` write them, in source order, each with its line;
  # `hide_empty` is `hide empty description`. `composites` are the states
  # written with a body, `state X { … }` (S3), whose children name them as
  # `parent`.
  class Graph
    getter diagram : Diagram
    getter entities : Array(Entity)
    getter links : Array(Description::Link)
    getter fields : Hash(String, Array({String, Int32}))
    getter? hide_empty : Bool
    getter composites : Set(String)
    # Each entity's number in 1.2026.8 (S4): one counter over entities and
    # transitions in creation order, which names a cluster's point for a
    # transition that ends on it, `zaent0002` (svg/id state_05's ids:
    # `state A.x` numbers x 1 and A 2; `[*] -> x` numbers the start 7 and
    # its transition 8).
    getter uids : Hash(String, Int32)

    def initialize(@diagram, @entities, @links, @fields = {} of String => Array({String, Int32}), @hide_empty = false,
                   @composites = Set(String).new, @uids = {} of String => Int32)
    end

    def parent(name : String) : String?
      @entities.find(&.alias.==(name)).try(&.parent)
    end
  end

  # The state subset's line reader (plan 1355 S1). It is the sequence
  # `Parser` with a different `dispatch`, as the description subset's is:
  # the frame, comments, line joining and the preprocessor are the same
  # code. A line 1.2026.8 reads as state syntax and this subset does not
  # draw is refused by name, as burl's gap.
  class Parser < PlantUML::Parser
    WS   = %q([ \t\n\x0B\f\r\x{00A0}])
    NAME = %q([\p{L}\p{N}_]+)
    # `state X`, `state "Label" as X`, `state X as "Label"` and `state
    # "Label"`, which names the state by its label (w34).
    # Any of them may end `: text`, a description line (S2; w35).
    DECLARE = /\Astate#{WS}+(?:"([^"]+)"#{WS}+as#{WS}+(#{NAME})|(#{NAME})#{WS}+as#{WS}+"([^"]+)"|"([^"]+)"|(#{NAME}))(?:#{WS}*:#{WS}*(.*))?\z/i
    # `state A.X`, `state A.Y.Z` (S4; w05, svg/id state_05): X declared in
    # a composite A that the line creates if it is new.
    DOTTED = /\Astate#{WS}+(#{NAME}(?:\.#{NAME})+)\z/i
    # Any other `state` line, named by what follows the name.
    STATE_LINE = /\Astate#{WS}/i
    # A transition: `A --> B`, `A -> B`, `A ---> B`, `B <-- A`, either end
    # `[*]`, with an optional `: label`. Arrows with a direction, a style or
    # another head are `ARROWISH`, refused by name.
    LINK = /\A(\[\*\]|#{NAME})#{WS}*([x<]?-\S*?)#{WS}*(\[\*\]|#{NAME})(?:#{WS}*:#{WS}*(.*))?\z/
    # The arrows this subset draws (S5): `-->`, `->`, `<--`, a direction
    # (`-up->`, `-l->`), a style (`-[#red,dashed]->`, `-left[dotted]->`),
    # and the circle-cross start `x->` and the arrow-and-circle end `->o`
    # (w18-w20).
    ARROW      = /\A(x)?(?:<(-+)|(-+)(up|down|left|right|u|d|l|r)?(?:\[([^\]]*)\])?(up|down|left|right|u|d|l|r)?(-*)>(o)?)\z/i
    DIRECTIONS = {"u" => "UP", "d" => "DOWN", "l" => "LEFT", "r" => "RIGHT"}
    ARROWISH   = /\A(?:\[\*\]|\[H\*?\]|#{NAME})(?:\[H\*?\])?#{WS}*([-.=<>ox][^ \t"]*[-.=<>ox])#{WS}*(?:\[\*\]|\[H\*?\]|#{NAME})/
    # `X : text`, a state's description line (S2). It creates X on the
    # first pass, as a `state` line does (`CommandAddField`; w01 writes
    # State1 as `sh0006`, ahead of the `[*]` its first transition names).
    FIELD      = /\A(#{NAME})#{WS}*:#{WS}*(.*)\z/
    HIDE_EMPTY = /\Ahide#{WS}+empty#{WS}+description\z/i
    # Monospace creole, drawn nowhere yet (S2M, burl-coordinator's ruling
    # 2026-11-17): refused in a body by name.
    MONO = /""/
    # Creole, an escape or markup in a name or a label (S2): drawn
    # nowhere yet, so refused rather than drawn as plain text.
    # Single characters pass: a `[`, `+`, `=`, `|` or `_` alone drew EQ in
    # the 13 pt label sweep (2026-11-17, l09-l28).
    MARKUP = /\\|~|"|\*\*|\/\/|__|--|==|\^\^|<(?!U\+[0-9A-Fa-f]{4,6}>)|\[\[|\]\]|\A\||\t/
    # A surrogate code point, `<U+D800>` to `<U+DFFF>`: no character to
    # draw it as here (burl-support's break pass on 3060c3c4: it crashed the
    # creole reader); refused by name wherever text is read.
    SURROGATE = /<U\+0*D[89A-F][0-9A-F]{2}>/i

    def initialize(source : String)
      super(source)
      @declared = [] of Entity
      @links = [] of Description::Link
      @fields = {} of String => Array({String, Int32})
      @hide_empty = false
      # The composites open at this line, innermost last (S3), and the one
      # each transition was written in.
      @open = [] of String
      @link_parents = [] of String?
      @composites = Set(String).new
    end

    def graph : Graph
      d = parse
      Graph.new(d, entities, @links, @fields, @hide_empty, @composites, uids)
    end

    # The first pass numbers what it declares, in order; the second numbers
    # each transition's new ends, left then right, and then the transition.
    private def uids : Hash(String, Int32)
      out = {} of String => Int32
      n = 0
      @declared.each { |e| out[e.alias] = (n += 1) }
      @links.each do |l|
        {l.from, l.to}.each { |a| out[a] = (n += 1) unless out.has_key?(a) }
        n += 1
      end
      out
    end

    # Every declared state, then every state, start and end a transition
    # names, in transition order, each in the composite its transition was
    # written in.
    private def entities : Array(Entity)
      out = @declared.dup
      @links.each_with_index do |l, i|
        {l.from, l.to}.each do |a|
          next if out.any?(&.alias.==(a))
          kind = a.starts_with?(START) ? Kind::Start : (a.starts_with?(FINISH) ? Kind::End : Kind::State)
          out << Entity.new(a, kind.state? ? a : "", kind, l.line_number, @link_parents[i])
        end
      end
      out
    end

    # The frame as the sequence parser reads it, less its "empty diagram"
    # refusal (01 D4): a state diagram has states, not participants.
    private def read_frame(lines : Array(String)) : Bool
      complete = super
      unless @declared.empty? && @links.empty?
        @elements.reject! { |e| e.is_a?(Unsupported) && e.construct == "empty diagram" && e.detail.try(&.starts_with?("a diagram with no participants")) }
      end
      if name = @open.last?
        e = @declared.find! { |x| x.alias == name }
        gap(e.line_number, "", "a composite state #{name} that is never closed")
      end
      complete
    end

    # `state X {`, in any of `DECLARE`'s forms but with no `: text`.
    OPEN = /\A(state#{WS}.*?)#{WS}*\{\z/i

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when text =~ /\A!pragma#{WS}+layout#{WS}+(\S+)/i
        gap(number, raw, "!pragma layout #{$1}, a layout engine other than dot,")
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when (o = OPEN.match(text)) && (m = DECLARE.match(o[1])) && m[7]?.nil?
        open(m, raw, number)
      when text == "}" || text =~ /\Aend#{WS}+state\z/i
        close(raw, number)
      when m = DOTTED.match(text)
        dotted(m[1].split('.'), raw, number)
      when m = DECLARE.match(text)
        declare(m, raw, number)
      when STATE_LINE.matches?(text)
        state_line(text, raw, number)
      when m = LINK.match(text)
        link(m, raw, number)
      when m = ARROWISH.match(text)
        gap(number, raw, "a transition written #{m[1]}")
      when m = FIELD.match(text)
        if (name = m[1]) && field(name, m[2], raw, number)
          @declared << Entity.new(name, name, Kind::State, number, @open.last?) unless @declared.any?(&.alias.==(name))
        end
      when HIDE_EMPTY.matches?(text)
        @hide_empty = true
      when text == "--" || text == "||"
        gap(number, raw, "concurrent regions (#{text})")
      when text =~ /\A(?:hide|show)#{WS}/i
        # Named whole: `hide empty description` (S2) and `hide stereotype`
        # (S11) are different slices.
        gap(number, raw, text.split(/#{WS}+/).join(' '))
      else
        gap(number, raw, text.split(/#{WS}+/).first)
      end
      index
    end

    private def gap(number, raw, construct)
      unsupported(number, raw, "#{construct} in a state diagram", Unsupported::Reason::NotImplemented)
    end

    # `state X {` (S3): X is declared where it is written, and the lines up
    # to its `}` are declared in it.
    private def open(m, raw, number)
      name = declare(m, raw, number) || return
      @composites << name
      @open << name
    end

    # `state A.Y.Z`: Z in Y in A. 1.2026.8 creates the leaf first, then any
    # composite on its path that is new, innermost first (svg/id state_05:
    # `state A.y.foo` numbers foo 3 and y 4, A being 2 already). A new
    # outermost name is in the composite the line is written in; one that
    # exists stays where it is (burl-support's break pass on aa0a28f3:
    # `state A {` / `state A.X` / `}` draws as `state A { state X }`).
    #
    # The existing head is found only where the line can see it: in the
    # composite the line is written in, or at the top level. Anywhere else
    # 1.2026.8 makes a second state of that name in the current composite
    # (burl-support's re-pass on 19e550e4: six probes, the rule fits eleven),
    # which one name cannot hold here: refused as in two composites.
    private def dotted(parts : Array(String), raw, number)
      head = @declared.find(&.alias.==(parts[0]))
      if head && !(head.parent.nil? || head.parent == @open.last?)
        return gap(number, raw, "a state #{parts[0]} in two composite states")
      end
      parents = parts.map_with_index { |_, i| i == 0 ? (head ? head.parent : @open.last?) : parts[i - 1] }
      parts.each_with_index do |name, i|
        e = @declared.find(&.alias.==(name)) || next
        unless e.parent == parents[i]
          return gap(number, raw, "a state #{name} in two composite states")
        end
        # A plain state the path would make a composite: 1.2026.8 fails
        # there (`Entity.checkGroup`, UnsupportedOperationException; the
        # same pass: `state A.B` then `state A.B.C`).
        if i < parts.size - 1 && !@composites.includes?(name)
          return gap(number, raw, "a plain state #{name} made a composite state by a dotted name")
        end
      end
      order = [parts.size - 1] + (0...parts.size - 1).to_a.reverse
      order.each do |i|
        name = parts[i]
        next if @declared.any?(&.alias.==(name))
        @declared << Entity.new(name, name, Kind::State, number, parents[i])
      end
      parts[0...-1].each { |c| @composites << c }
    end

    private def close(raw, number)
      @open.pop? || gap(number, raw, "a } with no composite state open")
    end

    # Declares the state `m` names and returns its name, or nil when it is
    # refused.
    private def declare(m, raw, number) : String?
      label, name = if m[1]?
                      {m[1], m[2]}
                    elsif m[3]?
                      {m[4], m[3]}
                    elsif m[5]?
                      {m[5], m[5]}
                    else
                      {m[6], m[6]}
                    end
      if SURROGATE.matches?(label)
        gap(number, raw, "a surrogate code point in a state's name")
        return nil
      end
      if MARKUP.matches?(label)
        gap(number, raw, "creole or an escape in a state's name")
        return nil
      end
      # A state declared again keeps its place and takes the latest
      # declaration's label; a bare `state X` resets it to the name
      # (burl-support's break pass on b695ec1b, 2026-11-17: four probes,
      # and `state A`, `state B`, `state "L" as A` draws L above B).
      if body = m[7]?
        return nil unless field(name, body, raw, number)
      end
      if i = @declared.index(&.alias.==(name))
        @declared[i] = @declared[i].copy_with(label: label)
      else
        @declared << Entity.new(name, label, Kind::State, number, @open.last?)
      end
      name
    end

    # A description line for `name`, or false with its refusal recorded:
    # `\n` breaks it, and any other escape, monospace creole (S2M) or an
    # empty text is refused by name. Other creole is the creole reader's
    # to refuse, where the page is drawn.
    private def field(name, text, raw, number) : Bool
      text = text.rstrip
      if text.empty?
        gap(number, raw, "an empty description line")
        return false
      end
      if SURROGATE.matches?(text)
        gap(number, raw, "a surrogate code point in a state's description")
        return false
      end
      if MONO.matches?(text)
        gap(number, raw, "monospace creole \"\"…\"\" in a state's description")
        return false
      end
      if text.gsub("\\n", "").includes?('\\')
        gap(number, raw, "an escape other than \\n in a state's description")
        return false
      end
      # `**` opened on one line and closed on the next: 1.2026.8 draws it,
      # its rule across the break is unread. Named, where the creole reader
      # would call the second line's `**` a bullet (burl-support's break pass
      # on 1b0df13e, 2026-11-17: `A : **bold\nstill**`).
      if text.split("\\n").any? { |l| l.scan("**").size.odd? }
        gap(number, raw, "bold (**) left open across a line break in a state's description")
        return false
      end
      (@fields[name] ||= [] of {String, Int32}) << {text, number}
      true
    end

    # A `state` line this subset does not draw, named by its kind: a
    # stereotype (`<<…>>`), a colour (`#`), a composite written some other
    # way (`{`, S3 draws `state X {` in `DECLARE`'s forms), a description
    # (`:`) or a name with a dot (`A.X`).
    private def state_line(text, raw, number)
      construct = case text
                  when /<<([^<>]*)>>/                 then "a stereotype <<#{$1}>> on a state"
                  when /#{WS}#/                       then "a colour or a line style on a state"
                  when /\{\s*\z/                      then "a composite state written #{text.rstrip}"
                  when /:/                            then "a state's description (state X : text)"
                  when /[\p{L}\p{N}_]\.[\p{L}\p{N}_]/ then "a state name with a dot"
                  else                                     "state #{text.split(/#{WS}+/, 2)[1]?}"
                  end
      gap(number, raw, construct)
    end

    private def link(m, raw, number)
      left, token, right, label = m[1], m[2], m[3], m[4]?
      a = ARROW.match(token) || return gap(number, raw, "a transition written #{token}")
      return gap(number, raw, "a transition written #{token}") if a[1]? && a[2]?
      forward = a[2]?.nil?
      dashes = forward ? a[3].size + a[7].size : a[2].size
      if a[4]? && a[6]?
        return gap(number, raw, "a transition written #{token}")
      end
      direction = (a[4]? || a[6]?).try { |d| DIRECTIONS[d[0].downcase.to_s] }
      tags = [] of String
      tags << "start:circlecross" if a[1]?
      tags << "end:arrowcircle" if a[8]?
      hidden = false
      if style = a[5]?
        style.split(',').map(&.strip).each do |s|
          case s.downcase
          when "dashed", "dotted", "bold" then tags << "line:#{s.downcase}"
          when "hidden"                   then hidden = true
          when /\A#[0-9a-z]+\z/i          then tags << "colour:#{s}"
          else                                 return gap(number, raw, "a transition style [#{s}]")
          end
        end
        return gap(number, raw, "a hidden transition with a label or a head style") if hidden && (label || tags.size > 0)
      end
      if label
        return gap(number, raw, "an empty transition label") if label.strip.empty?
        return gap(number, raw, "a surrogate code point in a transition's label") if SURROGATE.matches?(label)
        return gap(number, raw, "creole or an escape in a transition's label") if MARKUP.matches?(label)
      end
      # `B <-- A` is A's transition to B, laid out LEFT: length 1 whatever
      # its dashes, its ends swapped for dot (w42; `CommandLinkStateCommon`,
      # read at 149874a).
      from, to = forward ? {left, right} : {right, left}
      # `[*]` is the start or end of the composite the line is written in.
      if from == "[*]" && to == "[*]"
        return gap(number, raw, "a transition from [*] to [*]")
      end
      from = State.start_of(@open.last?) if from == "[*]"
      to = State.finish_of(@open.last?) if to == "[*]"
      return gap(number, raw, "a transition from a state to itself") if from == to
      direction = "LEFT" unless forward
      @links << Description::Link.new(from, to, label || "", number, dashes, direction, true, false, hidden, tags)
      @link_parents << @open.last?
    end
  end

  # The predicate the CLI hands a source over on (plan 1355 S1): the
  # sequence parse refused a line at its dispatch's catch-all, and that line
  # writes `[*]` or a history `[H]`, or starts `state`. 1.2026.8's class
  # factory, tried before the state factory, also reads `state X` and
  # `A --> B` (`PSystemBuilder.java:133-140`, read at 149874a), so a
  # predicate of state words alone could take a class diagram. Measured
  # 2026-11-17 against the jar's own kind over pop25013, the jar's 366
  # samples and the 45 plantuml.com examples: this one takes 89 of the 90
  # sources the jar reads as STATE and no CLASS, DESCRIPTION or SEQUENCE
  # source (the 90th is a lone `|||`).
  # `[H]` is case-sensitive and `state` is not: a class diagram's qualified
  # association `HashMap [d4] +-l-> [h] V4` was taken while the whole
  # pattern ignored case (the control, 2026-11-17: vega QualifiedAssoc001).
  MARK = /\[\*\]|\[H\*?\]|\A(?i:state)[ \t\x{00A0}]/

  def self.handoff?(d : Diagram) : Bool
    d.unsupported.any? do |u|
      u.reason.out_of_scope? && u.detail == PlantUML::Parser::NOT_SEQUENCE && MARK.matches?(u.source.strip)
    end
  end

  def self.parse(source : String) : Graph
    Parser.new(source).graph
  end
end
