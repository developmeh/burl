require "./body_write"
require "./task_set"

module Burl
  module Verbs
    # tasks.move_in and tasks.move_before: `Move {t: tasks} to {p: text}`, the
    # end of a heading's section, and `Move {t: tasks} before {p: text}`,
    # another task (SPEC 4; note 2898). Each takes a list whole, so a note is
    # written once, or one task.
    #
    # A task goes with the lines indented under it, at the depth of the
    # place. One that is in the section already, or right before that task,
    # stays where it stands. There is no `after`: a list would come out
    # backward, one task at a time.
    #
    # They are no MCP tools: `burl_task_move` and `burl_board_move` move one
    # for an agent.
    class TasksPlace < BodyWrite
      FAMILY         = "tasks.move_"
      SHOWN          = "tasks.move_in"
      FAMILY_SUMMARY = "Moves tasks, each with the lines under it, to the end of a heading's section, " \
                       "such as heading named \"Done\" in [[Board]], or before another task."
      NAMES = {"tasks.move_in", "tasks.move_in_one", "tasks.move_before", "tasks.move_before_one"}

      def self.all : Array(VerbForward)
        [{false, true}, {false, false}, {true, true}, {true, false}].map { |before, many| new(before, many).as(VerbForward) }
      end

      # A task's lines as they stand in their note, and the task's own words.
      private record Block, note : Int64, lines : Range(Int32, Int32), text : String

      getter verb_spec : Spec

      def initialize(@before : Bool, @many : Bool)
        name = "tasks.move_#{@before ? "before" : "in"}#{"_one" unless @many}"
        goes = @before ? "before another task" : "to the end of a heading's section"
        what = @many ? "tasks" : "task"
        example = @before ? "task like \"Pay*\" in [[Inbox]]" : "heading named \"Done\" in [[Board]]"
        @verb_spec = Spec.new(
          name: name,
          pattern: "Move {t: #{what}} #{@before ? "before" : "to"} {p: text}",
          tool: "burl_#{name.gsub('.', '_')}",
          title: "Move tasks #{goes}",
          description: "Move #{@many ? "tasks" : "a task"}, with the lines indented under #{@many ? "each" : "it"}, #{goes}.",
          params: [
            Param.new("t", @many ? Kind::Tasks : Kind::Task, @many ? "The tasks to move" : "The task to move"),
            Param.new("p", Kind::Text, "The place, as #{example}"),
          ],
          writes: true,
          result: nil,
          guards: nil,
          guards_reason: "the place and each task say which notes, and the step checks those itself",
          mcp: false,
          shapes: {"p" => BurlRecipe::Shape::Place},
          doc: Doc.new(
            summary: "Moves #{@many ? "tasks, each" : "a task"} with the lines under it, #{goes}.",
            writes: "The lines of each note a task goes from or to.",
            preview: "Each task that would move, and the bodies as the step would leave them."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        spot = args.place("p")
        goal = writable(notes, spot.note)
        check_place!(spot)
        books = {goal.id => lines_of(notes, goal.id)}
        blocks = blocks(notes, goal, tasks(args), books)
        at = index(books[goal.id], spot, goal)
        blocks = blocks.reject { |block| block.note == goal.id && there?(block, spot, books[goal.id], goal) } unless @before
        return Plan.new(goal.id, "the tasks are there already") if blocks.empty?
        check_itself!(blocks, goal, at) if @before
        left = placed(blocks, goal, at, books)
        others = left.reject(goal.id).to_a.reject { |id, lines| lines == books[id] }
        return Plan.new(goal.id, "the tasks are there already") if left[goal.id] == books[goal.id] && others.empty?
        Plan.new(goal.id, left[goal.id], moved(blocks, goal, spot, books[goal.id]), others)
      end

      private def check_place!(spot : BurlRecipe::Run::Spot) : Nil
        if @before
          return if spot.kind.task?
          raise Refused.new("Tasks go before a task. To put them in a section, say to heading named \"...\"")
        end
        return if spot.kind.heading?
        raise Refused.new("Tasks go to a heading. To put them beside a task, say before")
      end

      private def tasks(args : Args) : Array(BurlRecipe::Task)
        given = args.raw["t"]? || raise Refused.new("Move takes its tasks from a recipe step")
        (given.as_a? || [given]).map do |item|
          BurlRecipe::Task.from_json_any(item) || raise Refused.new("Move was given something that is not a task")
        end
      end

      # Each task's lines, in the list's order, one under another in the list
      # left out: it goes with that one. Reads each note once, into `books`.
      private def blocks(notes : Notes, goal : Note, tasks : Array(BurlRecipe::Task), books : Hash(Int64, Array(Line))) : Array(Block)
        found = tasks.group_by(&.note).flat_map do |id, own|
          note = writable(notes, id)
          unless note.format == goal.format
            raise Refused.new("#{note.title} is a #{Verbs.format_word(note.format)} note and #{goal.title} is a " \
                              "#{Verbs.format_word(goal.format)} note; tasks move between notes of one kind")
          end
          lines = books[id] ||= lines_of(notes, id)
          all = TaskLines.tasks(note, Blocks.join(lines.map(&.[1])))
          by_id = all.to_h { |each| {lines[each.line][0], each.line} }
          own.map do |task|
            line = task.id ? by_id[task.id]? : all.find(&.raw.== task.line).try(&.line)
            raise Refused.new("#{task.text} is no longer a task in #{note.title}") unless line
            {task, Block.new(id, line...indented_end(lines, line), task.text)}
          end
        end.to_h
        blocks = tasks.map { |task| found[task] }.uniq!
        heads = blocks.group_by(&.note).transform_values { |own| outer(own.map(&.lines)) }
        blocks.select { |block| heads[block.note].includes?(block.lines.begin) }
      end

      # Where the ranges begin that are inside no other: one is inside another
      # or apart from it, never across its end.
      private def outer(ranges : Array(Range(Int32, Int32))) : Set(Int32)
        reached = 0
        ranges.sort_by(&.begin).compact_map do |range|
          next if range.begin < reached
          reached = range.end
          range.begin
        end.to_set
      end

      # The index in the goal's lines that the tasks go in at.
      private def index(lines : Array(Line), spot : BurlRecipe::Run::Spot, goal : Note) : Int32
        return index_of(lines, spot.line, goal) if @before
        index_of(lines, spot.inside.last? || spot.line, goal) + 1
      end

      private def there?(block : Block, spot : BurlRecipe::Run::Spot, lines : Array(Line), goal : Note) : Bool
        block.lines.begin > index_of(lines, spot.line, goal) && block.lines.begin < index(lines, spot, goal)
      end

      private def check_itself!(blocks : Array(Block), goal : Note, at : Int32) : Nil
        blocks.each do |block|
          next unless block.note == goal.id && block.lines.includes?(at)
          raise Refused.new("#{block.text} cannot go before itself or a task under it")
        end
      end

      # Each note's lines once the blocks have gone from where they were and
      # stand at `at` in the goal. A line keeps its id in its own note.
      private def placed(blocks : Array(Block), goal : Note, at : Int32, books : Hash(Int64, Array(Line))) : Hash(Int64, Array(Line))
        gone = blocks.group_by(&.note).transform_values { |own| own.flat_map(&.lines.to_a).to_set }
        depth = @before ? indent_of(books[goal.id][at][1]) : ""
        brought = blocks.flat_map do |block|
          lines = books[block.note][block.lines]
          own = indent_of(lines[0][1]).size
          lines.map { |id, text| {block.note == goal.id ? id : nil, depth + text[own..]} }
        end
        books.to_h do |id, lines|
          taken = gone[id]? || Set(Int32).new
          kept = ->(range : Range(Int32, Int32)) { range.reject { |i| taken.includes?(i) }.map { |i| lines[i] } }
          if id == goal.id
            above = kept.call(0...at)
            above += [{nil.as(String?), ""}] if apart?(above)
            {id, above + brought + kept.call(at...lines.size)}
          else
            left = kept.call(0...lines.size)
            {id, left.empty? ? [{nil.as(String?), ""}] : left}
          end
        end
      end

      # Whether a blank line goes above tasks at the end of a section: when
      # its last line is a text of its own, and no list.
      private def apart?(above : Array(Line)) : Bool
        return false if @before
        last = above.last?.try(&.[1]) || return false
        !last.blank? && !last.matches?(/\A(\s|[-*+]\s|\d{1,9}[.)]\s|\#{1,6}(\s|\z))/)
      end

      private def indent_of(text : String) : String
        text[0, text.size - text.lstrip.size]
      end

      # What the preview says of each task, beside the bodies.
      private def moved(blocks : Array(Block), goal : Note, spot : BurlRecipe::Run::Spot, lines : Array(Line)) : Array(Change)
        text = lines[index_of(lines, spot.line, goal)][1]
        words = if @before
                  task = TaskLines.tasks(goal, Blocks.join(lines.map(&.[1]))).find { |each| lines[each.line][0] == spot.line }
                  "before #{task.try(&.text) || text.strip}"
                else
                  "to #{text.strip.lstrip('#').strip}"
                end
        blocks.map { |block| Change.new(goal.id, "moved", block.text, words) }
      end
    end
  end
end
