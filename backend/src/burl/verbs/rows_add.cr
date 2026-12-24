require "../table_rows"
require "../table_names"

module Burl
  module Verbs
    # rows.add: `Add rows to {n: note} from {t: tasks}` (plan 430, RL5;
    # REVIEW 2150 item 1). A recipe's set step runs it once per task, all
    # inside one write, passing the task as the hidden argument `_item`.
    # It adds a row to the end of the first table of markdown note `n`:
    # the task's text in the first column, the run's day in a column
    # named Date, and the other columns empty.
    #
    # A task whose text the first column already has (ADR-0064, ruling 7)
    # is left, with an empty preview, so the run says it was already there
    # (ruling 8). The row goes in through `TableRows`, which
    # `burl_table_add_row` uses too.
    #
    # Not an MCP tool: it takes a recipe's task, which no tool can name;
    # `burl_table_add_row` adds a row for an agent.
    class RowsAdd
      include VerbForward

      SPEC = Spec.new(
        name: "rows.add",
        pattern: "Add rows to {n: note} from {t: tasks}",
        tool: "burl_rows_add",
        title: "Add a row for each task",
        description: "Add a row to the end of a markdown note's first table for each task: " \
                     "its text in the first column and the run's day in a Date column.",
        params: [
          Param.new("n", Kind::Note, "The markdown note whose first table gets the rows"),
          Param.new("t", Kind::Tasks, "The tasks, one row each"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        # A recipe reaches it through burl's own verb text, which calls
        # rows.add_one per task (plan 430, RL8 unit 4b1).
        recipe: false,
        mcp: false,
        doc: Doc.new(
          summary: "Adds a row for each task to a note's first table, with the task in the " \
                   "first column and the run's day in a Date column.",
          writes: "The note's body: one line after the table's last row, per task.",
          preview: "The body with the row added, or nothing for a task the table already has."),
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
          task, to = read(notes, args)
          row = added(notes, task, to, day(args), which(notes, to, args))
          done = row ? add(notes, to, row[0], row[1]) : LineRuns.nothing(notes, to)
        end
        done.not_nil!
      end

      # On a list's pages the row goes in place, with no copy of the note.
      private def add(notes : Notes, to : Int64, at : Int32, row : String) : Done
        if pages = notes.pages
          return pages.splice(to, [{to, at, 0, [row]}])
        end
        after = LineRuns.of(notes, to).insert(at, {nil.as(String?), row})
        LineRuns.write(notes, to, [{to, LineRuns.of(notes, to), after}])
      end

      # The note as it was, under its lines' own ids.
      def undo(notes : Notes, undo : JSON::Any) : Nil
        LineRuns.undo(notes, undo)
      end

      # Once for each task of a list in a plan, so the change is the one new
      # line, with no copy of the note (note 2897 unit 5).
      def preview(notes : Notes, args : Args) : Preview
        task, to = read(notes, args)
        row = added(notes, task, to, day(args), which(notes, to, args))
        title = notes.head(to).not_nil!.title
        return Preview.new([] of Change, [] of String, ["#{task.text}: already in #{title}"]) unless row
        run = LineRuns::LineRun.new(row[0], [] of String, [row[1]])
        Preview.new([Change.new(to, "body", nil, nil, runs: [run])], [] of String)
      end

      private def day(args : Args) : String
        args.raw["_run_today"]?.try(&.as_s?) || Time.local.to_s("%Y-%m-%d")
      end

      private def read(notes : Notes, args : Args) : {BurlRecipe::Task, Int64}
        item = args.raw["t"]? || args.raw["_item"]? || raise Refused.new("Add rows takes its tasks from a recipe step")
        task = BurlRecipe::Task.from_json_any(item) || raise Refused.new("Add rows was given something that is not a task")
        to = args.note(notes, "n")
        note = notes.head(to).not_nil!
        raise Refused.new("#{note.title} is #{note.read_only_word}, so it is read-only") if note.read_only?
        raise Refused.new("#{note.title} has no table") unless note.format == "markdown"
        {task, to}
      end

      # The note's lines with the task's row added, or nil when the first
      # column has the task already.
      # Which of the note's tables gets the row: its first (RL5).
      protected def which(notes : Notes, to : Int64, args : Args) : Int32
        0
      end

      # Where the task's row goes and what it reads, or nil when the table has
      # the task.
      private def added(notes : Notes, task : BurlRecipe::Task, to : Int64, day : String, which : Int32) : {Int32, String}?
        table = LineRuns.table_end(notes, to, which) || raise NotThere.new("#{notes.head(to).try(&.title)} has no table")
        return nil if table.holds?(task.text)
        cells = table.header.map_with_index do |name, i|
          next task.text if i.zero?
          name.compare("date", case_insensitive: true) == 0 ? day : ""
        end
        {table.last + 1, table.row(cells)}
      rescue ex : BurlMd::Error
        raise Refused.new(ex.message || "the row could not be written")
      end
    end
  end
end

module Burl
  module Verbs
    # rows.add_one: `Add a row to {n: note} from {t: task}` (plan 430, RL8
    # unit 4a; Paul, REVIEW 2468 item 5: "As written above"). It adds one
    # row for one task as rows.add adds a row for each task of a list, with
    # the same preview and undo. The task comes in its slot `t`.
    class RowsAddOne < RowsAdd
      SPEC = Spec.new(
        name: "rows.add_one",
        pattern: "Add a row to {n: note} from {t: task}",
        tool: "burl_rows_add_one",
        title: "Add a row for a task",
        description: "Add a row to the end of a markdown note's first table for a task: " \
                     "its text in the first column and the run's day in a Date column.",
        params: [
          Param.new("n", Kind::Note, "The markdown note whose first table gets the row"),
          Param.new("t", Kind::Task, "The task the row is for"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        mcp: false,
        doc: Doc.new(
          summary: "Adds a row for a task to the end of a note's first table: the task in the " \
                   "first column and the run's day in a column named Date. A task already " \
                   "there is skipped.",
          writes: "The note's first table, one row longer.",
          preview: "The note's body with the row added, or nothing for a task already there."),
      )

      def verb_spec : Spec
        SPEC
      end
    end
  end
end

module Burl
  module Verbs
    # rows.add_one_in: `Add a row to table named {tb: text} in {n: note} from
    # {t: task}` (plan 430, RL9; Paul, REVIEW 2792 Q6, and 2026-12-21, "so
    # stick with find"). rows.add_one,
    # to the table under the heading `tb` names (`TableNames`).
    # One step-list row with rows.add_one (`Recipe::Complete.family`).
    class RowsAddOneIn < RowsAdd
      SPEC = Spec.new(
        name: "rows.add_one_in",
        pattern: "Add a row to table named {tb: text} in {n: note} from {t: task}",
        tool: "burl_rows_add_one_in",
        title: "Add a row for a task to a named table",
        description: "Add a row for a task to the end of the table under a markdown note's heading " \
                     "of that name: its text in the first column and the run's day in a Date column.",
        params: [
          Param.new("tb", Kind::Text, "The table's name, its heading's text"),
          Param.new("n", Kind::Note, "The markdown note whose table gets the row"),
          Param.new("t", Kind::Task, "The task the row is for"),
        ],
        writes: true,
        sent: true,
        result: nil,
        guards: "n",
        mcp: false,
        doc: Doc.new(
          summary: "Adds a row for a task to the end of the table under a note's heading of that " \
                   "name: the task in the first column and the run's day in a column named Date. " \
                   "A task already there is skipped.",
          writes: "That table, one row longer.",
          preview: "The note's body with the row added, or nothing for a task already there."),
      )

      def verb_spec : Spec
        SPEC
      end

      protected def which(notes : Notes, to : Int64, args : Args) : Int32
        raise Refused.new("Add a row to table named needs a table's name") unless args.raw["tb"]?.try(&.as_s?)
        Verbs.table_index(notes, notes.find(to).not_nil!, args)
      end
    end
  end
end
