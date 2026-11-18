require "./kind"
require "../style_sheet"

module PlantUML::State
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

  # The tag a note's link carries (S7): never drawn as a transition.
  NOTE_TAG = "note"

  # A note on a state, as written; made after every transition (S7).
  record NoteOn, target : String, position : String, lines : Array(String), line_number : Int32, parent : String?

  # A composite's history, `[H]`, and its deep history, `[H*]` (S6): one
  # of each per composite and one at the top level (`getHistorical`,
  # `getDeepHistory`, read at 149874a: `*historical*` + the group's name).
  HISTORY = "[H]"
  DEEP    = "[H*]"

  def self.history_of(container : String?, deep : Bool) : String
    h = deep ? DEEP : HISTORY
    container ? "#{h}@#{container}" : h
  end

  # The kind a transition's end makes, by its alias.
  def self.kind_of(a : String) : Kind
    case a
    when .starts_with?(START)   then Kind::Start
    when .starts_with?(FINISH)  then Kind::End
    when .starts_with?(DEEP)    then Kind::DeepHistory
    when .starts_with?(HISTORY) then Kind::History
    else                             Kind::State
    end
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
    # Each note's lines (S7), by its alias.
    getter notes : Hash(String, Array(String))
    # A note on a transition (S7, `note on link`), by its transition.
    getter link_notes : Hash(Description::Link, Array(String))
    # Each composite's concurrent regions in order (S8), and its separator,
    # `-` (stacked) or `|` (side by side).
    getter regions : Hash(String, Array(String))
    getter separators : Hash(String, Char)
    # Every `<style>` block of the diagram, read as one sheet (S12a).
    getter style : StyleSheet::Sheet

    def initialize(@diagram, @entities, @links, @fields = {} of String => Array({String, Int32}), @hide_empty = false,
                   @composites = Set(String).new, @uids = {} of String => Int32,
                   @notes = {} of String => Array(String), @link_notes = {} of Description::Link => Array(String),
                   @regions = {} of String => Array(String), @separators = {} of String => Char,
                   @styles = {} of String => Style, @seed = nil.as(Int64?), @style = StyleSheet::Sheet.new, @stereotypes = {} of String => String)
    end

    # Each state's stereotype, plain (S11) or composite (S12b), which is not
    # drawn but may name a `skinparam state` colour or a `<style>` selector.
    getter stereotypes : Hash(String, String)

    # Each state's inline colours and border style (S10), and the block's
    # seed, which names its gradients.
    getter styles : Hash(String, Style)
    getter seed : Int64?
    # S13: the last `mainframe` line's text and line, the groups written
    # `frame X { … }`, and each `json X { … }` entity's data.
    property mainframe : {String, Int32}? = nil
    property frames = Set(String).new
    property json = {} of String => JsonValue

    # The link that ties a note to its state, by the note's alias.
    def note_link?(l : Description::Link) : Bool
      l.tags.includes?(NOTE_TAG)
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
    # A stereotype may follow the name (S6): group 8.
    DECLARE = /\Astate#{WS}+(?:"([^"]+)"#{WS}+as#{WS}+(#{NAME})|(#{NAME})#{WS}+as#{WS}+"([^"]+)"|"([^"]+)"|(#{NAME}))(?:#{WS}*<<([^<>]+)>>)?(?:#{WS}*(?<colours>#{COLOURS.source}))?(?:#{WS}*##(?:\[(?<ldash>dotted|dashed|bold)\])?(?<lline>[A-Za-z0-9_]+)?)?(?:#{WS}*:#{WS}*(?<field>.*))?\z/i
    # The stereotypes S6 draws, as `Stereogroup.getLeafType` reads them
    # (lower-cased), and `<<sdlreceive>>`, which `GeneralImageBuilder`
    # compares as written.
    PSEUDO = {"choice" => Kind::Choice, "fork" => Kind::ForkJoin, "join" => Kind::ForkJoin, "start" => Kind::Start,
              "end" => Kind::End, "history" => Kind::History, "history*" => Kind::DeepHistory,
              "entrypoint" => Kind::EntryPoint, "exitpoint" => Kind::ExitPoint, "inputpin" => Kind::InputPin,
              "outputpin" => Kind::OutputPin, "expansioninput" => Kind::ExpansionInput, "expansionoutput" => Kind::ExpansionOutput}
    # `state A.X`, `state A.Y.Z` (S4; w05, svg/id state_05): X declared in
    # a composite A that the line creates if it is new.
    DOTTED = /\Astate#{WS}+(#{NAME}(?:\.#{NAME})+)\z/i
    # Any other `state` line, named by what follows the name.
    STATE_LINE = /\Astate#{WS}/i
    # A transition: `A --> B`, `A -> B`, `A ---> B`, `B <-- A`, either end
    # `[*]`, with an optional `: label`. Arrows with a direction, a style or
    # another head are `ARROWISH`, refused by name.
    # Either end may be a history (S6): `[H]`, `[H*]`, `X[H]`, `X[H*]`.
    LINK = /\A(\[\*\]|\[H\*?\]|#{NAME}(?:\[H\*?\])?)#{WS}*([x<]?-\S*?)#{WS}*(\[\*\]|\[H\*?\]|#{NAME}(?:\[H\*?\])?)(?:#{WS}*:#{WS}*(.*))?\z/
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
    # Creole, an escape or markup in a name or a label (S2): drawn
    # nowhere yet, so refused rather than drawn as plain text.
    # Single characters pass: a `[`, `+`, `=`, `|` or `_` alone drew EQ in
    # the 13 pt label sweep (2026-11-17, l09-l28).
    MARKUP     = /\\|~|"|\*\*|\/\/|__|--|==|\^\^|<(?!U\+[0-9A-Fa-f]{4,6}>|[ =0-9])|\[\[|\]\]|\A\||\t/
    LONE_QUOTE = /(?<!")"(?!")/
    # A surrogate code point, `<U+D800>` to `<U+DFFF>`: no character to
    # draw it as here (burl-support's break pass on 3060c3c4: it crashed the
    # creole reader); refused by name wherever text is read.
    SURROGATE = /<U\+0*D[89A-F][0-9A-F]{2}>/i

    # One line of a note or a transition label with each closed `""…""`
    # run replaced by its text, so `MARKUP` judges what is inside a run
    # and not the run's quotes. The creole reader draws the run
    # (`Render::Creole::MONOSPACED`); a `"` left over is still refused.
    private def without_mono(line : String) : String
      line.gsub(Render::Creole::MONOSPACED, "\\1")
    end

    # S13: see `Graph#mainframe`, `#frames` and `#json`.
    @mainframe : {String, Int32}? = nil
    @frames = Set(String).new
    @json = {} of String => JsonValue

    def initialize(source : String, raw : String = source)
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
      @notes = {} of String => Array(String)
      @notes_on = [] of NoteOn
      @link_notes = {} of Int32 => Array(String)
      @regions = {} of String => Array(String)
      @separators = {} of String => Char
      @conc = 0
      @styles = {} of String => Style
      @stereotypes = {} of String => String
      @raw = raw
      @seed_lines = [] of String
      @style = StyleSheet::Sheet.new
    end

    def graph : Graph
      d = parse
      expand_node_labels
      ids = uids
      ents = entities
      links = @links.dup
      # Notes on states are the third pass's (`ParserPass.THREE`, read at
      # 149874a; w22: a note written before a transition is numbered after
      # it). Each takes its name's number (`GMN` and the counter), its own,
      # and its link's.
      n = ids.values.max? || 0
      @notes_on.each do |o|
        name = "GMN#{n += 1}"
        ids[name] = (n += 1)
        n += 1
        ents << Entity.new(name, "", Kind::Note, o.line_number, o.parent)
        @notes[name] = o.lines
        # Left and right are a length-1 link, top and bottom length 2;
        # left and top run from the note (`CommandFactoryNoteOnEntity`).
        dashes = o.position.in?("left", "right") ? 1 : 2
        from, to = o.position.in?("left", "top") ? {name, o.target} : {o.target, name}
        links << Description::Link.new(from, to, "", o.line_number, dashes, nil, true, false, false, [NOTE_TAG])
      end
      on_links = @link_notes.to_h { |i, body| {@links[i], body} }
      g = Graph.new(d, ents, links, @fields, @hide_empty, @composites, ids, @notes, on_links, @regions, @separators, @styles, State.seed(@seed_lines, @raw), @style, @stereotypes)
      g.mainframe = @mainframe
      g.frames = @frames
      g.json = @json
      g
    end

    # The first pass numbers what it declares, in order; the second numbers
    # each transition's new ends, left then right, and then the transition.
    private def uids : Hash(String, Int32)
      out = {} of String => Int32
      n = 0
      @declared.each { |e| out[e.alias] = (n += 1) }
      @links.each_index do |i|
        ends_in_order(i).each { |a| out[a] = (n += 1) unless out.has_key?(a) }
        n += 1
      end
      out
    end

    # `note left of X : text`, `note right of X` … `end note`, `note "text"
    # as N` and `note as N` … `end note` (S7; w21-w23, scxml state5). A
    # block takes the lines up to `end note`, each trimmed. Anything else a
    # note line writes is refused by name.
    NOTE_ON    = /\Anote#{WS}+(left|right|top|bottom)#{WS}+of#{WS}+(#{NAME})(?:#{WS}*:#{WS}*(.*))?\z/i
    NOTE_FLOAT = /\Anote#{WS}+"([^"]+)"#{WS}+as#{WS}+(#{NAME})\z/i
    NOTE_AS    = /\Anote#{WS}+as#{WS}+(#{NAME})\z/i
    NOTE_END   = /\Aend#{WS}?note\z/i

    private def note(text, raw, number, lines, index) : Int32
      if (r = @open.last?) && region?(r)
        gap(number, raw, "a note in a concurrent region")
        return index
      end
      on = NOTE_ON.match(text)
      float = on ? nil : NOTE_FLOAT.match(text)
      block_as = on || float ? nil : NOTE_AS.match(text)
      unless on || float || block_as
        return note_on_link(text, raw, number, lines, index) if NOTE_LINK.matches?(text)
        gap(number, raw, "a note written #{text.split(/#{WS}+/)[0, 3].join(' ')}")
        return index
      end
      body = if on && on[3]?
               on[3].split("\\n")
             elsif float
               float[1].split("\\n")
             else
               closer = (index...lines.size).find { |i| NOTE_END.matches?(lines[i].strip) }
               unless closer
                 gap(number, raw, "a multi-line note with no end note")
                 return index
               end
               got = note_block(lines, index, closer)
               index = closer + 1
               got
             end
      if refusal = note_refusal(body)
        gap(number, raw, refusal)
        return index
      end
      if on
        @notes_on << NoteOn.new(on[2], on[1].downcase, body, number, @open.last?)
      elsif alias_ = (float.try(&.[2]) || block_as.try(&.[1]))
        if @declared.any?(&.alias.==(alias_))
          gap(number, raw, "a note #{alias_} named as a state is")
          return index
        end
        @declared << Entity.new(alias_, "", Kind::Note, number, @open.last?)
        @notes[alias_] = body
      end
      index
    end

    # `note on link : text` and `note on link` … `end note` (S7; w24): a
    # note on the last transition written so far (`getLastLink`, the second
    # pass). A position, a transition with a label, or a second note on one
    # transition is refused by name, unmeasured.
    NOTE_LINK = /\Anote#{WS}+(?:(left|right|top|bottom)#{WS}+)?on#{WS}+link(?:#{WS}*:#{WS}*(.*))?\z/i

    private def note_on_link(text, raw, number, lines, index) : Int32
      m = NOTE_LINK.match!(text)
      body = if one = m[2]?
               one.split("\\n")
             else
               closer = (index...lines.size).find { |i| NOTE_END.matches?(lines[i].strip) }
               unless closer
                 gap(number, raw, "a multi-line note with no end note")
                 return index
               end
               got = note_block(lines, index, closer)
               index = closer + 1
               got
             end
      refusal = if m[1]?
                  "a note #{m[1].downcase} on a transition"
                elsif (last = @links.size - 1) < 0
                  "a note on link with no transition before it"
                elsif !@links[last].label.empty?
                  "a note on a transition with a label"
                elsif @link_notes.has_key?(last)
                  "a second note on one transition"
                else
                  note_refusal(body)
                end
      if refusal
        gap(number, raw, refusal)
      else
        @link_notes[@links.size - 1] = body
      end
      index
    end

    # A block note's lines, its shared indent removed and each line's tail
    # kept (`BlocLines.removeEmptyColumns`, read at 149874a; w24's trailing
    # space is measured: its outline 198, not 194).
    private def note_block(lines, index, closer) : Array(String)
      shared_indent_removed(lines[index...closer].to_a).split("\n")
    end

    # What a note's lines are refused as, or nil: an empty line, creole or
    # an escape, unmeasured in a note.
    private def note_refusal(body : Array(String)) : String?
      return "an empty note" if body.empty?
      return "an empty line in a note" if body.any?(&.strip.empty?)
      return "a surrogate code point in a note" if body.any? { |t| SURROGATE.matches?(t) }
      return "a tab in a note" if body.any?(&.rstrip.includes?('\t'))
      "creole or an escape in a note" if body.any? { |t| MARKUP.matches?(without_mono(t)) }
    end

    # Every declared state, then every state, start and end a transition
    # names, in transition order, each in the composite its transition was
    # written in.
    private def entities : Array(Entity)
      out = @declared.dup
      @links.each_with_index do |l, i|
        ends_in_order(i).each do |a|
          next if out.any?(&.alias.==(a))
          if text = @label_texts[a]?
            out << Entity.new(a, text, Kind::TransitionLabel, l.line_number, @link_parents[i])
            next
          end
          kind = State.kind_of(a)
          # A history is in the composite it names, wherever the line is.
          parent = kind.history? || kind.deep_history? ? a.partition('@')[2].presence : @link_parents[i]
          out << Entity.new(a, kind.state? ? a : "", kind, l.line_number, parent)
        end
      end
      out
    end

    # The frame as the sequence parser reads it, less its "empty diagram"
    # refusal (01 D4): a state diagram has states, not participants.
    private def read_frame(lines : Array(String)) : Bool
      @seed_lines = lines
      complete = super
      check_skinparams
      unless @declared.empty? && @links.empty?
        @elements.reject! { |e| e.is_a?(Unsupported) && e.construct == "empty diagram" && e.detail.try(&.starts_with?("a diagram with no participants")) }
      end
      @open.pop if (r = @open.last?) && region?(r)
      if name = @open.last?
        e = @declared.find! { |x| x.alias == name }
        gap(e.line_number, "", "#{@frames.includes?(name) ? "a frame" : "a composite state"} #{name} that is never closed")
      end
      # A warning is drawn as a banner above the diagram (`Banner`), which
      # only the sequence renderer draws; 1.2026.10 draws it on a state
      # page too. Refused, named by its first line, as a description page's
      # is (plan 1354 M5b; burl-support's break pass: `!x = 1` above
      # `[*] --> A` drew no banner).
      warned = @preproc_warnings + @elements.compact_map(&.warning)
      if first = warned.first?
        gap(1, "", "a warning banner (#{first[0].inspect}), which the shard draws on sequence pages only,")
      end
      complete
    end

    # `state X {`, in any of `DECLARE`'s forms but with no `: text`.
    OPEN = /\A(state#{WS}.*?)#{WS}*\{\z/i

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when why = Pragma.graph_refusal(text)
        # A pragma the jar's layout reads (`Pragma.graph_refusal`).
        gap(number, raw, why)
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when m = MAINFRAME.match(text)
        # The last one is drawn (`setMainFrame`).
        @mainframe = {m[1], number}
      when FRAME_LINE.matches?(text)
        frame(text, raw, number)
      when JSON_LINE.matches?(text)
        return json(text, raw, number, lines, index)
      when (o = OPEN.match(text)) && (m = DECLARE.match(o[1])) && m["field"]?.nil?
        open(m, raw, number)
      when text == "}" || text =~ /\Aend#{WS}+state\z/i
        close(raw, number)
      when m = DOTTED.match(text)
        dotted(m[1].split('.'), raw, number)
      when m = DECLARE.match(text)
        declare(m, raw, number)
      when text =~ /\Anote(?:#{WS}|\z)/i
        return note(text, raw, number, lines, index)
      when STATE_LINE.matches?(text)
        state_line(text, raw, number)
      when m = LINK.match(text)
        link(m, raw, number)
      when m = ARROWISH.match(text)
        gap(number, raw, "a transition written #{m[1]}")
      when m = FIELD.match(text)
        if (e = @declared.find(&.alias.==(m[1]))) && !e.kind.state?
          gap(number, raw, "a description line on a #{e.kind.sdl? ? "<<sdlreceive>> state" : "pseudo-state"}")
        elsif (name = m[1]) && field(name, m[2], raw, number)
          @declared << Entity.new(name, name, Kind::State, number, @open.last?) unless @declared.any?(&.alias.==(name))
        end
      when i = setting(text, raw, number, lines, index)
        return i # S11: a skinparam or a `scale`
      when HIDE_EMPTY.matches?(text)
        @hide_empty = true
      when text =~ /\A(?:-{2,}|\|{2,})\z/
        region(text[0], raw, number)
      when text =~ /\A(?:hide|show)#{WS}/i
        # `hide stereotype` moves nothing: a state's stereotype is never
        # drawn (S12b; group2783's hide_stereotype and reported_case draw
        # alike, and so do p1 and p3). Any other is named whole.
        gap(number, raw, text.split(/#{WS}+/).join(' ')) unless text =~ /\Ahide#{WS}+stereotype\z/i
      when text =~ /\A<style>/i
        return style_block(text, raw, number, lines, index)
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
      # A composite stereotyped `<<choice>>` is an ordinary composite: the
      # stereotype makes no pseudo-state of a group and is not drawn
      # (nonreg group2783 composite_with_usymbol, measured). Any other
      # stereotype is not drawn either, and may name a `<style>` (S12b;
      # w38, group2783's three styled sources); a pseudo-state's or a
      # port's on a composite is unmeasured.
      s = m[7]?
      if s && s != "choice" && (PSEUDO.has_key?(s.downcase) || s.downcase.in?("sdlreceive", "junction"))
        return gap(number, raw, "a stereotype <<#{s}>> on a composite state")
      end
      name = declare(m, raw, number, composite: true) || return
      s ? (@stereotypes[name] = s) : @stereotypes.delete(name)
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
      # A `}` in a region closes the region and its composite (`endGroup`).
      @open.pop if (r = @open.last?) && region?(r)
      @open.pop? || gap(number, raw, "a } with no composite state open")
    end

    # Declares the state `m` names and returns its name, or nil when it is
    # refused.
    private def declare(m, raw, number, composite = false) : String?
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
      # `\n` breaks a state's name into lines (S11; w06's long1).
      if MARKUP.matches?(label.gsub("\\n", "\n"))
        gap(number, raw, "creole or an escape in a state's name")
        return nil
      end
      if label.includes?("\\n") && label.split("\\n").any?(&.strip.empty?)
        gap(number, raw, "an empty line in a state's name")
        return nil
      end
      # A state declared again keeps its place and takes the latest
      # declaration's label; a bare `state X` resets it to the name
      # (burl-support's break pass on b695ec1b, 2026-11-17: four probes,
      # and `state A`, `state B`, `state "L" as A` draws L above B).
      kind = Kind::State
      if (s = m[7]?) && !composite
        kind = PSEUDO[s.downcase]? || (s == "sdlreceive" ? Kind::Sdl : nil) || Kind::State
        # Any other stereotype is not drawn; a `skinparam state` colour may
        # name it (S11; w27's `<<Warning>>`). `<<junction>>` is a circle
        # on 1.2026.9 and later: unmeasured, refused (S6).
        (gap(number, raw, "a stereotype <<#{s}>> on a state"); return nil) if kind.state? && s.downcase.in?("junction", "sdlreceive")
      end
      if !composite && kind.state?
        (s = m[7]?) ? (@stereotypes[name] = s) : @stereotypes.delete(name)
      end
      if kind.port?
        # `upPosition` with no composite, and a region's frame: unmeasured.
        c = @open.last?
        (gap(number, raw, "a <<#{m[7]}>> outside a composite state"); return nil) unless c
        (gap(number, raw, "a <<#{m[7]}>> in a concurrent region"); return nil) if region?(c)
      end
      if m["field"]? && !kind.state?
        gap(number, raw, "a description line on a #{kind.sdl? ? "<<sdlreceive>> state" : "pseudo-state"}")
        return nil
      end
      if body = m["field"]?
        return nil unless field(name, body, raw, number)
      end
      return nil unless styled(name, kind, m, raw, number, composite)
      if i = @declared.index(&.alias.==(name))
        # A state declared again with a stereotype, or a pseudo-state
        # declared again: which declaration 1.2026.8 keeps is unmeasured.
        unless kind.state? && @declared[i].kind.state?
          gap(number, raw, "a state #{name} declared again with or without a stereotype")
          return nil
        end
        @declared[i] = @declared[i].copy_with(label: label)
      else
        @declared << Entity.new(name, label, kind, number, @open.last?)
      end
      name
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
          when "node"                     then tags << NODE_TAG
          when /\A#[0-9a-z]+\z/i          then tags << "colour:#{s}"
          else                                 return gap(number, raw, "a transition style [#{s}]")
          end
        end
        return gap(number, raw, "a hidden transition with a label or a head style") if hidden && (label || tags.size > 0)
      end
      if label && (refusal = label_refusal(label))
        return gap(number, raw, refusal)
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
      from = history(from, raw, number) || return
      to = history(to, raw, number) || return
      direction = "LEFT" unless forward
      @links << Description::Link.new(from, to, label || "", number, dashes, direction, true, false, hidden, tags)
      @link_parents << @open.last?
    end

    # What a transition's label is refused as, or nil. A `<` or `>` at
    # either end of a line after the first: 1.2026.8 draws a `< ` there as a
    # triangle (burl-support's break pass on eb2653e2: `<1 two\n< three`),
    # unmeasured beyond that one. A lone `"` is drawn as written (S9; scxml
    # state3's `: "!"`, 14.105 wide with its quotes). A closed `""…""` run is
    # monospace (S2M), unwrapped before the check (`without_mono`).
    private def label_refusal(label : String) : String?
      return "an empty transition label" if label.strip.empty?
      return "a surrogate code point in a transition's label" if SURROGATE.matches?(label)
      return "creole or an escape in a transition's label" if MARKUP.matches?(label.split("\\n").join("\n") { |l| without_mono(l) }.gsub(LONE_QUOTE, ""))
      ends = label.split("\\n")[1..].map(&.strip).reject(&.empty?).flat_map { |t| [t[0], t[-1]] }
      "a < or > at either end of a transition label's second or later line" if ends.any? { |c| c == '<' || c == '>' }
    end

    # A transition's end written as a history (S6): `[H]` and `[H*]` are the
    # history of the composite the line is written in, or the top level's;
    # `X[H]` and `X[H*]` are X's (`getHistorical`, read at 149874a). X must
    # be a composite by then: 1.2026.8 makes a group of X there, which a
    # plain state cannot become (`Entity.checkGroup`), and a later `{` is
    # unmeasured. `X[H]` is read only at the top level: inside a composite
    # 1.2026.8 looks X up in that composite and, inside X itself, makes a
    # second X in it (`quarkInContext`; probe t19 2026-11-17, measured: four
    # more shapes). Anything else comes back as written.
    private def history(a : String, raw, number) : String?
      m = a.match(/\A(.*)\[H(\*?)\]\z/) || return a
      return State.history_of(@open.last?, m[2] == "*") if m[1].empty?
      unless @open.empty?
        gap(number, raw, "a history #{a} written inside a composite state")
        return nil
      end
      unless @composites.includes?(m[1])
        gap(number, raw, "a history #{a} of a state that is not a composite state")
        return nil
      end
      State.history_of(m[1], m[2] == "*")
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

  # `raw`: the block as written, which names its gradients (S10; the CLI
  # hands the parser its first and last lines bare).
  def self.parse(source : String, raw : String = source) : Graph
    Parser.new(source, raw).graph
  end
end
