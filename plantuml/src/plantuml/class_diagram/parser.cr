module PlantUML::ClassDiagram
  WS = %q([ \t\n\x0B\f\r\x{00A0}])
  # A class's name: letters, digits, `_` and `$` (`CommandLinkClass.getClassIdentifier`,
  # a00eddaf), or any text in double quotes. A dotted name makes packages (plan 2216 C6)
  # and is refused here; so is a hyphen, which the jar reads by a rule not yet read.
  NAME = %q((?:[\p{L}\p{N}_$]+|"[^"]+"))

  # One line of a class's body, or of an `A : member` line, as written.
  record Member, text : String, line_number : Int32 do
    # A member with `(` or `)` in it is a method (`BodierLikeClassOrObject.isMethod`,
    # a00eddaf; formal-spec 14 S2).
    def method? : Bool
      text.includes?('(') || text.includes?(')')
    end
  end

  # A class: its name, the text drawn for it (its label when it has one), and its members.
  class Entity
    getter name : String
    property label : String
    getter line_number : Int32
    getter members = [] of Member
    # The `together { }` block it was declared in, or nil (formal-spec 14 T4).
    property together : Int32? = nil

    def initialize(@name, @label, @line_number)
    end

    def fields : Array(Member)
      members.reject(&.method?)
    end

    def methods : Array(Member)
      members.select(&.method?)
    end
  end

  # A link between two classes (formal-spec 14 G4). `decor1` is the decoration on
  # `from`'s end, `decor2` on `to`'s, each "" for none. `length` is the arrow's dashes,
  # dots and `=`s, both bodies counted; `direction` is UP, DOWN, LEFT, RIGHT or nil. The
  # paint (14 S6): `colour` of the path, `width`, `dash`, `hidden`, and the label's
  # `text_colour`. `glyph` is the label's `<` (:first) or `>` (:second), or nil.
  record Link, from : String, to : String, decor1 : String, decor2 : String, length : Int32,
    direction : String?, label : String?, line_number : Int32, colour : String, width : Float64,
    dash : Array(Float64)?, hidden : Bool, text_colour : String, glyph : Symbol? = nil

  # A class diagram: the elements the shared frame, preprocessor and skinparam reading
  # produced (its `Diagram`), its classes in the order they were created (formal-spec 14
  # T2), and its links in source order.
  class Graph
    getter diagram : Diagram
    getter entities : Array(Entity)
    getter links : Array(Link)
    # Whether every line is class syntax: drawn, or refused as a class command this subset
    # does not draw yet. A line that is no class syntax at all (`...`, `component X`)
    # fails 1.2026.10's class factory, which then leaves the source to the next one
    # (formal-spec 14 G1).
    getter? class_syntax : Bool

    def initialize(@diagram, @entities, @links, @class_syntax = true)
    end
  end

  # The colour every class line and outline is drawn in, and a label's ink.
  LINE = "#181818"
  INK  = "#000000"

  # The class diagram subset's line reader (formal-spec 14 G1-G4). It is the sequence
  # `Parser` with a different `dispatch`, as the description subset's is: the frame,
  # comments, line joining and the preprocessor are the same code. Every other line is
  # refused by name, as burl's gap: 1.2026.10 reads it as class syntax and burl does not
  # draw it yet.
  class Parser < PlantUML::Parser
    # `class X`, `class "Label" as X`, `class X as "Label"`, `class "Label"`, with an
    # optional `{` opening a body.
    DECLARE = /\Aclass#{ClassDiagram::WS}+(?:"([^"]+)"#{ClassDiagram::WS}+as#{ClassDiagram::WS}+([\p{L}\p{N}_$]+)|([\p{L}\p{N}_$]+)#{ClassDiagram::WS}+as#{ClassDiagram::WS}+"([^"]+)"|("[^"]+"|[\p{L}\p{N}_$]+))#{ClassDiagram::WS}*(\{)?#{ClassDiagram::WS}*\z/i
    # A declaration this subset does not draw: another keyword, a visibility mark, a
    # stereotype, generics, a colour or a dotted name, named by its first word.
    OTHER_DECLARE = /\A(?:[-#+~])?(abstract#{ClassDiagram::WS}+class|static#{ClassDiagram::WS}+class|abstract|class|interface|enum|annotation|entity|record|struct|protocol|exception|metaclass|stereotype|dataclass|circle|diamond|object|map|json)\b/i
    # `A : text`: a member added to A.
    MEMBER = /\A(#{ClassDiagram::NAME})#{ClassDiagram::WS}*:#{ClassDiagram::WS}*(.*)\z/
    # The decorations of this slice (formal-spec 14 G4, S5), longest first; any other
    # `LinkDecor` lexeme is matched so it can be refused by name.
    DECOR1  = "(<\\|\\||<\\|:|<\\||\\}o|\\|o|\\}\\||\\|\\||<<|<_|0\\)|[<^*ox}#+0@)])"
    DECOR2  = "(\\|\\|>|:\\|>|\\|>|o\\{|o\\||\\|\\{|\\|\\||>>|_>|\\(0|\\\\\\\\|//|[>^*ox{#+0@(])"
    STYLE   = "(?:\\[([^\\]]*)\\])?"
    DIRWORD = %q((left|right|up|down|le?|ri?|up?|do?)?)
    LINK    = /\A(#{ClassDiagram::NAME})#{ClassDiagram::WS}*#{DECOR1}?([-=.]+)#{STYLE}#{DIRWORD}#{STYLE}([-=.]*)#{DECOR2}?#{ClassDiagram::WS}*(#{ClassDiagram::NAME})#{ClassDiagram::WS}*(#\S+)?#{ClassDiagram::WS}*(?::#{ClassDiagram::WS}*(.*))?\z/i
    # The same line with a quoted cardinality, a role, a qualifier or a couple at an
    # end: named by that (plan 2216 C5, C9), not as a link written some other way.
    LINK_EXTRA = /\A(?:#{ClassDiagram::NAME}|\([^)]*\))#{ClassDiagram::WS}*(?:\[[^\]]*\]#{ClassDiagram::WS}*)?(?:"[^"]*"|\/\S+)?#{ClassDiagram::WS}*[<^*ox}#+|]*[-=.]+.*?[-=.][>^*ox{#+|]*#{ClassDiagram::WS}*(?:"[^"]*"#{ClassDiagram::WS}*)?(?:\[[^\]]*\]#{ClassDiagram::WS}*)?(?:#{ClassDiagram::NAME}|\([^)]*\))/
    # Commands the class factory reads that this subset does not draw yet (plan 2216's later
    # slices): refused by name, and still class syntax (formal-spec 14 G1).
    CLASS_COMMAND = /\A(?:hide|show|remove|restore|package|namespace|note|left#{ClassDiagram::WS}+to#{ClassDiagram::WS}+right#{ClassDiagram::WS}+direction|top#{ClassDiagram::WS}+to#{ClassDiagram::WS}+bottom#{ClassDiagram::WS}+direction|allowmixing|set#{ClassDiagram::WS}+separator|scale|header|footer|caption|newpage|sprite|<style>|object|map|json|skinparam|hide#{ClassDiagram::WS}+empty|circle|diamond|<>|\(\))(?=#{ClassDiagram::WS}|\z|[{:])/i
    # A package written as another shape with a body (`CommandPackageWithUSymbol`): class
    # syntax, refused by name until packages draw (plan 2216 C6).
    PACKAGE_SHAPE   = /\A(?:package|namespace|rectangle|node|folder|frame|cloud|database|card|component)#{ClassDiagram::WS}.*\{\z/i
    TOGETHER        = /\Atogether#{ClassDiagram::WS}*\{\z/i
    TITLE_OR_LEGEND = /\A(?:title|legend)(?=[ \t\x{00A0}:]|\z)/i

    def initialize(source : String)
      super(source)
      @entities = [] of Entity
      @links = [] of Link
      @class_syntax = true
      @packages = 0
      @together = nil.as(Int32?)
      @togethers = 0
    end

    def graph : Graph
      Graph.new(parse, @entities, @links, @class_syntax)
    end

    # The frame as the sequence parser reads it, less its "empty diagram" refusal: a
    # class diagram has classes, not participants, and a page with none is drawn empty
    # (formal-spec 14 T3).
    private def read_frame(lines : Array(String)) : Bool
      complete = super
      @elements.reject! { |e| e.is_a?(Unsupported) && e.construct == "empty diagram" && e.detail.try(&.starts_with?("a diagram with no participants")) }
      warned = @preproc_warnings + @elements.compact_map(&.warning)
      if first = warned.first?
        gap(1, "", "a warning banner (#{first[0].inspect}), which the shard draws on sequence pages only,")
      end
      complete
    end

    private def dispatch(text, raw, number, lines, index) : Int32
      case
      when vt_only?(text, raw, number)
      when why = Pragma.graph_refusal(text)
        gap(number, raw, why)
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when TOGETHER.matches?(text)
        # One block at the top level is measured (c2-w56); nesting and a second are not.
        if @together || @togethers > 0
          gap(number, raw, @together ? "a together block in a together block" : "a second together block")
        else
          @together = @togethers
          @togethers += 1
        end
      when text == "}" && @together
        @together = nil
      when PACKAGE_SHAPE.matches?(text)
        @packages += 1
        gap(number, raw, "a package")
      when text == "}" && @packages > 0
        @packages -= 1
      when m = DECLARE.match(text)
        return declare(m, raw, number, lines, index)
      when m = OTHER_DECLARE.match(text)
        gap(number, raw, text.starts_with?(/[-#+~]/) ? "a visibility mark on a class" : m[1].downcase.gsub(/#{ClassDiagram::WS}+/, " "))
      when m = LINK.match(text)
        link(m, raw, number)
      when LINK_EXTRA.matches?(text)
        gap(number, raw, "a cardinality, a role, a qualifier or an association class on a link")
      when TITLE_OR_LEGEND.matches?(text) && (after = frame_line(text, raw, number, lines, index))
        return after
      when m = MEMBER.match(text)
        member(m, raw, number)
      when text =~ /\A<style>/i
        # The block is read by the shared reader, which takes its lines up to `</style>`
        # (`style`); it is class syntax, refused by name until plan 2216 C8c.
        gap(number, raw, "<style>")
        if i = style(text, raw, number, lines, index)
          return i
        end
      when SKINPARAM_OPEN.matches?(text), SKINPARAM_LINE.matches?(text)
        gap(number, raw, "skinparam")
        if i = skinparam_area(text, raw, number, lines, index)
          return i
        end
      when CLASS_COMMAND.matches?(text)
        gap(number, raw, text.split(/#{ClassDiagram::WS}+/).first.downcase)
      else
        @class_syntax = false
        gap(number, raw, text.split(/#{ClassDiagram::WS}+/).first)
      end
      index
    end

    private def gap(number, raw, construct)
      unsupported(number, raw, "#{construct} in a class diagram", Unsupported::Reason::NotImplemented)
      nil
    end

    private def unquote(s : String) : String
      s.starts_with?('"') && s.ends_with?('"') ? s[1...-1] : s
    end

    # The class named `name`, created when it is new (formal-spec 14 T2).
    private def entity(name : String, number : Int32) : Entity?
      if e = @entities.find(&.name.==(name))
        return e
      end
      return nil if name.empty?
      e = Entity.new(name, name, number)
      @entities << e
      e
    end

    private def declare(m, raw, number, lines, index) : Int32
      name, label = if m[2]?
                      {m[2], m[1]}
                    elsif m[3]?
                      {m[3], m[4]}
                    else
                      bare = m[5]
                      {unquote(bare), unquote(bare)}
                    end
      e = entity(name, number) || return index
      e.label = label
      e.together = @together if @together
      return index unless m[6]?
      body(e, raw, number, lines, index)
    end

    # A body's lines up to its `}`: each a member, as written less its blanks. The forms
    # of plan 2216 C3 are refused by name: a visibility mark, a separator, `{static}`,
    # `{abstract}`, `{field}` and `{method}`.
    private def body(e : Entity, raw, number, lines, index) : Int32
      i = index
      while i < lines.size
        line = lines[i].strip
        at = source_line(i)
        i += 1
        return i if line == "}"
        if END_DIRECTIVE.matches?(line)
          gap(number, raw, "a class body that is never closed")
          return i - 1
        end
        next if line.empty?
        if line.size > 2 && "-#+~".includes?(line[0]) && line[1] != line[0]
          gap(at, lines[i - 1], "a member's visibility mark")
        elsif line =~ /\A(?:--|==|\.\.|__)/
          gap(at, lines[i - 1], "a separator in a class's body")
        elsif line =~ /\{(?:static|classifier|abstract|field|method)\}/i
          gap(at, lines[i - 1], "a member modifier #{$~[0]}")
        else
          e.members << Member.new(line, at)
        end
      end
      gap(number, raw, "a class body that is never closed")
      i
    end

    private def member(m, raw, number) : Nil
      name, text = unquote(m[1]), m[2]
      return gap(number, raw, "a member line of a dotted name") if name.includes?('.')
      text = text.rstrip
      if text.size > 2 && "-#+~".includes?(text[0]) && text[1] != text[0]
        return gap(number, raw, "a member's visibility mark")
      end
      return gap(number, raw, "a member modifier") if text =~ /\{(?:static|classifier|abstract|field|method)\}/i
      e = entity(name, number) || return
      e.members << Member.new(text, number)
    end

    LINK_DECORS  = {"<|", "^", "*", "o", "x", "}", "<", "#", "+"}
    LINK_DECORS2 = {"|>", "^", "*", "o", "x", "{", ">", "#", "+"}

    private def link(m, raw, number) : Nil
      from, d1, body1, style1, dir, style2, body2, d2, to, colour, label = unquote(m[1]), m[2]?, m[3], m[4]?, m[5]?, m[6]?, m[7], m[8]?, unquote(m[9]), m[10]?, m[11]?
      d1 ||= ""
      d2 ||= ""
      return gap(number, raw, "a link decoration #{d1}") unless d1.empty? || LINK_DECORS.includes?(d1)
      return gap(number, raw, "a link decoration #{d2}") unless d2.empty? || LINK_DECORS2.includes?(d2)
      return gap(number, raw, "a crow's foot { at a link's far end") if d2 == "{"
      return gap(number, raw, "a link from #{from} to itself") if from == to
      body = body1 + body2
      dirword = dir.presence.try do |w|
        case w.downcase[0]
        when 'u' then "UP"
        when 'd' then "DOWN"
        when 'l' then "LEFT"
        else          "RIGHT"
        end
      end
      paint = {ClassDiagram::LINE, 1.0, body.includes?('.') ? [7.0, 7.0] : nil.as(Array(Float64)?), false, ClassDiagram::INK}
      [style1, style2].compact.each { |s| paint = bracket(s, paint, raw, number) || return }
      if c = colour
        paint = inline(c, paint, raw, number) || return
      end
      glyph = nil
      text = label.try(&.strip).presence
      if t = text
        if t.starts_with?("<") && !t.starts_with?("<<")
          glyph, text = :first, t[1..].lstrip
        elsif t.ends_with?(">") && !t.ends_with?(">>")
          glyph, text = :second, t[..-2].rstrip
        end
      end
      {from, to}.each do |n|
        return gap(number, raw, "a dotted name #{n}") if n.includes?('.')
      end
      entity(from, number)
      entity(to, number)
      @links << Link.new(from, to, d1, d2, body.size, dirword, text, number, paint[0], paint[1], paint[2], paint[3], paint[4], glyph)
    end

    alias Paint = {String, Float64, Array(Float64)?, Bool, String}

    # A bracketed style (formal-spec 14 S6): `bold` 2 wide, `dashed` 7,7, `dotted` 1,3,
    # `thickness=N` N wide, `#c` coloured, `plain` nothing, `hidden` undrawn. The other
    # keywords of `CommandLinkElement.KEY1` are refused by name. Any other word, `red` or
    # `#red;#blue`, is no class syntax: the class factory's `LINE_STYLE` does not take it,
    # and 1.2026.10 reads such a source as some other kind or not at all (formal-spec 14
    # G1; pop25013's 0443, 0539, c0312 are DESCRIPTION, and 0369, 0537, c0239 errors).
    private def bracket(s : String, paint : Paint, raw, number) : Paint?
      colour, width, dash, hidden, text = paint
      s.split(',').map(&.strip).each do |w|
        case w.downcase
        when "bold"   then width = 2.0
        when "dashed" then dash = [7.0, 7.0]
        when "dotted" then dash = [1.0, 3.0]
        when "plain"
        when "hidden" then hidden = true
        when /\Athickness=(\d+)\z/
          width = $~[1].to_f
        when /\A#\w+\z/
          colour = Render::Colour.parse(w, "a link's colour", number) rescue return gap(number, raw, "a link colour #{w}")
        when "norank", "single", "node", "nonode"
          gap(number, raw, "a link style [#{w}]")
          return nil
        else
          @class_syntax = false
          gap(number, raw, "a link style [#{w}]")
          return nil
        end
      end
      {colour, width, dash, hidden, text}
    end

    # An inline colour after the far end (formal-spec 14 S6): a colour, or `;`-separated
    # `line:c`, `line.bold`, `line.dashed`, `line.dotted` and `text:c`.
    private def inline(c : String, paint : Paint, raw, number) : Paint?
      colour, width, dash, hidden, text = paint
      c.lchop('#').split(';').each do |part|
        p = part.strip
        case p.downcase
        when "line.bold"   then width = 2.0
        when "line.dashed" then dash = [7.0, 7.0]
        when "line.dotted" then dash = [1.0, 3.0]
        when /\Aline:(.+)\z/
          colour = Render::Colour.parse(p[5..], "a link's colour", number) rescue return gap(number, raw, "a link colour #{p}")
        when /\Atext:(.+)\z/
          text = Render::Colour.parse(p[5..], "a link's label colour", number) rescue return gap(number, raw, "a link colour #{p}")
        else
          colour = Render::Colour.parse(p, "a link's colour", number) rescue return gap(number, raw, "a link colour #{p}")
        end
      end
      {colour, width, dash, hidden, text}
    end
  end

  # The predicate the CLI hands a source over on (formal-spec 14 G1). 1.2026.10 tries
  # the class factory right after the sequence one, so this is tried before the
  # description and state hand-overs. A source is handed over when the sequence parse
  # refused, as no line the jar reads as sequence syntax (`OutOfScope`), a line that is
  # class syntax: a `class` declaration, a member line or a class link. A source whose
  # only refusal is that it has no participant is handed over too: the jar reads a page
  # of a title alone, or of a line the sequence parser took for a title, as a class
  # diagram (pop25013's `title Only`, `Title -> Bob : hi`).
  def self.handoff?(d : Diagram) : Bool
    us = d.unsupported
    return false if us.empty?
    # Paul's permanent refusals (CONFORMANCE.md, *Refused permanently*, 2026-10-12):
    # quirk 2, a sequence diagram that one class line would turn into a class diagram,
    # stays a refused sequence diagram, and so does quirk 4, `autonumber -1`. A source
    # is a class diagram here only when no message or participant comes before its
    # first class line.
    return false if us.any? { |u| u.detail.try(&.includes?("a signed start is not an autonumber line")) }
    classy = us.select { |u| u.reason.out_of_scope? && class_line?(u.source.strip) }
    unless classy.empty?
      first = classy.min_of(&.line_number)
      return false if d.elements.any? { |e| (e.is_a?(Message) || e.is_a?(ParticipantDecl)) && e.line_number < first }
    end
    # A C4 or state source has lines that are no class syntax (`rectangle "A" <<system>> as
    # a`, `[*]`), which the CLI's class parse finds (`Graph#class_syntax?`): that, not this,
    # leaves it to its own subset (14 G1).
    return true unless classy.empty?
    # An empty block is no diagram at all to the jar (its welcome page): only a page with
    # a title or a legend is an empty class diagram.
    us.size == 1 && us[0].construct == "empty diagram" && us[0].detail.try(&.starts_with?("a diagram with no participants")) == true &&
      (!d.title.nil? || !d.legend.nil?)
  end

  private def self.class_line?(s : String) : Bool
    Parser::DECLARE.matches?(s) || Parser::OTHER_DECLARE.matches?(s) || Parser::LINK.matches?(s) || Parser::MEMBER.matches?(s) ||
      Parser::PACKAGE_SHAPE.matches?(s)
  end

  def self.parse(source : String) : Graph
    Parser.new(source).graph
  end
end
