require "./body_write"

module Burl
  module Verbs
    # text.add_*: `Add text` to the end of a note or of a place in one, or
    # before or after a place (epic RECIPES 2, slice 2; SPEC 4, *The steps
    # that write into a note*). It adds the text every time it runs (Paul,
    # 2026-12-21, REVIEW 2859 Q2: "Adds it at the end every time").
    #
    # One verb per wording, as `NoteMake` has one per format, because a
    # step's words are fixed: where the text goes, whether it is written on
    # the step's line or under it, and whether `with literal` keeps its
    # braces. The step list offers them as one row.
    #
    # It is no MCP tool: `burl_note_append` and `burl_note_insert_lines`
    # already add text for an agent.
    class TextAdd < BodyWrite
      enum Where
        Note
        Place
        Before
        After
      end

      FAMILY         = "text.add"
      SHOWN          = "text.add_note"
      FAMILY_SUMMARY = "Adds text to the end of a note, or to, before or after a place in it, such as " \
                       "heading named \"Log\" in [[Plan]]. The text is a quote, or a block or code fence " \
                       "under the step. End with literal to keep its braces."

      # The formats whose text a step may add to. A rich text note keeps its
      # styles by position, and a recipe note's lines are steps.
      FORMATS = {"markdown", "todotxt", "plain", "code"}

      def self.family?(name : String) : Bool
        name.starts_with?("#{FAMILY}_")
      end

      # Every wording, `under` for a text under the step.
      def self.all : Array(VerbForward)
        Where.values.flat_map do |where|
          [{false, false}, {false, true}, {true, false}, {true, true}].map do |under, literal|
            new(where, under, literal).as(VerbForward)
          end
        end
      end

      getter verb_spec : Spec

      def initialize(@where : Where, @under : Bool, literal : Bool)
        target = if @where.note?
                   Param.new("n", Kind::Note, "The note the text goes to the end of")
                 else
                   Param.new("p", Kind::Text, "The place, as heading named \"Log\" in [[Plan]]")
                 end
        text = Param.new("t", Kind::Text, @under ? "The text block or code fence under the step" : "The text, in quotes")
        shapes = {} of String => BurlRecipe::Shape
        shapes["p"] = BurlRecipe::Shape::Place unless @where.note?
        if @under
          shapes["t"] = literal ? BurlRecipe::Shape::UnderLiteral : BurlRecipe::Shape::Under
        elsif literal
          shapes["t"] = BurlRecipe::Shape::Literal
        end
        name = "#{FAMILY}_#{@where.to_s.downcase}#{"_literal" if literal}#{"_below" if @under}"
        @verb_spec = Spec.new(
          name: name,
          pattern: TextAdd.pattern(@where, @under, literal),
          tool: "burl_#{name.gsub('.', '_')}",
          title: "Add text",
          description: "Add text to a note, #{TextAdd.goes(@where)}.",
          params: @under ? [target, text] : [text, target],
          writes: true,
          result: nil,
          guards: @where.note? ? "n" : nil,
          guards_reason: @where.note? ? nil : "a place names its note, which the step checks once it has found it",
          mcp: false,
          shapes: shapes,
          doc: Doc.new(
            summary: "Adds text to a note, #{TextAdd.goes(@where)}, every time it runs.",
            writes: "The note's body: the lines of the text#{", its braces as typed" if literal}.",
            preview: "The body with the text added."),
        )
      end

      # The step's words.
      def self.pattern(where : Where, under : Bool, literal : Bool) : String
        target = where.note? ? "{n: note}" : "{p: text}"
        joint = where.note? || where.place? ? "to" : where.to_s.downcase
        ending = " with literal" if literal
        under ? "Add text #{joint} #{target}#{ending} {t: text}" : "Add text {t: text} #{joint} #{target}#{ending}"
      end

      # Where the text goes, as a doc says it.
      def self.goes(where : Where) : String
        case where
        in Where::Note   then "at its end"
        in Where::Place  then "at the end of a heading's section or a code block"
        in Where::Before then "before a line or another place in it"
        in Where::After  then "after a line or another place in it"
        end
      end

      def plan(notes : Notes, args : Args) : Plan
        spot = args.place("p") unless @where.note?
        note = writable(notes, spot ? spot.note : args.note(notes, "n"))
        unless FORMATS.includes?(note.format)
          raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note; " \
                            "text goes into a markdown, todo.txt, plain or code note")
        end
        lines = lines_of(notes, note.id)
        at = spot ? place(lines, spot, note) : lines.size
        in_code = note.format == "code" || (@where.place? && !spot.nil? && spot.kind.code?)
        text = (args.fence("t") unless in_code) || args.text("t")
        return Plan.new(note.id, "there is no text to add") if text.empty?
        # An empty last line is where the text goes, as when it is typed at
        # the end of the note.
        if at == lines.size && lines.last?.try(&.[1].empty?)
          lines.pop
          at -= 1
        end
        added = Blocks.split(text)
        if note.format == "markdown" && !in_code
          added = spaced(lines, at, added, under_heading: @where.after? && !spot.nil? && spot.kind.heading?)
        end
        Plan.new(note.id, lines[0, at] + added.map { |line| {nil.as(String?), line} } + lines[at..])
      end

      # The index the text goes in at, for a place.
      private def place(lines : Array(Line), spot : BurlRecipe::Run::Spot, note : Note) : Int32
        own = index_of(lines, spot.line, note)
        return own if @where.before?
        if @where.after?
          return own + 1 if spot.kind.heading?
          return subtasks_end(lines, own) if spot.kind.task?
          return index_of(lines, spot.lines.last? || spot.line, note) + 1
        end
        unless spot.kind.heading? || spot.kind.code?
          word = spot.kind.rows? ? "a table" : BurlRecipe::Linter.a(spot.kind)
          raise Refused.new("Text goes to the end of a note, a heading or a code block. For #{word}, say before or after")
        end
        index_of(lines, spot.inside.last? || spot.line, note) + 1
      end

      # The index after the task at `own` and the lines indented under it.
      private def subtasks_end(lines : Array(Line), own : Int32) : Int32
        depth = indent(lines[own][1])
        (own + 1...lines.size).find { |i| lines[i][1].blank? || indent(lines[i][1]) <= depth } || lines.size
      end

      private def indent(text : String) : Int32
        text.size - text.lstrip.size
      end

      # `added` with the blank lines markdown needs around it. A block stands
      # apart from the text beside it; a quote is one more line, but a
      # sentence next to a table would be read as one of its rows.
      private def spaced(lines : Array(Line), at : Int32, added : Array(String), under_heading : Bool) : Array(String)
        above = at > 0 ? lines[at - 1][1] : ""
        below = lines[at]?.try(&.[1]) || ""
        before = !above.blank? && !under_heading && (@under || (row?(above) && !row?(added.first)))
        after = !below.blank? && (@under || (row?(below) && !row?(added.last)))
        (before ? [""] : [] of String) + added + (after ? [""] : [] of String)
      end

      private def row?(line : String) : Bool
        line.lstrip.starts_with?('|')
      end
    end
  end
end
