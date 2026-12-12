module PlantUML::Activity
  # The activity subset's line reader (formal-spec 15). It is the sequence
  # `Parser` with a different `dispatch`, as the description and state
  # subsets' are: the frame, comments, line joining and the preprocessor
  # are the same code. A line 1.2026.10 reads as activity syntax and this
  # subset does not draw is refused by name, as burl's gap (S9).
  class Parser < PlantUML::Parser
    WS           = %q([ \t\x{00A0}])
    LABEL        = %q{\(([^()]*)\)}
    STEREO       = %q{(?:<<([^<>]*)>>)?}
    IF           = /\Aif#{WS}*#{LABEL}#{WS}*(?:(?:is|equals)#{WS}*#{LABEL}#{WS}*)?then(?:#{WS}*#{LABEL})?#{WS}*#{STEREO}#{WS}*\z/i
    ELSEIF       = /\A(?:#{LABEL}#{WS}*)?else#{WS}*if#{WS}*#{LABEL}#{WS}*(?:(?:is|equals)#{WS}*#{LABEL}#{WS}*)?then(?:#{WS}*#{LABEL})?#{WS}*#{STEREO}#{WS}*\z/i
    ELSE         = /\Aelse(?:#{WS}*#{LABEL})?#{WS}*\z/i
    ENDIF        = /\Aend#{WS}*if\z/i
    LINK         = /\Alink#{WS}+(#[0-9A-Za-z]+)\z/i
    LIST         = /\A[-*]#{WS}+(.+)\z/
    PRAGMA       = /\A!pragma#{WS}+(\S+)/i
    WHILE        = /\Awhile#{WS}*#{LABEL}#{WS}*(?:is#{WS}*#{LABEL}#{WS}*)?#{STEREO}#{WS}*\z/i
    ENDWHILE     = /\Aend#{WS}*while(?:#{WS}*#{LABEL})?#{WS}*\z/i
    REPEAT_WHILE = /\Arepeat#{WS}*while#{WS}*#{LABEL}#{WS}*(?:is#{WS}*#{LABEL}#{WS}*)?(?:not#{WS}*#{LABEL}#{WS}*)?\z/i
    REPEAT       = /\Arepeat(?:#{WS}*:(.*?);)?#{WS}*#{STEREO}#{WS}*\z/i
    BACKWARD     = /\Abackward#{WS}*:(.*);\z/i
    ARROW_LABEL  = /\A->#{WS}*([^;]*);?\z/
    SWITCH       = /\Aswitch#{WS}*#{LABEL}#{WS}*#{STEREO}#{WS}*\z/i
    CASE         = /\Acase#{WS}*#{LABEL}#{WS}*\z/i
    ENDSWITCH    = /\Aend#{WS}*switch\z/i
    # `#c:` before an instruction (S14; `ColorParser.COLOR_REGEXP`, then
    # its `:`), and the rest of the line.
    PREFIX = /\A(#\w+[-\\|\/]?\w+):(.*)\z/
    # An action's stereogroup after its `;` (S16).
    GROUP_END  = /\A(.*;)#{WS}*<<([^<>]+)>>#{WS}*\z/m
    STYLES     = %w(input output procedure load save continuous task)
    FORK       = /\Afork;?\z/i
    FORK_AGAIN = /\Afork#{WS}*again;?\z/i
    END_FORK   = /\A(?:end#{WS}*fork|fork#{WS}*end|end#{WS}*(merge))#{WS}*(\{.+\})?;?\z/i
    # The two skinparams S17 reads, one value each.
    SKINPARAM = /\Askinparam#{WS}+(conditionStyle|ConditionEndStyle)#{WS}+(\S+)#{WS}*\z/i
    # `partition [#c] N [#c] [<<s>>] [{]` (S18; `CommandPartition3`): the
    # name quoted or the least that leaves the rest, a colour on either side.
    PCOLOUR   = %q{#\w+(?:[-\\|/]\w+)?}
    PARTITION = /\A(partition)#{WS}+(?:(#{PCOLOUR})#{WS}+)?("[^"]+"|.*?)(?:#{WS}+(#{PCOLOUR}))?#{WS}*(<<[^<>]+>>)?#{WS}*(\{?)\z/i
    CLOSE     = /\A\}\z/
    # A note, on one line or over several to `end note` (S19).
    NOTE      = /\A(floating#{WS}+)?note#{WS}*(left|right)?#{WS}*:#{WS}*(.*)\z/i
    NOTE_LONG = /\A(floating#{WS}+)?note#{WS}*(left|right)?#{WS}*\z/i
    NOTE_END  = /\Aend#{WS}*note\z/i
    # `detach` or `kill`, the same instruction (S22; `CommandKill3`).
    KILL = /\A(kill|detach);?\z/i
    # The first word of a line this subset refuses, named (S9).
    KEYWORDS = %w(while endwhile repeat backward break switch case endswitch fork split end merge partition
      group package rectangle card note floating goto label skinparam title legend header footer caption)

    @root = [] of Node
    # The bodies open at this line, innermost last, and the block each
    # belongs to (an `if`, a `while` or a `repeat`), so a closer can check
    # it closes its own kind.
    @stack = [] of Array(Node)
    @open = [] of Node
    @link : String? = nil
    @arrow_label : String? = nil
    @line_warnings = [] of Array(String)
    @cond_style : Symbol = :hexagon
    @cond_line = 0
    @end_style : Symbol = :diamond

    def graph : Graph
      @stack = [@root]
      d = parse
      @open.each { |o| gap(o.line_number, "", unclosed(o)) }
      styles
      Graph.new(@root, d, (d.warnings + @line_warnings).uniq)
    end

    # The two condition skinparams (S17) reach every repeat and if, the
    # last one written winning wherever it stands. A condition style other
    # than the default also changes an if's, a while's and a switch's,
    # which are not measured: refused by name.
    private def styles : Nil
      nodes = [] of Node
      walk(@root) { |n| nodes << n }
      if @cond_style != :hexagon && nodes.any? { |x| x.is_a?(If) || x.is_a?(While) || x.is_a?(Switch) }
        gap(@cond_line, "", "skinparam conditionStyle with an if, a while or a switch")
      end
      nodes.each do |n|
        n.style = @cond_style if n.is_a?(Repeat)
        n.hline = @end_style == :hline if n.is_a?(If)
      end
    end

    private def walk(body : Array(Node), &block : Node ->) : Nil
      body.each do |n|
        block.call(n)
        case n
        when If
          n.branches.each { |b| walk(b.body, &block) }
          walk(n.else_body, &block)
        when While     then walk(n.body, &block)
        when Repeat    then walk(n.body, &block)
        when Switch    then n.cases.each { |(_, b)| walk(b, &block) }
        when Fork      then n.branches.each { |b| walk(b, &block) }
        when Partition then walk(n.body, &block)
        end
      end
    end

    # `skinparam conditionStyle V` / `ConditionEndStyle V` (S17): an unknown
    # value is the default, and `foo1` is `InsideDiamond` by the jar's own
    # name (`ConditionStyle.fromString`).
    private def skinparam(m, number) : Nil
      v = m[2].downcase
      if m[1].downcase == "conditionstyle"
        @cond_line = number
        @cond_style = case v
                      when "insidediamond", "foo1", "inside_diamond" then :inside_diamond
                      when "diamond", "empty_diamond"                then :empty_diamond
                      else                                                :hexagon
                      end
      else
        @end_style = v == "hline" ? :hline : :diamond
      end
    end

    # The frame as the sequence parser reads it, less its "empty diagram"
    # refusal (01 D4) when anything was read: an activity diagram has
    # instructions, not participants. This is how the state subset does it.
    private def read_frame(lines : Array(String)) : Bool
      complete = super
      unless @root.empty?
        @elements.reject! { |e| e.is_a?(Unsupported) && e.construct == "empty diagram" && e.detail.try(&.starts_with?("a diagram with no participants")) }
      end
      complete
    end

    private def body : Array(Node)
      @stack.last
    end

    private def add(n : Node) : Nil
      if (s = @open.last?.as?(Switch)) && s.cases.empty?
        # Read nowhere and drawn nowhere: refused rather than dropped.
        return (gap(n.line_number, "", "an instruction before a switch's first case"); nil)
      end
      n.link, @link = @link, nil
      n.arrow_label, @arrow_label = @arrow_label, nil
      body << n
    end

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when m = PRAGMA.match(text)
        # A pragma may change the layout (`useVerticalIf` builds
        # `FtileIfLongVertical`); none is measured here, so each is S9's.
        gap(number, raw, "!pragma #{m[1]}")
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when m = PREFIX.match(text)
        return prefixed(m, raw, number, lines, index)
      when text.starts_with?(':')
        return action(text, raw, number, lines, index)
      when m = LIST.match(text)
        add Action.new(number, [m[1]])
      when text =~ /\Astart\z/i then add Start.new(number)
      when text =~ /\Astop\z/i  then add Stop.new(number)
      when text =~ /\Aend\z/i   then add End.new(number)
      when m = LINK.match(text)
        @link = m[1]
      when m = ARROW_LABEL.match(text)
        @arrow_label = m[1].strip
      when m = SKINPARAM.match(text)
        skinparam(m, number)
      when m = NOTE.match(text)
        note(m, m[3].split("\\n"), number, raw)
      when m = NOTE_LONG.match(text)
        return long_note(m, raw, number, lines, index)
      when m = KILL.match(text)
        kill(m[1].downcase, number, raw)
      when block(text, raw, number)
      else
        refuse_by_name(text, raw, number)
      end
      index
    end

    # The block instructions -- fork, switch, the loops and if -- each with
    # its opener, its middles and its closer. False when the line is none
    # of them.
    private def block(text, raw, number) : Bool
      case
      when m = PARTITION.match(text)    then open_partition(m, number)
      when CLOSE.matches?(text)         then close_partition(number, raw)
      when m = END_FORK.match(text)     then end_fork(m, number, raw)
      when FORK_AGAIN.matches?(text)    then fork_again(number, raw)
      when FORK.matches?(text)          then open_fork(number)
      when m = SWITCH.match(text)       then open_switch(m, number, raw)
      when m = CASE.match(text)         then case_branch(m, number, raw)
      when ENDSWITCH.matches?(text)     then endswitch(number, raw)
      when m = REPEAT_WHILE.match(text) then repeat_while(m, number, raw)
      when m = REPEAT.match(text)       then open_repeat(m, number, raw)
      when m = WHILE.match(text)        then open_while(m, number, raw)
      when m = ENDWHILE.match(text)     then endwhile(m, number, raw)
      when m = BACKWARD.match(text)     then backward(m, number, raw)
      when m = IF.match(text)           then open_if(m, number, raw)
      when m = ELSEIF.match(text)       then elseif(m, number, raw)
      when m = ELSE.match(text)         then else_branch(m, number, raw)
      when ENDIF.matches?(text)         then endif(number, raw)
      else                                   return false
      end
      true
    end

    # A line this subset does not read, refused by its first word or its
    # shape (S9).
    private def refuse_by_name(text, raw, number) : Nil
      word = text.split(/#{WS}+/).first
      if text.starts_with?('|')
        gap(number, raw, "a swimlane")
      elsif text.starts_with?('-') || text.starts_with?('(')
        gap(number, raw, "an arrow or a connector")
      elsif text.starts_with?('#')
        gap(number, raw, "a color before an instruction")
      elsif word.downcase == "floating"
        gap(number, raw, "note")
      else
        gap(number, raw, word)
      end
    end

    # `#c:` before an instruction (S14): the colour is ignored, as 1.2026.10
    # ignores it, and the line adds the warning its command adds. The rest
    # of the line is read as it would be with no prefix.
    private def prefixed(m, raw, number, lines, index) : Int32
      c, rest = m[1], m[2]
      if r = REPEAT.match(rest)
        rep = r[1]? ? "repeat :#{r[1]};" : "repeat"
        @line_warnings << ["This syntax is deprecated and the color is ignored: write '#{rep} <<#{c}>>' instead of '#{c}:#{rep}'"]
        return dispatch(rest, raw, number, lines, index)
      end
      if {IF, ELSEIF, WHILE, SWITCH}.any?(&.matches?(rest))
        @line_warnings << ["This syntax is deprecated, you must add <<#{c}>> at the end of the line"]
        return dispatch(rest, raw, number, lines, index)
      end
      @line_warnings << if rest.ends_with?(';')
        label = rest[0...-1]
        ["This syntax is deprecated and the color is ignored: write ':#{label}; <<#{c}>>' instead of '#{c}:#{label};'"]
      else
        ["This syntax is deprecated, you must add <<#{c}>> at the end of the line, after the ';'"]
      end
      action(":" + rest, raw, number, lines, index)
    end

    # `:text;`, on one line or several: the lines up to the one ending
    # `;` (G2). An action ending in another SDL mark is S9's.
    private def action(text, raw, number, lines, index) : Int32
      body_text = text[1..]
      j = index
      group = nil
      until body_text.ends_with?(';')
        if g = GROUP_END.match(body_text)
          body_text, group = g[1], g[2]
          break
        end
        # Only a one-line action can end in an SDL mark: a longer one runs to
        # its `;` whatever its lines end in (`CommandActivityLong3`).
        if j == index && (body_text.rstrip.ends_with?('|') || body_text.rstrip.ends_with?('<') || body_text.rstrip.ends_with?('>') ||
           body_text.rstrip.ends_with?('/') || body_text.rstrip.ends_with?(']') || body_text.rstrip.ends_with?('}'))
          gap(number, raw, "an action ending in an SDL mark")
          return j
        end
        if j >= lines.size
          gap(number, raw, "an action with no closing ;")
          return j
        end
        body_text += "\n" + lines[j].strip
        j += 1
      end
      t = body_text[0...-1]
      if t.includes?("{{")
        gap(number, raw, "a diagram embedded in an action")
      elsif t =~ /<(?:math|latex)>/i
        gap(number, raw, "a formula")
      else
        a = Action.new(number, t.split('\n').flat_map(&.split("\\n")))
        add a if group.nil? || stereogroup(a, group, number, raw)
      end
      j
    end

    # `<<#c>>`, a property list of FontColor and BackGroundColor, or a box
    # style (S16); any other stereogroup on an action is refused by name.
    private def stereogroup(a : Action, group : String, number, raw) : Bool
      g = group.strip
      style = g.delete('-').downcase
      if g =~ /\A#[0-9A-Za-z]+\z/
        a.fill = g
      elsif STYLES.includes?(style)
        a.style = style
      elsif props = properties(g)
        props.each { |(k, v)| k == "fontcolor" ? (a.font = v) : (a.fill = v) }
        # The inline style's own LineColor (measured: `#000`).
        a.line = "#000"
      else
        gap(number, raw, "a stereotype on an action")
        return false
      end
      true
    end

    # `key:value;` pairs, each key FontColor or BackGroundColor; nil for
    # anything else.
    private def properties(g : String) : Array({String, String})?
      return nil unless g.includes?(':') && g.includes?(';')
      pairs = g.split(';').map(&.strip).reject(&.empty?).map(&.split(':', 2).map(&.strip))
      return nil unless pairs.all? { |kv| kv.size == 2 && !kv[1].empty? && {"fontcolor", "backgroundcolor"}.includes?(kv[0].downcase) }
      pairs.map { |kv| {kv[0].downcase, kv[1]} }
    end

    private def open_if(m, number, raw) : Nil
      i = If.new(number)
      i.branches << Branch.new(m[1], m[2]? || m[3]?, nil, number)
      fill(i.branches.last, m[4]?, number, raw)
      add i
      @open << i
      @stack << i.branches.last.body
    end

    private def elseif(m, number, raw) : Nil
      i = @open.last?.as?(If)
      return (gap(number, raw, "an elseif with no if"); nil) unless i
      return (gap(number, raw, "an elseif after an else"); nil) if i.has_else?
      @stack.pop
      i.branches << Branch.new(m[2], m[3]? || m[4]?, m[1]?, number)
      fill(i.branches.last, m[5]?, number, raw)
      @stack << i.branches.last.body
    end

    private def else_branch(m, number, raw) : Nil
      i = @open.last?.as?(If)
      return (gap(number, raw, "an else with no if"); nil) unless i
      return (gap(number, raw, "a second else"); nil) if i.has_else?
      @stack.pop
      i.has_else = true
      i.else_label = m[1]?
      @stack << i.else_body
    end

    private def endif(number, raw) : Nil
      return (gap(number, raw, "an endif with no if"); nil) unless @open.last?.is_a?(If)
      @open.pop
      @stack.pop
    end

    # `switch (c) <<#c>>` (S13): its cases come with each `case`, so the
    # switch holds no body of its own until the first.
    # What a block left open at the end of the source lacks.
    private def unclosed(o : Node) : String
      case o
      when If        then "an if with no endif"
      when While     then "a while with no endwhile"
      when Switch    then "a switch with no endswitch"
      when Fork      then "a fork with no end fork"
      when Partition then "a partition with no }"
      else                "a repeat with no repeat while"
      end
    end

    # `partition` (S18): without `{` it still opens, and warns as the jar
    # does, naming each part as written.
    private def open_partition(m, number) : Nil
      name = m[3]
      if m[6].empty?
        parts = [m[1], m[2]?, name, m[4]?, m[5]?].compact
        @line_warnings << ["Missing '{': write '#{parts.join(' ')} {' and close it with '}'"]
      end
      title = name.size >= 2 && name.starts_with?('"') && name.ends_with?('"') ? name[1...-1] : name
      p = Partition.new(number, title, m[2]? || m[4]?)
      add p
      @open << p
      @stack << p.body
    end

    private def close_partition(number, raw) : Nil
      return (gap(number, raw, "a } with no partition"); nil) unless @open.last?.is_a?(Partition)
      @open.pop
      @stack.pop
    end

    # `note` … `end note` (S19): its lines up to the closer.
    private def long_note(m, raw, number, lines, index) : Int32
      j = index
      body = [] of String
      while j < lines.size && !NOTE_END.matches?(lines[j].strip)
        body << lines[j].strip
        j += 1
      end
      return (gap(number, raw, "a note with no end note"); j) if j >= lines.size
      note(m, body, number, raw)
      j + 1
    end

    # The jar's `addNote` (S19): to a repeat's backward action when it has
    # one, else to the last instruction of the innermost body; only an
    # action takes one here. In a partition's empty body it is the
    # partition's, beside its whole body (S21). Block creole S20 does not
    # draw is refused by name.
    private def note(m, text : Array(String), number, raw) : Nil
      return (gap(number, raw, "block creole in a note"); nil) if Render::BlockCreole.refused(text)
      r = @open.last?
      n = Note.new(text, m[2]?.try(&.downcase) == "right", !m[1]?.nil?)
      if r.is_a?(Partition) && r.body.empty?
        return (gap(number, raw, "a second note on a partition"); nil) if r.note
        return (r.note = n; nil)
      end
      target = r.is_a?(Repeat) && r.backward ? r.backward : body.last?
      return (gap(number, raw, "a note with nothing before it"); nil) unless target
      return (gap(number, raw, "a note on #{target.class.name.split("::").last.downcase}"); nil) unless target.is_a?(Action)
      return (gap(number, raw, "a second note on an action"); nil) if target.note
      return (gap(number, raw, "a note in a while with a backward"); nil) if r.is_a?(While) && r.backward
      target.note = n
    end

    # `detach` or `kill` (S22; `InstructionList.kill`): the last instruction
    # of the innermost open body ends its flow. Only an action is ended
    # here. After a block the jar ends flows inside it, which is not
    # measured, and with nothing before it, or after a start, a stop or an
    # end, the jar gives an error ("kill cannot be used here").
    private def kill(word : String, number, raw) : Nil
      target = body.last?
      if target.is_a?(Action)
        target.killed = true
      elsif target
        gap(number, raw, "a #{word} after #{KILL_AFTER[target.class]? || "a block"}")
      else
        gap(number, raw, "a #{word} with nothing before it")
      end
    end

    # What a refused `detach` or `kill` names before it.
    KILL_AFTER = {Start => "a start", Stop => "a stop", End => "an end", If => "an if", While => "a while",
                  Repeat => "a repeat", Switch => "a switch", Fork => "a fork", Partition => "a partition"}

    # `fork` (S15): its first branch opens with it.
    private def open_fork(number) : Nil
      f = Fork.new(number)
      add f
      @open << f
      @stack << f.branches.last
    end

    private def fork_again(number, raw) : Nil
      f = @open.last?.as?(Fork)
      return (gap(number, raw, "a fork again with no fork"); nil) unless f
      return (gap(number, raw, "an arrow label at the end of a fork branch"); nil) if @arrow_label
      @stack.pop
      f.branches << [] of Node
      @stack << f.branches.last
    end

    private def end_fork(m, number, raw) : Nil
      f = @open.last?.as?(Fork)
      return (gap(number, raw, "an end fork with no fork"); nil) unless f
      return (gap(number, raw, "an arrow label at the end of a fork branch"); nil) if @arrow_label
      f.merge = !m[1]?.nil?
      f.label = m[2]?
      @open.pop
      @stack.pop
    end

    private def open_switch(m, number, raw) : Nil
      s = Switch.new(number, m[1])
      s.fill = colour(m[2]?, "a switch", number, raw)
      add s
      @open << s
      @stack << [] of Node
    end

    private def case_branch(m, number, raw) : Nil
      s = @open.last?.as?(Switch)
      return (gap(number, raw, "a case with no switch"); nil) unless s
      @stack.pop
      s.cases << {m[1], [] of Node}
      @stack << s.cases.last[1]
    end

    private def endswitch(number, raw) : Nil
      s = @open.last?.as?(Switch)
      return (gap(number, raw, "an endswitch with no switch"); nil) unless s
      return (gap(number, raw, "a switch with no case"); nil) if s.cases.empty?
      @open.pop
      @stack.pop
    end

    # `while (c) is (in) <<#c>>` (S11).
    private def open_while(m, number, raw) : Nil
      w = While.new(number, m[1], m[2]?)
      w.fill = colour(m[3]?, "a while", number, raw)
      add w
      @open << w
      @stack << w.body
    end

    private def endwhile(m, number, raw) : Nil
      w = @open.last?.as?(While)
      return (gap(number, raw, "an endwhile with no while"); nil) unless w
      w.out_label = m[1]?
      @open.pop
      @stack.pop
    end

    # `repeat`, or `repeat :R; <<#c>>`, whose action starts the loop (S12).
    private def open_repeat(m, number, raw) : Nil
      r = Repeat.new(number)
      if t = m[1]?
        r.start = Action.new(number, t.split("\\n"))
      end
      r.fill = colour(m[2]?, "a repeat", number, raw)
      add r
      @open << r
      @stack << r.body
    end

    private def repeat_while(m, number, raw) : Nil
      r = @open.last?.as?(Repeat)
      return (gap(number, raw, "a repeat while with no repeat"); nil) unless r
      r.cond, r.yes, r.no = m[1], m[2]?, m[3]?
      @open.pop
      @stack.pop
    end

    # `backward:text;`: the action on a loop's way back (S11, S12).
    private def backward(m, number, raw) : Nil
      case l = @open.last?
      when While  then l.backward = Action.new(number, m[1].split("\\n"))
      when Repeat then l.backward = Action.new(number, m[1].split("\\n"))
      else             gap(number, raw, "a backward outside a loop")
      end
    end

    # A `<<#colour>>` stereotype's colour; any other stereotype is S9's.
    private def colour(stereo : String?, what : String, number, raw) : String?
      return nil unless s = stereo
      return s if s =~ /\A#[0-9A-Za-z]+\z/
      gap(number, raw, "a stereotype on #{what}")
      nil
    end

    # A `<<#colour>>` stereotype fills the branch's hexagon (jar `*_stereo`);
    # any other stereotype is S9's.
    private def fill(b : Branch, stereo : String?, number, raw) : Nil
      return unless s = stereo
      if s =~ /\A#[0-9A-Za-z]+\z/
        b.fill = s
      else
        gap(number, raw, "a stereotype on an if")
      end
    end

    private def gap(number, raw, construct)
      unsupported(number, raw, "#{construct} in an activity diagram", Unsupported::Reason::NotImplemented)
    end
  end

  # A line of the new syntax, for the hand-off (G1): the forms G2 reads,
  # and the other activity keywords S9 names.
  MARK = /\A(?::|#[0-9A-Za-z]+[ \t]*:|start\z|stop\z|if[ \t]*\(|while[ \t]*\(|repeat\b|fork\z|split\z|switch[ \t]*\(|partition\b|\|[^|]+\||[-*][ \t]+\S)/i

  # G1: the first line the sequence parse refused was refused at its
  # catch-all and is activity syntax, and no participant or message comes
  # before it. The first, not any: a class body's `- private` member reads
  # as a list-form action, and a class diagram's first refusal is its
  # `class` or `hide` line (the control, 2026-12-05: class-diagram-27,
  # HideShow004_Test).
  def self.handoff?(d : Diagram) : Bool
    first = d.unsupported.first?
    return false unless first && first.reason.out_of_scope? && first.detail == PlantUML::Parser::NOT_SEQUENCE && MARK.matches?(first.source.strip)
    d.elements.none? { |e| (e.is_a?(Message) || e.is_a?(ParticipantDecl)) && e.line_number < first.line_number }
  end

  def self.parse(source : String) : Graph
    Parser.new(source).graph
  end
end
