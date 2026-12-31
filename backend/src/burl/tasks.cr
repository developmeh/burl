require "db"
require "json"
require "todotxt"
require "burl-md"
require "./blocks"
require "./markdown_tasks"
require "./task_nesting"

module Burl
  # Every task in the database, each one knowing where it came from
  # (ticket #179; markdown since #273).
  #
  # `Todotxt` can read the note in front of you. This reads the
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

    # Does a note of this format hold tasks at all?
    #
    # The question every *front-end* has to ask and this class's own
    # readers deliberately do not: `#all` filters the scan by format in
    # SQL, and `#of` returns an empty array for a `plain` body because
    # for a renderer "no tasks" and "no tasks here to have" draw the
    # same. For a caller answering somebody — a model, or a shell script
    # — they do not: an empty list is believed, and the note the person
    # meant had the wrong format all along.
    #
    # Here rather than in either front-end because both were about to
    # spell the same disjunction out (#308; `MCP::Tools#task_note` had
    # it first), and the set of formats that hold tasks is this class's
    # fact rather than a thing two callers each know.
    def self.reads?(format : String) : Bool
      format == FORMAT || format == MARKDOWN_FORMAT
    end

    # A question as a task (plan 308): burl-md's `Question`, and its
    # heading line as the body holds it. `Question` carries the heading's
    # line number and its title with the marker cut off, not the line
    # itself, and `Task#raw` promises the exact line -- a caller compares
    # it before writing over anything.
    record Asked, question : BurlMd::Question, raw : String

    # One task, and where it lives.
    #
    # Exactly one of `todo` and `markdown` is set, and which one is what
    # `#source` reports. For a todotxt task, `todo` is the parsed line,
    # unchanged and unwrapped: everything about the task itself —
    # `done`, `priority`, `projects`, `text`, `to_line` — is
    # `Todotxt::TodoLine`'s to say, and re-exporting a subset of it here
    # would be a second vocabulary for the same thing. For a markdown
    # task, `markdown` is `MarkdownTasks`' `Item` on the same terms. The
    # accessors below (`#done`, `#text`, `#raw`, and since #292
    # `#sentinel` and `#sentinel_todo`) are the questions both grammars
    # can answer, dispatched; anything todotxt-only stays on `todo`,
    # reached through `#todo!` by a caller that has already checked — or
    # filtered for — the source.
    # What this record adds is only the address.
    #
    # Plan 308 adds a third payload, `question`: a heading marked
    # `{single}` or `{multi}` over a checkbox list, read by burl-md. It is
    # **one** task, on its heading line, however many options it has, and
    # its options are not tasks of their own (`.of_markdown_body` argues
    # it). `todo` and `markdown` are both nil for one.
    #
    # #292 gives a markdown task a todo.txt reading and still leaves
    # `todo` nil for one, which is worth stating here rather than only
    # at `#todo!`: the reading is *derived* from `markdown.raw` on
    # demand, so there is no second copy of a line to keep in step with
    # the first. Storing the parse in `todo` beside the `Item` it came
    # out of would be one fact on two sides — #283's `is_copy` shape,
    # and the thing #292's design set out to avoid.
    #
    # `note_title` is carried rather than looked up because the caller
    # this exists for is an aggregate list, which needs the title of
    # every row it draws; `note_id` -> title would be one query per task.
    # Nothing else about the note is here — `Notes#find` has the rest,
    # including `stable_id`, and a `Task` that duplicated the row would
    # be a copy that can go stale.
    # `nesting` is #291's reading of the indentation the file already
    # carries: which task this one sits under, how deep it is, and how
    # many children it has open. Derived by `.of_body` on every scan and
    # stored nowhere — `TaskNesting` argues why at length, and the short
    # version is that a `parent:` pair would be a second encoding of a
    # fact the whitespace already holds. A `Task` built outside a scan
    # (an edited line handed straight back to a caller) reports
    # `Place.root` until something scans the body again, which is the
    # same "recomputed, never remembered" contract `#line` has.
    record Task,
      note_id : Int64,
      note_title : String,
      line : Int32,
      todo : Todotxt::TodoLine?,
      markdown : MarkdownTasks::Item? = nil,
      question : Asked? = nil,
      nesting : TaskNesting::Place = TaskNesting::Place.root do
      # The line of the task this one is indented under, and how many
      # tasks are above it in that chain — nil and 0 for a task nothing
      # encloses.
      def parent_line : Int32?
        nesting.parent_line
      end

      # :ditto:
      def depth : Int32
        nesting.depth
      end

      # How many tasks are indented directly under this one, and how
      # many of those are not done. #291's roll-up is the pair: "3 of 5
      # subtasks done" is `children - open_children` of `children`.
      def children : Int32
        nesting.children
      end

      # :ditto:
      def open_children : Int32
        nesting.open_children
      end

      # Does this task have unfinished subtasks under it?
      #
      # #291's implied dependency, and the name for `open_children > 0`
      # so that no caller has to restate the rule.
      #
      # ## burl reports it and never refuses
      #
      # That was #291's open question and this is the answer. Blocking
      # the completion of a parent with open children is the other
      # reading of "dependency", and burl's own precedent runs the other
      # way: `Conflicts.resolve!` binds to no key and the merge dialog
      # refuses to choose, because a decision that discards somebody's
      # work stays with the person at the screen.
      #
      # Ticking a parent early discards nothing, so the precedent alone
      # would not settle it. What settles it is where the relation comes
      # from: **nobody declared this dependency**, burl inferred it from
      # leading whitespace, and a refusal built on an inference makes
      # the app argue with a person about a fact they never asserted.
      # The remedy would be re-indenting a line to get permission to
      # tick a box, which is a worse gesture than the one being
      # prevented. So this is a fact a panel can draw and a listing can
      # return, and `burl_task_complete` ticks whatever it is pointed
      # at.
      def blocked? : Bool
        open_children > 0
      end

      # Which grammar this task was parsed from: `FORMAT` or
      # `MARKDOWN_FORMAT`. Derived from which payload is set rather than
      # stored beside them, so the two cannot disagree.
      def source : String
        todo ? FORMAT : MARKDOWN_FORMAT
      end

      # The parsed todotxt line, for a caller that has already
      # established this is a todotxt task — the raising accessor, on
      # `getter!`'s convention.
      #
      # Still raising for a markdown task after #292, and the `todo`
      # field behind it still nil, which wants saying because #292 is
      # the ticket that gives a markdown line a todo.txt reading.
      # `#sentinel_todo` below *is* that reading, and it is a separate
      # accessor on purpose. Whether `todo` is set is what `#source`,
      # `#done`, `#raw` and the MCP server's `write_task` all branch on,
      # so filling it in for markdown would not add a reading — it would
      # switch every existing caller onto one in a single commit,
      # silently, including the callers #273 argued should not have it.
      # A caller that wants the sentinel reading asks for it by name.
      def todo! : Todotxt::TodoLine
        todo || raise "#{source} task has no todotxt line"
      end

      # The `- [ ] ` this task's line opens with, and the todo.txt line
      # behind it: #292's sentinel, read.
      #
      # Both answer for either grammar, and that pairing is the point.
      # A todotxt task's sentinel is the empty string, because its whole
      # line is already the todo.txt line, so
      #
      #     task.sentinel + task.sentinel_todo.to_line == task.raw
      #
      # holds for every task in the database whatever grammar it was
      # written in. That identity is the contract — `tasks_spec.cr`
      # asserts it over both — and it is what #292's "strip every
      # `- [ ] ` prefix and the file is a valid todo.txt file" means in
      # code rather than in prose.
      #
      # ## Which lines get the reading is `#adopted?`, below
      #
      # This parses every checkbox line's sentinel half, adopted or not,
      # because parsing is free of consequence. What #292's second half
      # decided is which lines the *answers* come from — see
      # `#adopted?`.
      def sentinel : String
        markdown.try(&.sentinel) || ""
      end

      # :ditto:
      def sentinel_todo : Todotxt::TodoLine
        if parsed = todo
          parsed
        elsif asked = question
          # A question's heading has no sentinel, so the whole line is the
          # todo.txt half and the identity above still holds. It is never
          # adopted (`#adopted?`), so nothing reads vocabulary off it
          # except a caller that parses every task's words regardless.
          Todotxt.parse_line(asked.raw)
        else
          # With its box: since #584 the checked box is the done mark, so
          # `- [x] 2026-09-03 2026-09-02 Call Mom` is done, completed on the
          # 3rd and created on the 2nd (`MarkdownTasks.meaning`).
          MarkdownTasks.meaning(markdown!.checked, markdown!.after_sentinel)
        end
      end

      # Does this task's line carry todo.txt vocabulary, or is it prose
      # that happens to have a checkbox on it?
      #
      # Always true for a todotxt task: every line of a todotxt note is
      # a task by the format's own definition, and there is nothing to
      # adopt.
      #
      # For a markdown task it is #292's ruling, read off the line:
      # **burl has written this line, and the marker is the creation
      # date** ADR-0031 stamps on every task line burl writes.
      #
      #     - [ ] 2026-09-02 Call Mom +family    adopted
      #     - [ ] Call Mom +family               prose
      #
      # Materialisable from the text and therefore stored nowhere, which
      # is the standing rule (ADR-0016: a fact stored twice is a fact
      # that can disagree with itself). There is no per-note opt-in, no
      # fifth `notes.format`, and no adoption pass over a file on open;
      # `MarkdownFlush` is where a line crosses over, on the one gesture
      # that can honour "never rewrite a line burl merely read".
      #
      # The consequence is real and was accepted rather than missed: a
      # markdown note nobody has edited stays inert. Its `+tokens` are
      # words, its `due:` is prose, and `#done` is whatever its box
      # says — which is exactly #273's behaviour, kept for every line
      # burl has not touched.
      #
      # A question is never adopted (plan 308): burl-md writes its lines,
      # never `MarkdownFlush`, so no date is ever stamped on them.
      def adopted? : Bool
        return true if todo
        return false if question
        !sentinel_todo.creation_date.nil?
      end

      # Completed? `x ` for todotxt, and for markdown whichever of the
      # two halves of the line is the one that means anything.
      #
      # **An adopted line's text is the task**, so `x 2026-09-03 …`
      # behind the sentinel is what answers here and the box is a
      # rendering of it — one source, one rendering, nothing to
      # arbitrate. `MarkdownFlush` keeps the box in step on every write,
      # so the two agree in the file; when a hand edit in the editor
      # makes them disagree for a moment, this is the half that is
      # right.
      #
      # **An unadopted line's box is all there is.** A markdown note
      # written before this grammar has ticked boxes and no `x` in any
      # line, so reading the text there would silently un-complete every
      # finished task in the file. That is the failure `#adopted?`
      # exists to prevent, and this is where it would have happened.
      #
      # A question is done when burl-md reads it as answered, from its
      # text alone. An `Invalid` one -- two ticks under `{single}`, say --
      # is done too, and labelled invalid (Paul, 2026-10-05, answering
      # plan 308's Q5c in burl: *"Mark it as complete but label it as
      # invalid to the ui and the MCP"*): `question.state` says `invalid`
      # in `burl_task_list`, and the reading view's tag says it. Its
      # children, boxes nested under its options, do not count either way.
      #
      # A stale question is done too (plan 1303): it is closed, so every
      # reader of open tasks drops it. The search tells the three states
      # apart with `Search.question_state`, never with this.
      def done : Bool
        if parsed = todo
          parsed.done
        elsif asked = question
          !asked.question.state.unanswered?
        elsif adopted?
          sentinel_todo.done
        else
          markdown!.checked
        end
      end

      # The task's own words, markers and markup stripped.
      def text : String
        if parsed = todo
          parsed.text
        elsif asked = question
          asked.question.title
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
        elsif asked = question
          asked.raw
        else
          markdown!.raw
        end
      end

      # This task's `due:` value as a `Time`, or nil when the file's
      # value is not a day — and nil for an **unadopted** markdown task,
      # whose `due:` is prose (#292).
      #
      # #273's reason for answering nil to every markdown task was that
      # a markdown task had no `due:` vocabulary at all. #292's sentinel
      # gives an adopted line one, and this reads it; a line burl has
      # never written is exactly where the old reason still holds, and
      # `#adopted?` is where that is argued.
      #
      # Straight through to `Todotxt.parse_date`, which is the single
      # place in the codebase with an opinion about whether a date token
      # is a date — `due:tomorrow` and `due:2026-13-45` are both things
      # real files contain, and both answer nil here. Anything sorting or
      # bucketing tasks by date goes through this rather than reaching
      # for `todo.due` and parsing it again.
      def due_date : Time?
        return nil unless adopted?
        Todotxt.parse_date(sentinel_todo.due)
      end

      # This task on the wire: address first, then the task itself.
      #
      # ## One spelling, two front-ends (#308)
      #
      # This is here rather than in either front-end because there are
      # two of them now. `burl-mcp`'s `burl_task_list` wrote these
      # fields, in this order, with these names, and owned the whole
      # argument below; `burl-backend tasks` answers the same question
      # for a shell and had a copy of the same builder in front of it.
      # Two copies of "what a task is" is the drift #308 was filed to
      # prevent — the two surfaces may differ in framing (a JSON-RPC
      # envelope, a line of NDJSON) and must not differ over whether an
      # unadopted markdown item has a `due`.
      #
      # A `JSON::Builder` rather than a `Hash` or `JSON::Serializable`,
      # because both callers are already streaming into a builder they
      # own — MCP into a `{count, truncated, tasks}` object, the CLI
      # straight to stdout — and neither wants an intermediate
      # allocation per row. This signature is also what `Object#to_json`
      # dispatches to, so `task.to_json` comes free with it.
      #
      # ## The shape
      #
      # The fields of the task itself are flattened rather than nested
      # under a `todo` key: a caller reading this wants `done` and `due`
      # beside the id and the line, and a wrapper object would be
      # structure with no information in it.
      #
      # `source` says which grammar the row was parsed from, and one
      # shape serves both: a task with no todo.txt reading carries the
      # todotxt-only fields as nulls and empty arrays rather than
      # omitting them, because a key that comes and goes reads as schema
      # drift to a client and as absence-of-information to a model, and
      # this is the former saying the latter.
      #
      # Which markdown tasks have one is `#adopted?` (#292): a checkbox
      # line burl has written carries a complete todo.txt line behind
      # its `- [ ] `, and these fields are read off it — the same
      # fields, spelled the same way, that `Tasks`'
      # `project`/`context`/`due_before` filters match on. A line burl
      # has never written is prose with a box on it, and reports nulls:
      # the two must agree, or a filter would select a row whose own
      # payload says it carries nothing to have matched. `adopted` is
      # reported outright rather than left to be inferred from a null
      # `creation_date`, because a caller inferring one from the other
      # would be re-deriving that ruling at the far end of the wire.
      #
      # `raw` is the exact line in the body, and it is worth its bytes —
      # for todotxt `TodoLine#to_line` round-trips byte-identically, and
      # for markdown it *is* the checkbox line — so a caller can confirm
      # it is looking at the line it thinks it is before writing over
      # it.
      #
      # `depth`, `parent_line`, `children` and `open_children` are
      # #291's nesting, and #300 is why they are on the wire at all: the
      # indentation was already in `raw` and in nothing else, so a
      # client could only recover the structure by measuring bytes and
      # inventing its own rule for tabs. These are burl's rule, stated
      # once — `TaskNesting` — so the answer a caller reads is the
      # answer burl's own panel draws. `parent_line` is a line of the
      # *same note*, addressed exactly as `line` is, so a caller can
      # walk from a child to its parent with the pair it already has.
      # A client that wants the literal whitespace still has `raw`; a
      # client that wants the structure should not have to look at it.
      #
      # `pairs` is every `key:value` pair the line carries, `due`
      # included — the pair burl models keeps its own field beside it,
      # but the object is the answer to "what does this line carry", and
      # an object that silently dropped `due` would send a caller
      # restating the sentence without it. One value per key, the first
      # when a line carries a key twice: `TodoLine#pairs`' rule, and
      # every todo.txt reader's. An unadopted markdown task reports an
      # empty object, on the same terms as its other todotxt-only
      # fields.
      def to_json(json : JSON::Builder) : Nil
        json.object do
          json.field "note_id", note_id
          json.field "note_title", note_title
          json.field "line", line
          json.field "depth", depth
          json.field "parent_line", parent_line
          json.field "children", children
          json.field "open_children", open_children
          json.field "source", source
          json.field "raw", raw
          json.field "text", text
          json.field "done", done
          json.field "adopted", adopted?
          # Plan 308: null for every task but a question, on the rule
          # above that a key does not come and go. The question's options
          # and answer are `burl_question_answers`' to report; this says
          # only what kind of task the row is and why it is open.
          if asked = question
            json.field "question" do
              json.object do
                json.field "kind", asked.question.kind.to_s.downcase
                json.field "state", asked.question.state.to_s.downcase
                json.field "problem", asked.question.problem
              end
            end
          else
            json.field "question", nil
          end
          if adopted?
            parsed = sentinel_todo
            json.field "priority", parsed.priority.try(&.to_s)
            json.field "completion_date", parsed.completion_date
            json.field "creation_date", parsed.creation_date
            json.field "due", parsed.due
            json.field "pairs", parsed.pairs
            # Without their sigils, which is how `Tasks`' filters take
            # them back: a value read out of here round-trips through
            # `burl_task_list`'s (and `burl-backend tasks`')
            # `project`/`context` unchanged.
            json.field "projects", parsed.projects
            json.field "contexts", parsed.contexts
          else
            json.field "priority", nil
            json.field "completion_date", nil
            json.field "creation_date", nil
            json.field "due", nil
            json.field "pairs", {} of String => String
            json.field "projects", [] of String
            json.field "contexts", [] of String
          end
        end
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
    # `project`, `context` and `due_before` match a markdown task only
    # once its line has been **adopted** — burl wrote it, and its
    # creation date says so (#292, argued at `Task#adopted?` and
    # `.of_markdown_body`). A markdown note nobody has edited answers
    # none of the three, which is #273's line kept where it still holds.
    # `done` matches both grammars and every line — a checked box is as
    # completed as an `x `.
    #
    # `source` restricts the scan to one grammar — `FORMAT` or
    # `MARKDOWN_FORMAT` — and nil, the default, is both. It exists for
    # the caller that renders todotxt vocabulary (the UI's task panel
    # colours `+tags` and cannot yet draw a task that has none) rather
    # than as a general filter; most callers should take both.
    #
    # Archived and Deleted notes' tasks are left out (note 2078) unless
    # `archived` or `deleted` asks for them.
    def all(project : String? = nil, context : String? = nil,
            done : Bool? = nil, due_before : Time? = nil,
            source : String? = nil,
            archived : Bool = false, deleted : Bool = false) : Array(Task)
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
        WHERE format IN (:todotxt, :markdown)
          #{"AND archived = 0" unless archived} #{"AND deleted = 0" unless deleted}
        ORDER BY id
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

    # The last line of `task`'s subtree, its own line where nothing is
    # indented under it. A task is a child of the nearest shallower task
    # above it, so the subtree is contiguous and ends before the first task
    # back at or above this one's depth (#291: read off `Task#depth`, not by
    # measuring indents again).
    def self.subtree_end(tasks : Array(Task), task : Task) : Int32
      last = task.line
      tasks.each do |found|
        next if found.line <= task.line
        break if found.depth <= task.depth
        last = found.line
      end
      last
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
      # Scanned whole, then nested, then filtered — in that order, and
      # the order is the assertion. `TaskNesting.places` needs every
      # task in the note or a `+project` filter would drop a parent and
      # promote its children to roots, reporting a structure the file
      # does not have (`.places` says the same thing from its side).
      parsed = [] of {Int32, Todotxt::TodoLine}
      Blocks.split(body).each_with_index do |line, index|
        # A line that is not UTF-8 is no task.
        next if line.blank? || !line.valid_encoding?
        parsed << {index, Todotxt.parse_line(line)}
      end
      parents = TaskNesting.parents_by_indent(
        parsed.map { |index, todo| {index, todo.layout.indent} })
      places = TaskNesting.places(
        parsed.map { |index, todo| {index, parents[index], todo.done} })

      found = [] of Task
      parsed.each do |index, todo|
        next unless matches?(todo, project, context, done, due_before)
        found << Task.new(note_id: note_id, note_title: note_title, line: index,
          todo: todo, nesting: places[index])
      end
      found
    end

    # Brings `tasks`, all of a note's as `.of_body` read them, up to line
    # `line` reading `raw`, above `below`, and returns that line's task. Nil,
    # with `tasks` as they were, when that cannot be told without reading the
    # note again: the line was or is no task, or the change could reach past
    # it (`MarkdownTasks.replaced`, and for todo.txt its indent).
    def self.replace!(tasks : Array(Task), line : Int32, raw : String, below : String?) : Task?
      at = tasks.bsearch_index { |task| task.line >= line } || return
      old = tasks[at]
      return unless old.line == line
      changed = replaced_one(old, raw, below) || return
      tasks[at] = changed
      # Only a tick changes what the others say of their subtasks.
      return changed if changed.done == old.done
      places = TaskNesting.places(tasks.map { |task| {task.line, task.parent_line, task.done} })
      tasks.map! { |task| task.copy_with(nesting: places[task.line]) }
      tasks[at]
    end

    private def self.replaced_one(old : Task, raw : String, below : String?) : Task?
      if item = old.markdown
        MarkdownTasks.replaced(item, raw, below).try { |now| old.copy_with(markdown: now) }
      elsif was = old.todo
        return if raw.blank? || raw.includes?('\n') || !raw.valid_encoding?
        todo = Todotxt.parse_line(raw)
        old.copy_with(todo: todo) if todo.layout.indent == was.layout.indent
      end
    end

    # `.of_body`'s markdown half: `MarkdownTasks.scan` finds the items,
    # this addresses and filters them.
    #
    # ## The todotxt filters match an adopted markdown task, and only one
    #
    # `+project`, `@context` and `due:` are todo.txt *vocabulary* — in a
    # markdown body they are ordinary words, and a filter that read them
    # out of prose would turn `C++ notes` into a project the moment the
    # note grew a checkbox. #273 answered that by having the three
    # filters match no markdown task at all; #292 answers it one line
    # further down, at `Task#adopted?`, which is the same guard put
    # where it can distinguish a line burl wrote from a line it merely
    # read.
    #
    # So this is the method #292's ruling actually changes, and the
    # split is per line rather than per note:
    #
    #   * **Adopted** — the line's todo.txt half carries a creation date
    #     — goes through the identical `matches?` a todotxt task does.
    #     One filter, one meaning, whichever grammar the line is
    #     written in.
    #   * **Unadopted** keeps #273 exactly: the three vocabulary filters
    #     drop it, and `done` reads the box.
    #
    # A release note nobody has edited therefore still grows no `+burl`
    # project and no `https:` pair, which was the whole of the worry.
    # What it costs is the other half of the ruling: that note stays
    # inert until somebody edits it, line by line.
    private def self.of_markdown_body(note_id : Int64, note_title : String, body : String,
                                      project : String? = nil, context : String? = nil,
                                      done : Bool? = nil, due_before : Time? = nil) : Array(Task)
      # Scanned whole, then nested, then filtered, exactly as the
      # todotxt half above — and the nesting comes off `Item#parent_line`,
      # which is cmark's own tree, rather than off the line's leading
      # whitespace. `TaskNesting`'s header argues that seam; the short
      # version is that markdown's rule for what is nested is the
      # marker's content column, so measuring spaces here would let this
      # reader and the renderer describe the same file differently.
      #
      # `#done` rather than `Item#checked` feeds the roll-up, because
      # `#done` is the answer #292 settled for an adopted line (the text
      # is the task, the box renders it) and the count must agree with
      # the `done` this list reports for the child itself.
      scanned = question_tasks(note_id, note_title, body)
      places = TaskNesting.places(
        scanned.map { |task, parent| {task.line, parent, task.done} })

      found = [] of Task
      vocabulary = !(project || context || due_before).nil?
      scanned.each do |scanned_task, _|
        task = scanned_task.copy_with(nesting: places[scanned_task.line])
        if task.adopted?
          next unless matches?(task.sentinel_todo, project, context, done, due_before)
        else
          # Unadopted: a box, or a question (`#done` reads each), and no
          # vocabulary to match.
          next if vocabulary
          next if !done.nil? && task.done != done
        end
        found << task
      end
      found
    end

    # Whether a priority change breaks an order a level of tasks already
    # shows: `before` and `after` are its priorities in line order. One
    # rule for `burl_task_edit`, `burl_task_create` and a recipe's `Set`.
    #
    # An order is there to keep only with two lettered tasks at least,
    # already sorted. One is sorted as a list of one is, and without this
    # floor the first priority anybody sets would make a level "ordered"
    # and stop the second (#363).
    def self.breaks_priority_order?(before : Array(Char), after : Array(Char)) : Bool
      return false if before.size < 2 || !in_order?(before)
      !in_order?(after)
    end

    private def self.in_order?(priorities : Array(Char)) : Bool
      priorities.each.cons_pair.all? { |(one, other)| one <= other }
    end

    # `.breaks_priority_order?` for one task's change, asked of every level
    # at once: each level's lettered tasks in line order, and how many of
    # its neighboring pairs are out of order. A change is then judged by the
    # two tasks beside it, however long the level.
    class Priorities
      def initialize(tasks : Array(Task))
        @levels = {} of Int32? => Array({Int32, Char})
        @falls = Hash(Int32?, Int32).new(0)
        tasks.each { |task| task.sentinel_todo.priority.try { |letter| set(task.parent_line, task.line, letter) } }
      end

      # Whether the task on `line`, under `parent`, coming to read `value`
      # breaks an order its level already shows.
      def breaks?(parent : Int32?, line : Int32, value : Char?) : Bool
        level = @levels[parent]?
        return false unless value && level && level.size >= 2 && @falls[parent] == 0
        at = place(level, line)
        own = level[at]?.try(&.[0]) == line
        above = level[own ? at + 1 : at]?
        (at > 0 && level[at - 1][1] > value) || (!above.nil? && above[1] < value)
      end

      # The task on `line`, under `parent`, now reads `value`.
      def set(parent : Int32?, line : Int32, value : Char?) : Nil
        level = @levels[parent] ||= [] of {Int32, Char}
        at = place(level, line)
        falls = @falls[parent]
        if level[at]?.try(&.[0]) == line
          falls -= fall(level, at) + fall(level, at + 1)
          level.delete_at(at)
          falls += fall(level, at)
        end
        if value
          falls -= fall(level, at)
          level.insert(at, {line, value})
          falls += fall(level, at) + fall(level, at + 1)
        end
        @falls[parent] = falls
      end

      private def place(level : Array({Int32, Char}), line : Int32) : Int32
        level.bsearch_index { |(other, _)| other >= line } || level.size
      end

      # 1 when the pair ending at `at` is out of order.
      private def fall(level : Array({Int32, Char}), at : Int32) : Int32
        0 < at < level.size && level[at - 1][1] > level[at][1] ? 1 : 0
      end
    end

    # The lines of *body* that are a question's options (plan 308):
    # checkbox lines `MarkdownTasks` would call tasks, which are a
    # question's answer instead. Every writer that reaches a checkbox
    # without going through `.of_body` -- the editor's flush, a tick
    # through an embed -- asks this, because "question items are never
    # adopted" is a never, and a box ticked here and then flushed through
    # `MarkdownFlush` would carry a todo.txt date.
    def self.answer_lines(body : String) : Set(Int32)
      lines = Set(Int32).new
      BurlMd.questions(body).each { |q| q.items.each { |item| lines << item.line } }
      lines
    end

    # A markdown body's tasks in line order, each with the line of the
    # task it is nested under: `MarkdownTasks`' boxes and burl-md's
    # questions together (plan 308, slice 2).
    #
    # **A question is one task, on its heading line.** Its options are
    # its answer, not tasks of their own, so they are left out here and
    # every reader of `.of_body` -- `burl_task_list`, the CONTEXT pane's
    # count, search -- agrees without being told.
    #
    # **A box nested under an option is still a task** (coordinator's
    # ruling, 2026-10-05): one a person wrote never disappears from the
    # list. cmark names the option as its parent, and the option is no
    # longer a task, so it is re-pointed at the question's heading. The
    # question then reports it in `children` and `open_children`, and
    # stays done once answered whatever its children say -- `#blocked?`
    # reports that and refuses nothing.
    private def self.question_tasks(note_id : Int64, note_title : String,
                                    body : String) : Array({Task, Int32?})
      questions = BurlMd.questions(body)
      # Option line => its question's heading line.
      owner = {} of Int32 => Int32
      questions.each { |q| q.items.each { |item| owner[item.line] = q.line } }

      lines = Blocks.split(body)
      rows = [] of {Task, Int32?}
      questions.each do |q|
        asked = Asked.new(q, lines[q.line]? || "")
        rows << {Task.new(note_id: note_id, note_title: note_title,
          line: q.line, todo: nil, question: asked), nil}
      end
      MarkdownTasks.scan(body).each do |item|
        next if owner.has_key?(item.line)
        parent = item.parent_line
        parent = owner[parent] if parent && owner.has_key?(parent)
        rows << {Task.new(note_id: note_id, note_title: note_title,
          line: item.line, todo: nil, markdown: item), parent}
      end
      rows.sort_by! { |task, _| task.line }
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
