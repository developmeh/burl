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

      def run(notes : Notes, args : Args) : Done
        done = nil.as(Done?)
        notes.atomically do
          task, from, to = read(notes, args)
          plan = plan(notes, task, from, to)
          if plan.nil?
            done = Verbs.done(notes, to, [] of Int64, {"from" => from, "to" => to, "from_rows" => nil, "to_rows" => nil})
          else
            from_rows, to_rows = rows_of(notes, from), rows_of(notes, to)
            notes.set_body_lines(from, plan[0])
            notes.set_body_lines(to, plan[1])
            done = Verbs.done(notes, to, [from, to], {"from" => from, "to" => to,
                                                      "from_rows" => from_rows.map(&.to_a), "to_rows" => to_rows.map(&.to_a)})
          end
        end
        done.not_nil!
      end

      # Both notes as they were, under their lines' own ids: task.move's
      # undo, whose record this shares.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        TaskMove.new.undo(notes, undo)
      end

      def preview(notes : Notes, args : Args) : Preview
        task, from, to = read(notes, args)
        plan = plan(notes, task, from, to)
        target = notes.find(to).not_nil!.title
        return Preview.new([] of Change, [] of String, ["#{task.text}: already in #{target}"]) unless plan
        changes = [
          Change.new(from, "body", notes.find(from).try(&.body), Blocks.join(plan[0].map(&.[1]))),
          Change.new(to, "body", notes.find(to).try(&.body), Blocks.join(plan[1].map(&.[1]))),
        ]
        Preview.new(changes, ["the moved lines' new line ids in note #{to}"])
      end

      private def read(notes : Notes, args : Args) : {BurlRecipe::Task, Int64, Int64}
        item = args.raw["t"]? || args.raw["_item"]? || raise Refused.new("Move takes its tasks from a recipe step")
        task = BurlRecipe::Task.from_json_any(item) || raise Refused.new("Move was given something that is not a task")
        to = args.note(notes, "n")
        from = task.note
        {from, to}.each do |id|
          note = notes.find(id) || raise Refused.new("No note with id #{id}")
          raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
          raise Refused.new("#{note.title} is not a todo.txt note") unless note.format == Tasks::FORMAT
        end
        {task, from, to}
      end

      # Both notes' rows after the move, or nil when the task is already in
      # the target. Raises when the task's line is no longer in its note.
      private def plan(notes : Notes, task : BurlRecipe::Task, from : Int64, to : Int64) : {Array({String?, String}), Array({String?, String})}?
        target = rows_of(notes, to)
        return nil if from == to
        return nil if target.any? { |(_, text)| BurlRecipe::TaskSets.task(to, text).try(&.text) == task.text }
        rows = rows_of(notes, from)
        at = rows.index { |(_, text)| text == task.line }
        unless at
          raise Refused.new("#{task.text} changed in #{notes.find(from).try(&.title)} while the run was going")
        end
        last = at
        indent = task.line.size - task.line.lstrip.size
        (at + 1...rows.size).each do |i|
          text = rows[i][1]
          break if text.strip.empty? || text.size - text.lstrip.size <= indent
          last = i
        end
        moved = (at..last).map { |i| {nil.as(String?), rows[i][1]} }
        from_rows = rows.each_with_index.reject { |_, i| (at..last).includes?(i) }.map(&.[0]).to_a
        from_rows = [{nil.as(String?), ""}] if from_rows.empty?
        target = [] of {String?, String} if target.all? { |(_, text)| text.empty? }
        {from_rows, target + moved}
      end

      private def rows_of(notes : Notes, id : Int64) : Array({String?, String})
        notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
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
