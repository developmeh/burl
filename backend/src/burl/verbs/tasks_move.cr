require "../tasks"

module Burl
  module Verbs
    # tasks.move: `Move {t: tasks} to {n: note}` (plan 430, RL5; REVIEW
    # 2150 item 1). A recipe's set step runs it once per task, all inside
    # one write, passing the task as the hidden argument `_item` (RL4's
    # per-item loop): the task's line leaves its todo.txt note, with every
    # line indented under it, and is appended to the end of `n`.
    #
    # A task already in `n` -- one whose text, completion, priority and
    # dates aside, a task of `n` already has (ADR-0064, ruling 7) -- is
    # left where it is, and its preview is empty, so the run says it was
    # already there (ruling 8). A task whose line is no longer in its note
    # as it was read is refused: the line changed while the run was going,
    # and the whole step is taken back with it.
    #
    # Not an MCP tool: it takes a recipe's task, which no tool can name.
    # `burl_task_move_to_note` moves a project's tasks for an agent.
    class TasksMove
      include VerbForward

      SPEC = Spec.new(
        name: "tasks.move",
        pattern: "Move {t: tasks} to {n: note}",
        tool: "burl_tasks_move",
        title: "Move tasks to a note",
        description: "Move each task, with the lines indented under it, from its " \
                     "#{Tasks::FORMAT} note to the end of another.",
        params: [
          Param.new("t", Kind::Tasks, "The tasks to move"),
          Param.new("n", Kind::Note, "The #{Tasks::FORMAT} note to append them to"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        # A recipe reaches it through burl's own verb text, which calls
        # tasks.move_one per task (plan 430, RL8 unit 4b1).
        recipe: false,
        mcp: false,
        doc: Doc.new(
          summary: "Moves tasks, each with its subtasks, from their todo.txt note to the end " \
                   "of another. A task already there stays where it is.",
          writes: "Each task's note and the target: the task leaves the first and is " \
                  "appended to the second, where its lines get new line ids.",
          preview: "Both bodies as each task's move would leave them, or nothing for a task " \
                   "already there."),
      )

      def verb_spec : Spec
        SPEC
      end

      def lines_only? : Bool
        true
      end

      def run(notes : Notes, args : Args) : Done
        done = nil.as(Done?)
        notes.atomically do
          task, from, to = read(notes, args)
          pages = notes.pages
          done = pages ? run_paged(notes, pages, task, from, to) : run_whole(notes, task, from, to)
        end
        done.not_nil!
      end

      private def run_whole(notes : Notes, task : BurlRecipe::Task, from : Int64, to : Int64) : Done
        plan = plan(notes, task, from, to) || return LineRuns.nothing(notes, to)
        LineRuns.write(notes, to, [{from, LineRuns.of(notes, from), plan[0]}, {to, LineRuns.of(notes, to), plan[1]}])
      end

      # `#run_whole` on a list's pages: the same lines go and come, in place.
      private def run_paged(notes : Notes, pages : Pages, task : BurlRecipe::Task, from : Int64, to : Int64) : Done
        return LineRuns.nothing(notes, to) if from == to || pages.task?(to, task.text)
        size = pages.size(from)
        at = pages.index(from, task.line) || changed!(pages.head(from), task)
        last = last_under(task, at, size) { |i| pages.text(from, i) }
        moved = (at..last).map { |i| pages.text(from, i) }
        left = moved.size == size ? [""] : [] of String
        foot, gone = pages.size(to), 0
        foot, gone = 0, foot if pages.blank?(to)
        pages.splice(to, [{from, at, moved.size, left}, {to, foot, gone, moved}])
      end

      # Both notes as they were, under their lines' own ids.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        LineRuns.undo(notes, undo)
      end

      # A plan asks this once for each task of a list, so inside its pages
      # nothing here may load or copy either note whole (note 2897 unit 5).
      def preview(notes : Notes, args : Args) : Preview
        task, from, to = read(notes, args)
        pages = notes.pages
        changes = pages ? paged(pages, task, from, to) : whole(notes, task, from, to)
        unless changes
          return Preview.new([] of Change, [] of String, ["#{task.text}: already in #{notes.head(to).not_nil!.title}"])
        end
        Preview.new(changes, ["the moved lines' new line ids in note #{to}"])
      end

      # Both bodies as the move would leave them, from both notes' lines; nil
      # when the task is already in the target.
      private def whole(notes : Notes, task : BurlRecipe::Task, from : Int64, to : Int64) : Array(Change)?
        plan = plan(notes, task, from, to) || return nil
        [LineRuns.change(from, LineRuns.of(notes, from), plan[0]),
         LineRuns.change(to, LineRuns.of(notes, to), plan[1])]
      end

      # `#whole`, with the same answer, from a plan's pages, where no preview
      # changes a line: the task's run leaves `from` and comes at the foot of
      # `to`. As `LineRuns.change` says it, a note left as one blank line
      # shows none, so all it had went; so do a target's blank lines, which
      # the move writes over.
      private def paged(pages : Pages, task : BurlRecipe::Task, from : Int64, to : Int64) : Array(Change)?
        return nil if from == to || pages.task?(to, task.text)
        size = pages.size(from)
        at = pages.place(from, task.line) || changed!(pages.head(from), task)
        last = last_under(task, at, size) { |i| pages.text(from, i) }
        moved = (at..last).map { |i| pages.text(from, i) }
        went = moved
        if size - moved.size == 1 && pages.text(from, at == 0 ? size - 1 : 0).empty?
          at, went = 0, (0...size).map { |i| pages.text(from, i) }
        end
        foot, gone = pages.size(to), [] of String
        if pages.blank?(to)
          gone = Array.new(foot, "") if foot > 1
          foot = 0
        end
        [Change.new(from, "body", nil, nil, runs: [LineRuns::LineRun.new(at, went, [] of String)]),
         Change.new(to, "body", nil, nil, runs: [LineRuns::LineRun.new(foot, gone, moved)])]
      end

      private def read(notes : Notes, args : Args) : {BurlRecipe::Task, Int64, Int64}
        item = args.raw["t"]? || args.raw["_item"]? || raise Refused.new("Move takes its tasks from a recipe step")
        task = BurlRecipe::Task.from_json_any(item) || raise Refused.new("Move was given something that is not a task")
        to = args.note(notes, "n")
        from = task.note
        {from, to}.each do |id|
          note = notes.head(id) || raise Refused.new("No note with id #{id}")
          raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
          raise Refused.new("#{note.title} is not a todo.txt note") unless note.format == Tasks::FORMAT
        end
        {task, from, to}
      end

      # Both notes' rows after the move, or nil when the task is already in
      # the target. Raises when the task's line is no longer in its note.
      private def plan(notes : Notes, task : BurlRecipe::Task, from : Int64, to : Int64) : {Array({String?, String}), Array({String?, String})}?
        return nil if from == to || LineRuns.task?(notes, to, task.text)
        target = LineRuns.of(notes, to)
        rows = LineRuns.of(notes, from)
        at = rows.index { |(_, text)| text == task.line }
        changed!(notes.head(from), task) unless at
        last = last_under(task, at, rows.size) { |i| rows[i][1] }
        moved = (at..last).map { |i| {nil.as(String?), rows[i][1]} }
        from_rows = rows.each_with_index.reject { |_, i| (at..last).includes?(i) }.map(&.[0]).to_a
        from_rows = [{nil.as(String?), ""}] if from_rows.empty?
        target = [] of {String?, String} if target.all? { |(_, text)| text.empty? }
        {from_rows, target + moved}
      end

      private def changed!(from : Note?, task : BurlRecipe::Task) : NoReturn
        raise Refused.new("#{task.text} changed in #{from.try(&.title)} while the run was going")
      end

      # The last line under the task at `at` of `size` lines, which the block
      # reads: every line indented further, up to a blank one.
      private def last_under(task : BurlRecipe::Task, at : Int32, size : Int32, & : Int32 -> String) : Int32
        last = at
        indent = task.line.size - task.line.lstrip.size
        (at + 1...size).each do |i|
          text = yield i
          break if text.strip.empty? || text.size - text.lstrip.size <= indent
          last = i
        end
        last
      end
    end
  end
end

module Burl
  module Verbs
    # tasks.move_one: `Move {t: task} to {n: note}` (plan 430, RL8 unit 4a;
    # Paul, REVIEW 2468 item 5: "As written above"). It moves one task as
    # tasks.move moves each task of a list, with the same preview, refusal
    # and undo: a verb's clause for one item uses it, and goes through a
    # list by calling itself with the rest (form A). The task comes in its
    # slot `t`, not as `_item`.
    class TasksMoveOne < TasksMove
      SPEC = Spec.new(
        name: "tasks.move_one",
        pattern: "Move {t: task} to {n: note}",
        tool: "burl_tasks_move_one",
        title: "Move a task to a note",
        description: "Move one task, with the lines indented under it, from its " \
                     "#{Tasks::FORMAT} note to the end of another.",
        params: [
          Param.new("t", Kind::Task, "The task to move"),
          Param.new("n", Kind::Note, "The #{Tasks::FORMAT} note to append it to"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        mcp: false,
        doc: Doc.new(
          summary: "Moves one task, with its subtasks, from its todo.txt note to the end of " \
                   "another. A task already there stays where it is.",
          writes: "The task's note and the target: the task leaves the first and is appended " \
                  "to the second, where its lines get new line ids.",
          preview: "Both bodies as the move would leave them, or nothing for a task already there."),
      )

      def verb_spec : Spec
        SPEC
      end
    end
  end
end
