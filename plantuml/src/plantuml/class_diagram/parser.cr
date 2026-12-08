module PlantUML::ClassDiagram
  WS = %q([ \t\n\x0B\f\r\x{00A0}])
  # A class's name: letters, digits, `_` and `$`, its words joined by `.`, `::`, `\\` or
  # `\` (`CommandLinkClass.getClassIdentifier` and `getSeparator`, a00eddaf), or any text
  # in double quotes. The separator `set separator` names cuts it into packages (formal-
  # spec 14 G8). A hyphen is refused: the jar reads it by a rule not yet read.
  QUALIFIED = %q([\p{L}\p{N}_$]+(?:(?:\.|::|\\\\|\\)[\p{L}\p{N}_$]+)*)
  NAME      = "(?:#{QUALIFIED}|\"[^\"]+\")"

  # One member of a class, from a body line or an `A : member` line (formal-spec 14 G5):
  # its text with the modifiers removed and the visibility mark taken off, the mark
  # (`-`, `#`, `~`, `+` or nil), whether `{static}` or `{classifier}` underlines it and
  # `{abstract}` sets it in italic, and `{method}` or `{field}` (true, false) when one chose
  # its compartment; and its text with the mark, as drawn with no icons (14 S26).
  record Member, text : String, line_number : Int32, visibility : Char? = nil,
    underline : Bool = false, italic : Bool = false, forced : Bool? = nil, marked : String? = nil do
    # `{method}` or `{field}` decides; otherwise a member with `(` or `)` in it is a
    # method (`BodierLikeClassOrObject.isMethod`, a00eddaf; formal-spec 14 S2).
    def method? : Bool
      f = forced
      return f unless f.nil?
      text.includes?('(') || text.includes?(')')
    end
  end

  # A separator line in a class's body: its mark's character (`-`, `=`, `.` or `_`) and
  # its title, nil when it has none (formal-spec 14 G5, S11).
  record Separator, mark : Char, title : String?, line_number : Int32

  # A class: its name, the text drawn for it (its label when it has one), its body in
  # source order, its visibility mark, its generic parameters, its keyword (`class`,
  # `interface`, ...; formal-spec 14 S13), its stereotype's label and the spot's letter
  # and colour its stereotype names (14 S14), nil for the keyword's own.
  class Entity
    getter name : String
    property label : String
    getter line_number : Int32
    getter body = [] of Member | Separator
    property visibility : Char? = nil
    property generic : String? = nil
    property kind : String = "class"
    property stereotype : String? = nil
    # The labels of its second and later stereotypes, each drawn on a line of its own
    # (14 S14; c8d-hs001).
    property more_stereotypes = [] of String
    # Its `$tags` (`Stereotag`), which `remove` and `hide` name (14 S32).
    property tags = [] of String
    # Its own colours, written after its name (14 S34).
    property paint : ClassPaint? = nil
    property spot : Char? = nil
    property spot_colour : String? = nil
    # The `together { }` block it was declared in, or nil (formal-spec 14 T4).
    property together : Int32? = nil
    # The package it is in, by its key, or nil at the top level (formal-spec 14 S20).
    property group : String? = nil
    # The last word of the name it was made by, which an unqualified name finds it by.
    property short : String = ""
    # Its number among the classes, links and packages in the order they were made, as
    # the jar numbers its entities (`ent0004`), which `groupInheritance` names its links
    # by (14 S36).
    property uid = 0
    # A note's lines and fill (kind `note`), and a tips entity's member notes in order,
    # each its member, lines and fill (kind `tips`; formal-spec 14 S23, S24).
    property note : Array(String)? = nil
    property fill : String? = nil
    getter tips = [] of {String, Array(String), String?}
    # An association point's pair of classes, by key (14 S28).
    property pair : {String, String}? = nil

    def initialize(@name, @label, @line_number)
    end

    def members : Array(Member)
      body.compact_map(&.as?(Member))
    end

    # Every stereotype label, in source order (`Stereotype.getMultipleLabels`).
    def stereotypes : Array(String)
      [stereotype].compact + more_stereotypes
    end

    # Whether a separator cuts the body into blocks, with no fields and methods split
    # (formal-spec 14 S11).
    def separated? : Bool
      body.any?(Separator)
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
  # `card1` and `card2` are the quoted cardinalities at `from`'s and `to`'s ends (14 S16),
  # `role1` and `role2` the roles (14 S18), `qual1` and `qual2` the qualifiers (14 S19).
  # `invisible`: a tips entity's link, which dot routes and nothing draws (14 S24);
  # `note_on`: a `note on link`'s lines, fill and side (14 S25).
  record Link, from : String, to : String, decor1 : String, decor2 : String, length : Int32,
    direction : String?, label : String?, line_number : Int32, colour : String, width : Float64,
    dash : Array(Float64)?, hidden : Bool, text_colour : String, glyph : Symbol? = nil,
    card1 : String? = nil, card2 : String? = nil, role1 : String? = nil, role2 : String? = nil,
    qual1 : String? = nil, qual2 : String? = nil, invisible : Bool = false,
    note_on : {Array(String), String?, String?}? = nil, port1 : String? = nil, port2 : String? = nil

  # A package or namespace (formal-spec 14 G8, S20): its key (its path from the top, each
  # segment joined by `KEY_SEP`), the label drawn for it, its parent's key or nil, its
  # shape (`folder`, `rectangle`, `frame`, `node`, `cloud` or `database`), its fill when
  # `#colour` gives one, and its visibility mark.
  class Group
    getter key : String
    property label : String
    getter parent : String?
    getter line_number : Int32
    property style = "folder"
    # Whether a stereotype named its shape; one drawn by `packageStyle` keeps the
    # package's own stroke (14 S26, c8-w42).
    property? shaped = false
    property fill : String? = nil
    property visibility : Char? = nil
    # Whether its label is its name's words as written, drawn as they are, or a label
    # given with `as`, read as creole (14 S20; c6-group2938-issue-example: `App\Entity`).
    property? plain = true
    # Its number among the classes and packages in the order they were made, which names
    # its point when a link ends on it (`zaent0001`; 14 S22).
    property uid = 0
    # The packages above it that `!pragma useIntermediatePackages false` made and does not
    # draw: each still takes its 4 ids before it (c6-w78: 3).
    property hidden = 0

    def initialize(@key, @label, @parent, @line_number)
    end
  end

  # What joins the segments of a package's or a class's key: no name holds it.
  KEY_SEP = "\u001F"
  # What marks a link's end as a package's key (14 S22).
  PACKAGE_END = "\u001E"
  # What starts a note's or a tips entity's key (14 G9).
  NOTE_KEY = "\u001D"

  # A class diagram: the elements the shared frame, preprocessor and skinparam reading
  # produced (its `Diagram`), its classes in the order they were created (formal-spec 14
  # T2), its packages in the order they were created, and its links in source order.
  class Graph
    getter diagram : Diagram
    getter entities : Array(Entity)
    getter links : Array(Link)
    getter groups = [] of Group
    setter groups
    # Whether every line is class syntax: drawn, or refused as a class command this subset
    # does not draw yet. A line that is no class syntax at all (`...`, `component X`)
    # fails 1.2026.10's class factory, which then leaves the source to the next one
    # (formal-spec 14 G1).
    getter? class_syntax : Bool
    # The class skinparams it draws with (14 S26).
    getter skin : Skin

    def initialize(@diagram, @entities, @links, @class_syntax = true, @skin = Skin.new)
    end
  end

  # The colour every class line and outline is drawn in, and a label's ink.
  LINE = "#181818"
  INK  = "#000000"
  # A link's colour until the page's `arrowColor` is known: every link without its own
  # takes that, or `LINE` (14 S26; probed: note links and `extends` links too).
  UNSET_LINE = ""

  # The class diagram subset's line reader (formal-spec 14 G1-G4). It is the sequence
  # `Parser` with a different `dispatch`, as the description subset's is: the frame,
  # comments, line joining and the preprocessor are the same code. Every other line is
  # refused by name, as burl's gap: 1.2026.10 reads it as class syntax and burl does not
  # draw it yet.
  class Parser < PlantUML::Parser
    # The keywords that declare a class drawn as a class box (`CommandCreateClass` TYPE
    # less `circle`, `diamond` and `map`, a00eddaf; formal-spec 14 G6).
    KINDS = "abstract#{ClassDiagram::WS}+class|static#{ClassDiagram::WS}+class|abstract|class|interface|enum|annotation|entity|record|struct|protocol|exception|metaclass|stereotype|dataclass"
    # `$tag` words, as `Stereotag.pattern` reads them.
    TAGS = %q((?:\$[^\s{}"<>$]+(?:\s+\$[^\s{}"<>$]+)*))
    # The names after `extends` and `implements`: plain names separated by commas, or one
    # in double quotes (`CommandCreateClassMultilines.CODES`); a dotted one is refused.
    CODES = %q((?:[\p{L}\p{N}_$.]+(?:\s*,\s*[\p{L}\p{N}_$.]+)*|"[^"]+"))
    # A declaration: a keyword and `X`, `"Label" as X`, `X as "Label"` or `"Label"`, with an
    # optional visibility mark before it (formal-spec 14 S9), generic parameters after a
    # bare name (14 S12), tags and a stereotype (14 S14), `extends` and `implements`
    # (14 G6), and an optional `{` opening a body or `{}` (`CommandCreateClass`, a00eddaf).
    # Generics holding a `<` of their own are left to `OTHER_DECLARE`.
    DECLARE = /\A(?<vis>[-#+~])?#{ClassDiagram::WS}*(?<kind>#{KINDS})#{ClassDiagram::WS}+(?:"(?<ql>[^"]+)"#{ClassDiagram::WS}+as#{ClassDiagram::WS}+(?<qn>#{ClassDiagram::QUALIFIED})|(?<n2>#{ClassDiagram::QUALIFIED})#{ClassDiagram::WS}+as#{ClassDiagram::WS}+"(?<l2>[^"]+)"|(?<quoted>"[^"]+")|(?<id>#{ClassDiagram::QUALIFIED})(?:#{ClassDiagram::WS}*<(?<generic>[^<>]+)>)?)#{ClassDiagram::WS}*(?<tags1>#{TAGS})?#{ClassDiagram::WS}*(?<stereo><<.+?>>)?#{ClassDiagram::WS}*(?<tags2>#{TAGS})?(?:#{ClassDiagram::WS}+extends#{ClassDiagram::WS}+(?<extends>#{CODES}))?(?:#{ClassDiagram::WS}+implements#{ClassDiagram::WS}+(?<implements>#{CODES}))?#{ClassDiagram::WS}*(?:(?<empty>\{#{ClassDiagram::WS}*\})|(?<open>\{))?#{ClassDiagram::WS}*\z/i
    # A declaration this subset does not draw: a colour, a URL, a dotted name, or the
    # `circle`, `diamond`, `object`, `map` or `json` keyword, named by its first word.
    OTHER_DECLARE = /\A(?:[-#+~])?(abstract#{ClassDiagram::WS}+class|static#{ClassDiagram::WS}+class|abstract|class|interface|enum|annotation|entity|record|struct|protocol|exception|metaclass|stereotype|dataclass|circle|diamond|object|map|json)\b/i
    # `A : text`: a member added to A.
    MEMBER = /\A(#{ClassDiagram::NAME})#{ClassDiagram::WS}*:#{ClassDiagram::WS}*(.*)\z/
    # The decorations of this slice (formal-spec 14 G4, S5), longest first; any other
    # `LinkDecor` lexeme is matched so it can be refused by name.
    DECOR1  = "(<\\|\\||<\\|:|<\\||\\}o|\\|o|\\}\\||\\|\\||<<|<_|0\\)|[<^*ox}#+0@)])"
    DECOR2  = "(\\|\\|>|:\\|>|\\|>|o\\{|o\\||\\|\\{|\\|\\||>>|_>|\\(0|\\\\\\\\|//|[>^*ox{#+0@(])"
    STYLE   = "(?:\\[([^\\]]*)\\])?"
    DIRWORD = %q((left|right|up|down|le?|ri?|up?|do?)?)
    # A link, with each end's optional qualifier `[key]`, quoted cardinality and `/role`
    # (`CommandLinkClass`, a00eddaf; formal-spec 14 G4, G7).
    END1 = %q((?:\s+\[(?<q1>[^\[\]]+)\]\s+)?\s*(?:"(?<c1>[^"]+)")?(?:/(?<r1>[^\s"]+|"[^"]+"))?)
    END2 = %q((?:"(?<c2>[^"]+)")?(?:/(?<r2>[^\s"]+|"[^"]+"))?(?:\s+\[(?<q2>[^\[\]]+)\]\s+)?)
    LINK = /\A(?<from>#{ClassDiagram::NAME})#{END1}#{ClassDiagram::WS}*(?<d1>#{DECOR1})?(?<b1>[-=.]+)(?<s1>#{STYLE})(?<dir>#{DIRWORD})(?<s2>#{STYLE})(?<b2>[-=.]*)(?<d2>#{DECOR2})?#{ClassDiagram::WS}*#{END2}#{ClassDiagram::WS}*(?<to>#{ClassDiagram::NAME})#{ClassDiagram::WS}*(?<colour>#\S+)?#{ClassDiagram::WS}*(?::#{ClassDiagram::WS}*(?<label>.*))?\z/i
    # The same line with a quoted cardinality, a role, a qualifier or a couple at an
    # end: named by that (plan 2216 C5, C9), not as a link written some other way.
    LINK_EXTRA = /\A(?:#{ClassDiagram::NAME}|\([^)]*\))#{ClassDiagram::WS}*(?:\[[^\]]*\]#{ClassDiagram::WS}*)?(?:"[^"]*"|\/\S+)?#{ClassDiagram::WS}*[<^*ox}#+|]*[-=.]+.*?[-=.][>^*ox{#+|]*#{ClassDiagram::WS}*(?:"[^"]*"#{ClassDiagram::WS}*)?(?:\[[^\]]*\]#{ClassDiagram::WS}*)?(?:#{ClassDiagram::NAME}|\([^)]*\))/
    # `page RxC` (`CommandPage @ a00eddaf`): read only by the PNG splitter, so an SVG page
    # draws nothing for it (14 G12; c8a2-w57).
    PAGE = /\Apage#{ClassDiagram::WS}+(\d+)#{ClassDiagram::WS}*x*#{ClassDiagram::WS}*(\d+)\z/i
    # Commands the class factory reads that this subset does not draw yet (plan 2216's later
    # slices): refused by name, and still class syntax (formal-spec 14 G1).
    CLASS_COMMAND = /\A(?:hide|show|remove|restore|package|namespace|note|left#{ClassDiagram::WS}+to#{ClassDiagram::WS}+right#{ClassDiagram::WS}+direction|top#{ClassDiagram::WS}+to#{ClassDiagram::WS}+bottom#{ClassDiagram::WS}+direction|allowmixing|set#{ClassDiagram::WS}+separator|scale|header|footer|caption|newpage|sprite|<style>|object|map|json|skinparam|hide#{ClassDiagram::WS}+empty|circle|diamond|<>|\(\))(?=#{ClassDiagram::WS}|\z|[{:])/i
    # A package written as another shape with a body (`CommandPackageWithUSymbol`): class
    # syntax, refused by name until packages draw (plan 2216 C6).
    # `package` or `namespace` opening a body (`CommandPackage`, `CommandNamespace`,
    # `CommandNamespace2`, a00eddaf; formal-spec 14 G8): a visibility mark, a name (bare
    # or quoted) with `as "Label"`, or `"Label" as` a name, a stereotype naming its shape,
    # and a colour.
    PACKAGE = /\A(?<vis>[-#+~])?#{ClassDiagram::WS}*(?<kw>package|namespace)#{ClassDiagram::WS}+(?:"(?<d2>[^"]+)"#{ClassDiagram::WS}+as#{ClassDiagram::WS}+(?<c2>[\p{L}\p{N}_$.\\:]+)|(?<c1>[\p{L}\p{N}_$.\\:]+|"[^"]+")(?:#{ClassDiagram::WS}+as#{ClassDiagram::WS}+"(?<d1>[^"]+)")?)#{ClassDiagram::WS}*(?<stereo><<[^<>]*>>)?#{ClassDiagram::WS}*(?<colour>#\w+)?#{ClassDiagram::WS}*\{\z/i
    # `set separator X` and `set namespaceSeparator X` (`CommandNamespaceSeparator`); `none`
    # cuts nothing.
    SET_SEPARATOR = /\Aset#{ClassDiagram::WS}+(?:separator|namespaceSeparator)#{ClassDiagram::WS}+(\S+)\z/i
    # The package shapes a stereotype names (`USymbols`, a00eddaf; 14 S21).
    PACKAGE_STYLES = %w(folder rectangle frame node database)
    PACKAGE_SHAPE  = /\A(?:package|namespace|rectangle|node|folder|frame|cloud|database|card|component)#{ClassDiagram::WS}.*\{\z/i
    TOGETHER       = /\Atogether#{ClassDiagram::WS}*\{\z/i
    # The page chrome the shared frame reads (14 G1, S4; PAGECHROME): a title, a legend, a
    # caption, and a header or footer with its optional alignment.
    TITLE_OR_LEGEND = /\A(?:(?:left|right|center)[ \t]+(?=header|footer))?(?:title|legend|caption|header|footer)(?=[ \t\x{00A0}:]|\z)/i

    def initialize(source : String)
      super(source)
      @entities = [] of Entity
      @links = [] of Link
      @class_syntax = true
      @groups = [] of Group
      # The open package blocks, innermost last, by key; their `}`s close them.
      @group_stack = [] of String
      # `set separator`: what splits a qualified name, or nil for `none` (14 G8).
      @separator = ".".as(String?)
      # `!pragma useIntermediatePackages false` makes one package of a whole prefix.
      @intermediate = true
      # Classes and packages made so far.
      @made = 0
      @deferred = [] of Group
      @notes = 0
      @packages = 0
      @together = nil.as(Int32?)
      @togethers = 0
      @portion_rules = [] of PortionRule
      @vis_hidden = Set({Char, Bool}).new
      @hides2 = [] of ElementFilter::Rule
      @removed = [] of ElementFilter::Rule
      @left_to_right = false
      @hidden = Set(String).new
      @written = 0
      @pending_paint = nil.as(ClassPaint?)
      @reserved = {} of String => Int32
      @skin = Skin.new
      # The first `newpage`'s index and the lines after it (`pages.cr`).
      @later = nil.as({Int32, Array(String)}?)
      # A declaration's second and later stereotype labels, as `stereotype` read them.
      @more_stereotypes = [] of String
    end

    def graph : Graph
      g = Graph.new(parse, @entities, @links, @class_syntax, @skin)
      g.portion_rules = @portion_rules
      g.vis_hidden = @vis_hidden
      g.hidden = @hidden
      g.left_to_right = @left_to_right
      g.written = @written
      g.groups = @groups
      g
    end

    # The frame as the sequence parser reads it, less its "empty diagram" refusal: a
    # class diagram has classes, not participants, and a page with none is drawn empty
    # (formal-spec 14 T3).
    private def read_frame(lines : Array(String)) : Bool
      complete = super
      check_later_pages
      empty = @entities.empty? && @links.empty? && @groups.empty?
      params = @elements.select(PlantUML::Skinparam)
      @skin = Skin.new(params, empty) { |p, why| gap(p.line_number, p.source, why) }
      # Which of several stereotypes a keyed skinparam follows is unmeasured (14 S14).
      if @entities.any? { |e| !e.more_stereotypes.empty? }
        params.select { |p| p.key.includes?("<<") }.each { |p| gap(p.line_number, p.source, "skinparam #{p.key} with a class of several stereotypes") }
      end
      paint_notes
      arrow = @skin.arrow || ClassDiagram::LINE
      @links.map! { |l| l.colour.empty? ? l.copy_with(colour: arrow) : l }
      @skin.package_style.try { |ps| @groups.each { |grp| grp.style = ps unless grp.shaped? } }
      number_deferred
      check_package_style
      reserve_order
      @written = @entities.size
      @hidden = filter_elements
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
      when text =~ /\A!pragma#{ClassDiagram::WS}+useIntermediatePackages#{ClassDiagram::WS}+false\z/i
        # A qualified name's prefix makes one package, not one per word (14 G8; c6-w78).
        @intermediate = false
      when why = Pragma.graph_refusal(text)
        gap(number, raw, why)
      when text.starts_with?('!')
        preprocessor(number, raw, text)
      when block(text, raw, number)
      when after = note(text, raw, number, lines, index)
        return after
      when shapes(text, raw, number)
        # Circles, diamonds, lollipops, association classes and links between members
        # (14 G10; `shapes_parser.cr`).
      when dc = decl_colour(text, raw, number)
        # A declaration with its own colours (14 S34; `colors.cr`).
        plain, paint = dc
        return index unless paint
        @pending_paint = paint
        after = declare(DECLARE.match!(plain), raw, number, lines, index)
        @pending_paint = nil
        return after
      when m = DECLARE.match(text)
        return declare(m, raw, number, lines, index)
      when m = LINK.match(text)
        link(m, raw, number)
      when text.starts_with?('.') && (m = LINK.match(text[1..]))
        # `.Name`, a class named from the top (14 G8; c8d-ns-top; `package_parser.cr`).
        top_link(m, text, raw, number)
      when LINK_EXTRA.matches?(text)
        gap(number, raw, "a cardinality, a role, a qualifier or an association class on a link")
      when TITLE_OR_LEGEND.matches?(text) && (after = frame_line(text, raw, number, lines, index))
        return after
      when m = MEMBER.match(text)
        member(m, raw, number)
        # After links and member lines: `Map --> B` and `Entity : x` start with a keyword
        # and are a link and a member line, as the jar reads them.
      when m = OTHER_DECLARE.match(text)
        kw = m[1].downcase.gsub(/#{ClassDiagram::WS}+/, " ")
        # A keyword `DECLARE` reads, written with what it does not: named as that.
        kw = "#{kw =~ /\A[aeiou]/ ? "an" : "a"} #{kw} declaration with a color, a URL, a dotted name or nested generics" if kw =~ /\A(?:#{KINDS})\z/
        gap(number, raw, kw)
      when text =~ /\A<style>/i
        # The block is read by the shared reader, which takes its lines up to `</style>`
        # (`style`); it is class syntax, refused by name until plan 2216 C8c.
        # Read by the shared reader; `ClassStyle` draws or refuses what it holds (14 S35).
        if i = style(text, raw, number, lines, index)
          return i
        end
      when SKINPARAM_OPEN.matches?(text), SKINPARAM_LINE.matches?(text)
        # Read by the shared reader; `read_frame` refuses the keys a class page does not
        # draw (14 S26).
        if i = skinparam_area(text, raw, number, lines, index)
          return i
        end
      when m = PAGE.match(text)
        # The jar refuses a zero when it runs the command.
        gap(number, raw, "page #{m[1]}x#{m[2]}") if m[1].to_i == 0 || m[2].to_i == 0
      when after = page_break(text, raw, number, lines, index)
        # `newpage`: only the first page is drawn (14 G13; `pages.cr`).
        return after
      when hides(text, raw, number)
        # `hide`, `show`, `remove`, `restore` and the direction (14 G11; `hides.cr`).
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
    private def declare(m, raw, number, lines, index) : Int32
      # A label given with `as` replaces the drawn name; a bare or quoted name is drawn as
      # its last word (14 G8).
      name, label = if qn = m["qn"]?
                      {qn, m["ql"]}
                    elsif n2 = m["n2"]?
                      {n2, m["l2"]}
                    else
                      {unquote(m["quoted"]? || m["id"]), nil}
                    end
      spot = nil.as({String?, Char?, String?}?)
      @more_stereotypes = [] of String
      if s = m["stereo"]?
        spot = stereotype(s, raw, number) || return skip_body(m, raw, number, lines, index)
      end
      e = entity(name, number, reuse: false) || return index
      label.try { |l| e.label = l }
      e.together = @together if @together
      @pending_paint.try { |p| e.paint = p }
      {m["tags1"]?, m["tags2"]?}.each { |t| t.try { |ts| e.tags.concat(ts.scan(/\$([^\s{}"<>$]+)/).map(&.[1])) } }
      # `abstract class` is `abstract`, `static class` a class (`LeafType.getLeafType`).
      kind = m["kind"].downcase.split(/#{ClassDiagram::WS}+/)
      e.kind = kind.size > 1 && kind[0] == "static" ? "class" : kind[0]
      # Set on every declaration, as `entity.setVisibilityModifier` does.
      e.visibility = m["vis"]?.try(&.[0])
      m["generic"]?.try { |g| e.generic = g }
      if sp = spot
        e.stereotype, e.spot, e.spot_colour = sp
        e.more_stereotypes = @more_stereotypes
      end
      extends(e, m["extends"]?, false, number)
      extends(e, m["implements"]?, true, number)
      return index unless m["open"]?
      body(e, raw, number, lines, index)
    end

    # `extends` and `implements` (`CommandCreateClassMultilines.manageExtends`, a00eddaf;
    # formal-spec 14 G6): for each name, the class it names, made here when it is new (an
    # interface after `implements`, or after `extends` on an interface), and a link from
    # it to `e` with an extension head on its end, of length 2 and no label; dashed when
    # an interface is implemented by something else. As `B <|-- A` and `B <|.. A` are.
    private def extends(e : Entity, codes : String?, implements : Bool, number : Int32) : Nil
      return unless codes
      unquote(codes).split(',').each do |c|
        n = c.strip
        made_before = @entities.size
        parent = entity(n, number, reuse: false) || next
        made = @entities.size > made_before
        interface = implements || e.kind == "interface"
        parent.kind = "interface" if made && interface
        dash = interface && e.kind != "interface" ? [7.0, 7.0] : nil
        @links << Link.new(parent.name, e.name, "<|", "", 2, nil, nil, number, UNSET_LINE, 1.0, dash, false, ClassDiagram::INK)
      end
    end

    # A refused declaration's body is still read past, so its members are not taken as
    # lines of their own.
    private def skip_body(m, raw, number, lines, index) : Int32
      return index unless m["open"]?
      body(Entity.new("", "", number), raw, number, lines, index)
    end

    # The stereotype `<<...>>` on a declaration (`StereotypeDecoration.buildComplex`,
    # a00eddaf; formal-spec 14 S14): its label, nil when it has none, and the spot's letter
    # and colour when it names them as `(L)` or `(L,colour)`. One stereotype only; a
    # sprite, a colour neither `#RRGGBB` nor a name, and a letter with no outline in
    # `SPOTS` are refused by name.
    STEREO_ONE = /<<\s?(?:<&\w+>|[^<>])+?\s?>>/

    private def stereotype(s : String, raw, number) : {String?, Char?, String?}?
      all = s.scan(STEREO_ONE).map(&.[0])
      if all.size > 1 && s.gsub(STEREO_ONE, "").strip.empty?
        # Several, each a label alone (c8d-hs001, c8d-stereo2): one line each.
        labels = [] of {String?, Char?, String?}
        all.each do |one|
          one_read = stereotype(one, raw, number)
          return nil unless one_read
          labels << one_read
        end
        return gap(number, raw, "a spot in one of several stereotypes") if labels.any? { |l| l[1] || l[0].nil? }
        @more_stereotypes = labels[1..].compact_map(&.[0])
        return labels[0]
      end
      return gap(number, raw, "more than one stereotype") if all.size != 1
      return gap(number, raw, "a sprite in a stereotype") if s =~ /\A<<\s*\(?\$/
      letter = colour = nil
      if sm = s.match(/\A<<\s*\((\S)(?:\s*,\s*(#[0-9a-fA-F]{6}|\w+)\s*)?\)(?:,?(.*?))?>>\z/)
        letter = sm[1][0]
        return gap(number, raw, "a spot letter #{letter}") unless SPOTS.has_key?(letter)
        if c = sm[2]?
          colour = Render::Colour.parse?(c) || return gap(number, raw, "a spot color #{c}")
        end
        s = sm[3]?.try(&.strip.presence) ? "<<#{sm[3]}>>" : ""
      elsif s =~ /\A<<\s*\(/
        return gap(number, raw, "a spot written #{s}")
      end
      label = s.match(/\A<<\s?((?:<&\w+>|[^<>])+?)\s?>>\z/).try(&.[1])
      return gap(number, raw, "an icon in a stereotype") if label.try(&.includes?("<&"))
      {label, letter, colour}
    end

    # A separator: two of `-`, `=`, `.` or `_`, alone or around a title closed by the
    # same two (formal-spec 14 G5). `...` is not one.
    SEPARATOR = /\A(--|==|\.\.|__)(?:(.*)\1)?\z/
    # The modifiers a member line may carry anywhere on it (formal-spec 14 G5, S10).
    MODIFIER = /\{(static|classifier|abstract|field|method)\}/

    # Reads a class's body, from the line after its `{` up to the `}` that closes it,
    # into `e.body` (formal-spec 14 G5, S11). Returns the index of the line after it.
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
        if sm = SEPARATOR.match(line)
          title = sm[2]?.try(&.strip)
          next gap(at, lines[i - 1], "a separator with a blank title") if title && title.empty? && sm[2].size > 0
          e.body << Separator.new(sm[1][0], title.presence, at)
        elsif line.starts_with?('|') || line.includes?("{{")
          gap(at, lines[i - 1], "a table, a tree or a diagram in a class's body")
        elsif mem = read_member(line, at, lines[i - 1])
          e.body << mem
        end
      end
      gap(number, raw, "a class body that is never closed")
      i
    end

    # One member line, read as `Member`'s constructor reads it (formal-spec 14 G5): the
    # modifiers come off wherever they are and the rest is trimmed, and then its first
    # character is its visibility when it is a mark, the line is longer than 2 and its
    # second character differs. Returns nil, refused by name, for what this slice does
    # not draw.
    private def read_member(text : String, at : Int32, raw : String) : Member?
      found = text.scan(MODIFIER).map(&.[1])
      if other = text.scan(/\{(?:static|classifier|abstract|field|method)\}/i).find { |x| !MODIFIER.matches?(x[0]) }
        return gap(at, raw, "a member modifier #{other[0]}")
      end
      # Each taken with the whitespace after it (`Member.REMOVE_*_PATTERN`: `\{...\}\s*`;
      # c7-w22: `void {abstract} start` is `void start`).
      s = text.gsub(/#{MODIFIER.source}\s*/, "").strip
      marked = s
      vis = nil
      if s.size > 2 && "-#+~*".includes?(s[0]) && s[1] != s[0]
        return gap(at, raw, "a member's mark *") if s[0] == '*'
        vis = s[0]
        s = s[1..].strip
      end
      forced = found.includes?("method") ? true : (found.includes?("field") ? false : nil)
      Member.new(s, at, vis, underline: found.includes?("static") || found.includes?("classifier"),
        italic: found.includes?("abstract"), forced: forced, marked: marked)
    end

    private def member(m, raw, number) : Nil
      name, text = unquote(m[1]), m[2]
      mem = read_member(text, number, raw) || return
      e = entity(name, number) || return
      e.body << mem
    end

    LINK_DECORS  = {"<|", "^", "*", "o", "x", "}", "<", "#", "+"}
    LINK_DECORS2 = {"|>", "^", "*", "o", "x", "{", ">", "#", "+"}

    private def link(m, raw, number, top : Bool = false) : Nil
      from, to, colour = unquote(m["from"]), unquote(m["to"]), m["colour"]?
      from = ".#{from}" if top
      d1, d2, body1, body2 = m["d1"]? || "", m["d2"]? || "", m["b1"], m["b2"]
      style1, style2 = {m["s1"]?, m["s2"]?}.map { |s| s.presence.try(&.[1...-1]) }
      ends = {m["c1"]?, m["c2"]?, m["r1"]?, m["r2"]?, m["q1"]?, m["q2"]?}
      # A role at a decorated end is unmeasured: the jar may place it against the path
      # its decoration pulled back (formal-spec 14 S18).
      return gap(number, raw, "a role at a decorated end of a link") if (ends[2] && !d1.empty?) || (ends[3] && !d2.empty?)
      return gap(number, raw, "a link decoration #{d1}") unless d1.empty? || LINK_DECORS.includes?(d1)
      return gap(number, raw, "a link decoration #{d2}") unless d2.empty? || LINK_DECORS2.includes?(d2)
      return gap(number, raw, "a crow's foot { at a link's far end") if d2 == "{"
      body = body1 + body2
      # Its brackets and inline style (formal-spec 14 S6), read as the
      # description path reads them (`Render::LinkStyle::CLASS`): `bold` 2 wide,
      # `dashed` 7,7, `dotted` 1,3, `thickness=N` N wide, `#c` coloured, `plain`
      # nothing, `hidden` undrawn; inline, a colour or `;`-separated `line:c`,
      # `line.bold`, `line.dashed`, `line.dotted` and `text:c`. The other words
      # of `CommandLinkElement.KEY1` are refused by name. Any other word, `red`
      # or `#red;#blue`, is no class syntax: the class factory's `LINE_STYLE`
      # does not take it, and 1.2026.10 reads such a source as some other kind
      # or not at all (formal-spec 14 G1; pop25013's 0443, 0539, c0312 are
      # DESCRIPTION, and 0369, 0537, c0239 errors).
      st = Render::LinkStyle::State.new([UNSET_LINE], 1.0, body.includes?('.') ? Render::LinkStyle::DASHED : nil, false, ClassDiagram::INK)
      if refused = Render::LinkStyle.read([style1, style2].compact, colour, st, Render::LinkStyle::CLASS)
        @class_syntax = false if refused.foreign
        return gap(number, raw, refused.text)
      end
      glyph, text = glyph(m["label"]?)
      a, b = link_ends(from, to, ends, raw, number) || return
      # `SvekEdge` turns a loop's glyph by its start angle, which burl does not read.
      return gap(number, raw, "a label's < or > on a link from a class to itself") if glyph && a == b
      role1, role2 = {ends[2], ends[3]}.map { |r| r.try { |s| unquote(s) } }
      @links << Link.new(a, b, d1, d2, body.size, direction(m["dir"]?), text, number, st.colours.last? || UNSET_LINE, st.width || 1.0, st.dash, st.hidden?, st.text || ClassDiagram::INK, glyph,
        ends[0], ends[1], role1, role2, ends[4], ends[5])
    end

    # The arrow's direction word as `UP`, `DOWN`, `LEFT` or `RIGHT`, by its first letter.
    private def direction(dir : String?) : String?
      dir.presence.try do |w|
        case w.downcase[0]
        when 'u' then "UP"
        when 'd' then "DOWN"
        when 'l' then "LEFT"
        else          "RIGHT"
        end
      end
    end

    # A label's text and its glyph (14 S7): `<` at its start (:first) or `>` at its end
    # (:second), each taken off, or nil.
    private def glyph(label : String?) : {Symbol?, String?}
      text = label.try(&.strip).presence
      return {nil, text} unless t = text
      return {:first, t[1..].lstrip} if t.starts_with?("<") && !t.starts_with?("<<")
      return {:second, t[..-2].rstrip} if t.ends_with?(">") && !t.ends_with?(">>")
      {nil, text}
    end

    # A link's two ends, each a class's key or a package's end (14 S22), made where new;
    # nil when one is refused: a cardinality, a role or a qualifier at a package, or a
    # link from a class to itself.
    private def link_ends(from : String, to : String, ends, raw, number) : {String, String}?
      ga, gb = {from, to}.map { |n| package_end(n) }
      if (ga && (ends[0] || ends[2] || ends[4])) || (gb && (ends[1] || ends[3] || ends[5]))
        return gap(number, raw, "a cardinality, a role or a qualifier at a package")
      end
      a = ga || (entity(from, number) || return).name
      b = gb || (entity(to, number) || return).name
      # A link from a class to itself is dot's own loop (14 S39); from a package to itself, unmeasured.
      return gap(number, raw, "a link from the package #{from} to itself") if a == b && a.starts_with?(PACKAGE_END)
      {a, b}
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
  def self.handoff?(d : Diagram, text : String = "") : Bool
    us = d.unsupported
    return false if us.empty?
    # Paul's permanent refusals (CONFORMANCE.md, *Refused permanently*, 2026-10-12):
    # quirk 2, a sequence diagram that one class line would turn into a class diagram,
    # stays a refused sequence diagram, and so does quirk 4, `autonumber -1`. A source
    # is a class diagram here only when no message or participant comes before its
    # first class line.
    return false if us.any? { |u| u.detail.try(&.includes?("a signed start is not an autonumber line")) }
    # A line break to Java's patterns (U+0085, U+2028, U+2029) inside a line fails the
    # class factory's `.` as it fails the sequence one's: the jar errors (rc 200; pop25013
    # ws 535-548, which C8e's self-links would otherwise draw).
    return false if us.any? { |u| u.detail.try(&.includes?("a line break to the reference implementation's patterns")) }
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
      (!d.title.nil? || !d.legend.nil? || !d.caption.nil? || !d.skinparams.empty? || hide_lines?(text))
  end

  private def self.class_line?(s : String) : Bool
    Parser::DECLARE.matches?(s) || Parser::OTHER_DECLARE.matches?(s) || Parser::LINK.matches?(s) || Parser::MEMBER.matches?(s) ||
      Parser::PACKAGE_SHAPE.matches?(s) || Parser::PACKAGE.matches?(s) || Parser::SET_SEPARATOR.matches?(s) ||
      Parser::NOTE_ANY.matches?(s) || Parser::SMALL.matches?(s) || Parser::LOLLI_FIRST.matches?(s) || Parser::LOLLI_LAST.matches?(s) ||
      Parser::ASSOC_TO.matches?(s) || Parser::ASSOC_FROM.matches?(s)
  end

  def self.parse(source : String) : Graph
    Parser.new(source).graph
  end
end
