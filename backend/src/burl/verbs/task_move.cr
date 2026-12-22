require "../tasks"

module Burl
  module Verbs
    # task.move: a project's open tasks, moved from one todo.txt note to
    # another (plan 430, slice 1b; mechanics ruled by burl-coordinator,
    # 2026-11-18).
    #
    # It takes the top-level open tasks carrying `+<project>`, each with
    # every line indented under it (done subtasks too, as
    # `burl_task_move` carries a subtree), and appends them to the end of
    # the target in their order. It leaves a done task, which is the
    # source's log of what was done there, and a matching task under a
    # parent that does not match, which would have to be re-parented to
    # move; the preview names each. Zero matches moves nothing and is not
    # a refusal, because a daily recipe often finds nothing to carry.
    class TaskMove
      include VerbForward

      SPEC = Spec.new(
        name: "task.move",
        pattern: "Move open tasks of {project: text} from {from: note} to {to: note}",
        tool: "burl_task_move_to_note",
        title: "Move a project's open tasks to another note",
        description: "Move every open top-level task carrying +project from one " \
                     "#{Tasks::FORMAT} note to the end of another, each with the lines " \
                     "indented under it, in their order. A done task stays where it is, and " \
                     "so does a matching task nested under a task that does not match. " \
                     "Both notes must be #{Tasks::FORMAT} notes, different, and not archived. " \
                     "project is named without its +, matched exactly. Nothing matching is " \
                     "not an error: nothing moves. The moved lines get new line ids in the " \
                     "target, since a line id belongs to its note.",
        params: [
          Param.new("project", Kind::Text, "The project, without its +"),
          Param.new("from", Kind::Note, "The #{Tasks::FORMAT} note to take the tasks from"),
          Param.new("to", Kind::Note, "The #{Tasks::FORMAT} note to append them to"),
        ],
        writes: true,
        result: nil,
        guards: "from",
        # A recipe's `Move open tasks of` is burl's own verb text, which
        # reads the tasks and calls Move (plan 430, RL8 unit 4b2); the MCP
        # tool keeps this verb.
        recipe: false,
        doc: Doc.new(
          summary: "Moves a project's open tasks, with their subtasks, from one todo.txt " \
                   "note to the end of another.",
          writes: "Both notes' bodies: the tasks leave the first and are appended to the " \
                  "second, where their lines get new line ids.",
          preview: "Both bodies as the move would leave them, and each matching task it " \
                   "leaves behind, with why."),
      )

      def verb_spec : Spec
        SPEC
      end

      def run(notes : Notes, args : Args) : Done
        project, from, to = read(notes, args)
        # Nothing to move opens no write window: an empty one still
        # commits, and a daily recipe that finds nothing must leave the
        # file as it was. The plan is read again inside the window, so a
        # write landing between the two cannot be undone by this one.
        nothing = {"from" => from, "to" => to, "from_rows" => nil, "to_rows" => nil}
        return Verbs.done(notes, to, [] of Int64, nothing) if plan(notes, project, from, to).moved.empty?
        done = nil.as(Done?)
        notes.atomically do
          plan = plan(notes, project, from, to)
          if plan.moved.empty?
            done = Verbs.done(notes, to, [] of Int64, nothing)
          else
            # Both notes' lines as they stood, ids and all, so the undo
            # puts the moved lines back under the ids they had.
            from_rows, to_rows = rows_of(notes, from), rows_of(notes, to)
            notes.set_body_lines(from, plan.from_rows)
            notes.set_body_lines(to, plan.to_rows)
            done = Verbs.done(notes, to, [from, to], {"from" => from, "to" => to,
                                                      "from_rows" => from_rows.map(&.to_a), "to_rows" => to_rows.map(&.to_a)})
          end
        end
        done.not_nil!
      end

      # Both notes back as they were before the move, under the lines' own
      # ids: the moved lines leave the target and return to the source.
      # The returned lines get their writer anew in `line_attributions`
      # (plan 430 backlog (d)); their text and ids are as they were.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        data = undo["data"]
        return if data["from_rows"].raw.nil?
        notes.atomically do
          {"from", "to"}.each do |side|
            rows = data["#{side}_rows"].as_a.map { |r| row = r.as_a; {row[0].as_s?, row[1].as_s} }
            notes.set_body_lines(data[side].as_i64, rows)
          end
        end
      end

      private def rows_of(notes : Notes, id : Int64) : Array({String?, String})
        notes.blocks.of(id).map { |b| {b.stable_id.as(String?), b.text} }
      end

      def preview(notes : Notes, args : Args) : Preview
        project, from, to = read(notes, args)
        plan = plan(notes, project, from, to)
        changes = [] of Change
        unless plan.moved.empty?
          changes << Change.new(from, "body", notes.find(from).try(&.body), Blocks.join(plan.from_rows.map(&.[1])))
          changes << Change.new(to, "body", notes.find(to).try(&.body), Blocks.join(plan.to_rows.map(&.[1])))
        end
        Preview.new(changes, ["the moved lines' new line ids in note #{to}"], plan.kept)
      end

      # The arguments, read and checked before anything is planned.
      private def read(notes : Notes, args : Args) : {String, Int64, Int64}
        project = args.text("project").lchop('+')
        from = args.note(notes, "from")
        to = args.note(notes, "to")
        raise Refused.new("from and to are both note #{from}; name two notes") if from == to
        {from, to}.each do |id|
          note = notes.find(id).not_nil!
          if note.read_only?
            raise Refused.new("note #{id} (#{note.title.inspect}) is #{note.read_only_word}, so it is read-only; nothing was moved")
          end
          unless note.format == Tasks::FORMAT
            raise Refused.new("note #{id} (#{note.title.inspect}) has format #{note.format.inspect}; " \
                              "task.move takes #{Tasks::FORMAT} notes only, because a markdown task " \
                              "can wrap and nest, so one line is not one task")
          end
        end
        {project, from, to}
      end

      # What the move would do: the line spans it takes, both notes' rows
      # after it, and what it leaves, with why.
      record Plan, moved : Array(Range(Int32, Int32)), from_rows : Array({String?, String}),
        to_rows : Array({String?, String}), kept : Array(String)

      private def plan(notes : Notes, project : String, from : Int64, to : Int64) : Plan
        source = notes.find(from).not_nil!
        tasks = Tasks.of_body(source.id, source.title, source.body, source.format)
        moved = [] of Range(Int32, Int32)
        kept = [] of String
        tasks.each do |task|
          todo = task.todo || next
          next unless todo.projects.includes?(project)
          # A line inside a subtree already taken moves with it, done or
          # not, so it is neither taken again nor reported as staying
          # (burl-support's F1). Tasks come in line order, so a parent's
          # range is in `moved` before its children are read.
          next if moved.any?(&.includes?(task.line))
          if todo.done
            kept << "line #{task.line} is done, so it stays as #{source.title.inspect}'s record: #{todo.text.inspect}"
          elsif task.depth > 0
            kept << "line #{task.line} sits under line #{task.parent_line}, which is not moved, " \
                    "so moving it alone would re-parent it: #{todo.text.inspect}"
          else
            moved << (task.line..subtree_end(tasks, task))
          end
        end
        rows = notes.blocks.of(from).map { |b| {b.stable_id.as(String?), b.text} }
        taken = moved.flat_map(&.to_a).to_set
        from_rows = rows.each_with_index.reject { |_, i| taken.includes?(i) }.map(&.[0]).to_a
        from_rows = [{nil.as(String?), ""}] if from_rows.empty?
        target = notes.blocks.of(to).map { |b| {b.stable_id.as(String?), b.text} }
        target = [] of {String?, String} if target.all? { |(_, text)| text.empty? }
        appended = moved.flat_map(&.to_a).map { |i| {nil.as(String?), rows[i][1]} }
        Plan.new(moved, from_rows, target + appended, kept)
      end

      # The last line of `task`'s subtree: the last task below it that is
      # deeper, before the next one at its depth or above.
      private def subtree_end(tasks : Array(Tasks::Task), task : Tasks::Task) : Int32
        last = task.line
        tasks.each do |found|
          next if found.line <= task.line
          break if found.depth <= task.depth
          last = found.line
        end
        last
      end
    end
  end
end
