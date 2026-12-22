require "./questions_kept"

module Burl
  module Verbs
    # What the steps that write into a note's body share (epic RECIPES 2,
    # slice 2): each works out the lines it would leave (`#plan`), and this
    # runs, previews and undoes them. A line the step does not touch keeps
    # its id, so remarks and links on it stay.
    abstract class BodyWrite
      include VerbForward

      alias Line = {String?, String}

      # The note a step writes and the lines it would leave, or why it
      # leaves the note as it is. `also` is what the preview says besides, and
      # `others` the lines of each other note the step writes with it.
      record Plan, note : Int64, lines : Array(Line) | String, also : Array(Change) = [] of Change,
        others : Array({Int64, Array(Line)}) = [] of {Int64, Array(Line)}

      # Plans the write and writes nothing. Raises `Refused`.
      abstract def plan(notes : Notes, args : Args) : Plan

      def run(notes : Notes, args : Args) : Done
        done = nil.as(Done?)
        notes.atomically do
          plan = checked_plan(notes, args)
          lines = plan.lines
          if lines.is_a?(String)
            done = Verbs.done(notes, plan.note, [] of Int64, {"note" => plan.note, "rows" => nil})
          else
            books = [{plan.note, lines}] + plan.others
            before = books.map { |id, _| {"note" => id, "rows" => lines_of(notes, id).map(&.to_a)} }
            books.each { |id, written| notes.set_body_lines(id, written) }
            done = Verbs.done(notes, plan.note, books.map(&.[0]), before[0].merge({"others" => before[1..]}))
          end
        end
        done.not_nil!
      end

      # Each note as it was, under its lines' own ids.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        return unless data["rows"].as_a?
        notes.atomically do
          ([data] + (data["others"]?.try(&.as_a) || [] of JSON::Any)).each do |book|
            rows = book["rows"].as_a.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} }
            notes.set_body_lines(book["note"].as_i64, rows)
          end
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        plan = checked_plan(notes, args)
        lines = plan.lines
        note = notes.find(plan.note).not_nil!
        return Preview.new([] of Change, [] of String, ["#{note.title}: #{lines}"]) if lines.is_a?(String)
        bodies, tables = [] of Change, [] of Change
        ([{plan.note, lines}] + plan.others).each do |id, left|
          book = notes.find(id).not_nil!
          bodies << Change.new(id, "body", book.body, Blocks.join(left.map(&.[1])))
          Recipe::TableRefs.losing(notes, book, left).each { |recipe, table| tables << Change.new(id, "table", table, recipe) }
        end
        Preview.new(bodies + plan.also + tables, [] of String)
      end

      # The plan, once it leaves each question of its notes as it is
      # (`QuestionsKept`).
      private def checked_plan(notes : Notes, args : Args) : Plan
        plan = plan(notes, args)
        lines = plan.lines
        return plan if lines.is_a?(String)
        ([{plan.note, lines}] + plan.others).each do |id, left|
          note = notes.find(id).not_nil!
          QuestionsKept.check!(note.title, lines_of(notes, id), left) if note.format == "markdown"
        end
        plan
      end

      # Note `id`, when a step may write its body.
      protected def writable(notes : Notes, id : Int64) : Note
        note = notes.find(id) || raise Refused.new("No note with id #{id}")
        raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
        note
      end

      # Raises for a note whose text a step does not delete, as rich text or a
      # recipe.
      protected def check_format!(note : Note) : Nil
        return if TextAdd::FORMATS.includes?(note.format)
        raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note; " \
                          "text is deleted from a markdown, todo.txt, plain or code note")
      end

      protected def lines_of(notes : Notes, id : Int64) : Array(Line)
        notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
      end

      # Where line `id` is in `lines`. The run found the place before this
      # write began, so a line that has gone since stops the step.
      protected def index_of(lines : Array(Line), id : String, note : Note) : Int32
        lines.index { |line| line[0] == id } ||
          raise Refused.new("#{note.title} changed while the run was going, so the place to write is gone")
      end

      # The index after the line at `own` and the lines indented under it: a
      # task with its subtasks.
      protected def indented_end(lines : Array(Line), own : Int32) : Int32
        depth = indent(lines[own][1])
        (own + 1...lines.size).find { |i| lines[i][1].blank? || indent(lines[i][1]) <= depth } || lines.size
      end

      # `gone`, the lines a heading, a code block, a table or a line takes with
      # it, and the blank line after it when there is one before it too, or
      # the two would stand together.
      protected def with_blank(note : Note, lines : Array(Line), gone : Range(Int32, Int32)) : Range(Int32, Int32)
        return gone unless note.format == "markdown"
        apart = gone.begin == 0 || lines[gone.begin - 1][1].blank?
        apart && lines[gone.end]?.try(&.[1].blank?) ? gone.begin...(gone.end + 1) : gone
      end

      # `things` in the order of their lines, one inside another left out: it
      # goes with that one. The block gives a thing's lines, which are inside
      # another's or apart from them, never across their end.
      protected def outermost(things : Array(T), & : T -> Range(Int32, Int32)) : Array(T) forall T
        reached = 0
        things.map { |thing| {thing, yield thing} }.sort_by!(&.[1].begin).compact_map do |thing, lines|
          next if lines.begin < reached
          reached = lines.end
          thing
        end
      end

      private def indent(text : String) : Int32
        text.size - text.lstrip.size
      end
    end
  end
end
