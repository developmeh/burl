module PlantUML::State
  # A state diagram's node (plan 1355 S1): a state, or the diagram's start
  # or end, which `[*]` writes on the left of a transition and on its right.
  # `label` is what the state draws: its quoted name, or its name.
  enum Kind
    State
    Start
    End
  end

  record Entity, alias : String, label : String, kind : Kind, line_number : Int32

  # The start's and the end's aliases, which no state name can be: a name is
  # letters, digits and `_` here.
  START  = "[*]start"
  FINISH = "[*]end"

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
  # `hide_empty` is `hide empty description`.
  class Graph
    getter diagram : Diagram
    getter entities : Array(Entity)
    getter links : Array(Description::Link)
    getter fields : Hash(String, Array({String, Int32}))
    getter? hide_empty : Bool

    def initialize(@diagram, @entities, @links, @fields = {} of String => Array({String, Int32}), @hide_empty = false)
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
    # Any other `state` line, named by what follows the name.
    STATE_LINE = /\Astate#{WS}/i
    # A transition: `A --> B`, `A -> B`, `A ---> B`, `B <-- A`, either end
    # `[*]`, with an optional `: label`. Arrows with a direction, a style or
    # another head are `ARROWISH`, refused by name.
    LINK     = /\A(\[\*\]|#{NAME})#{WS}*(?:(-+)>|<(-+))#{WS}*(\[\*\]|#{NAME})(?:#{WS}*:#{WS}*(.*))?\z/
    ARROWISH = /\A(?:\[\*\]|\[H\*?\]|#{NAME})(?:\[H\*?\])?#{WS}*([-.=<>ox][^ \t"]*[-.=<>ox])#{WS}*(?:\[\*\]|\[H\*?\]|#{NAME})/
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
    MARKUP = /\\|~|"|\*\*|\/\/|__|--|==|\^\^|<|>|\[\[|\]\]|\A\||\t/

    def initialize(source : String)
      super(source)
      @declared = [] of Entity
      @links = [] of Description::Link
      @fields = {} of String => Array({String, Int32})
      @hide_empty = false
    end

    def graph : Graph
      d = parse
      Graph.new(d, entities, @links, @fields, @hide_empty)
    end

    # Every declared state, then every state, start and end a transition
    # names, in transition order.
    private def entities : Array(Entity)
      out = @declared.dup
      @links.each do |l|
        {l.from, l.to}.each do |a|
          next if out.any?(&.alias.==(a))
          kind = a == START ? Kind::Start : (a == FINISH ? Kind::End : Kind::State)
          out << Entity.new(a, kind.state? ? a : "", kind, l.line_number)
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
      complete
    end

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when text =~ /\A!pragma#{WS}+layout#{WS}+(\S+)/i
        gap(number, raw, "!pragma layout #{$1}, a layout engine other than dot,")
      when text.starts_with?('!')
        preprocessor(number, raw, text)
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
          @declared << Entity.new(name, name, Kind::State, number) unless @declared.any?(&.alias.==(name))
        end
      when HIDE_EMPTY.matches?(text)
        @hide_empty = true
      when text == "--" || text == "||"
        gap(number, raw, "concurrent regions (#{text})")
      when text == "}" || text =~ /\Aend#{WS}+state\z/i
        gap(number, raw, "the end of a composite state")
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

    private def declare(m, raw, number)
      label, name = if m[1]?
                      {m[1], m[2]}
                    elsif m[3]?
                      {m[4], m[3]}
                    elsif m[5]?
                      {m[5], m[5]}
                    else
                      {m[6], m[6]}
                    end
      return gap(number, raw, "creole or an escape in a state's name") if MARKUP.matches?(label)
      # A state declared again keeps its place and takes the latest
      # declaration's label; a bare `state X` resets it to the name
      # (burl-support's break pass on b695ec1b, 2026-11-17: four probes,
      # and `state A`, `state B`, `state "L" as A` draws L above B).
      if body = m[7]?
        return unless field(name, body, raw, number)
      end
      if i = @declared.index(&.alias.==(name))
        @declared[i] = @declared[i].copy_with(label: label)
      else
        @declared << Entity.new(name, label, Kind::State, number)
      end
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
    # composite (`{`), a stereotype (`<<…>>`), a colour (`#`), a
    # description (`:`) or a name with a dot (`A.X`).
    private def state_line(text, raw, number)
      construct = case text
                  when /\{\s*\z/                        then "a composite state"
                  when /<<([^<>]*)>>/                   then "a stereotype <<#{$1}>> on a state"
                  when /#{WS}#/                         then "a colour or a line style on a state"
                  when /:/                              then "a state's description (state X : text)"
                  when /\Astate#{WS}+[\p{L}\p{N}_]+\./i then "a state name with a dot"
                  else                                       "state #{text.split(/#{WS}+/, 2)[1]?}"
                  end
      gap(number, raw, construct)
    end

    private def link(m, raw, number)
      left, right, label = m[1], m[4], m[5]?
      forward = !m[2]?.nil?
      dashes = (m[2]? || m[3]).size
      if label
        return gap(number, raw, "an empty transition label") if label.strip.empty?
        return gap(number, raw, "creole or an escape in a transition's label") if MARKUP.matches?(label)
      end
      # `B <-- A` is A's transition to B, laid out LEFT: length 1 whatever
      # its dashes, its ends swapped for dot (w42; `CommandLinkStateCommon`,
      # read at 149874a).
      from, to = forward ? {left, right} : {right, left}
      from = START if from == "[*]"
      to = FINISH if to == "[*]"
      return gap(number, raw, "a transition from [*] to [*]") if from == START && to == FINISH
      return gap(number, raw, "a transition into the start [*]") if to == START
      return gap(number, raw, "a transition out of the end [*]") if from == FINISH
      return gap(number, raw, "a transition from a state to itself") if from == to
      direction = forward ? nil : "LEFT"
      @links << Description::Link.new(from, to, label || "", number, dashes, direction)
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
