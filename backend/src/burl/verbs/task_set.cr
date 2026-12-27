require "./body_write"
require "../markdown_flush"
require "../markdown_tasks"
require "../task_dates"
require "../tasks"

module Burl
  module Verbs
    # Where a task a recipe holds is in its note's lines, and its line read
    # and written in either task grammar (epic RECIPES 2, slice 2).
    module TaskLines
      # The task's place in `lines`: by its line's id, so a step finds it
      # after an earlier one changed its words, and by what it said when a
      # recipe holds no id for it. Raises when the task is not there.
      # `all` is the note's tasks, read from `lines`.
      def self.find(note : Note, lines : Array(BodyWrite::Line), task : BurlRecipe::Task,
                    all : Array(Tasks::Task) = tasks(note, Blocks.join(lines.map(&.[1])))) : Tasks::Task
        found = if id = task.id
                  all.find { |each| lines[each.line][0] == id }
                else
                  all.find { |each| each.raw == task.line }
                end
        found || raise Refused.new("#{task.text} is no longer a task in #{note.title}")
      end

      # Each of `tasks` with the index in `lines` it is on, in their order. The
      # note is parsed once for them all. Raises when one is not there.
      def self.places(note : Note, lines : Array(BodyWrite::Line), tasks : Array(BurlRecipe::Task)) : Array({Int32, BurlRecipe::Task})
        all = tasks(note, Blocks.join(lines.map(&.[1])))
        by_id = all.to_h { |each| {lines[each.line][0], each.line} }
        tasks.map do |task|
          line = task.id ? by_id[task.id]? : all.find(&.raw.== task.line).try(&.line)
          raise Refused.new("#{task.text} is no longer a task in #{note.title}") unless line
          {line, task}
        end
      end

      # The tasks of `lines`, the note's: in a list, a todo.txt note's are the
      # ones its pages keep. A markdown note is read each time, since one of
      # its lines cannot be read without the others.
      def self.all(notes : Notes, note : Note, lines : Array(BodyWrite::Line)) : Array(Tasks::Task)
        if (pages = notes.pages) && note.format == Tasks::FORMAT
          return pages.tasks(note)
        end
        tasks(note, Blocks.join(lines.map(&.[1])))
      end

      # The tasks of `body`, a question's heading left out.
      def self.tasks(note : Note, body : String) : Array(Tasks::Task)
        unless note.format.in?(Tasks::FORMAT, Tasks::MARKDOWN_FORMAT)
          raise Refused.new("#{note.title} is not a todo.txt or markdown note")
        end
        Tasks.of_body(note.id, note.title, body, note.format).reject(&.question)
      end
    end

    # task.set_due and the rest: `Set due of {t: task} to ...`, with
    # priority and status, and `Clear due of {t: task}`, with priority
    # (SPEC 4). A status changes as it does when a person ticks the task:
    # the line gets its dates, and no next line is written for one that
    # repeats (note 2877). They work on a todo.txt line and on a markdown
    # checkbox.
    #
    # They are no MCP tools: `burl_task_edit` and `burl_task_complete` set
    # the same fields for an agent.
    class TaskSet < BodyWrite
      enum Field
        Due
        Priority
        Status
      end

      SET   = "task.set_"
      CLEAR = "task.clear_"
      SHOWN = {SET => "task.set_due", CLEAR => "task.clear_due"}
      # `Set` and `Clear` of a row's cell (`RowSet`) are in the same two rows.
      CELLS   = {"table.set_cell" => SET, "table.clear_cell" => CLEAR}
      SUMMARY = {SET   => "Sets one field of a task, due, priority or status, or one cell of a row, its column in quotes.",
                 CLEAR => "Empties one field of a task, due or priority, or one cell of a row, its column in quotes."}

      VALUE = {Field::Due      => {Kind::Date, "The date, as {today} or 2026-12-31"},
               Field::Priority => {Kind::Text, "One letter, A to Z"},
               Field::Status   => {Kind::Text, "\"done\" or \"open\""}}

      def self.all : Array(VerbForward)
        Field.values.map { |field| new(field, false).as(VerbForward) } +
          [new(Field::Due, true).as(VerbForward), new(Field::Priority, true).as(VerbForward)]
      end

      # The start of the names of the steps one row of the step list stands
      # for, or nil for a verb that is none of these.
      def self.family(name : String) : String?
        CELLS[name]? || {SET, CLEAR}.find { |start| name.starts_with?(start) }
      end

      getter verb_spec : Spec

      def initialize(@field : Field, @clear : Bool)
        word = @field.to_s.downcase
        named = @field.due? ? "due date" : word
        kind, said = VALUE[@field]
        params = [Param.new("t", Kind::Task, "The task to change")]
        params << Param.new("v", kind, said) unless @clear
        name = "#{@clear ? CLEAR : SET}#{word}"
        does = @clear ? "Empties a task's #{named}" : "Sets a task's #{named}"
        @verb_spec = Spec.new(
          name: name,
          pattern: @clear ? "Clear #{word} of {t: task}" : "Set #{word} of {t: task} to {v: #{kind.to_s.downcase}}",
          tool: "burl_#{name.gsub('.', '_')}",
          title: "#{@clear ? "Clear" : "Set"} a task's #{named}",
          description: "#{does}, in todo.txt or markdown.",
          params: params,
          writes: true,
          sent: true,
          result: nil,
          guards_reason: "a task says which note it is in, and the step checks that note itself",
          mcp: false,
          doc: Doc.new(
            summary: "#{does}, in todo.txt or markdown.#{" Done adds the run's day, as a tick does." if @field.status?}",
            writes: "The task's line.",
            preview: "The note's body with the line changed, or nothing when the task has that #{named}."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        item = args.raw["t"]? || raise Refused.new("#{verb_spec.title} takes its task from a recipe step")
        task = BurlRecipe::Task.from_json_any(item) || raise Refused.new("#{verb_spec.title} was given something that is not a task")
        value = @clear ? nil : checked(args.text("v").strip)
        note = writable(notes, task.note)
        lines = lines_of(notes, note.id)
        all = TaskLines.all(notes, note, lines)
        found = TaskLines.find(note, lines, task, all)
        check_order(note, all, found, value) if @field.priority?
        id, before = lines[found.line]
        day = args.raw["_run_today"]?.try(&.as_s?) || TaskDates.today
        after = @field.status? ? ticked(found, id, value == "done", day) : edited(found, value)
        return Plan.new(note.id, "#{task.text} has that #{@field.to_s.downcase}") if after == before
        lines[found.line] = {id, after}
        Plan.new(note.id, lines)
      end

      # `value` as the line holds it. Raises for one the field does not take.
      private def checked(value : String) : String
        case @field
        in Field::Due
          return value if Todotxt.parse_date(value)
          raise Refused.new("\"#{value}\" is no date; write one as 2026-12-31")
        in Field::Priority
          return value.upcase if value.size == 1 && value[0].ascii_letter?
          raise Refused.new("\"#{value}\" is no priority; it is one letter, A to Z")
        in Field::Status
          return value if value.in?("done", "open")
          raise Refused.new("\"#{value}\" is no status; a task is \"done\" or \"open\"")
        end
      end

      private def edited(found : Tasks::Task, value : String?) : String
        # A markdown line's words without its box, which stays as it is.
        todo = found.todo || Todotxt.parse_line(found.raw[found.sentinel.size..])
        todo = @field.due? ? todo.with_due(value) : todo.with_priority(value.try(&.[0]))
        found.sentinel + todo.to_line
      end

      private def ticked(found : Tasks::Task, id : String?, done : Bool, day : String) : String
        return found.raw if found.done == done
        created = TaskDates.minted_on?(id) || day
        if todo = found.todo
          return TaskDates.tick(todo, done, day, created).to_line
        end
        MarkdownFlush.restamp(found.raw, found.done, day) ||
          MarkdownFlush.toggle(found.raw, found.done, day, created) || found.raw
      end

      # A list kept in priority order stays in it, as `burl_task_edit` has
      # it: only an order the note already shows is kept.
      private def check_order(note : Note, all : Array(Tasks::Task), found : Tasks::Task, value : String?) : Nil
        level = all.select { |other| other.parent_line == found.parent_line }
        before = level.compact_map(&.sentinel_todo.priority)
        after = level.compact_map { |other| other.line == found.line ? value.try(&.[0]) : other.sentinel_todo.priority }
        return unless Tasks.breaks_priority_order?(before, after)
        raise Refused.new("the tasks in #{note.title} are in priority order, and #{value} on #{found.text} would break it")
      end
    end
  end
end
