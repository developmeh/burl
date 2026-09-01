require "db"
require "./todotxt"
require "./blocks"
require "./markdown_tasks"

module Burl
  # Every task in the database, each one knowing where it came from
  # (ticket #179; markdown since #273).
  #
  # `Burl::Todotxt` can read the note in front of you. This reads the
  # *file*: it scans the notes whose `format` is `'todotxt'`, parses each
  # body, and returns one `Task` per task line — so "everything tagged
  # `+Family`" and "what is due this week" have somewhere to be asked.
  # Since #273 it scans `'markdown'` notes on the same pass: every GFM
  # `- [ ]` task item `MarkdownTasks` finds is a `Task` too, addressed
  # by the same `{note_id, line}` pair, so the callers below never care
  # which grammar a task was written in — `Task#source` says, for the
  # ones that do.
  #
  # Beside `Notes` rather than inside it, and a class rather than a
  # module of functions, for the reason `Notes` itself is one: it holds a
  # `DB::Database` and every method here is a query over it. It is not
  # part of `Notes` because it owns nothing in the schema — there is no
  # `tasks` table, and there deliberately never will be. A task is a
  # *line of a note*, and the whole design here is about keeping that
  # true rather than making a copy of it that can drift.
  #
  # ## A task is addressed by `{note_id, line}`, and `line` is a line of
  # the body
  #
  # This is the part the callers waiting on this reader have to get
  # right, and the part that is easy to get wrong.
  #
  # `Todotxt.parse` **drops blank lines**. That is right for a renderer —
  # an empty row per blank line is noise — and it means an index into the
  # array it returns is *not* an index into the body. A body of
  #
  #     Call Mom
  #     <blank>
  #     Pay rent
  #
  # gives `Todotxt.parse` two elements, and "Pay rent" is element 1 and
  # line 2. Anything that writes through the first number edits the blank
  # line, silently, and the task the user asked to complete stays open
  # while an unrelated line grows an `x `.
  #
  # So `Task#line` is an index into `Blocks.split(body)` — `body` split on
  # `\n`, every line, blanks included and counted. Two consequences worth
  # stating outright, because both are load-bearing for #180 and #181:
  #
  #   * `body.split('\n')[task.line]` is the exact string this task was
  #     parsed from, and `task.todo.to_line` is byte-identical to it
  #     until something changes a field. Writing a task back means
  #     replacing that one element and rejoining — see `Blocks.join` —
  #     never rebuilding the body from parsed tasks, which would drop
  #     every blank line in it.
  #   * `notes.body == blocks.map(&.text).join("\n")` exactly (ADR-0016
  #     part 3), so `Task#line` is *also* the ordinal position of the
  #     block holding this task. A caller that would rather write one
  #     block than a whole body has that address for free, without this
  #     class knowing anything about the `blocks` table.
  #
  # ## What it costs
  #
  # A full scan: one query, then one `Todotxt.parse_line` per non-blank
  # line of every todotxt note. Measured rather than assumed —
  # `backend/db/tasks_scan_bench.cr` is the measurement, half the notes
  # in it markdown, and on this machine (before #273 — the bench's
  # markdown half was excluded by the `WHERE` then; it is cmark-parsed
  # now, so a re-measure would price the C parser per markdown note on
  # top of these numbers, still a view opening and nothing like a
  # frame):
  #
  #     100 notes x 20 lines      800 tasks     0.9 ms
  #     300 notes x 40 lines    4 800 tasks     6.1 ms
  #     500 notes x 40 lines    8 000 tasks    11.8 ms
  #   1 000 notes x 40 lines   16 000 tasks    24.2 ms
  #
  # So burl's stated target — a few hundred notes of a few dozen lines —
  # is **single-digit milliseconds**, and it is linear past it. `#of` on
  # one 40-line note is 0.035 ms. Filtering is free: `all(project:
  # "Family")` is *faster* than `all` at every size, because it is the
  # same parse and it allocates fewer `Task`s.
  #
  # That budget is a view opening, not a frame drawing. Nothing here is
  # cached, so anything asking this question sixty times a second is
  # asking it wrong — it is cheap enough to rebuild whenever the file
  # changes and far too expensive to rebuild whenever the screen does.
  #
  # There is a cheaper source and this deliberately does not use it.
  # `notes.body` is a `group_concat` over `blocks` (ADR-0016), so reading
  # `blocks` directly would skip the join and the concatenation and hand
  # back a line at a time already split. The bench prices exactly that:
  # of the 11.8 ms above, the parse alone over the same bytes is 8.6 ms,
  # so **everything the block path could win is the other 3.2 ms** — at
  # most a quarter, and less than that in practice since the rows still
  # have to be read. The trade against it is that this reader would be
  # coupled to the block representation, and would break when a block
  # stops being a line — precisely the change ADR-0016's "paragraph"
  # wording leaves open. A quarter of a millisecond-scale number is not
  # worth that yet, and the table above is what "yet" means. If it ever
  # is, `Task#line` is already a block ordinal, so the swap is invisible
  # to every caller.
  class Tasks
    # The two `notes.format`s this reads. Members of `Note::FORMATS`,
    # which `schema.sql`'s CHECK is the authority on — `tasks_spec.cr`
    # asserts the membership rather than trusting these strings, so a
    # format renamed out from under either fails a spec instead of
    # returning an empty list forever. They double as `Task#source`
    # values, because "which format was this parsed from" and "which
    # note format was scanned" are one fact.
    FORMAT          = "todotxt"
    MARKDOWN_FORMAT = "markdown"

    # One task, and where it lives.
    #
    # Exactly one of `todo` and `markdown` is set, and which one is what
    # `#source` reports. For a todotxt task, `todo` is the parsed line,
    # unchanged and unwrapped: everything about the task itself —
    # `done`, `priority`, `projects`, `text`, `to_line` — is
    # `Todotxt::TodoLine`'s to say, and re-exporting a subset of it here
    # would be a second vocabulary for the same thing. For a markdown
    # task, `markdown` is `MarkdownTasks`' `Item` on the same terms. The
    # accessors below (`#done`, `#text`, `#raw`) are the questions both
    # grammars can answer, dispatched; anything todotxt-only stays on
    # `todo`, reached through `#todo!` by a caller that has already
    # checked — or filtered for — the source.
    # What this record adds is only the address.
    #
    # `note_title` is carried rather than looked up because the caller
    # this exists for is an aggregate list, which needs the title of
    # every row it draws; `note_id` -> title would be one query per task.
    # Nothing else about the note is here — `Notes#find` has the rest,
    # including `stable_id`, and a `Task` that duplicated the row would
    # be a copy that can go stale.
    record Task,
      note_id : Int64,
      note_title : String,
      line : Int32,
      todo : Todotxt::TodoLine?,
      markdown : MarkdownTasks::Item? = nil do
      # Which grammar this task was parsed from: `FORMAT` or
      # `MARKDOWN_FORMAT`. Derived from which payload is set rather than
      # stored beside them, so the two cannot disagree.
      def source : String
        todo ? FORMAT : MARKDOWN_FORMAT
      end

      # The parsed todotxt line, for a caller that has already
      # established this is a todotxt task — the raising accessor, on
      # `getter!`'s convention. A markdown task has no `TodoLine`, and
      # pretending otherwise (parsing its text as todo.txt) would grow
      # it phantom `+projects` out of ordinary words, which is exactly
      # what #273 rules out.
      def todo! : Todotxt::TodoLine
        todo || raise "#{source} task has no todotxt line"
      end

      # Completed? `x ` for todotxt, a checked box (`[x]` or `[X]`, as
      # cmark reads them) for markdown.
      def done : Bool
        if parsed = todo
          parsed.done
        else
          markdown!.checked
        end
      end

      # The task's own words, markers and markup stripped.
      def text : String
        if parsed = todo
          parsed.text
        else
          markdown!.text
        end
      end

      # The exact line of the body this task was parsed from —
      # `body.split('\n')[line]`, byte for byte, whichever grammar it
      # was read with.
      def raw : String
        if parsed = todo
          parsed.to_line
        else
          markdown!.raw
        end
      end

      # This task's `due:` value as a `Time`, or nil when the file's
      # value is not a day — and always nil for a markdown task, which
      # has no `due:` vocabulary at all (#273 keeps it that way).
      #
      # Straight through to `Todotxt.parse_date`, which is the single
      # place in the codebase with an opinion about whether a date token
      # is a date — `due:tomorrow` and `due:2026-13-45` are both things
      # real files contain, and both answer nil here. Anything sorting or
      # bucketing tasks by date goes through this rather than reaching
      # for `todo.due` and parsing it again.
      def due_date : Time?
        todo.try { |parsed| Todotxt.parse_date(parsed.due) }
      end

      private def markdown! : MarkdownTasks::Item
        markdown || raise "#{source} task has no markdown item"
      end
    end

    def initialize(@db : DB::Database)
    end

    # Every task in the database, in `notes.id` order and then in line
    # order within a note.
    #
    # That order is deliberate and it is *not* tree order: it is stable,
    # costs nothing, and is the same on two runs. Tree order is a
    # recursive walk this reader has no reason to pay for — a view that
    # wants its rows grouped the way the tree shows them has `Notes` for
    # the tree and can regroup by `note_id`.
    #
    # ## The filters
    #
    # `project` and `context` are the tag **without its sigil** — the
    # same strings `TodoLine#projects` and `#contexts` hold, so
    # `task.todo.projects.first` round-trips back through here. A leading
    # `+` or `@` is not stripped, on purpose: `++weird` is a legal token
    # naming the project `+weird`, so stripping would make two distinct
    # tags unaddressable through the same argument.
    #
    # Matching is exact, including case. todo.txt has no case rule and
    # tools disagree, and folding it here would be this reader deciding
    # that `+home` and `+Home` are one project on behalf of every caller
    # — a decision a filter UI can make for itself, and cannot unmake if
    # it is baked in down here.
    #
    # `done` selects completed (`true`) or open (`false`) tasks; nil,
    # the default, is both. `due_before` keeps tasks whose `due:` parses
    # to a day strictly before that instant, and therefore drops every
    # task with no due date and every task whose due date is not one —
    # "due this week" is a question about tasks that have a due date.
    #
    # `project`, `context` and `due_before` never match a markdown task
    # (#273's deliberate line, argued at `.of_markdown_body`), so any of
    # them set makes this a todotxt-only scan in effect. `done` matches
    # both grammars — a checked box is as completed as an `x `.
    #
    # `source` restricts the scan to one grammar — `FORMAT` or
    # `MARKDOWN_FORMAT` — and nil, the default, is both. It exists for
    # the caller that renders todotxt vocabulary (the UI's task panel
    # colours `+tags` and cannot yet draw a task that has none) rather
    # than as a general filter; most callers should take both.
    def all(project : String? = nil, context : String? = nil,
            done : Bool? = nil, due_before : Time? = nil,
            source : String? = nil) : Array(Task)
      found = [] of Task
      # Streamed rather than buffered into an array of bodies first,
      # unlike `Notes#each_referrer` next door: that one buffers because
      # its block writes through the same pool while the cursor is open,
      # and nothing here writes anything.
      #
      # With `source` set, both placeholders hold it and the `IN`
      # degenerates to an equality — one query shape for both cases.
      @db.query(<<-SQL, source || FORMAT, source || MARKDOWN_FORMAT) do |rs|
        SELECT id, title, body, format FROM notes
        WHERE format IN (:todotxt, :markdown) ORDER BY id
        SQL
        rs.each do
          id = rs.read(Int64)
          title = rs.read(String)
          body = rs.read(String)
          format = rs.read(String)
          found.concat(Tasks.of_body(id, title, body, format,
            project: project, context: context, done: done, due_before: due_before))
        end
      end
      found
    end

    # One note's tasks, on the same terms.
    #
    # Empty for a note that does not exist *and* for a note of any
    # format neither grammar reads — a `plain` or `code` body is not a
    # task list, and parsing one as todo.txt would answer with a task
    # per prose line. The format check is in the query so both cases
    # cost one round trip.
    #
    # This is the method the "complete the task in front of me" paths
    # want (#176 from the UI, #181 from an assistant) even though they
    # already hold the body: it is the one place the line index is
    # computed, and a caller that indexes into `Todotxt.parse`'s array
    # instead has the off-by-a-blank-line bug this class exists to
    # prevent.
    def of(note_id : Int64, project : String? = nil, context : String? = nil,
           done : Bool? = nil, due_before : Time? = nil) : Array(Task)
      row = @db.query_one?(<<-SQL, note_id, FORMAT, MARKDOWN_FORMAT, as: {String, String, String})
        SELECT title, body, format FROM notes
        WHERE id = :id AND format IN (:todotxt, :markdown)
        SQL
      return [] of Task unless row
      Tasks.of_body(note_id, row[0], row[1], row[2],
        project: project, context: context, done: done, due_before: due_before)
    end

    # The parse itself, with no database in it — one body in, addressed
    # tasks out.
    #
    # Public and a class method because the UI holds the body it is
    # drawing already, and a view that re-read it through `#of` to get
    # line numbers would be asking SQLite for a string it is looking at.
    # It is also where the whole of this class's logic lives, which makes
    # the interesting half testable without a `.burl` at all.
    #
    # Blank lines are skipped and **still counted**, which is the entire
    # difference between this and `Todotxt.parse`. `Blocks.split`, not
    # `String#lines`, for two reasons: it is the same split the block
    # rows are made with, so an index here is a block ordinal; and
    # `String#lines` chomps a `\r\n`, which would hand `parse_line` a
    # line the file does not contain and cost `to_line` its
    # byte-identical round trip on a CRLF file.
    #
    # `format` names the grammar — `MARKDOWN_FORMAT` dispatches to
    # `.of_markdown_body`, anything else parses as todo.txt, which keeps
    # every pre-#273 caller meaning what it meant.
    def self.of_body(note_id : Int64, note_title : String, body : String,
                     format : String = FORMAT,
                     project : String? = nil, context : String? = nil,
                     done : Bool? = nil, due_before : Time? = nil) : Array(Task)
      if format == MARKDOWN_FORMAT
        return of_markdown_body(note_id, note_title, body,
          project: project, context: context, done: done, due_before: due_before)
      end
      found = [] of Task
      Blocks.split(body).each_with_index do |line, index|
        next if line.blank?
        todo = Todotxt.parse_line(line)
        next unless matches?(todo, project, context, done, due_before)
        found << Task.new(note_id: note_id, note_title: note_title, line: index, todo: todo)
      end
      found
    end

    # `.of_body`'s markdown half: `MarkdownTasks.scan` finds the items,
    # this addresses and filters them.
    #
    # ## The todotxt filters never match a markdown task, deliberately
    #
    # `+project`, `@context` and `due:` are todo.txt *vocabulary* — in a
    # markdown body they are ordinary words, and a filter that read them
    # out of prose would turn `C++ notes` into a project the moment the
    # note grew a checkbox. So any of those three filters set answers
    # with no markdown tasks at all, rather than with a guess (#273
    # states this as a decision, not a gap). `done` is the one filter
    # both grammars share a meaning for: cmark's checked bit.
    private def self.of_markdown_body(note_id : Int64, note_title : String, body : String,
                                      project : String? = nil, context : String? = nil,
                                      done : Bool? = nil, due_before : Time? = nil) : Array(Task)
      found = [] of Task
      return found if project || context || due_before
      MarkdownTasks.scan(body).each do |item|
        next if !done.nil? && item.checked != done
        found << Task.new(note_id: note_id, note_title: note_title,
          line: item.line, todo: nil, markdown: item)
      end
      found
    end

    # Filtering is here, after the parse, rather than in the SQL, and
    # that is not laziness. A `+project` is a whitespace-anchored token
    # *inside* the text (`a@b.com` is not a context, `C++` is not a
    # project), so a `LIKE '%+Family%'` would match `+FamilyDinner` and
    # an email address, and the only thing that knows better is the
    # parser that already ran.
    private def self.matches?(todo : Todotxt::TodoLine, project : String?,
                              context : String?, done : Bool?, due_before : Time?) : Bool
      return false if project && !todo.projects.includes?(project)
      return false if context && !todo.contexts.includes?(context)
      # `unless done.nil?`, not `if done` -- `done: false` is a filter
      # for open tasks and not an absent argument.
      return false if !done.nil? && todo.done != done
      if before = due_before
        due = Todotxt.parse_date(todo.due)
        return false unless due && due < before
      end
      true
    end
  end
end
