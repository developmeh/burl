module PlantUML
  # The style language a `<style>` block is written in, as PlantUML
  # 1.2026.10 reads it (`style/parser/RawStyleParser`, `RawSelector`,
  # `StyleIndex`, `style/value/Specificity`, read at a00eddaf; plan 1355
  # S12a). A sheet is parsed once into flat rules, and a drawer asks it for
  # the properties one element's query resolves to. What a drawer does with
  # a property, and which it refuses, is the drawer's.
  module StyleSheet
    # `SName`'s names, as `SName.retrieve` looks them up: lower case, with
    # the `_` of `class_` or `package_` dropped. A selector that is none of
    # these, a stereotype or `depth(n)` is unknown and matches nothing.
    SNAMES = Set{
      "action", "activationbox", "activity", "activitybar", "activitydiagram", "actor", "agent", "analog", "archimate",
      "arrow", "artifact", "binary", "body", "boundary", "box", "boxless", "business", "caption", "card", "cardinality",
      "circle", "classdiagram", "class", "clickable", "cloud", "closed", "collection", "collections", "component",
      "composite", "robust", "chenattribute", "cheneerdiagram", "chenentity", "chenrelationship", "concise", "clock",
      "componentdiagram", "constraintarrow", "control", "database", "day", "delay", "description", "destroy", "diamond",
      "digital", "document", "ebnf", "element", "entity", "end", "start", "stop", "file", "filesdiagram", "folder",
      "footer", "frame", "ganttdiagram", "generic", "goto", "group", "groupheader", "header", "hexagon", "highlight",
      "hnote", "interface", "json", "jsondiagram", "gitdiagram", "label", "leafnode", "legend", "lifeline", "mainframe",
      "map", "milestone", "mindmapdiagram", "month", "name", "network", "newpage", "node", "note", "nwdiagdiagram",
      "packetdiagdiagram", "objectdiagram", "object", "package", "participant", "partition", "person", "port",
      "process", "qualified", "queue", "rectangle", "reference", "referenceheader", "regex", "requirement", "rnote",
      "root", "rootnode", "saltdiagram", "separator", "sequencediagram", "server", "stack", "statediagram", "state",
      "statebody", "stereotype", "storage", "swimlane", "task", "timegrid", "timeline", "timingdiagram", "title",
      "undone", "unstarted", "usecase", "verticalseparator", "year", "visibilityicon", "private", "protected",
      "iemandatory", "spot", "spotannotation", "spotinterface", "spotenum", "spotprotocol", "spotstruct", "spotentity",
      "spotexception", "spotclass", "spotabstractclass", "spotmetaclass", "spotstereotype", "spotdataclass",
      "spotrecord", "wbsdiagram", "yamldiagram", "chartdiagram", "bar", "line", "area", "scatter", "axis", "haxis",
      "vaxis", "grid", "annotation",
    }

    # `PName`'s names, looked up ignoring case (`PName.getFromName`). A
    # property with any other name is ignored, as the jar ignores it.
    PNAMES = %w(Shadowing FontName FontColor FontSize FontStyle FontWeight BackGroundColor RoundCorner LineThickness
      DiagonalCorner HyperLinkColor HyperlinkUnderlineStyle HyperlinkUnderlineThickness HeadColor LineColor LineStyle
      Padding Margin MaximumWidth MinimumWidth ExportedName Image HorizontalAlignment ShowStereotype ImagePosition
      MarkerShape MarkerSize MarkerColor BarWidth Width).to_h { |n| {n.downcase, n} }

    # The properties the jar reads as a number, whose value must hold one
    # (`RawStyleParser.isNumeric`): digits and dots are kept, so `10px` is 10.
    NUMERIC = Set{"Shadowing", "LineThickness", "RoundCorner", "DiagonalCorner", "MinimumWidth", "BarWidth", "MarkerSize"}

    # A sheet the jar rejects (`StyleParsingException`), at the line of the
    # block it names, counted from 0.
    class Error < Exception
      getter line : Int32

      def initialize(message : String, @line : Int32)
        super(message)
      end
    end

    # One property as declared: its value, and the position it was declared
    # at, counted over every block of the diagram (`AutomaticCounter`).
    record Declared, value : String, order : Int32

    # One selector path, flattened: the element names and the stereotypes
    # every enclosing block named, whether one of them was unknown, a
    # `depth(n)`, a trailing `*`, or inside an `@media` block, and the
    # properties declared directly in it, by `PNAMES` name.
    record Rule, names : Set(String), stereotypes : Set(String), unknown : Bool, depth : Bool, star : Bool, media : Bool,
      properties : Hash(String, Declared), line : Int32

    # Every rule of every block read so far, in the order they were read.
    class Sheet
      getter rules = [] of Rule
      @order = 0
      @variables = {} of String => String

      # The rules that can match anything: none of them names an unknown
      # selector. Those with `depth(n)`, `*` or `@media` are kept here, so
      # a drawer can refuse them by name rather than draw without them.
      def live : Array(Rule)
        @rules.reject(&.unknown)
      end

      # Reads one block's lines (the lines between `<style>` and its end,
      # or a one-line block's text), adding its rules after those already
      # read. Raises `Error` where the jar's parser does.
      def read(lines : Array(String)) : self
        Reader.new(lines, self).run
        self
      end

      protected def next_order : Int32
        @order += 1
      end

      protected def variables : Hash(String, String)
        @variables
      end

      # The properties `names` (an element's query, in `SNAMES` spelling)
      # and `stereotypes` resolve to: from every live rule whose names and
      # stereotypes are subsets of the query's, each property taken from
      # the rule that names the most stereotypes, then the one declared
      # last (`StyleIndex.computeMergedStyle`, `Specificity`). Rules with
      # `depth(n)`, `*` or `@media` are left out; see `live`.
      def resolve(names : Enumerable(String), stereotypes : Enumerable(String) = [] of String) : Hash(String, String)
        have = names.to_set
        stereo = stereotypes.map { |s| StyleSheet.stereotype(s) }.to_set
        best = {} of String => {Int32, Int32, String}
        live.each do |r|
          next if r.depth || r.star || r.media
          next unless r.names.subset_of?(have) && r.stereotypes.subset_of?(stereo)
          r.properties.each do |k, d|
            rank = {r.stereotypes.size, d.order}
            current = best[k]?
            best[k] = {rank[0], rank[1], d.value} if current.nil? || {current[0], current[1]} < rank
          end
        end
        best.transform_values(&.[2])
      end
    end

    # A stereotype as an atom: lower case, every `_` and `.` dropped
    # (`StyleAtom`, kept in step with `StyleSignature`'s own cleaning).
    def self.stereotype(name : String) : String
      name.downcase.delete("_.")
    end

    # The value a numeric property's text holds: its digits and dots.
    def self.number(value : String) : Float64?
      value.each_char.select { |c| c.ascii_number? || c == '.' }.join.to_f?
    end

    # `RawStyleParser`, character by character: statements are rules
    # (`a, b * {`), `@` blocks, `--name: value` variables and
    # `name value` properties, with `//`, `/* */` and `/' '/` comments
    # between tokens.
    private class Reader
      # One block open on the stack: the selector alternatives it was
      # written with, each already flattened with its enclosing blocks'.
      record Open, paths : Array(Path), star : Bool, media : Bool, line : Int32

      record Path, names : Set(String), stereotypes : Set(String), unknown : Bool, depth : Bool

      VAR_REF = /var\(\s*-*([A-Za-z_][-\w]*)\s*\)/

      @pos = 0
      @line = 0
      @statement = 0
      @stack = [] of Open
      @text : String

      def initialize(lines : Array(String), @sheet : Sheet)
        @text = lines.map { |l| l + "\n" }.join
      end

      def run : Nil
        loop do
          skip_blank_and_comments
          c = peek
          break if c == '\0'
          @statement = @line
          if c == '}'
            jump
            close
          elsif c == '@'
            at_rule
          elsif c == ':'
            jump
            selector_head(identifier)
          else
            statement
          end
        end
        @stack.clear
      end

      private def peek(k = 0) : Char
        @text[@pos + k]? || '\0'
      end

      private def jump : Nil
        @line += 1 if peek == '\n'
        @pos += 1
      end

      private def statement : Nil
        head = identifier
        raise Error.new("Unexpected character '#{peek}'", @statement) if head.empty?
        return variable(head) if head.starts_with?("--")
        skip_blank_and_comments
        if peek.in?(',', '*', '{')
          selector_head(head)
        else
          property(head)
        end
      end

      private def selector_head(first : String) : Nil
        names = [first]
        skip_blank_and_comments
        while peek == ','
          jump
          skip_blank_and_comments
          names << identifier
          skip_blank_and_comments
        end
        star = false
        if peek == '*'
          star = true
          jump
          skip_blank_and_comments
        end
        raise Error.new("Expected '{' after selector #{names}", @statement) unless peek == '{'
        jump
        outer = @stack.last?
        bases = outer ? outer.paths : [Path.new(Set(String).new, Set(String).new, false, false)]
        paths = names.flat_map { |n| bases.map { |b| narrow(b, n) } }
        @stack << Open.new(paths, star || (outer.try(&.star) || false), outer.try(&.media) || false, @statement)
      end

      # `RawSelector.classify`: `.x` a stereotype, `depth(n)` a level, a
      # name `SNAMES` knows, or anything else, which matches nothing.
      private def narrow(base : Path, raw : String) : Path
        if raw.starts_with?('.')
          return base.copy_with(stereotypes: base.stereotypes + Set{StyleSheet.stereotype(raw[1..])})
        end
        if (m = raw.match(/\Adepth\((.*)\)\z/)) && m[1].strip.to_i?
          return base.copy_with(depth: true)
        end
        name = raw.downcase
        return base.copy_with(unknown: true) unless SNAMES.includes?(name)
        base.copy_with(names: base.names + Set{name})
      end

      private def at_rule : Nil
        jump
        loop do
          c = peek
          raise Error.new("Unterminated @ rule", @statement) if c.in?('\0', '}', ';')
          break if c == '{'
          jump
        end
        jump
        outer = @stack.last?
        bases = outer ? outer.paths : [Path.new(Set(String).new, Set(String).new, false, false)]
        @stack << Open.new(bases, outer.try(&.star) || false, true, @statement)
      end

      private def variable(name : String) : Nil
        @sheet.variables[name[2..]] = resolve(value)
      end

      private def property(name : String) : Nil
        open = @stack.last? || raise Error.new("Property '#{name}' declared outside of any block", @statement)
        raw = value
        pname = PNAMES[name.downcase]? || return
        v = resolve(raw)
        if NUMERIC.includes?(pname) && !(pname == "Shadowing" && v.downcase.in?("true", "false", "yes", "no"))
          raise Error.new("Missing value for #{pname}", @statement) if v.empty?
          StyleSheet.number(v) || raise Error.new("Invalid value '#{v}' for #{pname}: a number is expected", @statement)
        end
        order = @sheet.next_order
        open.paths.each do |p|
          @sheet.rules << Rule.new(p.names, p.stereotypes, p.unknown, p.depth, open.star, open.media,
            {pname => Declared.new(v, order)}, @statement)
        end
      end

      # A stray `}` closes nothing and is ignored.
      private def close : Nil
        @stack.pop?
      end

      private def value : String
        skip_inline
        while peek == ':'
          jump
        end
        skip_inline
        buf = String::Builder.new
        loop do
          c = peek
          break if c.in?('\0', '\n', '\r', '}')
          if c == ';'
            jump
            break
          end
          if c == '"'
            jump
            while !peek.in?('\0', '"')
              buf << peek
              jump
            end
            jump if peek == '"'
            next
          end
          buf << c
          jump
        end
        buf.to_s.strip
      end

      # A bare name, or a quoted one. A name led by `.` (a stereotype) may
      # hold spaces, and is trimmed.
      private def identifier : String
        if peek == '"'
          jump
          buf = String::Builder.new
          while !peek.in?('\0', '"')
            buf << peek
            jump
          end
          jump if peek == '"'
          return buf.to_s
        end
        dotted = peek == '.'
        buf = String::Builder.new
        loop do
          c = peek
          if c == ' ' && dotted
            buf << c
            jump
            next
          end
          break if c.in?('\0', ' ', '\t', '\n', '\r', '{', '}', ';', ',', ':', '*')
          buf << c
          jump
        end
        dotted ? buf.to_s.strip : buf.to_s
      end

      private def resolve(v : String) : String
        return v unless v.includes?("var(")
        v.gsub(VAR_REF) { |whole, m| @sheet.variables[m[1]]? || whole }
      end

      private def skip_inline : Nil
        while peek.in?(' ', '\t')
          jump
        end
      end

      private def skip_blank_and_comments : Nil
        loop do
          c = peek
          if c.in?(' ', '\t', '\n', '\r')
            jump
          elsif c == '/' && peek(1) == '/'
            while !peek.in?('\0', '\n')
              jump
            end
          elsif c == '/' && peek(1) == '*'
            2.times { jump }
            until_pair('*', '/')
          elsif c == '/' && peek(1) == '\''
            2.times { jump }
            until_pair('\'', '/')
          else
            break
          end
        end
      end

      private def until_pair(a : Char, b : Char) : Nil
        until peek == '\0'
          if peek == a && peek(1) == b
            2.times { jump }
            return
          end
          jump
        end
      end
    end
  end
end
