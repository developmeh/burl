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
      # leaves the note as it is. `also` is what the preview says besides.
      record Plan, note : Int64, lines : Array(Line) | String, also : Array(Change) = [] of Change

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
            before = lines_of(notes, plan.note)
            notes.set_body_lines(plan.note, lines)
            done = Verbs.done(notes, plan.note, [plan.note], {"note" => plan.note, "rows" => before.map(&.to_a)})
          end
        end
        done.not_nil!
      end

      # The note as it was, under its lines' own ids.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        rows = undo["data"]["rows"].as_a? || return
        notes.atomically do
          notes.set_body_lines(undo["data"]["note"].as_i64, rows.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} })
        end
      end

      def preview(notes : Notes, args : Args) : Preview
        plan = checked_plan(notes, args)
        lines = plan.lines
        note = notes.find(plan.note).not_nil!
        return Preview.new([] of Change, [] of String, ["#{note.title}: #{lines}"]) if lines.is_a?(String)
        tables = Recipe::TableRefs.losing(notes, note, lines).map { |recipe, table| Change.new(note.id, "table", table, recipe) }
        Preview.new([Change.new(plan.note, "body", note.body, Blocks.join(lines.map(&.[1])))] + plan.also + tables, [] of String)
      end

      # The plan, once it leaves each question of the note as it is
      # (`QuestionsKept`).
      private def checked_plan(notes : Notes, args : Args) : Plan
        plan = plan(notes, args)
        lines = plan.lines
        return plan if lines.is_a?(String)
        note = notes.find(plan.note).not_nil!
        QuestionsKept.check!(note.title, lines_of(notes, note.id), lines) if note.format == "markdown"
        plan
      end

      # Note `id`, when a step may write its body.
      protected def writable(notes : Notes, id : Int64) : Note
        note = notes.find(id) || raise Refused.new("No note with id #{id}")
        raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
        note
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

      private def indent(text : String) : Int32
        text.size - text.lstrip.size
      end
    end
  end
end
