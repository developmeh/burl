require "./body_write"
require "./task_set"

module Burl
  module Verbs
    # text.replace_*: `Replace {p: text} with ...` and `Replace text of` a
    # place or a note (SPEC 4; note 2877). The first puts the text where the
    # thing stood, a heading with its section. The second keeps the thing and
    # replaces what is inside it. The text is a quote, or a block or a code
    # fence under the step, and `with literal` keeps its braces.
    #
    # Lines that stay the same keep their ids. So does a line that is typed
    # over, and a heading when the new text starts with one, so a recipe
    # pinned to that heading follows it (note 2877).
    #
    # They are no MCP tools: `burl_note_set_line` and
    # `burl_note_replace_lines` do this for an agent.
    class TextReplace < BodyWrite
      enum What
        Place
        Text
        Note
      end

      FAMILY         = "text.replace"
      SHOWN          = "text.replace_place"
      FAMILY_SUMMARY = "Puts text where a line, a heading with its section, a table or a code block is, " \
                       "or with text of, in place of what is inside it. The text is a quote, or a block " \
                       "or code fence below the step."

      def self.family?(name : String) : Bool
        name.starts_with?("#{FAMILY}_")
      end

      def self.all : Array(VerbForward)
        What.values.flat_map { |what| [new(what, false).as(VerbForward), new(what, true).as(VerbForward)] }
      end

      getter verb_spec : Spec

      def initialize(@what : What, literal : Bool)
        name = "#{FAMILY}_#{@what.to_s.downcase}#{"_literal" if literal}"
        target = @what.note? ? "{n: note}" : "{p: text}"
        param = if @what.note?
                  Param.new("n", Kind::Note, "The note whose text goes")
                else
                  Param.new("p", Kind::Text, "The place, as heading named \"Log\" in [[Plan]]")
                end
        does = @what.place? ? "Puts text where a place in a note is" : "Puts text in place of what is inside a #{@what.note? ? "note" : "place"}"
        shapes = {} of String => BurlRecipe::Shape
        shapes["p"] = BurlRecipe::Shape::Place unless @what.note?
        shapes["t"] = BurlRecipe::Shape::Literal if literal
        @verb_spec = Spec.new(
          name: name,
          pattern: "Replace #{"text of " unless @what.place?}#{target} with #{"literal " if literal}{t: text}",
          tool: "burl_#{name.gsub('.', '_')}",
          title: "Replace text",
          description: "#{does}.",
          params: [param, Param.new("t", Kind::Text, "The new text")],
          writes: true,
          sent: true,
          result: nil,
          guards: @what.note? ? "n" : nil,
          guards_reason: @what.note? ? nil : "a place names its note, which the step checks once it has found it",
          mcp: false,
          shapes: shapes,
          doc: Doc.new(
            summary: "#{does}#{", its braces as typed" if literal}.",
            writes: "The note's body: the lines that differ.",
            preview: "The body as the step would leave it."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        spot = args.place("p") unless @what.note?
        note = writable(notes, spot ? spot.note : args.note(notes, "n"))
        unless TextAdd::FORMATS.includes?(note.format)
          raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note; " \
                            "text goes into a markdown, todo.txt, plain or code note")
        end
        lines = lines_of(notes, note.id)
        if spot && @what.text? && spot.kind.rows?
          raise Refused.new("what is in a table is its rows; write Replace rows of table named \"...\" to replace them")
        end
        return task_text(note, lines, spot, args.text("t")) if spot && @what.text? && spot.kind.task?
        in_code = note.format == "code" || (@what.text? && !spot.nil? && spot.kind.code?)
        text = (args.fence("t") unless in_code) || args.text("t")
        if text.empty? && spot && own_line?(spot)
          raise Refused.new("there is no text to put there; write Delete to take it away")
        end
        gone = spot ? taken(lines, spot, note) : (0...lines.size)
        added = text.empty? && spot ? [] of String : Blocks.split(text)
        added = added.map { |line| line.blank? ? line : "    #{line}" } if spot && indented?(lines, spot, note)
        fresh = matched(lines[gone], added)
        if spot && keeps_id?(spot, added.first? || "")
          id = lines[gone.begin][0]
          fresh[0] = {id, fresh[0][1]} if fresh[0][0].nil? && fresh.none? { |line| line[0] == id }
        end
        left = lines[0, gone.begin] + fresh + lines[gone.end..]
        return Plan.new(note.id, "it has that text") if left == lines
        Plan.new(note.id, left)
      end

      # Whether the first new line is the thing's own line, typed over.
      private def keeps_id?(spot : BurlRecipe::Run::Spot, first : String) : Bool
        return false unless own_line?(spot)
        return first.matches?(/\A {0,3}\#{1,6}(\s|\z)/) if spot.kind.heading?
        spot.kind.line? || spot.kind.task?
      end

      # Whether the text goes inside an indented code block, which has no
      # fence and four spaces before each line.
      private def indented?(lines : Array(Line), spot : BurlRecipe::Run::Spot, note : Note) : Bool
        return false unless @what.text? && spot.kind.code?
        !lines[index_of(lines, spot.line, note)][1].matches?(/\A {0,3}(`{3,}|~{3,})/)
      end

      # Whether the first line that goes is the one that names the thing.
      private def own_line?(spot : BurlRecipe::Run::Spot) : Bool
        @what.place? || spot.kind.line?
      end

      # The lines the text takes the place of, as the range of their places.
      private def taken(lines : Array(Line), spot : BurlRecipe::Run::Spot, note : Note) : Range(Int32, Int32)
        own = index_of(lines, spot.line, note)
        if @what.place?
          # A task's subtasks stay under what stands in its place.
          return own...own + 1 if spot.kind.task?
          return own...(index_of(lines, spot.lines.last? || spot.line, note) + 1)
        end
        # An empty section or code block: under its own first line.
        return own + 1...own + 1 if spot.inside.empty?
        start = index_of(lines, spot.inside.first, note)
        stop = index_of(lines, spot.inside.last, note) + 1
        # The blank lines under a heading stay.
        while spot.kind.heading? && start < stop && lines[start][1].blank?
          start += 1
        end
        start...stop
      end

      # A task's text, its box, priority and dates left as they are.
      private def task_text(note : Note, lines : Array(Line), spot : BurlRecipe::Run::Spot, text : String) : Plan
        at = index_of(lines, spot.line, note)
        body = Blocks.join(lines.map(&.[1]))
        found = TaskLines.tasks(note, body).find { |task| task.line == at } ||
                raise Refused.new("the task is no longer in #{note.title} as it was read")
        raise Refused.new("a task is one line, and this text is more") if text.includes?('\n')
        raise Refused.new("there is no text to put there; write Delete to take the task away") if text.blank?
        todo = found.todo || Todotxt.parse_line(found.raw[found.sentinel.size..])
        after = todo.with_text(text)
        said = Todotxt.parse_line(after.to_line)
        if said.done != after.done || said.priority != after.priority
          raise Refused.new("\"#{text}\" starts as a tick or a priority does; use Set status or Set priority for those")
        end
        line = found.sentinel + after.to_line
        return Plan.new(note.id, "it has that text") if line == lines[at][1]
        lines[at] = {lines[at][0], line}
        Plan.new(note.id, lines)
      end

      # `added` with the ids of the lines of `old` that say the same, in
      # order: the longest run of them there is.
      private def matched(old : Array(Line), added : Array(String)) : Array(Line)
        head = 0
        while head < old.size && head < added.size && old[head][1] == added[head]
          head += 1
        end
        tail = 0
        most = {old.size, added.size}.min - head
        while tail < most && old[-1 - tail][1] == added[-1 - tail]
          tail += 1
        end
        middle = longest(old[head, old.size - head - tail], added[head, added.size - head - tail])
        old[0, head] + middle + old[old.size - tail, tail]
      end

      # Above this many pairs to compare, a line in the middle of a change
      # is matched to the first one that says the same.
      MOST_PAIRS = 4_000_000

      private def longest(old : Array(Line), added : Array(String)) : Array(Line)
        return in_turn(old, added) if old.size.to_i64 * added.size > MOST_PAIRS
        wide = added.size + 1
        best = Array(Int32).new((old.size + 1) * wide, 0)
        (old.size - 1).downto(0) do |i|
          (added.size - 1).downto(0) do |k|
            best[i * wide + k] = if old[i][1] == added[k]
                                   best[(i + 1) * wide + k + 1] + 1
                                 else
                                   {best[(i + 1) * wide + k], best[i * wide + k + 1]}.max
                                 end
          end
        end
        i = 0
        added.map_with_index do |text, k|
          while i < old.size && old[i][1] != text && best[(i + 1) * wide + k] >= best[i * wide + k + 1]
            i += 1
          end
          same = i < old.size && old[i][1] == text
          i += 1 if same
          {same ? old[i - 1][0] : nil, text}.as(Line)
        end
      end

      private def in_turn(old : Array(Line), added : Array(String)) : Array(Line)
        from = 0
        added.map do |text|
          at = (from...old.size).find { |i| old[i][1] == text }
          from = at + 1 if at
          {at ? old[at][0] : nil, text}.as(Line)
        end
      end
    end
  end
end
